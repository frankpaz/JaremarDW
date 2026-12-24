# Revision de errores del ETL

Generado el 2026-11-02 08:30 (hora local). Cifras consultadas en produccion (`172.20.6.6\FINANZAS`, base `JAREMAR`, `dbo.EtlRunLog`) y en el registro de eventos del servidor `AWS-SDB-1`.

## Resumen

**Todo lo que viene del AS400 sigue detenido; Solar funciona normal.** La unica causa activa de los errores es que los scripts no encuentran `AS400_DRIVER` en `D:\JaremarDW\.env.prod` del servidor.

| Dia | Corridas | Exito | Error |
|---|---|---|---|
| 26/10 | 391 | 390 | 1 |
| 27/10 | 268 | 206 | 62 |
| 28/10 | 189 | 90 | 99 |
| 29/10 | 189 | 90 | 99 |
| 30/10 | 189 | 90 | 99 |
| 31/10 | 189 | 90 | 99 |
| 01/11 | 189 | 90 | 99 |
| 02/11 (hasta 08:30) | 67 | 30 | 37 |

| Error | Primero | Ultimo | Corridas | Estado |
|---|---|---|---|---|
| `CWBSY0011 - User BIJAREMAR ... disabled` | 27/10 13:00 | 28/10 16:00 | 133 | Resuelto: el usuario ya conecta |
| `KeyError 'AS400_DRIVER'` | 28/10 21:30 | 02/11 08:00 | 461 | **Activo** |
| `[Errno 22] Invalid argument` (SanAlejoFruta) | 26/10 08:00 | 26/10 08:00 | 1 | Aislado, coincide con el apagado del servidor |

## Verificaciones

- **AS400 desde la PC (02/11 08:29), un intento:** conecta con `BIJAREMAR` y lee `PROLX835F.IWM` (330 filas), usando el `.env.prod` local.
- **Exitos fuera de Solar desde el 27/10 13:00:** 0.
- **Corridas colgadas en 7 dias:** 0.
- **Solar:** 90 corridas exitosas en 24 h y 0 errores; ultima a las 07:30 de hoy.
- **`.env.prod` del servidor:** no se pudo leer desde la PC (sin acceso a `D$`). No esta confirmado si la variable falta o esta mal escrita. El lector no recorta espacios en el nombre: `AS400_DRIVER = x` tambien da este error.

## Ultimo exito por dominio

| Dominio | Ultimo exito |
|---|---|
| Sector, CentroCosto, Cuenta, SubCuenta, ClasesProducto, TerminosVenta, TerminosCompra, Viaje, Geografia | 26/10 21:30 |
| Ventas | 27/10 05:01 |
| GuiasRemision, MotivoTraslado | 27/10 05:32 |
| Compras, Proveedor | 27/10 06:00 |
| Manifiestos, Empresas, Almacen, Ubicacion, Cliente, Producto, Ruta | 27/10 06:30 |
| Envios, Vehiculo | 27/10 07:00 |
| Basculas | 27/10 07:30 |
| SanAlejo | 27/10 08:00 |
| Solar | 02/11 07:30 (al dia) |

## Hallazgo aparte: apagados del servidor

`AWS-SDB-1` se apaga lunes y viernes a las 08:00 (16, 19, 23, 26 y 30/10 y 02/11), con `winlogon.exe` como `SYSTEM`, motivo `0x500ff`, y vuelve en menos de un minuto (hoy: apagado 08:00:47, arranque 08:01:13). Coincide con la tarea `JaremarDW-SanAlejo` de las 08:00. Origen sin identificar.
