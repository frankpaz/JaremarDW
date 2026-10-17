"""
Resumen diario por correo de todas las corridas del ETL (todos los dominios). Lo envia la tarea
JaremarDW-Resumen (db/scheduler/registrar_tareas_resumen.ps1) una vez al dia, aunque todo este bien.

Contenido, de las ultimas --horas (default 24) segun dbo.EtlRunLog:
  - Por dominio (dbo.EtlProcess.Dominio): corridas, con error, estado del ultimo run de cada proceso,
    ultima corrida, filas extraidas del origen (bronze), insertadas y actualizadas en gold (dw) y rechazadas.
  - Corridas programadas del dia anterior que no se hicieron o terminaron con error, con la razon y si es
    PROGRAMADO (reinicio planificado del servidor), SERVIDOR (apagado no planificado) o CRITICO (falla del ETL o
    de la tarea). La razon sale del registro de eventos de Windows del servidor de JAREMAR_SERVER (System y
    TaskScheduler/Operational, con wevtutil; local si el reporte corre en ese equipo) y de dbo.EtlRunLog.
  - Detalle de los errores del periodo (aunque despues se hayan recuperado).
  - Dominios sin ninguna corrida en el periodo (salvo las cargas manuales).
  - Alertas vigentes de dbo.usp_Etl_AlertasObtener (errores sin exito posterior, colgadas, rechazos, descuadres).

Adjunta un PDF de auditoria (db/reporte_pdf.py) con lo mismo y, ademas, la tabla de horarios del dia anterior
en lapsos de 30 min (00:00 a 23:30): lo programado en db/scheduler/registrar_tareas_*.ps1 contra lo que corrio
segun dbo.EtlRunLog (db/horarios_tareas.py), con la lista de desvios.

Los errores siguen avisandose al momento por el monitor de cada corrida; este correo es la confirmacion diaria.
Sale por los canales ALERT_* del .env (ver monitor_etl.py).

Uso:
    python db/reporte_diario.py --env-file .env.prod                                         # envia
    python db/reporte_diario.py --env-file .env.prod --vista-previa logs/reporte_diario.html  # no envia
    python db/reporte_diario.py --env-file .env.prod --pdf logs/reporte_diario.pdf            # no envia
"""
import argparse
import datetime
import html
import ntpath
import re
import socket
import subprocess
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

import horarios_tareas
from migrate import ROOT, build_connection, load_env
from monitor_etl import canales_configurados, notificar, obtener_alertas
from reporte_pdf import DocumentoPdf, adjunto_seguro, codigo_documento
from reporte_solar import Crudo, tabla_html

# Dominios que no se programan (cargas manuales): no se reportan "sin corridas".
DOMINIOS_MANUALES = {"PlanGeneracion", "SinClasificar"}
LARGO_MENSAJE = 400

# Causa de las corridas programadas que no se hicieron: registro de eventos de Windows del equipo que ejecuta las
# tareas (el de JAREMAR_SERVER: el servidor tiene la base y las tareas). Reinicios y apagados (System) y fallas al
# iniciar las tareas (TaskScheduler).
EVENTOS_SISTEMA = (1074, 6005, 6008, 41)
EVENTOS_TAREAS = (101, 104, 111, 203)
NS_EVENTO = "{http://schemas.microsoft.com/win/2004/08/events/event}"
PROGRAMADO, SERVIDOR, CRITICO, SIN_DETERMINAR = "PROGRAMADO", "SERVIDOR", "CRITICO", "SIN DETERMINAR"
COLORES_TIPO = {PROGRAMADO: "#1f4e79", SERVIDOR: "#b26a00", CRITICO: "#b00020", SIN_DETERMINAR: "#b26a00"}
NOTA_TIPOS = ("PROGRAMADO: reinicio planificado del servidor (p. ej. actualizaciones de Windows), no requiere "
              "accion. SERVIDOR: apagado o reinicio no planificado del servidor, revisar con infraestructura. "
              "CRITICO: falla del ETL o de la tarea, revisar.")


def miles(n) -> str:
    return "-" if n is None else f"{int(n):,}".replace(",", ".")


def host_tareas(env: dict):
    """Equipo cuyos eventos se leen: el de JAREMAR_SERVER. None = este mismo equipo (lectura local)."""
    host = re.split(r"[\\,]", env.get("JAREMAR_SERVER", ""))[0].strip()
    propios = {"", ".", "localhost", "127.0.0.1", socket.gethostname().lower()}
    try:
        propios.update(socket.gethostbyname_ex(socket.gethostname())[2])
    except OSError:
        pass
    return None if host.lower() in propios else host


def leer_log(host, log: str, ids: tuple, desde: datetime.datetime, hasta: datetime.datetime) -> list:
    """[(EventID, hora local, {Data Name: valor})] del registro de eventos de Windows, en orden de hora."""
    utc = lambda d: d.astimezone(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")  # noqa: E731
    filtro = " or ".join(f"EventID={i}" for i in ids)
    consulta = f"*[System[({filtro}) and TimeCreated[@SystemTime>='{utc(desde)}' and @SystemTime<'{utc(hasta)}']]]"
    cmd = ["wevtutil", "qe", log, f"/q:{consulta}", "/f:xml"] + ([f"/r:{host}"] if host else [])
    r = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=60)
    if r.returncode != 0:
        raise RuntimeError((r.stderr or r.stdout).strip() or f"wevtutil devolvio {r.returncode}")
    eventos = []
    for ev in ET.fromstring(f"<Eventos>{r.stdout}</Eventos>"):
        sistema = ev.find(f"{NS_EVENTO}System")
        creado = sistema.find(f"{NS_EVENTO}TimeCreated").get("SystemTime")[:19]
        cuando = (datetime.datetime.strptime(creado, "%Y-%m-%dT%H:%M:%S").replace(tzinfo=datetime.timezone.utc)
                  .astimezone().replace(tzinfo=None))
        datos = {d.get("Name"): (d.text or "") for d in ev.iter(f"{NS_EVENTO}Data")}
        eventos.append((int(sistema.find(f"{NS_EVENTO}EventID").text), cuando, datos))
    return sorted(eventos, key=lambda e: e[1])


def leer_eventos(env: dict, dia: datetime.date) -> dict:
    """Reinicios del servidor y fallas de las tareas del dia de horarios. Si no se pueden leer, 'falla' lo dice."""
    desde = datetime.datetime.combine(dia, datetime.time()) - datetime.timedelta(hours=2)
    hasta = desde + datetime.timedelta(days=1, hours=4)
    host = host_tareas(env)
    try:
        return {"sistema": leer_log(host, "System", EVENTOS_SISTEMA, desde, hasta),
                "tareas": leer_log(host, "Microsoft-Windows-TaskScheduler/Operational", EVENTOS_TAREAS, desde, hasta),
                "falla": None}
    except Exception as exc:  # sin permisos, sin wevtutil, equipo inaccesible
        return {"sistema": [], "tareas": [], "falla": f"{type(exc).__name__}: {exc}"[:200]}


def periodos_sin_servidor(sistema: list) -> list:
    """[(inicio, fin, tipo, texto)] en que el servidor se estaba apagando o estuvo apagado."""
    periodos = []
    arranques = [c for i, c, _ in sistema if i == 6005]
    apagados = [c for i, c, _ in sistema if i == 1074]
    for i, cuando, d in sistema:
        if i == 1074:
            fin = next((a for a in arranques if a > cuando), cuando + datetime.timedelta(minutes=30))
            try:
                planificado = bool(int(d.get("param4", "0"), 16) & 0x80000000)  # SHTDN_REASON_FLAG_PLANNED
            except ValueError:
                planificado = False
            proceso = ntpath.basename(d.get("param1", "").split(" (")[0]) or "?"
            accion = "Reinicio" if "restart" in d.get("param5", "").lower() else "Apagado"
            texto = (f"{accion} {'planificado' if planificado else 'no planificado'} del servidor: lo inicio "
                     f"{proceso} a las {cuando:%H:%M} ({d.get('param3') or 'sin motivo'}); volvio a las {fin:%H:%M}.")
            periodos.append((cuando, fin, PROGRAMADO if planificado else SERVIDOR, texto))
        elif i in (6008, 41) and not any(cuando - datetime.timedelta(hours=2) <= a <= cuando for a in apagados):
            periodos.append((cuando - datetime.timedelta(minutes=30), cuando, SERVIDOR,
                             f"Apagado inesperado del servidor (corte de energia o falla); arranco a las {cuando:%H:%M}."))
    return periodos


def mensaje_win32(codigo) -> str:
    try:
        n = int(codigo)
    except (TypeError, ValueError):
        return f"codigo {codigo}"
    if n & 0xFFFF0000 == 0x80070000:
        n &= 0xFFFF
    try:
        import ctypes
        texto = ctypes.FormatError(n).strip()
    except Exception:
        texto = ""
    return f"{texto} (codigo {n})" if texto else f"codigo {n}"


def no_corridas(datos: dict, ahora: datetime.datetime) -> list:
    """(Dominio, Hora, Corrida, Resultado, Tipo, Razon) de cada corrida programada del dia de horarios que no se
    hizo o termino con error."""
    dia = datos["dia_horarios"]
    horarios = horarios_tareas.leer_horarios()
    por_nombre = {h["nombre"]: h for h in horarios}
    eventos = datos["eventos"]
    periodos = periodos_sin_servidor(eventos["sistema"])
    sin_eventos = f" No se pudo leer el registro de eventos del servidor ({eventos['falla']})." if eventos["falla"] else ""
    filas = []
    for c in horarios_tareas.cumplimiento(horarios, datos["corridas_dia"], dia, ahora):
        h = por_nombre[c["nombre"]]
        prefijos = tuple(p.lower() for p in h["prefijos"])
        for nombre, hhmm, corrida, estado, _ in c["desvios"]:
            if corrida == "Fuera de horario":
                continue
            t = datetime.datetime.combine(dia, datetime.time()) + datetime.timedelta(minutes=horarios_tareas._minutos(hhmm))
            fin = t + datetime.timedelta(minutes=horarios_tareas.VENTANA_MIN)
            error = next((e for e in datos["errores_dia"] if str(e[0]).lower().startswith(prefijos) and t <= e[1] < fin),
                         None)
            detalle_error = (f"{error[0]} {error[1]:%H:%M} [{error[2] or '-'}]: {(error[3] or '')[:LARGO_MENSAJE]}"
                             if error else "termino con error (sin mensaje registrado)")
            periodo = next((p for p in periodos if p[0] < fin and p[1] >= t), None)
            if periodo:
                tipo, razon = periodo[2], periodo[3] + (f" La corrida quedo cortada: {detalle_error}"
                                                        if estado == "ERROR" else "")
            elif estado == "ERROR":
                tipo, razon = CRITICO, f"Error en {detalle_error}" + sin_eventos
            elif estado == "EN PROCESO":
                tipo, razon = CRITICO, "Sigue en proceso o quedo colgada (no cerro su corrida)." + sin_eventos
            else:
                tarea = h["tarea_reconciliar"] if corrida == horarios_tareas.TIPOS["R"] else h["tarea_diaria"]
                ev = next((e for e in eventos["tareas"] if f"\\{tarea}" in e[2].values()
                           and t - datetime.timedelta(minutes=2) <= e[1] < fin), None)
                if ev and ev[0] == 111:
                    tipo, razon = CRITICO, f"El Programador de tareas detuvo {tarea} (supero su limite de tiempo)."
                elif ev:
                    tipo, razon = CRITICO, (f"La tarea {tarea} no pudo iniciar a las {ev[1]:%H:%M}: "
                                            f"{mensaje_win32(ev[2].get('ResultCode'))}.")
                elif eventos["falla"]:
                    tipo, razon = SIN_DETERMINAR, "No hay corridas de sus procesos." + sin_eventos
                else:
                    tipo, razon = CRITICO, (f"La tarea {tarea} no se disparo y el servidor no se reinicio "
                                            "(deshabilitada, borrada o registrada con otro horario).")
            filas.append((nombre, hhmm, corrida, estado, tipo, razon))
    return filas


def consultar(env: dict, desde: datetime.datetime, dia_horarios: datetime.date) -> dict:
    cnxn = build_connection(env)
    try:
        cur = cnxn.cursor()
        # Una fila por proceso con corridas en el periodo: totales y estado de su ultimo run.
        cur.execute("""
            WITH r AS (
                SELECT p.Dominio, p.ProcesoNombre, p.EsquemaDestino, r.RunId, r.FechaInicio, r.Estado, r.FilasLeidas,
                       r.FilasInsertadas, r.FilasActualizadas, r.FilasRechazadas, r.DuracionSegundos,
                       ROW_NUMBER() OVER (PARTITION BY r.ProcesoId ORDER BY r.RunId DESC) AS n
                FROM dbo.EtlRunLog r JOIN dbo.EtlProcess p ON p.ProcesoId = r.ProcesoId
                WHERE r.FechaInicio >= ?
            )
            SELECT Dominio, ProcesoNombre, COUNT(*),
                   SUM(CASE WHEN Estado = 'ERROR' THEN 1 ELSE 0 END),
                   MAX(CASE WHEN n = 1 THEN Estado END), MAX(FechaInicio),
                   SUM(CASE WHEN EsquemaDestino = 'stg' THEN CAST(FilasLeidas AS BIGINT) END),
                   SUM(CASE WHEN EsquemaDestino = 'dw' THEN CAST(FilasInsertadas AS BIGINT) END),
                   SUM(CASE WHEN EsquemaDestino = 'dw' THEN CAST(FilasActualizadas AS BIGINT) END),
                   SUM(CAST(FilasRechazadas AS BIGINT)),
                   SUM(DuracionSegundos)
            FROM r GROUP BY Dominio, ProcesoNombre""", desde)
        procesos = [tuple(f) for f in cur.fetchall()]
        cur.execute("""
            SELECT p.Dominio, p.ProcesoNombre, r.FechaInicio, r.TareaError, r.MensajeError
            FROM dbo.EtlRunLog r JOIN dbo.EtlProcess p ON p.ProcesoId = r.ProcesoId
            WHERE r.FechaInicio >= ? AND r.Estado = 'ERROR' ORDER BY r.RunId""", desde)
        errores = [tuple(f) for f in cur.fetchall()]
        cur.execute("SELECT DISTINCT Dominio FROM dbo.EtlProcess WHERE Activo = 1")
        dominios = {f[0] for f in cur.fetchall()}
        corridas_dia = horarios_tareas.corridas_del_dia(cur, dia_horarios)
        inicio_dia = datetime.datetime.combine(dia_horarios, datetime.time())
        cur.execute("""
            SELECT p.ProcesoNombre, r.FechaInicio, r.TareaError, r.MensajeError
            FROM dbo.EtlRunLog r JOIN dbo.EtlProcess p ON p.ProcesoId = r.ProcesoId
            WHERE r.FechaInicio >= ? AND r.FechaInicio < ? AND r.Estado = 'ERROR' ORDER BY r.RunId""",
                    inicio_dia, inicio_dia + datetime.timedelta(days=1, minutes=horarios_tareas.VENTANA_MIN))
        errores_dia = [tuple(f) for f in cur.fetchall()]
    finally:
        cnxn.close()
    horas = max(1, round((datetime.datetime.now() - desde).total_seconds() / 3600))
    args = argparse.Namespace(horas_ventana=horas, horas_en_proceso=3, horas_sin_exito=None,
                              procesos=None, dominios=None, alertas_solar=False, dias_sin_datos=None)
    alertas = obtener_alertas(env, args)
    datos = {"procesos": procesos, "errores": errores, "dominios": dominios, "alertas": alertas,
             "corridas_dia": corridas_dia, "dia_horarios": dia_horarios, "errores_dia": errores_dia,
             "eventos": leer_eventos(env, dia_horarios)}
    datos["no_corridas"] = no_corridas(datos, datetime.datetime.now())
    return datos


def por_dominio(procesos: list) -> list:
    """Agrega los procesos por dominio. Estado: ERROR si algun proceso termino su ultimo run en error,
    RECUPERADO si hubo errores pero el ultimo run de cada proceso fue bien."""
    grupos = {}
    for dom, _, corr, err, ult_estado, ult_fecha, lei, ins, act, rec, seg in procesos:
        g = grupos.setdefault(dom, {"dominio": dom, "procesos": 0, "corridas": 0, "errores": 0, "estados": set(),
                                    "ultima": None, "leidas": 0, "insertadas": 0, "actualizadas": 0,
                                    "rechazadas": 0, "segundos": 0})
        g["procesos"] += 1
        g["corridas"] += corr
        g["errores"] += err
        g["estados"].add(ult_estado)
        g["ultima"] = max(g["ultima"] or ult_fecha, ult_fecha)
        for clave, valor in (("leidas", lei), ("insertadas", ins), ("actualizadas", act), ("rechazadas", rec),
                             ("segundos", seg)):
            g[clave] += valor or 0
    for g in grupos.values():
        e = g["estados"]
        g["estado"] = ("ERROR" if "ERROR" in e else "EN PROCESO" if "EN PROCESO" in e else
                       "RECUPERADO" if g["errores"] else "ADVERTENCIA" if "ADVERTENCIA" in e else "OK")
    orden = {"ERROR": 0, "EN PROCESO": 1, "RECUPERADO": 2, "ADVERTENCIA": 3, "OK": 4}
    return sorted(grupos.values(), key=lambda g: (orden[g["estado"]], g["dominio"]))


def resumen(datos: dict) -> dict:
    grupos = por_dominio(datos["procesos"])
    con_corridas = {g["dominio"] for g in grupos}
    return {
        "grupos": grupos,
        "corridas": sum(g["corridas"] for g in grupos),
        "con_error": sum(g["errores"] for g in grupos),
        "dominios_error": [g["dominio"] for g in grupos if g["estado"] == "ERROR"],
        "sin_corridas": sorted(datos["dominios"] - con_corridas - DOMINIOS_MANUALES),
        "criticas": [a for a in datos["alertas"] if a[0] == "CRITICA"],
    }


def asunto(r: dict, ahora: datetime.datetime) -> str:
    base = f"[ETL JAREMAR] Resumen diario {ahora:%d/%m}: "
    if r["dominios_error"]:
        return base + f"ERRORES en {', '.join(r['dominios_error'])}"
    extra = []
    if r["con_error"]:
        extra.append(f"{r['con_error']} error(es) recuperado(s)")
    if r["sin_corridas"]:
        extra.append(f"{len(r['sin_corridas'])} dominio(s) sin corridas")
    if r["criticas"]:
        extra.append(f"{len(r['criticas'])} alerta(s)")
    return base + f"{r['corridas']} corridas OK" + (f" ({'; '.join(extra)})" if extra else "")


def armar_texto(datos: dict, r: dict, env: dict, desde: datetime.datetime, ahora: datetime.datetime) -> str:
    lineas = [f"ETL JAREMAR - resumen del {desde:%d/%m %H:%M} al {ahora:%d/%m %H:%M} "
              f"({env.get('JAREMAR_SERVER', '?')}/{env.get('JAREMAR_DATABASE', '?')})",
              f"Corridas: {r['corridas']}, con error: {r['con_error']}", ""]
    for g in r["grupos"]:
        lineas.append(f"  {g['dominio']:<16} {g['estado']:<11} corridas {g['corridas']:>3}  ultima {g['ultima']:%d/%m %H:%M}  "
                      f"extraidas {miles(g['leidas'])}  nuevas dw {miles(g['insertadas'])}  act dw {miles(g['actualizadas'])}  "
                      f"rech {miles(g['rechazadas'])}")
    lineas += ["", f"{titulo_no_corridas(datos)}:"]
    lineas += [f"  {d} {h} {c} - {e} - {t}: {m}" for d, h, c, e, t, m in datos["no_corridas"]] or [
        f"  {vacia_no_corridas(datos)}"]
    if datos["errores"]:
        lineas += ["", "Errores del periodo:"]
        lineas += [f"  {d} / {p} {i:%d/%m %H:%M} [{t or '-'}]: {(m or '')[:LARGO_MENSAJE]}" for d, p, i, t, m in datos["errores"]]
    if r["sin_corridas"]:
        lineas += ["", f"Dominios sin corridas: {', '.join(r['sin_corridas'])}"]
    if datos["alertas"]:
        lineas += ["", "Alertas vigentes:"]
        lineas += [f"  [{s}] {t} - {p}: {d}" for s, t, p, _, _, d in datos["alertas"]]
    return "\n".join(lineas)


def titulo_no_corridas(datos: dict) -> str:
    return f"Corridas programadas que no se hicieron el {datos['dia_horarios']:%d/%m/%Y} ({len(datos['no_corridas'])})"


def vacia_no_corridas(datos: dict) -> str:
    return f"Todas las corridas programadas del {datos['dia_horarios']:%d/%m/%Y} se hicieron sin errores."


COLORES = {"ERROR": "#b00020", "EN PROCESO": "#b26a00", "RECUPERADO": "#b26a00", "ADVERTENCIA": "#b26a00", "OK": "#1b7f3b"}


def armar_html(datos: dict, r: dict, env: dict, desde: datetime.datetime, ahora: datetime.datetime) -> str:
    color = COLORES["ERROR"] if r["dominios_error"] else COLORES["OK"]
    estado = f"con errores en {', '.join(r['dominios_error'])}" if r["dominios_error"] else "sin errores pendientes"
    partes = [f"<h2 style='margin:0 0 4px 0'>ETL JAREMAR &ndash; resumen diario</h2>",
              f"<div style='color:#666;font-size:12px'>Del {desde:%d/%m/%Y %H:%M} al {ahora:%d/%m/%Y %H:%M} &middot; "
              f"{html.escape(env.get('JAREMAR_SERVER', '?'))} / {html.escape(env.get('JAREMAR_DATABASE', '?'))}</div>",
              f"<h3><span style='color:{color}'>{html.escape(estado)}</span> "
              f"<span style='font-weight:normal;font-size:13px'>({r['corridas']} corridas, {r['con_error']} con error)</span></h3>"]

    filas = [(g["dominio"], Crudo(f"<b style='color:{COLORES[g['estado']]}'>{g['estado']}</b>"), g["corridas"],
              g["errores"] or "-", g["procesos"], f"{g['ultima']:%d/%m %H:%M}", miles(g["leidas"]), miles(g["insertadas"]),
              miles(g["actualizadas"]), miles(g["rechazadas"]) if g["rechazadas"] else "-",
              f"{g['segundos'] / 60:.0f}") for g in r["grupos"]]
    partes.append(tabla_html(["Dominio", "Estado", "Corridas", "Con error", "Procesos", "Ultima", "Extraidas",
                              "Nuevas en dw", "Actualizadas en dw", "Rechazadas", "Minutos"], filas, {2, 3, 4, 6, 7, 8, 9, 10}))
    partes.append("<div style='color:#666;font-size:12px'>Estado = ultimo run de cada proceso del dominio. "
                  "RECUPERADO: hubo errores pero la corrida siguiente termino bien. Extraidas = filas leidas del origen "
                  "por los extract (bronze; los de Solar las deposita el proceso externo); nuevas y actualizadas = "
                  "cambios en gold (dw). Suman todas las corridas del periodo.</div>")

    partes.append(f"<h3>{html.escape(titulo_no_corridas(datos))}</h3>")
    if datos["no_corridas"]:
        partes.append(tabla_html(["Dominio", "Hora", "Corrida", "Resultado", "Tipo", "Razon"],
                                 [(d, h, c, e, Crudo(f"<b style='color:{COLORES_TIPO[t]}'>{t}</b>"), m)
                                  for d, h, c, e, t, m in datos["no_corridas"]]))
        partes.append(f"<div style='color:#666;font-size:12px'>{html.escape(NOTA_TIPOS)}</div>")
    else:
        partes.append(f"<p>{html.escape(vacia_no_corridas(datos))}</p>")

    if datos["errores"]:
        partes.append(f"<h3>Errores del periodo ({len(datos['errores'])})</h3>")
        partes.append(tabla_html(["Dominio", "Proceso", "Hora", "Tarea", "Mensaje"],
                                 [(d, p, f"{i:%d/%m %H:%M}", t or "-", (m or "")[:LARGO_MENSAJE])
                                  for d, p, i, t, m in datos["errores"]]))
    if r["sin_corridas"]:
        partes.append(f"<h3>Dominios sin corridas ({len(r['sin_corridas'])})</h3>"
                      f"<p>{html.escape(', '.join(r['sin_corridas']))}</p>"
                      "<div style='color:#666;font-size:12px'>Todos se programan al menos una vez al dia: si aparece "
                      "uno, su tarea no corrio.</div>")
    if datos["alertas"]:
        partes.append(f"<h3>Alertas vigentes ({len(datos['alertas'])})</h3>")
        partes.append(tabla_html(["Severidad", "Tipo", "Proceso", "Detalle"],
                                 [(s, t, p, d) for s, t, p, _, _, d in datos["alertas"]]))
    partes.append("<p style='color:#666;font-size:12px'>El PDF adjunto trae este mismo resumen y la tabla de horarios "
                  "del dia anterior (programado contra ejecutado).</p>")
    return ("<html><body style='font-family:Segoe UI,Arial,sans-serif;color:#222'>" + "\n".join(partes) + "</body></html>")


def armar_pdf(datos: dict, r: dict, env: dict, desde: datetime.datetime, ahora: datetime.datetime) -> bytes:
    doc = DocumentoPdf("Resumen diario de corridas", codigo_documento("RES", ahora), env, ahora, "db/reporte_diario.py",
                       periodo=f"del {desde:%d/%m/%Y %H:%M} al {ahora:%d/%m/%Y %H:%M}",
                       alcance="todos los dominios (dbo.EtlProcess.Dominio)")
    if r["dominios_error"]:
        doc.estado(f"Con errores en {', '.join(r['dominios_error'])}", "error",
                   f"{r['corridas']} corridas, {r['con_error']} con error.")
    else:
        extra = [f"{r['con_error']} error(es) recuperado(s)"] if r["con_error"] else []
        extra += [f"{len(r['sin_corridas'])} dominio(s) sin corridas"] if r["sin_corridas"] else []
        extra += [f"{len(r['criticas'])} alerta(s) critica(s) vigentes"] if r["criticas"] else []
        doc.estado("Sin errores pendientes", "advertencia" if extra else "ok",
                   f"{r['corridas']} corridas" + (f"; {'; '.join(extra)}." if extra else ", todas sin error."))

    doc.seccion("Corridas por dominio")
    filas = [(g["dominio"], g["estado"], g["corridas"], g["errores"] or "-", g["procesos"], f"{g['ultima']:%d/%m %H:%M}",
              miles(g["leidas"]), miles(g["insertadas"]), miles(g["actualizadas"]),
              miles(g["rechazadas"]) if g["rechazadas"] else "-", f"{g['segundos'] / 60:.1f}") for g in r["grupos"]]
    doc.tabla(["Dominio", "Estado", "Corridas", "Con error", "Procesos", "Ultima", "Extraidas", "Nuevas en dw",
               "Actualizadas en dw", "Rechazadas", "Minutos"], filas, {2, 3, 4, 6, 7, 8, 9, 10},
              [None, 22, 16, 16, 16, 20, 22, 22, 26, 18, 16], columna_estado=1)
    doc.nota("Estado = ultimo run de cada proceso del dominio. RECUPERADO: hubo errores pero la corrida siguiente "
             "termino bien. Extraidas = filas leidas del origen por los extract (bronze; las de Solar las deposita el "
             "proceso externo); nuevas y actualizadas = cambios en gold (dw). Suman todas las corridas del periodo. "
             "En guias y manifiestos todo lo de la ventana cuenta como nuevo, porque se reemplaza.")

    doc.seccion(titulo_no_corridas(datos))
    doc.tabla(["Dominio", "Hora", "Corrida", "Resultado", "Tipo", "Razon"], datos["no_corridas"],
              anchos=[30, 12, 32, 20, 24, None], columna_estado=4, vacia=vacia_no_corridas(datos))
    if datos["no_corridas"]:
        doc.nota(NOTA_TIPOS)

    # Horarios: programado contra ejecutado
    dia = datos["dia_horarios"]
    horarios = horarios_tareas.leer_horarios()
    cumpl = horarios_tareas.cumplimiento(horarios, datos["corridas_dia"], dia, ahora)
    nombre_dia = horarios_tareas.DIAS_ES[horarios_tareas.DIAS[dia.weekday()]]
    doc.seccion(f"Horarios de actualizacion: programado contra ejecutado ({nombre_dia} {dia:%d/%m/%Y})")
    doc.grilla_horaria([(c["nombre"], c["lapsos"]) for c in cumpl], horarios_tareas.LEYENDA)
    doc.nota(f"Cada columna es un lapso de 30 min. Una corrida programada se da por hecha si sus procesos empezaron "
             f"en los {horarios_tareas.VENTANA_MIN} min siguientes (dbo.EtlRunLog). Horarios tomados de "
             "db/scheduler/registrar_tareas_*.ps1; si una tarea se registro con otras horas, aparece como desvio.")
    desvios = [d for c in cumpl for d in c["desvios"]]
    doc.seccion(f"Desvios del {dia:%d/%m/%Y} ({len(desvios)})")
    doc.tabla(["Dominio", "Hora", "Tarea", "Estado", "Detalle"], desvios, anchos=[34, 14, 34, 22, None],
              columna_estado=3, vacia="Todas las corridas programadas se hicieron a su hora y sin errores.")
    doc.seccion("Horarios programados")
    filas = []
    for h in horarios:
        th = horarios_tareas.texto_horario(h)
        filas.append((h["nombre"], th["diaria"], th["reconciliar"], th["vigilante"], th["correo"]))
    doc.tabla(["Dominio", "Corrida diaria", "Completa (reconciliar)", "Vigilante", "Correo"], filas,
              anchos=[40, None, 50, 40, 30])

    doc.seccion(f"Errores del periodo ({len(datos['errores'])})")
    doc.tabla(["Dominio", "Proceso", "Hora", "Tarea", "Mensaje"],
              [(d, p, f"{i:%d/%m %H:%M}", t or "-", (m or "")[:LARGO_MENSAJE]) for d, p, i, t, m in datos["errores"]],
              anchos=[26, 40, 20, 34, None], vacia="Ninguna corrida termino en error en el periodo.")
    if r["sin_corridas"]:
        doc.seccion(f"Dominios sin corridas ({len(r['sin_corridas'])})")
        doc.texto(", ".join(r["sin_corridas"]))
        doc.nota("Todos se programan al menos una vez al dia: si aparece uno, su tarea no corrio.")
    doc.seccion(f"Alertas vigentes ({len(datos['alertas'])})")
    doc.tabla(["Severidad", "Tipo", "Proceso", "Detalle"], [(s, t, p, d) for s, t, p, _, _, d in datos["alertas"]],
              anchos=[20, 30, 50, None], columna_estado=0, vacia="Sin alertas vigentes.")
    return doc.bytes()


def main() -> int:
    parser = argparse.ArgumentParser(description="Resumen diario por correo de todas las corridas del ETL.")
    parser.add_argument("--env-file", default=str(ROOT / ".env"))
    parser.add_argument("--horas", type=int, default=24, help="Periodo a resumir, hacia atras desde ahora (default 24).")
    parser.add_argument("--vista-previa", metavar="ARCHIVO", help="Escribe el HTML en ARCHIVO y no envia nada.")
    parser.add_argument("--pdf", metavar="ARCHIVO", help="Escribe el PDF en ARCHIVO y no envia nada.")
    parser.add_argument("--dia-horarios", metavar="AAAA-MM-DD", help="Dia de la tabla de horarios (default: ayer).")
    args = parser.parse_args()

    env = load_env(Path(args.env_file))
    ahora = datetime.datetime.now()
    desde = ahora - datetime.timedelta(hours=args.horas)
    dia_horarios = (datetime.date.fromisoformat(args.dia_horarios) if args.dia_horarios
                    else ahora.date() - datetime.timedelta(days=1))
    try:
        datos = consultar(env, desde, dia_horarios)
    except Exception as exc:
        texto = f"No se pudo consultar la base para el resumen diario: {exc}"
        print(texto, file=sys.stderr)
        if not args.vista_previa and any(canales_configurados(env).values()):
            notificar(env, f"[ETL JAREMAR] Resumen diario {ahora:%d/%m}: no se pudo consultar la base", texto)
        return 1

    r = resumen(datos)
    texto = armar_texto(datos, r, env, desde, ahora)
    print(asunto(r, ahora))
    print(texto)
    if args.vista_previa or args.pdf:
        if args.vista_previa:
            Path(args.vista_previa).parent.mkdir(parents=True, exist_ok=True)
            Path(args.vista_previa).write_text(armar_html(datos, r, env, desde, ahora), encoding="utf-8")
            print(f"\nVista previa: {args.vista_previa}")
        if args.pdf:
            Path(args.pdf).parent.mkdir(parents=True, exist_ok=True)
            Path(args.pdf).write_bytes(armar_pdf(datos, r, env, desde, ahora))
            print(f"PDF: {args.pdf}")
        return 0
    if not any(canales_configurados(env).values()):
        print("No hay canal configurado (ALERT_EMAIL_TO + ALERT_SMTP_HOST + ALERT_EMAIL_FROM); no se envia.", file=sys.stderr)
        return 1
    adjuntos, motivo = adjunto_seguro(lambda: armar_pdf(datos, r, env, desde, ahora),
                                      f"{codigo_documento('RES', ahora)}.pdf")
    cuerpo_html = armar_html(datos, r, env, desde, ahora)
    if motivo:
        texto += f"\n\n{motivo}"
        cuerpo_html = cuerpo_html.replace("</body>", f"<p style='color:#b00020'>{html.escape(motivo)}</p></body>")
    return 1 if notificar(env, asunto(r, ahora), texto, cuerpo_html, adjuntos) else 0


if __name__ == "__main__":
    raise SystemExit(main())
