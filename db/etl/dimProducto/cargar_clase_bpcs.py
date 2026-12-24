"""
Carga unica: clase que tenia cada producto en BPCS -> ref.ProductoClaseBpcs.

El silver de dimProducto la usa para AreaEquipo de los repuestos (ref.AreaClaseBpcs). BPCS ya no
cambia, asi que no se programa: se corre una vez por ambiente (repetirlo reemplaza la tabla).
El codigo viejo se traduce con PROLXUSRF.MIGRAARTLL. Si un producto tiene clases distintas en las
bibliotecas, gana la primera que indique un area, en el orden de BIBLIOTECAS.

Uso:
    python db/etl/dimProducto/cargar_clase_bpcs.py [--env-file .env.prod] [--dry-run]
"""
import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from extract_dim_producto import ROOT, connect_as400, connect_jaremar, load_env  # noqa: E402

BIBLIOTECAS = ["P62BPCSF", "M62BPCSF", "C62BPCSP"]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--env-file", default=str(ROOT / ".env"))
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    env = load_env(Path(args.env_file))

    jrm = connect_jaremar(env)
    cur = jrm.cursor()
    cur.fast_executemany = True
    con_area = {f[0] for f in cur.execute("SELECT ClaseBpcs FROM ref.AreaClaseBpcs").fetchall()}

    as400 = connect_as400(env)
    origen = as400.cursor()
    origen.execute("SELECT ARTBPCS, ARTNUEVOLX FROM PROLXUSRF.MIGRAARTLL")
    codigo_lx = {viejo.strip(): str(int(nuevo)) for viejo, nuevo in origen.fetchall()}
    clases = {}
    for biblioteca in BIBLIOTECAS:
        origen.execute(f"SELECT IPROD, ICLAS FROM {biblioteca}.IIM")
        for producto, clase in origen.fetchall():
            codigo, clase = codigo_lx.get(producto.strip()), clase.strip()
            if not codigo or not clase:
                continue
            if codigo not in clases or (clases[codigo] not in con_area and clase in con_area):
                clases[codigo] = clase
    as400.close()

    print(f"Productos con clase BPCS: {len(clases)} / con area: {sum(c in con_area for c in clases.values())}")
    if not clases:
        print("ERROR: el AS400 no devolvio clases; no se toca la tabla.", file=sys.stderr)
        return 1
    if args.dry_run:
        return 0
    # Una sola transaccion: si algo falla, queda lo anterior.
    cur.execute("DELETE FROM ref.ProductoClaseBpcs")
    cur.executemany("INSERT INTO ref.ProductoClaseBpcs (CodigoProducto, ClaseBpcs) VALUES (?, ?)", list(clases.items()))
    jrm.commit()
    jrm.close()
    print("Carga completada. Se aplica en el siguiente silver de dimProducto.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
