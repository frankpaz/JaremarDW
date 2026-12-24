"""
Consulta: lista de precios vigentes desde PROLX835F.ESP (Item Special Pricing
File del LX), exportada a Excel. No es un ETL: lee el AS400 al momento y no
escribe nada en JAREMAR.

Estructura de ESP (verificada 2026-11-10):
  - PRKEY (43) = producto (35, IIM.IPROD) + codigo (8) que depende de PMETH:
      B = region de precio del cliente (RCM.CMPREG: DETA, MAYO, SUPE, WALM, COSTO, PCINTC...)
      A = numero de cliente (RCM.CCUST)
      1 = numero de cliente (casi siempre PTYPE 4, compania 94, USD)
      0 = solo producto (codigo vacio)
  - PFCT1 = precio; PQTY1 = cantidad desde la que aplica (0 o 0.001 = cualquiera).
  - PSDTE / PSEDT = vigencia (AAAAMMDD). SPID 'SZ' = registro dado de baja (se excluye).
  - El codigo puede venir alineado a la derecha ("    MAYO"); se compara sin blancos.
  - Si una misma llave (metodo + producto + codigo + moneda + compania + cantidad)
    tiene mas de un precio vigente, queda el de inicio mas reciente.

Uso:
    python db/consultas/lista_precios.py [--env-file .env.prod] [--fecha AAAA-MM-DD]
        [--metodo B A 1 0] [--region MAYO DETA] [--cliente 10771155] [--producto 31380100]
        [--compania 98] [--moneda HNL] [--salida archivo.xlsx] [--sobrescribir]
"""
import argparse
import re
import sys
from datetime import date, datetime
from pathlib import Path

import pyodbc

ROOT = Path(__file__).resolve().parent.parent.parent

METODOS = {
    "B": "Producto + region de precio",
    "A": "Producto + cliente",
    "1": "Producto + cliente (tipo 1)",
    "0": "Solo producto",
}


def cargar_env(ruta: Path) -> dict:
    env = {}
    with open(ruta, encoding="utf-8") as f:
        for linea in f:
            linea = linea.strip()
            if not linea or linea.startswith("#") or "=" not in linea:
                continue
            k, v = linea.split("=", 1)
            env[k] = v
    return env


def conectar_as400(env: dict) -> pyodbc.Connection:
    cadena = (
        f"DRIVER={{{env['AS400_DRIVER']}}};"
        f"SYSTEM={env['AS400_HOST']};"
        f"UID={env['AS400_USER']};PWD={env['AS400_PASSWORD']};"
    )
    return pyodbc.connect(cadena, timeout=30)


def construir_consulta(args, fecha_num: int):
    filtros = ["E.SPID = 'SP'", "E.PSDTE <= ?", "(E.PSEDT >= ? OR E.PSEDT = 0)"]
    parametros = [fecha_num, fecha_num]

    def en_lista(expresion, valores):
        filtros.append(f"{expresion} IN ({', '.join('?' for _ in valores)})")
        parametros.extend(valores)

    if args.metodo:
        en_lista("E.PMETH", args.metodo)
    if args.region:
        filtros.append("E.PMETH = 'B'")
        en_lista("TRIM(SUBSTR(E.PRKEY, 36, 8))", [r.upper() for r in args.region])
    if args.cliente:
        filtros.append("E.PMETH IN ('A', '1')")
        en_lista("TRIM(SUBSTR(E.PRKEY, 36, 8))", [str(c) for c in args.cliente])
    if args.producto:
        en_lista("TRIM(SUBSTR(E.PRKEY, 1, 35))", args.producto)
    if args.compania:
        en_lista("E.PCOMP", args.compania)
    if args.moneda:
        en_lista("E.PCURR", [m.upper() for m in args.moneda])

    sql = f"""
        WITH P AS (
            SELECT
                E.PMETH,
                TRIM(SUBSTR(E.PRKEY, 1, 35)) AS PRODUCTO,
                TRIM(SUBSTR(E.PRKEY, 36, 8)) AS CODIGO,
                E.PCOMP, E.PCURR, E.PQTY1, E.PFCT1, E.PTYPE,
                E.PSDTE, E.PSEDT, TRIM(E.PDESC) AS PDESC,
                E.SPENDT, TRIM(E.SPENUS) AS SPENUS, E.SPMNDT, TRIM(E.SPMNUS) AS SPMNUS,
                ROW_NUMBER() OVER (
                    PARTITION BY E.PMETH, E.PRKEY, E.PCURR, E.PCOMP, E.PQTY1
                    ORDER BY E.PSDTE DESC, E.SPMNDT DESC, E.SPMNTM DESC
                ) AS ORDEN
            FROM PROLX835F.ESP E
            WHERE {' AND '.join(filtros)}
        )
        SELECT
            P.PMETH, P.PCOMP, P.PCURR, P.PRODUCTO,
            TRIM(I.IDESC) AS DESCRIPCION, TRIM(I.IUMS) AS UM,
            CASE WHEN P.PMETH = 'B' THEN P.CODIGO END AS REGION,
            CASE WHEN P.PMETH IN ('A', '1') THEN P.CODIGO END AS CLIENTE,
            TRIM(C.CNME) AS NOMBRE_CLIENTE,
            P.PQTY1, P.PFCT1, P.PTYPE, P.PSDTE, P.PSEDT, P.PDESC,
            P.SPENDT, P.SPENUS, P.SPMNDT, P.SPMNUS
        FROM P
        LEFT JOIN PROLX835F.IIM I ON TRIM(I.IPROD) = P.PRODUCTO
        LEFT JOIN PROLX835F.RCM C
               ON P.PMETH IN ('A', '1')
              AND C.CCUST = CASE WHEN P.PMETH IN ('A', '1')
                                  AND P.CODIGO <> ''
                                  AND TRIM(TRANSLATE(P.CODIGO, '          ', '0123456789')) = ''
                                 THEN DECIMAL(P.CODIGO, 8, 0) END
        WHERE P.ORDEN = 1
        ORDER BY P.PMETH, P.PCOMP, P.PCURR, REGION, CLIENTE, P.PRODUCTO, P.PQTY1
    """
    return sql, parametros


def a_fecha(valor):
    """AAAAMMDD (DECIMAL) -> date; 0 o invalida -> None."""
    try:
        n = int(valor or 0)
        return datetime.strptime(str(n), "%Y%m%d").date() if n else None
    except ValueError:
        return None


CONTROL = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f]")


def limpiar(valor):
    """El AS400 entrega 0x1A (sustitucion) donde no pudo convertir una letra
    (casi siempre Ñ o tilde); Excel no acepta caracteres de control: van como '?'."""
    return CONTROL.sub("?", valor) if isinstance(valor, str) else valor


def escribir_excel(filas, salida: Path, fecha: date, args) -> None:
    from openpyxl import Workbook
    from openpyxl.styles import Font, PatternFill
    from openpyxl.utils import get_column_letter

    cabeceras = [
        "Metodo", "DescripcionMetodo", "Compania", "Moneda", "CodigoProducto",
        "DescripcionProducto", "UnidadMedida", "RegionPrecio", "CodigoCliente",
        "NombreCliente", "CantidadDesde", "Precio", "TipoPrecio", "FechaInicio",
        "FechaFin", "DescripcionContrato", "FechaCreacion", "UsuarioCreacion",
        "FechaModificacion", "UsuarioModificacion",
    ]
    libro = Workbook()
    hoja = libro.active
    hoja.title = "Precios"
    hoja.append(cabeceras)
    for c in hoja[1]:
        c.font = Font(bold=True, color="FFFFFF")
        c.fill = PatternFill("solid", fgColor="1F4E78")

    for f in filas:
        hoja.append([limpiar(v) for v in (
            f.PMETH, METODOS.get(f.PMETH, ""), int(f.PCOMP), f.PCURR, f.PRODUCTO,
            f.DESCRIPCION, f.UM, f.REGION, int(f.CLIENTE) if f.CLIENTE and f.CLIENTE.isdigit() else f.CLIENTE,
            f.NOMBRE_CLIENTE, float(f.PQTY1), float(f.PFCT1), (f.PTYPE or "").strip() or None,
            a_fecha(f.PSDTE), a_fecha(f.PSEDT), f.PDESC or None,
            a_fecha(f.SPENDT), f.SPENUS or None, a_fecha(f.SPMNDT), f.SPMNUS or None,
        )])

    formatos = {"Precio": "#,##0.0000", "CantidadDesde": "#,##0.000",
                "FechaInicio": "yyyy-mm-dd", "FechaFin": "yyyy-mm-dd",
                "FechaCreacion": "yyyy-mm-dd", "FechaModificacion": "yyyy-mm-dd"}
    anchos = {"DescripcionMetodo": 28, "DescripcionProducto": 40, "NombreCliente": 40,
              "CodigoProducto": 18, "DescripcionContrato": 18}
    for i, nombre in enumerate(cabeceras, start=1):
        letra = get_column_letter(i)
        hoja.column_dimensions[letra].width = anchos.get(nombre, 14)
        if nombre in formatos:
            for (celda,) in hoja.iter_rows(min_row=2, min_col=i, max_col=i):
                celda.number_format = formatos[nombre]
    hoja.freeze_panes = "A2"
    hoja.auto_filter.ref = hoja.dimensions

    info = libro.create_sheet("Consulta")
    info.append(["Origen", "PROLX835F.ESP (AS400/LX)"])
    info.append(["Vigentes al", fecha])
    info.append(["Generado", datetime.now().replace(microsecond=0)])
    info.append(["Filtros", " ".join(sys.argv[1:]) or "(ninguno)"])
    info.append(["Filas", len(filas)])
    info["B2"].number_format = "yyyy-mm-dd"
    info["B3"].number_format = "yyyy-mm-dd hh:mm"
    info.column_dimensions["A"].width = 14
    info.column_dimensions["B"].width = 40

    libro.save(salida)


def main() -> int:
    p = argparse.ArgumentParser(description="Lista de precios vigentes de PROLX835F.ESP a Excel")
    p.add_argument("--env-file", default=str(ROOT / ".env"))
    p.add_argument("--fecha", help="Fecha de vigencia AAAA-MM-DD (por defecto hoy)")
    p.add_argument("--metodo", nargs="+", choices=list(METODOS), help="Metodos de precio")
    p.add_argument("--region", nargs="+", help="Regiones de precio (metodo B), ej. MAYO DETA")
    p.add_argument("--cliente", nargs="+", help="Numeros de cliente (metodos A y 1)")
    p.add_argument("--producto", nargs="+", help="Codigos de producto")
    p.add_argument("--compania", nargs="+", type=int, help="Numero de compania (PCOMP)")
    p.add_argument("--moneda", nargs="+", help="Moneda, ej. HNL USD GTQ")
    p.add_argument("--salida", help="Archivo .xlsx (por defecto lista_precios_AAAAMMDD.xlsx)")
    p.add_argument("--sobrescribir", action="store_true", help="Reemplazar el archivo si ya existe")
    args = p.parse_args()

    fecha = date.fromisoformat(args.fecha) if args.fecha else date.today()
    salida = Path(args.salida or f"lista_precios_{fecha:%Y%m%d}.xlsx")
    if salida.exists() and not args.sobrescribir:
        print(f"ERROR: {salida} ya existe; use otro --salida o --sobrescribir.")
        return 1

    env = cargar_env(Path(args.env_file))
    sql, parametros = construir_consulta(args, int(fecha.strftime("%Y%m%d")))
    with conectar_as400(env) as cn:
        cur = cn.cursor()
        cur.execute(sql, parametros)
        filas = cur.fetchall()

    escribir_excel(filas, salida, fecha, args)

    print(f"{len(filas):,} precios vigentes al {fecha} -> {salida.resolve()}")
    conteo = {}
    for f in filas:
        conteo[f.PMETH] = conteo.get(f.PMETH, 0) + 1
    for m, n in sorted(conteo.items()):
        print(f"  {m} ({METODOS.get(m, '?')}): {n:,}")
    sin_producto = sum(1 for f in filas if f.DESCRIPCION is None)
    sin_cliente = sum(1 for f in filas if f.PMETH in ("A", "1") and f.NOMBRE_CLIENTE is None)
    if sin_producto or sin_cliente:
        print(f"  Aviso: {sin_producto} sin producto en IIM, {sin_cliente} sin cliente en RCM.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
