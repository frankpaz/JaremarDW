# Programar Ejecucion (db/scheduler)

Aqui viven **todos los procesos pensados para correr desatendidos** (orquestadores y scripts de registro de tareas). Los scripts de carga de cada tabla siguen en `db/etl/<Tabla>/`; esta carpeta solo los orquesta.

| Archivo | Que hace |
|---|---|
| `run_solar.py` | Orquestador del dominio Solar: silver + gold de 15 tablas (30 pasos, ~1 min) y, al final, el monitor de alertas acotado a Solar. |
| `registrar_tareas_solar.ps1` | Registra en el Programador de tareas de Windows la corrida principal y el vigilante. |
| `run_dimensiones.py` | Orquestador de las dimensiones AS400: extract + silver + gold de 26 dimensiones (80 pasos, ~6 min), geografia al final del grupo `pais`, y el monitor acotado a esos procesos. Mismos codigos de salida que `run_solar.py`; bloqueo `logs/run_dimensiones.lock`, log `logs/run_dimensiones_AAAAMMDD_HHMMSS.log`. Se programa con `registrar_tareas_dimensiones.ps1`. Al crear una dimension nueva, agregarla a `GRUPOS` y su proceso a `PREFIJOS_MONITOR`. |
| `run_ventas.py` | Orquestador de ventas: `dimProducto` y `dimAlmacen` (para que gold resuelva `ProductoKey` y `AlmacenKey`) y luego el hecho de ventas (extract lineas -> extract encabezados -> silver -> gold, por huella: normal = dias recientes, `--reconciliar` = todos los dias que guarda el AS400), y el monitor acotado a los dominios `Ventas Producto Almacen` (`--dominios`, `--horas-sin-exito 26`). `dimEmpresas` no se corre aqui (la actualizan guias, manifiestos y `run_dimensiones.py`). Si la dimension falla, ventas corre igual; dentro de ventas se detiene al primer error. `--reconciliar` extrae todo el historico (limite 3600 s por paso; 1800 s en la diaria). Bloqueo `logs/run_ventas.lock` (compartido por la diaria y la reconciliacion), log `logs/run_ventas_AAAAMMDD_HHMMSS.log`. Los pasos salen de `db/etl/run_fact.py` y de `run_dimensiones.py`. |
| `registrar_tareas_ventas.ps1` | Registra `JaremarDW-Ventas` (diaria), `JaremarDW-Ventas-Reconciliar` (diaria, completa) y `JaremarDW-Ventas-Vigilante`. Mismas opciones que el de Solar, mas `-HoraReconciliar`, `-HorasVigilante` y `-HorasSinExitoVigilante`. |
| `run_guias.py` | Orquestador de guias de remision: `dimEmpresas`, `dimCliente`, `dimProducto`, `dimVehiculo` y `dimMotivoTraslado`, luego `factGuiasRemision` (extract -> silver -> gold, ventana de 30 dias por fecha de registro) y el monitor acotado a `GuiasRemision Empresas EmpresaMoneda Cliente Vehiculo MotivoTraslado` mas el dominio `Producto` (`--dominios`: el prefijo `Producto` tambien tomaba `ProductoBascula`, del dominio Basculas, y daba falsas alertas `SIN_EXITO`). `--reconciliar` re-extrae todo desde 2025. Mismo comportamiento, limites y codigos que `run_ventas.py`; bloqueo `logs/run_guias.lock`, log `logs/run_guias_AAAAMMDD_HHMMSS.log`. |
| `registrar_tareas_guias.ps1` | Registra `JaremarDW-Guias`, `JaremarDW-Guias-Reconciliar` y `JaremarDW-Guias-Vigilante`, con las mismas opciones que el de ventas y horarios 30 min despues. |
| `run_compras.py` | Orquestador de compras: `dimProveedor` (la llave que resuelve el gold), luego el hecho de compras (extract encabezados -> extract lineas -> silver -> gold, por huella: normal = dias recientes, `--reconciliar` = todos los dias) y el monitor acotado a los dominios `Compras Proveedor` (`--dominios`). `dimEmpresas` no se corre aqui. Mismo comportamiento, limites y codigos que `run_ventas.py`; bloqueo `logs/run_compras.lock`, log `logs/run_compras_AAAAMMDD_HHMMSS.log`. |
| `registrar_tareas_compras.ps1` | Registra `JaremarDW-Compras` (dias recientes), `JaremarDW-Compras-Reconciliar` (todos los dias, diaria) y `JaremarDW-Compras-Vigilante`; opciones como el de envios (`-Horas`, `-HoraReconciliar`). |
| `run_manifiestos.py` | Orquestador de manifiestos (`UNDIS002`): `dimEmpresas`, `dimAlmacen`, `dimUbicacion`, `dimCliente`, `dimProducto` y `dimRuta`, luego `factManifiestos` (extract -> silver -> gold, ventana de 30 dias por fecha de la orden) y el monitor acotado a `Manifiestos Empresas EmpresaMoneda Almacen Ubicacion Cliente Ruta` mas el dominio `Producto` (`--dominios`, por lo mismo que guias). `--reconciliar` re-extrae todo desde 2026. Bloqueo `logs/run_manifiestos.lock`, log `logs/run_manifiestos_AAAAMMDD_HHMMSS.log`. |
| `registrar_tareas_manifiestos.ps1` | Registra `JaremarDW-Manifiestos`, `JaremarDW-Manifiestos-Reconciliar` y `JaremarDW-Manifiestos-Vigilante`, con las mismas opciones que el de ventas. |
| `registrar_tareas_dimensiones.ps1` | Registra `JaremarDW-Dimensiones` (21:30, una vez al dia) y `JaremarDW-Dimensiones-Vigilante` (23:00, `SIN_EXITO` a 6 h). Opciones `-WhatIf`, `-Usuario/-Credencial`, `-Deshabilitada`, `-Desinstalar`, `-Horas`, `-HorasVigilante`, `-HorasSinExitoVigilante`. |
| `run_envios.py` | Orquestador de envios: `dimVehiculo` (la llave que resuelve el gold desde la migracion 186), luego `factEnvios` (extract por huella -> silver -> gold), el puente `factEnvioManifiesto` (ENVU0012) y `factEnvioMateriaPrima` (ENVU0008B), los dos con la tabla completa y MERGE que nunca borra, cada uno como grupo aparte que corre aunque envios falle, y el monitor acotado a `Envios EnvioManifiesto EnvioMateriaPrima Vehiculo`. El extract compara por dia contra el AS400 y trae solo los dias que no cuadran; normal = dias recientes, `--reconciliar` = todos los dias (diaria). Gold rellena en cada corrida las `VehiculoKey` que la dimension resuelva despues. Bloqueo `logs/run_envios.lock`, log `logs/run_envios_AAAAMMDD_HHMMSS.log`. |
| `registrar_tareas_envios.ps1` | Registra `JaremarDW-Envios` (dias recientes), `JaremarDW-Envios-Reconciliar` (todos los dias, diaria) y `JaremarDW-Envios-Vigilante`; mismas opciones que el de dimensiones mas `-HoraReconciliar`. |
| `run_bascula.py` | Orquestador de boletas de bascula (`BASMASTNN`): los 4 catalogos de bascula (`dimBascula`, `dimTipoBoleta`, `dimLugarBascula`, `dimProductoBascula`), luego `factBasculaBufalo` (extract -> silver -> gold, MERGE por llave construida, nunca borra) y el monitor acotado al dominio `Basculas` (`--dominios`). La diaria trae 30 dias + boletas abiertas (~30 s); `--reconciliar` trae toda la tabla (~2,5 min). Bloqueo `logs/run_bascula.lock`, log `logs/run_bascula_AAAAMMDD_HHMMSS.log`. |
| `registrar_tareas_bascula.ps1` | Registra `JaremarDW-Bascula`, `JaremarDW-Bascula-Reconciliar` y `JaremarDW-Bascula-Vigilante`, con las mismas opciones que el de ventas. |
| `run_sanalejo.py` | Orquestador del dominio SanAlejo (`PIDSA`, bascula de las extractoras): los 6 catalogos `dimSanAlejo*`, luego `factSanAlejoFruta`, `factSanAlejoDespachos` y `factSanAlejoIngresos` como grupos independientes (si falla uno, los otros siguen) y el monitor acotado a `SanAlejo`. La diaria trae 30 dias por fecha de documento o de modificacion; `--reconciliar` trae todo desde 2025 (~2,5 min). Bloqueo `logs/run_sanalejo.lock`, log `logs/run_sanalejo_AAAAMMDD_HHMMSS.log`. |
| `registrar_tareas_sanalejo.ps1` | Registra `JaremarDW-SanAlejo`, `JaremarDW-SanAlejo-Reconciliar` y `JaremarDW-SanAlejo-Vigilante`, con las mismas opciones que el de ventas. |
| `registrar_tareas_servidor.ps1` | **Forma recomendada en el servidor.** Registra uno o varios dominios (`-Dominios ventas,guias` o `todos`) con una sola cuenta (`-Usuario`, pide la contrasena). Antes verifica PowerShell elevada, Python instalado para todos, `pyodbc` visible para cualquier cuenta (`python -s`; `reportlab` solo avisa), los drivers ODBC de SQL Server y del AS400 que dice el `.env`, la cuenta y su contrasena; si algo falla no registra nada. Da a la cuenta permiso de modificacion en el repo y de lectura en el `.env` y llama a `registrar_tareas_<dominio>.ps1` siempre con `-Usuario`/`-Credencial` (sin ventana y sin sesion abierta). Acepta `-WhatIf` y `-Desinstalar`. |
| `registrar_tareas_resumen.ps1` | Registra `JaremarDW-Resumen` (diaria 08:30): corre `db/reporte_diario.py`, un correo con las corridas de las ultimas 24 h de todos los dominios (estado por dominio, filas extraidas, nuevas/actualizadas en gold, errores del periodo aunque se hayan recuperado, dominios sin corridas y alertas vigentes). Llega aunque todo este bien; los errores siguen avisandose al momento. Vista previa: `python db/reporte_diario.py --env-file .env.prod --vista-previa logs/reporte_diario.html`. |
| `hecho_programado.py` | Logica comun de `run_ventas.py`, `run_guias.py`, `run_compras.py`, `run_manifiestos.py`, `run_envios.py`, `run_bascula.py` y `run_sanalejo.py` (este ultimo con varios hechos) (dimensiones -> hecho -> monitor, bloqueo, log). Para programar otro hecho AS400, crear un `run_<hecho>.py` con su configuracion (flujo de `run_fact.py`, grupos de `run_dimensiones.py`, prefijos del monitor, limites). |

El monitor (`db/monitor_etl.py`) es de uso general y se queda en `db/`.

## Que se programa

| Tarea | Horario (hora local, UTC-6 sin horario de verano) | Comando |
|---|---|---|
| Corrida principal | 07:30, 14:30, 20:30 | `python db/scheduler/run_solar.py --env-file .env.prod` |
| Vigilante | 12:00, 22:00 | `python db/monitor_etl.py --env-file .env.prod --procesos Sma Huawei Soliscloud Growatt Meteo DeviceCapacity GhiPlan GsaMonthly --horas-sin-exito 16 --sin-repetir-horas 12` |
| Ventas diaria (dias recientes) | 05:00 y 13:00 | `python db/scheduler/run_ventas.py --env-file .env.prod` |
| Ventas completa (todos los dias) | 02:00 diaria | `python db/scheduler/run_ventas.py --env-file .env.prod --reconciliar` |
| Ventas vigilante | 07:00, 15:00 | `python db/monitor_etl.py --env-file .env.prod --dominios Ventas Producto Almacen --horas-sin-exito 6 --sin-repetir-horas 12` |
| Guias diaria | 05:30 (excepto domingo) y 13:30 | `python db/scheduler/run_guias.py --env-file .env.prod` |
| Guias reconciliacion | domingo 03:00 | `python db/scheduler/run_guias.py --env-file .env.prod --reconciliar` |
| Guias vigilante | 07:30, 15:30 | `python db/monitor_etl.py --env-file .env.prod --procesos GuiasRemision Empresas EmpresaMoneda Cliente Vehiculo MotivoTraslado --dominios Producto --horas-sin-exito 6 --sin-repetir-horas 12` |
| Compras diaria (dias recientes) | 14:00 | `python db/scheduler/run_compras.py --env-file .env.prod` |
| Compras completa (todos los dias) | 06:00 diaria | `python db/scheduler/run_compras.py --env-file .env.prod --reconciliar` |
| Compras vigilante | 08:00, 16:00 | `python db/monitor_etl.py --env-file .env.prod --dominios Compras Proveedor --horas-sin-exito 6 --sin-repetir-horas 12` |
| Manifiestos diaria | 06:30 (excepto domingo) y 14:30 | `python db/scheduler/run_manifiestos.py --env-file .env.prod` |
| Manifiestos reconciliacion | domingo 05:00 | `python db/scheduler/run_manifiestos.py --env-file .env.prod --reconciliar` |
| Manifiestos vigilante | 08:30, 16:30 | `python db/monitor_etl.py --env-file .env.prod --procesos Manifiestos Empresas EmpresaMoneda Almacen Ubicacion Cliente Ruta --dominios Producto --horas-sin-exito 6 --sin-repetir-horas 12` |
| Envios diaria (dias recientes) | 15:00 | `python db/scheduler/run_envios.py --env-file .env.prod` |
| Envios completa (todos los dias) | 07:00 diaria | `python db/scheduler/run_envios.py --env-file .env.prod --reconciliar` |
| Envios vigilante | 09:00, 17:00 | `python db/monitor_etl.py --env-file .env.prod --procesos Envios EnvioManifiesto EnvioMateriaPrima Vehiculo --horas-sin-exito 6 --sin-repetir-horas 12` |
| Bascula diaria | 07:30 (excepto domingo) y 15:30 | `python db/scheduler/run_bascula.py --env-file .env.prod` |
| Bascula reconciliacion | domingo 06:00 | `python db/scheduler/run_bascula.py --env-file .env.prod --reconciliar` |
| Bascula vigilante | 09:30, 17:30 | `python db/monitor_etl.py --env-file .env.prod --dominios Basculas --horas-sin-exito 6 --sin-repetir-horas 12` |
| SanAlejo diaria | 08:00 (excepto domingo) y 16:00 | `python db/scheduler/run_sanalejo.py --env-file .env.prod` |
| SanAlejo reconciliacion | domingo 06:30 | `python db/scheduler/run_sanalejo.py --env-file .env.prod --reconciliar` |
| SanAlejo vigilante | 10:00, 18:00 | `python db/monitor_etl.py --env-file .env.prod --procesos SanAlejo --horas-sin-exito 6 --sin-repetir-horas 12` |
| Resumen diario por correo (todos los dominios) | 08:30 | `python db/reporte_diario.py --env-file .env.prod` |
| Dimensiones AS400 | 21:30 | `python db/scheduler/run_dimensiones.py --env-file .env.prod` |
| Dimensiones vigilante | 23:00 | `python db/monitor_etl.py --env-file .env.prod --procesos <PREFIJOS_MONITOR de run_dimensiones.py> --horas-sin-exito 6 --sin-repetir-horas 12` |

Ventas se registra aparte con `.\db\scheduler\registrar_tareas_ventas.ps1` (acepta `-WhatIf`, `-Usuario/-Credencial`, `-Deshabilitada`, `-Desinstalar`, `-Horas`, `-HoraReconciliar`, `-HorasVigilante`, `-HorasSinExitoVigilante`). La completa corre todos los dias a las 02:00 (~4 min) y es la que detecta correcciones y bajas de facturas de mas de 45 dias; las de 05:00 y 13:00 comparan solo los dias recientes. La diaria y la reconciliacion tienen limite de 2 h, igual que el vencimiento del bloqueo.

El vigilante corre 2 h despues de cada corrida diaria. `SIN_EXITO` se mide desde el **inicio** del ultimo exito: lo normal a esa hora es <= 2 h, y si una corrida no se hizo, fallo o quedo bloqueada, pasa a 10-18 h; por eso el umbral es 6 h. **Si se cambian las horas de ventas, revisar las del vigilante y el umbral.** El monitor que corre al final de cada corrida usa 26 h.

Guias se registra con `.\db\scheduler\registrar_tareas_guias.ps1`, con las mismas opciones y la misma logica de vigilante; sus horarios van 30 min despues de los de ventas para no cargar el AS400 con las dos corridas a la vez. Compras (`.\db\scheduler\registrar_tareas_compras.ps1`) va 30 min despues de guias y manifiestos (`.\db\scheduler\registrar_tareas_manifiestos.ps1`) 30 min despues de compras, con la misma logica. Envios (`.\db\scheduler\registrar_tareas_envios.ps1`) va 30 min despues de manifiestos; su corrida de las 07:00 es la completa (todos los dias, por huella) y la de las 15:00 compara solo los dias recientes. Bascula (`.\db\scheduler\registrar_tareas_bascula.ps1`) va 30 min despues de envios, y su reconciliacion (domingo 06:00) despues de la de manifiestos. SanAlejo (`.\db\scheduler\registrar_tareas_sanalejo.ps1`) va 30 min despues de bascula (reconciliacion domingo 06:30).

Las dimensiones (`.\db\scheduler\registrar_tareas_dimensiones.ps1`) corren una vez al dia a las 21:30 (~5 min), fuera de las franjas de los hechos y de las reconciliaciones del domingo (02:00-06:30). Las que resuelven llaves de los hechos ademas se actualizan dentro de cada `run_<hecho>.py`; esta tarea cubre las demas (sector, centro de costo, cuentas, clases de producto, terminos, viaje, pais y geografia). Su vigilante (23:00) ve 1,5 h desde el ultimo exito si todo corrio, y 25,5 h si falto la corrida.

Las horas de Solar caen 30 min despues de cada lote que deposita el proceso externo en `stg` (07:00, 14:00 y 20:00 hora local). **Si el servidor no esta en UTC-6, ajustar las horas.**

Codigos de salida de `run_solar.py`: `0` ok, `1` un paso fallo, `2` ya habia otra corrida (bloqueo `logs/run_solar.lock`, vence a las 2 h), `3` pasos ok pero el monitor hallo alertas criticas. Log por corrida: `logs/run_solar_AAAAMMDD_HHMMSS.log` (30 dias).

**Correo de Solar** (`db/reporte_solar.py`, lo envia `run_solar.py`; el monitor de la corrida solo escribe en el log): un reporte diario en la primera corrida desde las 07:00 (`--hora-reporte`, la de las 07:30), aunque todo este bien, y uno inmediato en cualquier corrida con pasos fallidos. Lleva el estado de la corrida con el detalle de los errores (ultimas lineas de cada paso fallido y `dbo.EtlRunLog`), la tabla de inversores con 2 o mas dias seguidos sin produccion (sin dato o 0 kWh, hasta ayer; `dw.usp_SolarInversoresSinProduccion`) y las demas alertas. Vista previa sin enviar: `python db/reporte_solar.py --env-file .env.prod --vista-previa logs/reporte_solar.html`; prueba de envio: `--enviar`. El vigilante sigue avisando por su cuenta si la corrida no se ejecuta.

## Requisitos del equipo

- Python 3 con `pyodbc` y `reportlab` (PDF de auditoria de los correos; sin el, salen sin adjunto); ODBC Driver 17 (o superior) para SQL Server.
- Acceso de red a `172.20.6.6\FINANZAS,58092`.
- Repo clonado y `.env.prod` en la raiz con las credenciales `JAREMAR_*` y las variables `ALERT_SMTP_HOST/PORT/USER/PASSWORD/TLS`, `ALERT_EMAIL_FROM`, `ALERT_EMAIL_TO`. **No versionar `.env.prod`.**
- Probar antes de programar:
  ```
  python db/monitor_etl.py --env-file .env.prod --probar-notificacion
  python db/scheduler/run_solar.py --env-file .env.prod --dry-run
  python db/scheduler/run_solar.py --env-file .env.prod
  ```

## Opcion A: Programador de tareas de Windows (recomendada)

Es la que esta implementada y probada. Desde PowerShell **como administrador**, en la raiz del repo:

```powershell
# Ver que haria, sin registrar nada
.\db\scheduler\registrar_tareas_solar.ps1 -WhatIf

# Registrar (corre solo con la sesion abierta)
.\db\scheduler\registrar_tareas_solar.ps1

# Registrar para que corra sin sesion iniciada, con una cuenta de servicio
.\db\scheduler\registrar_tareas_solar.ps1 -Usuario "DOMINIO\svc_etl" -Credencial (Read-Host -AsSecureString)

# Otras opciones: -RutaRepo, -Python, -EnvFile (default .env.prod), -Horas '07:30','14:30','20:30', -Deshabilitada
```

Crea `JaremarDW-Solar` y `JaremarDW-Solar-Vigilante` con: inicia si se perdio la hora (`StartWhenAvailable`), no permite instancias simultaneas, limite de 15 min (tambien el vigilante) y directorio de trabajo en el repo.

Todos los `registrar_tareas_*.ps1` registran las tareas igual: configuradas para Windows Server 2016 (`-Compatibility Win8`, la version 1.4 que pone la interfaz), con privilegios mas altos (`RunLevel Highest`), sin condiciones (no se detienen con bateria ni al salir de inactividad) y con un limite de tiempo segun lo que tarda cada una: 30 min las corridas diarias de los hechos AS400 y de dimensiones (tardan 1-7 min), 2 h las reconciliaciones (lo mismo que vence el bloqueo `logs/run_*.lock`) y 15 min Solar, el resumen y los vigilantes.

La cuenta necesita: lectura del repo y de `.env.prod`, escritura en `logs/`, y el derecho "Iniciar sesion como trabajo por lotes" (Directiva de seguridad local > Asignacion de derechos de usuario).

Verificar y probar:

```powershell
Get-ScheduledTask JaremarDW-Solar* | Get-ScheduledTaskInfo      # LastTaskResult = 0 es correcto
Start-ScheduledTask -TaskName JaremarDW-Solar                   # disparo manual
Get-ChildItem logs\run_solar_*.log | Sort LastWriteTime | Select -Last 1
```

Quitar: `.\db\scheduler\registrar_tareas_solar.ps1 -Desinstalar`

Configuracion manual (sin el script), en `taskschd.msc` > Crear tarea:
1. **General:** nombre `JaremarDW-Solar`; "Ejecutar tanto si el usuario inicio sesion como si no"; "Ejecutar con los privilegios mas altos"; Configurar para Windows Server 2016. La cuenta necesita permiso de modificacion explicito en la carpeta del repo y de lectura en `.env.prod` (`registrar_tareas_servidor.ps1` se los da; asi no depende de que la cuenta sea administradora), y `pyodbc` instalado para todos (`python -s -m pip install pyodbc` en una consola elevada; si queda en el perfil del instalador, la tarea falla con `No module named 'pyodbc'`).
2. **Desencadenadores:** 3 diarios (07:30, 14:30, 20:30).
3. **Acciones:** Programa `C:\...\python.exe`; Argumentos `"C:\...\JaremarDW\db\scheduler\run_solar.py" --env-file "C:\...\JaremarDW\.env.prod"`; Iniciar en `C:\...\JaremarDW`.
4. **Configuracion:** "Ejecutar lo antes posible si se omitio una ejecucion"; "No iniciar una nueva instancia" si ya se ejecuta; detener tras 15 minutos; sin condiciones marcadas.
5. Repetir para el vigilante con `db\monitor_etl.py` y los argumentos de la tabla de arriba.

## Opcion B: SQL Server Agent

El orquestador es Python, asi que el Agent solo lo **invoca** con un paso de tipo sistema operativo; el Agent debe correr en un equipo que tenga Python y el repo (normalmente el mismo servidor SQL o uno junto a el).

**Restriccion actual:** el usuario ETL (`svc_etl_jaremar_write_prod`) no es sysadmin ni ve `msdb`; **un DBA debe crear los jobs**. Ademas la cuenta de servicio del Agent (o un proxy) debe poder leer el repo y `.env.prod` y escribir en `logs/`.

1. Crear una credencial y un **proxy** del Agent para "Sistema operativo (CmdExec)" con la cuenta de Windows que tiene acceso al repo (o usar la cuenta de servicio del Agent).
2. Crear el job `JaremarDW-Solar` (SSMS > SQL Server Agent > Jobs > New Job):
   - **Steps:** un paso, tipo `Operating system (CmdExec)`, ejecutar como el proxy, comando (ajustar rutas):
     ```
     "C:\Python313\python.exe" "D:\JaremarDW\db\scheduler\run_solar.py" --env-file "D:\JaremarDW\.env.prod"
     ```
     Si el paso falla con el codigo de salida `1`/`2`/`3`, el Agent lo marca como error (cualquier codigo distinto de 0). Para reintentar un fallo transitorio: reintentos = 1, intervalo = 5 min.
   - **Schedules:** diario a las 07:30, 14:30 y 20:30 (tres schedules, porque los horarios no son equidistantes).
   - **Notifications:** operador con correo al fallar (requiere Database Mail configurado). Es un aviso adicional al correo del propio monitor.
3. Crear el job `JaremarDW-Solar-Vigilante` con un paso CmdExec:
   ```
   "C:\Python313\python.exe" "D:\JaremarDW\db\monitor_etl.py" --env-file "D:\JaremarDW\.env.prod" --procesos Sma Huawei Soliscloud Growatt Meteo DeviceCapacity GhiPlan GsaMonthly --horas-sin-exito 16 --sin-repetir-horas 12
   ```
   y schedules diarios a las 12:00 y 22:00.
4. Probar: clic derecho en el job > "Start Job at Step..." y revisar el historial y `logs/`.

Si el Agent corre en Linux (SQL Server en Linux) el paso seria de tipo `Operating system` con `python3` y rutas Linux; el `.ps1` no aplica.

Sin Python en el servidor no hay equivalente 100 % T-SQL: los scripts `load_silver_*` / `load_gold_*` solo abren la corrida en el framework `dbo` y llaman a los SPs `[int].usp_Merge*` y `dw.usp_Merge*`, pero esa orquestacion (registro de corridas, watermark) esta escrita en Python; portarla a T-SQL seria un trabajo aparte.

## Reglas para agregar nuevos procesos programados

- Crear el orquestador en esta carpeta (`run_<dominio>.py`), con los mismos codigos de salida, bloqueo y log, y su script de registro (`registrar_tareas_<dominio>.ps1`).
- Documentarlo en este README y en la seccion "Programacion" de `CLAUDE.md`.
- Los grupos deben ser independientes; dentro de un grupo, respetar dependencias (dimension -> hecho) y detenerse al primer error.

## Limites conocidos

- Si el servidor esta apagado, ni la corrida ni el vigilante avisan (viven en el mismo equipo). Mitigacion opcional: correr el monitor desde otro equipo.
- La alerta `SIN_EXITO` mide corridas propias, no la frescura de `stg`; si el proceso externo deja de depositar datos, no se detecta.
- Solar no cubre los flujos AS400 ni las cargas manuales (`dimPlanGeneracion`, geografia). De los hechos AS400 estan programados ventas, guias de remision, compras, manifiestos, envios, boletas de bascula y el dominio SanAlejo, y las dimensiones AS400 con `run_dimensiones.py`.
