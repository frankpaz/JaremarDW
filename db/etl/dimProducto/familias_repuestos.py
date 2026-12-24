"""
Revision de las familias de repuestos con mantenimiento, por Excel.

--exportar  escribe los repuestos con su familia actual y la regla que la asigno. Mantenimiento llena
            solo la columna "Familia revisada" (en blanco = sin revisar).
--cargar    lee ese archivo y guarda lo revisado en ref.ProductoFamiliaRevisada, que manda sobre las
            reglas. Nunca borra revisiones anteriores. Se aplica en el siguiente silver de dimProducto.

Es una carga manual: no se registra en dbo.EtlProcess (el vigilante la daria por atrasada).

Uso:
    python db/etl/dimProducto/familias_repuestos.py --exportar revision.xlsx [--desde 2025-01-01]
    python db/etl/dimProducto/familias_repuestos.py --cargar revision.xlsx [--dry-run] [--familias-nuevas]
Ambos aceptan --env-file.
"""
import argparse
import re
import sys
from pathlib import Path

from openpyxl import Workbook, load_workbook
from openpyxl.styles import Font, PatternFill
from openpyxl.worksheet.datavalidation import DataValidation

sys.path.insert(0, str(Path(__file__).resolve().parent))
from extract_dim_producto import ROOT, connect_jaremar, load_env  # noqa: E402

SIN_CLASIFICAR = "Sin clasificar"
COLUMNAS = [("Codigo", 16), ("Descripcion", 52), ("Tipo", 24), ("Clase", 8), ("Equipo (LX)", 40), ("Area (BPCS)", 24),
            ("Ultima transaccion", 18), ("Familia actual", 34), ("Fuente", 11), ("Regla usada", 22),
            ("Familia revisada", 34), ("Comentario", 40)]


def familias(cur) -> list:
    cur.execute("SELECT Familia FROM ref.ReglaFamiliaRepuesto WHERE Familia IS NOT NULL "
                "UNION SELECT Familia FROM ref.ProductoFamiliaRevisada")
    return sorted({f[0] for f in cur.fetchall()} | {SIN_CLASIFICAR})


def limpio(valor):
    # El AS400 trae caracteres de control (la enie danada) que Excel no acepta.
    return re.sub(r"[\x00-\x1f]", "?", valor) if isinstance(valor, str) else valor


def exportar(cur, archivo: Path, desde) -> int:
    if archivo.exists():
        print(f"ERROR: {archivo} ya existe; no se sobrescribe.", file=sys.stderr)
        return 1
    cur.execute(
        """
        SELECT p.CodigoProducto, p.Descripcion, p.DescripcionTipoItem, p.ClaseItem, p.EquipoReferencia,
               p.AreaEquipo, p.FechaUltimaTransaccion, p.FamiliaRepuesto, p.FuenteFamilia,
               CASE WHEN p.FuenteFamilia = 'REGLA' THEN regla.Patron END
        FROM dw.dimProducto p
        OUTER APPLY (
            SELECT TOP (1) r.Patron FROM ref.ReglaFamiliaRepuesto r
            WHERE (r.ClaseItem IS NULL OR r.ClaseItem = p.ClaseItem)
              AND LTRIM(REPLACE(p.Descripcion, '"', ' ')) + N' ' LIKE r.Patron
            ORDER BY r.Orden, r.ReglaId
        ) regla
        WHERE p.TipoItem IN ('R', 'A') AND p.EsVigente = 1
          AND p.FechaUltimaTransaccion >= ?
        ORDER BY p.FamiliaRepuesto, p.Descripcion
        """, desde)
    filas = cur.fetchall()
    libro = Workbook()
    hoja = libro.active
    hoja.title = "Repuestos"
    hoja.append([c for c, _ in COLUMNAS])
    for f in filas:
        hoja.append([limpio(v) for v in f])
    for celda, (_, ancho) in zip(hoja[1], COLUMNAS):
        celda.font = Font(bold=True, color="FFFFFF")
        celda.fill = PatternFill("solid", fgColor="1F4E78")
        hoja.column_dimensions[celda.column_letter].width = ancho
    for fila in hoja.iter_rows(min_row=2, min_col=11, max_col=11):
        fila[0].fill = PatternFill("solid", fgColor="FFF2CC")
    hoja.freeze_panes = "C2"
    hoja.auto_filter.ref = hoja.dimensions
    lista = libro.create_sheet("Familias")
    lista.append(["Familia"])
    opciones = familias(cur)
    for f in opciones:
        lista.append([f])
    if filas:
        validacion = DataValidation(type="list", formula1=f"Familias!$A$2:$A${len(opciones) + 1}", allow_blank=True)
        validacion.showErrorMessage = False  # se permite proponer una familia que no este en la lista
        hoja.add_data_validation(validacion)
        validacion.add(f"K2:K{len(filas) + 1}")
    libro.save(archivo)
    print(f"{len(filas)} repuestos -> {archivo}")
    return 0


def cargar(conn, cur, archivo: Path, simular: bool, permitir_nuevas: bool) -> int:
    hoja = load_workbook(archivo, read_only=True, data_only=True)["Repuestos"]
    filas = hoja.iter_rows(values_only=True)
    cabecera = list(next(filas))
    i_codigo, i_familia = cabecera.index("Codigo"), cabecera.index("Familia revisada")
    canonicas = {f.lower(): f for f in familias(cur)}
    cur.execute("SELECT CodigoProducto FROM dw.dimProducto WHERE TipoItem IN ('R', 'A')")
    repuestos = {f[0] for f in cur.fetchall()}
    revisadas, errores, nuevas = {}, [], set()
    for n, fila in enumerate(filas, start=2):
        familia = " ".join(str(fila[i_familia] or "").split())
        if not familia:
            continue
        codigo = str(fila[i_codigo] or "").strip()
        if codigo not in repuestos:
            errores.append(f"fila {n}: el codigo '{codigo}' no es un repuesto de dw.dimProducto")
        elif codigo in revisadas:
            errores.append(f"fila {n}: codigo {codigo} repetido")
        elif len(familia) > 50:
            errores.append(f"fila {n}: familia de mas de 50 caracteres")
        if familia.lower() not in canonicas:
            nuevas.add(familia)
            canonicas[familia.lower()] = familia
        revisadas[codigo] = canonicas[familia.lower()]
    if nuevas and not permitir_nuevas:
        errores.append(f"familias que no existen: {sorted(nuevas)} (si son correctas, usar --familias-nuevas)")
    if errores:
        print("No se cargo nada:\n  " + "\n  ".join(errores[:50]), file=sys.stderr)
        return 1
    print(f"Repuestos revisados en el archivo: {len(revisadas)}")
    if simular or not revisadas:
        return 0
    for codigo, familia in revisadas.items():
        cur.execute("UPDATE ref.ProductoFamiliaRevisada SET Familia = ?, ArchivoOrigen = ?, FechaCarga = SYSDATETIME() "
                    "WHERE CodigoProducto = ?", familia, archivo.name, codigo)
        if cur.rowcount == 0:
            cur.execute("INSERT INTO ref.ProductoFamiliaRevisada (CodigoProducto, Familia, ArchivoOrigen) VALUES (?, ?, ?)",
                        codigo, familia, archivo.name)
    conn.commit()
    print("Carga completada. Se aplica en el siguiente silver de dimProducto.")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--env-file", default=str(ROOT / ".env"))
    accion = parser.add_mutually_exclusive_group(required=True)
    accion.add_argument("--exportar", type=Path)
    accion.add_argument("--cargar", type=Path)
    parser.add_argument("--desde", default="2025-01-01", help="ultima transaccion desde (AAAA-MM-DD)")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--familias-nuevas", action="store_true")
    args = parser.parse_args()
    conn = connect_jaremar(load_env(Path(args.env_file)))
    cur = conn.cursor()
    try:
        if args.exportar:
            return exportar(cur, args.exportar, args.desde)
        return cargar(conn, cur, args.cargar, args.dry_run, args.familias_nuevas)
    finally:
        conn.close()


if __name__ == "__main__":
    raise SystemExit(main())
