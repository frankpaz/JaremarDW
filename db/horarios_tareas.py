"""
Horarios de las tareas programadas de JaremarDW y su cumplimiento en un dia.

Los horarios se leen de los valores por defecto de db/scheduler/registrar_tareas_<dominio>.ps1 (la misma fuente
con la que se registran las tareas), asi que no hay que mantenerlos en dos lugares. Si una tarea se registro
con otras horas (-Horas ...), la tabla muestra las del script.

Lo ejecutado sale de dbo.EtlRunLog: una corrida programada a la hora T se da por hecha si algun proceso clave
de su dominio empezo en [T, T + VENTANA_MIN). Los vigilantes y los correos no dejan registro en la base: se
muestran como programados, sin verificar.
"""
import datetime
import re

from migrate import ROOT

DIR_SCHEDULER = ROOT / "db" / "scheduler"
VENTANA_MIN = 60
LAPSOS = 48  # de 30 min, 00:00 a 23:30

# (clave del script registrar_tareas_<clave>.ps1, nombre en la tabla, prefijos de los procesos que prueban que
# la corrida se hizo). Para dimensiones se usan las que solo corre run_dimensiones.py.
TAREAS = [
    ("solar", "Solar", ["Sma", "Huawei", "Soliscloud", "Growatt", "Meteo", "DeviceCapacity", "GhiPlan", "GsaMonthly"]),
    ("ventas", "Ventas", ["Ventas"]),
    ("guias", "Guias de remision", ["GuiasRemision"]),
    ("compras", "Compras", ["Compras"]),
    ("manifiestos", "Manifiestos", ["Manifiestos"]),
    ("envios", "Envios", ["Envios"]),
    ("bascula", "Basculas", ["BasculaBufalo"]),
    ("sanalejo", "SanAlejo", ["SanAlejoFruta", "SanAlejoDespachos", "SanAlejoIngresos"]),
    ("dimensiones", "Dimensiones AS400", ["Sector", "CentroCosto", "Cuenta", "SubCuenta", "ClasesProducto",
                                          "TerminosVenta", "TerminosCompra", "Viaje", "Pais"]),
    ("resumen", "Resumen por correo", []),
]
TIPOS = {"D": "Corrida diaria", "R": "Completa (reconciliar)", "V": "Vigilante", "C": "Correo"}
HORA_CORREO_SOLAR = 7  # run_solar.py envia el diario en la primera corrida desde las 07:00
DIAS = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
DIAS_ES = {"Monday": "lunes", "Tuesday": "martes", "Wednesday": "miercoles", "Thursday": "jueves",
           "Friday": "viernes", "Saturday": "sabado", "Sunday": "domingo"}


def _lista(texto: str) -> list:
    return re.findall(r"'(\d\d:\d\d)'", texto or "")


def leer_horarios() -> list:
    """Una entrada por tarea: horas de la diaria, reconciliacion (hora y dia; dia None = todos los dias),
    vigilante y correo, tal como las registra su script."""
    horarios = []
    for clave, nombre, prefijos in TAREAS:
        ruta = DIR_SCHEDULER / f"registrar_tareas_{clave}.ps1"
        texto = ruta.read_text(encoding="utf-8")
        buscar = lambda patron: (re.search(patron, texto) or [None, None])[1]  # noqa: E731
        h = {"clave": clave, "nombre": nombre, "prefijos": prefijos,
             "diaria": _lista(buscar(r"\[string\[\]\]\$Horas = @\(([^)]*)\)")),
             "reconciliar": buscar(r"\$HoraReconciliar = '(\d\d:\d\d)'"),
             "dia_reconciliar": buscar(r"\$DiaReconciliar = \[System\.DayOfWeek\]::(\w+)"),
             "omitir_horas": int(buscar(r"\$HorasOmitirTrasReconciliar = (\d+)") or 0),
             "vigilante": _lista(buscar(r"\$HorasVigilante = @\(([^)]*)\)")),
             "tarea_diaria": buscar(r"\$Nombre(?:Diaria|Principal) = '([^']+)'"),
             "tarea_reconciliar": buscar(r"\$NombreReconciliar = '([^']+)'"),
             "correo": []}
        if clave == "resumen":
            h["correo"] = _lista(buscar(r"\[string\]\$Hora = ('\d\d:\d\d')"))
        if clave == "solar":
            h["correo"] = [min((x for x in h["diaria"] if int(x[:2]) >= HORA_CORREO_SOLAR), default=None)]
            h["correo"] = [x for x in h["correo"] if x]
        horarios.append(h)
    return horarios


def _minutos(hhmm: str) -> int:
    return int(hhmm[:2]) * 60 + int(hhmm[3:])


def programado(h: dict, dia: datetime.date) -> list:
    """[(HH:MM, tipo)] que corresponden a ese dia (la diaria se omite el dia de la reconciliacion semanal si
    cae dentro de las horas siguientes, igual que en el script)."""
    nombre_dia = DIAS[dia.weekday()]
    hay_reconciliar = h["reconciliar"] and (h["dia_reconciliar"] is None or h["dia_reconciliar"] == nombre_dia)
    salida = []
    for x in h["diaria"]:
        if hay_reconciliar and h["dia_reconciliar"]:
            diff = (_minutos(x) - _minutos(h["reconciliar"])) / 60
            if 0 <= diff < h["omitir_horas"]:
                continue
        salida.append((x, "D"))
    if hay_reconciliar:
        salida.append((h["reconciliar"], "R"))
    salida += [(x, "V") for x in h["vigilante"]]
    salida += [(x, "C") for x in h["correo"]]
    return sorted(salida, key=lambda s: (s[0], "DRVC".index(s[1])))


def texto_horario(h: dict) -> dict:
    """Horarios en texto para la tabla de referencia."""
    rec = "-"
    if h["reconciliar"]:
        rec = f"{DIAS_ES[h['dia_reconciliar']]} {h['reconciliar']}" if h["dia_reconciliar"] else f"todos los dias {h['reconciliar']}"
    diaria = []
    for x in h["diaria"]:
        diff = (_minutos(x) - _minutos(h["reconciliar"])) / 60 if h["reconciliar"] and h["dia_reconciliar"] else -1
        diaria.append(f"{x} (excepto {DIAS_ES[h['dia_reconciliar']]})" if 0 <= diff < h["omitir_horas"] else x)
    return {"diaria": ", ".join(diaria) or "-", "reconciliar": rec,
            "vigilante": ", ".join(h["vigilante"]) or "-", "correo": ", ".join(h["correo"]) or "-"}


def corridas_del_dia(cur, dia: datetime.date) -> list:
    """(ProcesoNombre, FechaInicio, Estado) de las corridas del dia (y la primera hora del siguiente)."""
    desde = datetime.datetime.combine(dia, datetime.time())
    hasta = desde + datetime.timedelta(days=1, minutes=VENTANA_MIN)
    cur.execute("SELECT p.ProcesoNombre, r.FechaInicio, r.Estado FROM dbo.EtlRunLog r "
                "JOIN dbo.EtlProcess p ON p.ProcesoId = r.ProcesoId "
                "WHERE r.FechaInicio >= ? AND r.FechaInicio < ? ORDER BY r.FechaInicio", desde, hasta)
    return [tuple(f) for f in cur.fetchall()]


def _peor(estados: list) -> str:
    return "ERROR" if "ERROR" in estados else "EN PROCESO" if "EN PROCESO" in estados else "OK"


def cumplimiento(horarios: list, corridas: list, dia: datetime.date, ahora: datetime.datetime) -> list:
    """Por tarea: lapsos de la grilla y lista de desvios. Cada lapso: None o (texto, nivel)."""
    inicio_dia = datetime.datetime.combine(dia, datetime.time())
    salida = []
    for h in horarios:
        prefijos = tuple(p.lower() for p in h["prefijos"])
        propias = [(f, e) for p, f, e in corridas if prefijos and str(p).lower().startswith(prefijos)]
        usadas = set()
        lapsos = [None] * LAPSOS
        desvios = []
        for hhmm, tipo in programado(h, dia):
            t = inicio_dia + datetime.timedelta(minutes=_minutos(hhmm))
            k = _minutos(hhmm) // 30
            if tipo in ("V", "C") or not prefijos:
                nivel = "neutro"
            elif t > ahora:
                nivel = "neutro"
            else:
                fin = t + datetime.timedelta(minutes=VENTANA_MIN)
                en_ventana = [(i, e) for i, (f, e) in enumerate(propias) if t <= f < fin]
                usadas.update(i for i, _ in en_ventana)
                if not en_ventana:
                    nivel = "falta"
                    desvios.append((h["nombre"], hhmm, TIPOS[tipo], "NO CORRIO",
                                    "No hay corridas de sus procesos en la hora siguiente a la programada."))
                else:
                    estado = _peor([e for _, e in en_ventana])
                    nivel = {"OK": "ok", "ERROR": "error", "EN PROCESO": "advertencia"}[estado]
                    if estado != "OK":
                        desvios.append((h["nombre"], hhmm, TIPOS[tipo], estado,
                                        f"{len(en_ventana)} corrida(s) de sus procesos; al menos una en {estado}."))
            anterior = lapsos[k]
            texto = tipo if anterior is None else f"{anterior[0]}{tipo}"
            # el nivel verificado (D/R) manda sobre el de V/C
            if anterior is not None and nivel == "neutro":
                nivel = anterior[1]
            lapsos[k] = (texto, nivel)
        # corridas fuera de horario (manuales u otra programacion)
        manuales = {}
        for i, (f, e) in enumerate(propias):
            if i in usadas or f.date() != dia:
                continue
            manuales.setdefault((f.hour * 60 + f.minute) // 30, []).append(e)
        for k, estados in sorted(manuales.items()):
            estado = _peor(estados)
            nivel = "error" if estado == "ERROR" else "info"
            if lapsos[k] is None:
                lapsos[k] = ("M", nivel)
            desvios.append((h["nombre"], f"{k // 2:02d}:{30 * (k % 2):02d}", "Fuera de horario", estado,
                            f"{len(estados)} corrida(s) de sus procesos sin tarea programada en ese lapso "
                            "(manual o con otro horario)."))
        salida.append({"nombre": h["nombre"], "lapsos": lapsos, "desvios": desvios})
    return salida


LEYENDA = [
    ("D", "ok", "Diaria: corrio sin errores"),
    ("R", "ok", "Completa (reconciliar): corrio sin errores"),
    ("D", "error", "Corrio con errores"),
    ("D", "falta", "Programada y no corrio"),
    ("D", "advertencia", "Sigue en proceso"),
    ("M", "info", "Corrida fuera de horario"),
    ("V", "neutro", "Vigilante (no deja registro)"),
    ("C", "neutro", "Correo (no deja registro)"),
]
