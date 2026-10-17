<#
.SYNOPSIS
  Registra en el Programador de tareas de Windows la ejecucion desatendida de las guias de remision.

.DESCRIPTION
  Crea tres tareas:
    JaremarDW-Guias               corre db\scheduler\run_guias.py (dimEmpresas, dimCliente, dimProducto,
                                  dimVehiculo, dimMotivoTraslado + factGuiasRemision de los ultimos 30 dias +
                                  monitor) a las horas de -Horas (default 05:30 y 13:30).
    JaremarDW-Guias-Reconciliar   corre run_guias.py --reconciliar (todo desde 2025) el -DiaReconciliar a la
                                  -HoraReconciliar (default domingo 03:00).
    JaremarDW-Guias-Vigilante     corre db\monitor_etl.py acotado a guias y sus dimensiones a las horas de
                                  -HorasVigilante (default 07:30 y 15:30), para avisar si una corrida no se hizo,
                                  fallo o se colgo (alerta SIN_EXITO a -HorasSinExitoVigilante, default 6 h).

  Los horarios van 30 min despues de los de ventas (registrar_tareas_ventas.ps1) para no cargar el AS400
  con las dos corridas a la vez.

  El umbral del vigilante se mide desde el INICIO del ultimo exito de cada proceso. Con los defaults, lo
  normal a la hora del vigilante es <= 2 h (<= 5 h el domingo por la reconciliacion), y si falta una
  corrida pasa a 10-18 h. Si cambias -Horas o -HoraReconciliar, ajusta -HorasVigilante y el umbral.

  El dia de la reconciliacion se omiten las horas diarias que caen dentro de las 6 h siguientes a ella
  (con los defaults, el domingo no corre la de 05:30; la de 13:30 si). Ambas tareas comparten el bloqueo
  logs\run_guias.lock, asi que nunca se solapan.

  Requisitos en el equipo: Python 3 con pyodbc, ODBC Driver for SQL Server, acceso de red a la base y al
  AS400, el repo clonado y el archivo .env.prod (credenciales + ALERT_*). No lleva rutas ni usuarios fijos.

.PARAMETER RutaRepo         Carpeta del repo (default: dos niveles arriba de este script).
.PARAMETER Python           Ejecutable de Python (default: el primero que resuelva 'python' en el PATH).
.PARAMETER EnvFile          Archivo .env, relativo al repo o absoluto (default .env.prod).
.PARAMETER Horas            Horas de la corrida diaria, formato HH:mm.
.PARAMETER DiaReconciliar   Dia de la semana de la reconciliacion (default Sunday).
.PARAMETER HoraReconciliar  Hora de la reconciliacion, formato HH:mm.
.PARAMETER HorasVigilante   Horas del vigilante, formato HH:mm.
.PARAMETER HorasSinExitoVigilante  Horas sin exito a partir de las cuales el vigilante alerta.
.PARAMETER Usuario          Cuenta con la que corren las tareas aunque no haya sesion iniciada (junto a -Credencial).
.PARAMETER Credencial       Contrasena de -Usuario (SecureString). Sin -Usuario, las tareas corren solo con la sesion abierta.
.PARAMETER Deshabilitada    Crea las tareas deshabilitadas (para probarlas con Start-ScheduledTask).
.PARAMETER Desinstalar      Elimina las tres tareas y sale.

.EXAMPLE
  .\registrar_tareas_guias.ps1 -WhatIf
.EXAMPLE
  .\registrar_tareas_guias.ps1 -Usuario "DOMINIO\svc_etl" -Credencial (Read-Host -AsSecureString)
.EXAMPLE
  .\registrar_tareas_guias.ps1 -Desinstalar
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$RutaRepo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path,
    [string]$Python = '',
    [string]$EnvFile = '.env.prod',
    [string[]]$Horas = @('05:30', '13:30'),
    [System.DayOfWeek]$DiaReconciliar = [System.DayOfWeek]::Sunday,
    [string]$HoraReconciliar = '03:00',
    [string[]]$HorasVigilante = @('07:30', '15:30'),
    [int]$HorasSinExitoVigilante = 6,
    [string]$Usuario = '',
    [securestring]$Credencial = $null,
    [switch]$Deshabilitada,
    [switch]$Desinstalar
)

$ErrorActionPreference = 'Stop'
$NombreDiaria = 'JaremarDW-Guias'
$NombreReconciliar = 'JaremarDW-Guias-Reconciliar'
$NombreVigilante = 'JaremarDW-Guias-Vigilante'
$Prefijos = 'GuiasRemision Empresas EmpresaMoneda Cliente Vehiculo MotivoTraslado'
# Producto va por dominio: el prefijo tambien tomaba ProductoBascula (dominio Basculas).
$Dominios = 'Producto'
$HorasOmitirTrasReconciliar = 6

if ($Desinstalar) {
    foreach ($n in $NombreDiaria, $NombreReconciliar, $NombreVigilante) {
        if (Get-ScheduledTask -TaskName $n -ErrorAction SilentlyContinue) {
            if ($PSCmdlet.ShouldProcess($n, 'Eliminar tarea')) {
                Unregister-ScheduledTask -TaskName $n -Confirm:$false
                Write-Host "Eliminada: $n"
            }
        } else {
            Write-Host "No existe: $n"
        }
    }
    return
}

if (-not $Python) {
    $cmd = Get-Command python -ErrorAction SilentlyContinue
    if (-not $cmd) { throw "No se encontro 'python' en el PATH; indica -Python con la ruta completa." }
    $Python = $cmd.Source
}
if (-not (Test-Path $Python)) { throw "No existe el ejecutable de Python: $Python" }

$scriptRun = Join-Path $RutaRepo 'db\scheduler\run_guias.py'
$scriptMon = Join-Path $RutaRepo 'db\monitor_etl.py'
foreach ($f in $scriptRun, $scriptMon) { if (-not (Test-Path $f)) { throw "No existe: $f" } }

$envRuta = if ([System.IO.Path]::IsPathRooted($EnvFile)) { $EnvFile } else { Join-Path $RutaRepo $EnvFile }
if (-not (Test-Path $envRuta)) { Write-Warning "No existe el archivo de entorno: $envRuta (las tareas fallaran hasta que se cree)." }

function Leer-Hora([string]$h) {
    $tmp = [datetime]::MinValue
    if (-not [datetime]::TryParseExact($h, 'HH:mm', $null, 'None', [ref]$tmp)) { throw "Hora invalida '$h' (usa HH:mm)." }
    return $tmp.TimeOfDay
}
$tsReconciliar = Leer-Hora $HoraReconciliar
foreach ($h in $HorasVigilante) { Leer-Hora $h | Out-Null }

# Disparadores de la diaria: todos los dias, salvo las horas que caen justo despues de la reconciliacion.
$todosLosDias = [System.Enum]::GetValues([System.DayOfWeek])
$otrosDias = @($todosLosDias | Where-Object { $_ -ne $DiaReconciliar })
$dispDiaria = @()
$detalleDiaria = @()
foreach ($h in $Horas) {
    $diff = ((Leer-Hora $h) - $tsReconciliar).TotalHours
    if ($diff -ge 0 -and $diff -lt $HorasOmitirTrasReconciliar) {
        $dispDiaria += New-ScheduledTaskTrigger -Weekly -DaysOfWeek $otrosDias -At $h
        $detalleDiaria += "$h (excepto $DiaReconciliar)"
    } else {
        $dispDiaria += New-ScheduledTaskTrigger -Daily -At $h
        $detalleDiaria += $h
    }
}
$dispReconciliar = @(New-ScheduledTaskTrigger -Weekly -DaysOfWeek $DiaReconciliar -At $HoraReconciliar)

$argDiaria = "`"$scriptRun`" --env-file `"$envRuta`""
$argReconciliar = "$argDiaria --reconciliar"
$argVigilante = "`"$scriptMon`" --env-file `"$envRuta`" --procesos $Prefijos --dominios $Dominios --horas-sin-exito $HorasSinExitoVigilante --sin-repetir-horas 12"
$dispVigilante = @($HorasVigilante | ForEach-Object { New-ScheduledTaskTrigger -Daily -At $_ })

function Nueva-Tarea([string]$nombre, [string]$argumentos, $disparadores, [string]$detalle, [int]$limiteMin, [string]$descripcion) {
    $accion = New-ScheduledTaskAction -Execute $Python -Argument $argumentos -WorkingDirectory $RutaRepo
    # Configurada para Windows Server 2016 (Compatibility Win8 = version 1.4, la que pone la interfaz) y sin
    # condiciones marcadas. Ejecutar a peticion y forzar la detencion quedan activos por defecto.
    $config = New-ScheduledTaskSettingsSet -Compatibility Win8 -StartWhenAvailable -MultipleInstances IgnoreNew `
        -ExecutionTimeLimit (New-TimeSpan -Minutes $limiteMin) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -DontStopOnIdleEnd
    if ($Deshabilitada) { $config.Enabled = $false }

    if ($PSCmdlet.ShouldProcess($nombre, "Registrar tarea ($detalle)")) {
        $params = @{ TaskName = $nombre; Action = $accion; Trigger = $disparadores; Settings = $config; Description = $descripcion; Force = $true }
        if ($Usuario) {
            if (-not $Credencial) { throw '-Usuario requiere -Credencial.' }
            $plano = [System.Net.NetworkCredential]::new('', $Credencial).Password
            Register-ScheduledTask @params -User $Usuario -Password $plano -RunLevel Highest | Out-Null
        } else {
            Register-ScheduledTask @params -RunLevel Highest | Out-Null
        }
        Write-Host "Registrada: $nombre  [$detalle]$(if ($Deshabilitada) { '  (deshabilitada)' })"
    }
}

# La diaria tarda ~6 min: limite de 30 min. La reconciliacion (~30 min de extract) conserva 2 h, el
# vencimiento del bloqueo logs\run_guias.lock.
Nueva-Tarea $NombreDiaria $argDiaria $dispDiaria ($detalleDiaria -join ', ') 30 `
    'JaremarDW: dimensiones de guias + factGuiasRemision (ultimos 30 dias) y monitor (db\scheduler\run_guias.py).'
Nueva-Tarea $NombreReconciliar $argReconciliar $dispReconciliar "$DiaReconciliar $HoraReconciliar" 120 `
    'JaremarDW: reconciliacion semanal de guias de remision, todo desde 2025 (db\scheduler\run_guias.py --reconciliar).'
Nueva-Tarea $NombreVigilante $argVigilante $dispVigilante ($HorasVigilante -join ', ') 15 `
    "JaremarDW: vigilante de guias de remision; avisa si no hay corridas exitosas en $HorasSinExitoVigilante h."

Write-Host "`nPython : $Python`nRepo   : $RutaRepo`nEntorno: $envRuta"
Write-Host "Probar : Start-ScheduledTask -TaskName $NombreDiaria ; luego revisar $RutaRepo\logs"
