"""
Monitor del framework ETL de JAREMAR.

Consulta dbo.usp_Etl_AlertasObtener, imprime el reporte y, si hay alertas y
hay un canal configurado en el .env, notifica. Codigo de salida: 0 si no hay
alertas CRITICAS, 1 si hay (para que el scheduler tambien pueda alertar).

Uso:
    python db/monitor_etl.py                          # usa .env en la raiz
    python db/monitor_etl.py --env-file .env.prod
    python db/monitor_etl.py --env-file .env.prod --horas-sin-exito 30   # ademas alerta procesos sin exito en 30 h

    # Solo los procesos de un dominio (prefijo del nombre del proceso), sin repetir el mismo aviso en 12 h:
    python db/monitor_etl.py --env-file .env.prod --procesos Sma Huawei Soliscloud Growatt Meteo --horas-sin-exito 16 --sin-repetir-horas 12

    # Solo los procesos de ciertos dominios (columna dbo.EtlProcess.Dominio, sin depender del nombre):
    python db/monitor_etl.py --env-file .env.prod --dominios Ventas Producto --horas-sin-exito 26

    # Ademas revisa los DATOS del dominio Solar (dw.usp_SolarAlertasObtener: estaciones sin planta en el catalogo,
    # inversores sin datos hace mas de N dias, sin capacidad, serie repetida, plan que no cruza):
    python db/monitor_etl.py --env-file .env.prod --procesos Sma Huawei --alertas-solar --dias-sin-datos 2

    # Comprobar que el canal de notificacion esta bien configurado (envia un mensaje de prueba y sale):
    python db/monitor_etl.py --env-file .env.prod --probar-notificacion

    # Escribir el PDF que acompanaria al correo, sin enviar nada:
    python db/monitor_etl.py --env-file .env.prod --horas-sin-exito 26 --pdf logs/alertas.pdf

El correo lleva el texto del reporte y, adjunto, un PDF de auditoria (db/reporte_pdf.py, requiere reportlab);
si el PDF no se puede generar, sale sin adjunto y el texto lo dice.

Canales (todos opcionales; sin ninguno solo imprime):
    ALERT_WEBHOOK_URL    POST JSON {"text": "..."} (compatible con webhooks entrantes de Teams/Slack)
    ALERT_EMAIL_TO       destinatarios separados por coma (requiere ALERT_SMTP_HOST y ALERT_EMAIL_FROM)
    ALERT_SMTP_HOST, ALERT_SMTP_PORT (587), ALERT_SMTP_USER, ALERT_SMTP_PASSWORD, ALERT_EMAIL_FROM
    ALERT_SMTP_TLS       "0" para desactivar STARTTLS (por defecto activo)
"""
import argparse
import datetime
import hashlib
import json
import smtplib
import sys
import urllib.request
from email.message import EmailMessage
from pathlib import Path

from migrate import ROOT, build_connection, load_env
from reporte_pdf import DocumentoPdf, adjunto_seguro, codigo_documento

ESTADO_DEFECTO = ROOT / "logs" / "monitor_estado.json"


def obtener_alertas(env: dict, args) -> list:
    cnxn = build_connection(env)
    try:
        cur = cnxn.cursor()
        cur.execute(
            "EXEC dbo.usp_Etl_AlertasObtener @HorasVentana = ?, @HorasEnProceso = ?, @HorasSinExito = ?",
            args.horas_ventana, args.horas_en_proceso, args.horas_sin_exito,
        )
        alertas = [tuple(r) for r in cur.fetchall()]
        del_dominio = set()
        if args.dominios:
            cur.execute(
                f"SELECT ProcesoNombre FROM dbo.EtlProcess WHERE Dominio IN ({', '.join('?' * len(args.dominios))})",
                *args.dominios,
            )
            del_dominio = {str(r[0]).lower() for r in cur.fetchall()}
        solares = []
        if args.alertas_solar:
            cur.execute("EXEC dw.usp_SolarAlertasObtener @DiasSinDatos = ?", args.dias_sin_datos)
            solares = [tuple(r) for r in cur.fetchall()]
    finally:
        cnxn.close()
    if args.procesos or args.dominios:
        prefijos = tuple(p.lower() for p in (args.procesos or []))
        alertas = [a for a in alertas
                   if str(a[2]).lower() in del_dominio or (prefijos and str(a[2]).lower().startswith(prefijos))]
    return alertas + solares


def armar_reporte(alertas: list, env: dict, procesos: list = None, dominios: list = None) -> str:
    criticas = [a for a in alertas if a[0] == "CRITICA"]
    filtro = [f"dominio {d}" for d in (dominios or [])] + list(procesos or [])
    alcance = f" [{', '.join(filtro)}]" if filtro else ""
    lineas = [
        f"ETL JAREMAR{alcance} ({env.get('JAREMAR_SERVER', '?')}/{env.get('JAREMAR_DATABASE', '?')}): "
        f"{len(criticas)} critica(s), {len(alertas) - len(criticas)} advertencia(s)",
        "",
    ]
    for severidad, tipo, proceso, run_id, fecha, detalle in alertas:
        run = f"run {run_id}" if run_id is not None else "sin run"
        lineas.append(f"[{severidad}] {tipo} - {proceso} ({run}, {fecha:%Y-%m-%d %H:%M}): {detalle}")
    return "\n".join(lineas)


# Que significa cada tipo de alerta y que revisar (para el PDF).
TIPOS_ALERTA = {
    "ERROR": "Corrida terminada en error sin una corrida exitosa posterior. Revisar el mensaje y el log de la tarea.",
    "COLGADA": "Corrida EN PROCESO hace mas de --horas-en-proceso. Revisar si el proceso sigue vivo en el servidor.",
    "SIN_EXITO": "El proceso no tiene una corrida exitosa en el plazo indicado: su tarea no corrio, fallo o se bloqueo.",
    "RECHAZOS": "Filas rechazadas al cargar stg (dbo.EtlErrorLog). Revisar la llave y el mensaje de cada rechazo.",
    "DESCUADRE": "Las filas leidas no cuadran con las cargadas en la corrida.",
    "ORIGEN_SIN_PLANTA": "Estacion o agrupador de un portal que no esta en el catalogo de plantas solares.",
    "INVERSOR_SIN_DATOS": "Inversor sin produccion (sin dato o 0 kWh) en los ultimos dias.",
    "INVERSOR_SIN_CAPACIDAD": "Inversor sin capacidad en el portal ni en dw.dimDeviceCapacity.",
    "SERIE_REPETIDA": "El mismo numero de serie aparece en mas de un equipo.",
    "PLAN_SIN_INVERSOR": "Plan de generacion de un inversor que no cruza con los equipos de los portales.",
}


def alcance_texto(procesos: list = None, dominios: list = None) -> str:
    filtro = [f"dominio {d}" for d in (dominios or [])] + [f"procesos {p}*" for p in (procesos or [])]
    return ", ".join(filtro) if filtro else "todos los procesos"


def armar_pdf(alertas: list, env: dict, args, ahora: datetime.datetime) -> bytes:
    criticas = [a for a in alertas if a[0] == "CRITICA"]
    umbrales = [f"errores y rechazos de las ultimas {args.horas_ventana} h",
                f"colgada a las {args.horas_en_proceso} h"]
    if args.horas_sin_exito:
        umbrales.append(f"sin exito en {args.horas_sin_exito} h")
    if args.alertas_solar:
        umbrales.append(f"datos Solar ({args.dias_sin_datos} dias sin produccion)")
    doc = DocumentoPdf("Alertas del monitor", codigo_documento("ALR", ahora), env, ahora, "db/monitor_etl.py",
                       alcance=alcance_texto(args.procesos, args.dominios), otros=[("Criterios", ", ".join(umbrales))])
    if criticas:
        doc.estado(f"{len(criticas)} alerta(s) critica(s)", "error",
                   f"{len(alertas) - len(criticas)} advertencia(s) adicionales." if len(alertas) > len(criticas) else None)
    elif alertas:
        doc.estado(f"{len(alertas)} advertencia(s), sin alertas criticas", "advertencia")
    else:
        doc.estado("Sin alertas", "ok")
    doc.seccion(f"Alertas ({len(alertas)})")
    filas = [(s, t, p, "-" if r is None else r, "-" if f is None else f"{f:%d/%m/%Y %H:%M}", d)
             for s, t, p, r, f, d in alertas]
    doc.tabla(["Severidad", "Tipo", "Proceso", "Run", "Fecha", "Detalle"], filas, {3},
              [20, 30, 45, 14, 24, None], columna_estado=0, vacia="No hay alertas vigentes para este alcance.")
    doc.nota("Fecha: inicio de la corrida con la alerta; en SIN_EXITO, el ultimo exito del proceso.")
    tipos = sorted({a[1] for a in alertas})
    if tipos:
        doc.seccion("Tipos de alerta presentes")
        doc.tabla(["Tipo", "Que significa y que revisar"],
                  [(t, TIPOS_ALERTA.get(t, "-")) for t in tipos], anchos=[40, None])
    return doc.bytes()


def notificar_webhook(url: str, reporte: str) -> None:
    req = urllib.request.Request(
        url, data=json.dumps({"text": reporte}).encode("utf-8"),
        headers={"Content-Type": "application/json"}, method="POST",
    )
    urllib.request.urlopen(req, timeout=15).read()


def notificar_correo(env: dict, asunto: str, reporte: str, html: str = None, adjuntos: list = None) -> None:
    msg = EmailMessage()
    msg["Subject"] = asunto
    msg["From"] = env["ALERT_EMAIL_FROM"]
    msg["To"] = env["ALERT_EMAIL_TO"]
    msg.set_content(reporte)
    if html:
        msg.add_alternative(html, subtype="html")
    for nombre, datos in adjuntos or []:
        msg.add_attachment(datos, maintype="application", subtype="pdf", filename=nombre)
    with smtplib.SMTP(env["ALERT_SMTP_HOST"], int(env.get("ALERT_SMTP_PORT", "587")), timeout=20) as smtp:
        if env.get("ALERT_SMTP_TLS", "1") != "0":
            smtp.starttls()
        if env.get("ALERT_SMTP_USER"):
            smtp.login(env["ALERT_SMTP_USER"], env.get("ALERT_SMTP_PASSWORD", ""))
        smtp.send_message(msg)


def canales_configurados(env: dict) -> dict:
    return {
        "webhook": bool(env.get("ALERT_WEBHOOK_URL")),
        "correo": bool(env.get("ALERT_EMAIL_TO") and env.get("ALERT_SMTP_HOST") and env.get("ALERT_EMAIL_FROM")),
    }


def notificar(env: dict, asunto: str, reporte: str, html: str = None, adjuntos: list = None) -> int:
    """Envia por los canales configurados (el webhook recibe el texto; el correo, ademas, el HTML y los
    adjuntos [(nombre, bytes del PDF)] si hay). Devuelve cuantos canales fallaron."""
    fallos = 0
    canales = canales_configurados(env)
    if canales["webhook"]:
        try:
            notificar_webhook(env["ALERT_WEBHOOK_URL"], reporte)
            print("Notificado por webhook.")
        except Exception as exc:
            fallos += 1
            print(f"No se pudo notificar por webhook: {exc}", file=sys.stderr)
    if canales["correo"]:
        try:
            notificar_correo(env, asunto, reporte, html, adjuntos)
            print("Notificado por correo.")
        except Exception as exc:
            fallos += 1
            print(f"No se pudo notificar por correo: {exc}", file=sys.stderr)
    return fallos


# --- Supresion de avisos repetidos --------------------------------------------

def huella(alertas: list) -> str:
    base = sorted((a[0], a[1], str(a[2]), str(a[3])) for a in alertas)
    return hashlib.sha1(json.dumps(base).encode("utf-8")).hexdigest()


def clave_estado(args) -> str:
    filtro = [p.lower() for p in (args.procesos or [])] + [f"dominio:{d.lower()}" for d in (args.dominios or [])]
    return hashlib.sha1(("|".join(sorted(filtro or ["*"]))).encode("utf-8")).hexdigest()[:12]


def leer_estado(ruta: Path) -> dict:
    try:
        return json.loads(ruta.read_text(encoding="utf-8"))
    except Exception:
        return {}


def guardar_estado(ruta: Path, estado: dict) -> None:
    ruta.parent.mkdir(parents=True, exist_ok=True)
    ruta.write_text(json.dumps(estado, indent=1), encoding="utf-8")


def debe_notificar(args, alertas: list) -> bool:
    """False si es el mismo conjunto de alertas ya notificado dentro de --sin-repetir-horas."""
    if not args.sin_repetir_horas:
        return True
    ruta = Path(args.estado)
    estado = leer_estado(ruta)
    clave, ahora = clave_estado(args), datetime.datetime.now()
    previo = estado.get(clave)
    if previo and previo.get("huella") == huella(alertas):
        hace = (ahora - datetime.datetime.fromisoformat(previo["hora"])).total_seconds() / 3600
        if hace < args.sin_repetir_horas:
            return False
    estado[clave] = {"huella": huella(alertas), "hora": ahora.isoformat(timespec="seconds")}
    guardar_estado(ruta, estado)
    return True


def limpiar_estado(args) -> None:
    ruta = Path(args.estado)
    estado = leer_estado(ruta)
    if estado.pop(clave_estado(args), None) is not None:
        guardar_estado(ruta, estado)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--env-file", default=str(ROOT / ".env"))
    parser.add_argument("--horas-ventana", type=int, default=24, help="Ventana para errores/rechazos (default 24).")
    parser.add_argument("--horas-en-proceso", type=int, default=3, help="Corrida 'EN PROCESO' mas de N horas = colgada (default 3).")
    parser.add_argument("--horas-sin-exito", type=int, default=None, help="Alerta procesos sin exito en N horas (desactivado por defecto).")
    parser.add_argument("--procesos", nargs="+", default=None, metavar="PREFIJO",
                        help="Solo considera los procesos cuyo nombre empieza por alguno de estos prefijos (ej. Sma Huawei).")
    parser.add_argument("--dominios", nargs="+", default=None, metavar="DOMINIO",
                        help="Solo considera los procesos de estos dominios (dbo.EtlProcess.Dominio, ej. Ventas Producto). "
                             "Con --procesos, vale lo que cumpla cualquiera de los dos.")
    parser.add_argument("--alertas-solar", action="store_true",
                        help="Agrega las alertas de datos del dominio Solar (dw.usp_SolarAlertasObtener).")
    parser.add_argument("--dias-sin-datos", type=int, default=2,
                        help="Con --alertas-solar: inversor sin generacion en mas de N dias (default 2).")
    parser.add_argument("--sin-repetir-horas", type=int, default=0,
                        help="No vuelve a notificar el mismo conjunto de alertas dentro de N horas (0 = siempre notifica).")
    parser.add_argument("--estado", default=str(ESTADO_DEFECTO), help="Archivo donde se recuerda el ultimo aviso (default logs/monitor_estado.json).")
    parser.add_argument("--sin-notificar", action="store_true",
                        help="Solo imprime el reporte y devuelve el codigo de salida; no notifica (run_solar.py envia su propio reporte).")
    parser.add_argument("--probar-notificacion", action="store_true",
                        help="Envia un mensaje de prueba por los canales configurados y sale.")
    parser.add_argument("--pdf", metavar="ARCHIVO",
                        help="Escribe en ARCHIVO el PDF de auditoria (aunque no haya alertas) y no notifica.")
    args = parser.parse_args()

    env = load_env(Path(args.env_file))

    if args.probar_notificacion:
        canales = canales_configurados(env)
        if not any(canales.values()):
            print("No hay ningun canal configurado (ALERT_WEBHOOK_URL o ALERT_EMAIL_TO + ALERT_SMTP_HOST + ALERT_EMAIL_FROM).", file=sys.stderr)
            return 1
        print(f"Canales configurados: {[k for k, v in canales.items() if v]}")
        prueba = (f"Mensaje de prueba del monitor ETL JAREMAR ({env.get('JAREMAR_SERVER', '?')}/{env.get('JAREMAR_DATABASE', '?')}) "
                  f"- {datetime.datetime.now():%Y-%m-%d %H:%M}. Si lo recibes, las alertas estan bien configuradas.")
        return 1 if notificar(env, "[ETL JAREMAR] Prueba de notificacion", prueba) else 0

    alertas = obtener_alertas(env, args)
    ahora = datetime.datetime.now()

    if args.pdf:
        Path(args.pdf).parent.mkdir(parents=True, exist_ok=True)
        Path(args.pdf).write_bytes(armar_pdf(alertas, env, args, ahora))
        print(f"{len(alertas)} alerta(s). PDF: {args.pdf}")
        return 1 if any(a[0] == "CRITICA" for a in alertas) else 0

    if not alertas:
        print("Sin alertas.")
        if args.sin_repetir_horas:
            limpiar_estado(args)
        return 0

    reporte = armar_reporte(alertas, env, args.procesos, args.dominios)
    print(reporte)

    hay_criticas = any(a[0] == "CRITICA" for a in alertas)
    asunto = f"[ETL JAREMAR] {'CRITICO' if hay_criticas else 'Advertencia'}: {len(alertas)} alerta(s)"

    if args.sin_notificar:
        pass
    elif debe_notificar(args, alertas):
        adjuntos, motivo = adjunto_seguro(lambda: armar_pdf(alertas, env, args, ahora),
                                          f"{codigo_documento('ALR', ahora)}.pdf")
        notificar(env, asunto, reporte + (f"\n\n{motivo}" if motivo else ""), adjuntos=adjuntos)
    else:
        print(f"Mismas alertas ya notificadas hace menos de {args.sin_repetir_horas} h; no se reenvia.")

    return 1 if hay_criticas else 0


if __name__ == "__main__":
    raise SystemExit(main())
