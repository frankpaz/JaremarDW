ALTER PROCEDURE [dbo].[SP_BaseEnvios_TarifasAlquiladosSur_v2]
AS
BEGIN

    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY

        BEGIN TRANSACTION;


        /* ================================================================
           1. PREPARAR PESO DE BÁSCULA PARA ENVÍOS SUR
           ================================================================ */

        UPDATE R
        SET
            R.KGS_BASCULA = R.KGS,
            R.TMS_BASCULA = R.TMS
        FROM dbo.ResumenGeneral AS R
        WHERE
            R.VAL_TIPO_FLOTA = 'ALQUILADO'
            AND (R.DESC_STATUS_ENV = 'CD' OR 
				R.TIPO = 'S');



        /* ================================================================
           2. ACTUALIZAR TARIFA SUR
           Consolida:
           - Tipo de tarifa
           - Peso LPS / USD
           - Moneda
           - KM
           - Final
           - LPS
           - USD
           ================================================================ */

        UPDATE R
        SET
            ---------------------------------------------------------------
            -- TIPO DE TARIFA
            ---------------------------------------------------------------
            R.TIPO_TARIFA = ISNULL(T.TipoFlota, '- RUTA SIN TARIFA -'),
            R.TIPO = ISNULL(SUBSTRING(T.TipoTarifa, 1, 1), ''),
            ---------------------------------------------------------------
            -- TARIFA POR VIAJE
            -- Para SUR siempre queda en cero
            ---------------------------------------------------------------
            R.VIAJE_LPS = 0,
            R.VIAJE_USD = 0,
            ---------------------------------------------------------------
            -- TARIFA POR PESO
            ---------------------------------------------------------------
            R.PESO_LPS =
                ISNULL(
                    CASE
                        WHEN T.TipoTarifa = 'SUR'
                        THEN
                            CASE
                                WHEN T.Moneda = 'LPS'
                                    THEN T.CostoKg

                                WHEN T.Moneda = 'USD'
                                    THEN T.CostoKg * R.TASA
                            END
                    END,
                    0
                ),
            R.PESO_USD =
                ISNULL(
                    CASE
                        WHEN T.TipoTarifa = 'SUR'
                        THEN
                            CASE
                                WHEN T.Moneda = 'LPS'
                                    THEN T.CostoKg / NULLIF(R.TASA, 0)

                                WHEN T.Moneda = 'USD'
                                    THEN T.CostoKg
                            END
                    END,
                    0
                ),
            ---------------------------------------------------------------
            -- MONEDA
            ---------------------------------------------------------------
            R.MND_FLT = ISNULL(T.Moneda, ''),
            ---------------------------------------------------------------
            -- CUOTAS
            ---------------------------------------------------------------
            R.CUOTA_GLN = 0,
            R.CUOTA_KMS = ISNULL(M.KMS, 0), 
            ---------------------------------------------------------------
            -- VALOR BASE DE TARIFA
            ---------------------------------------------------------------
            R.FINAL =
                ISNULL(
                    CASE
                        WHEN T.TipoTarifa = 'SUR'
                        THEN
                            CASE
                                WHEN T.Moneda = 'LPS'
                                    THEN T.CostoKg

                                WHEN T.Moneda = 'USD'
                                    THEN T.CostoKg * R.TASA
                            END
                    END,
                    0
                ), 
            ---------------------------------------------------------------
            -- TOTAL EN LEMPIRAS
            -- Mínimo facturable: 10,000 KG
            ---------------------------------------------------------------
            R.LPS =
                ISNULL(
                    CASE
                        WHEN T.TipoTarifa = 'SUR'
                        THEN
                            CASE
                                WHEN T.Moneda = 'LPS'
                                THEN
                                    T.CostoKg *
                                    CASE
                                        WHEN ISNULL(R.KGS_BASCULA, 0) < 10000
                                            THEN 10000
                                        ELSE R.KGS_BASCULA
                                    END

                                WHEN T.Moneda = 'USD'
                                THEN
                                    T.CostoKg *
                                    CASE
                                        WHEN ISNULL(R.KGS_BASCULA, 0) < 10000
                                            THEN 10000
                                        ELSE R.KGS_BASCULA
                                    END
                                    * R.TASA
                            END
                    END,
                    0
                ), 
            ---------------------------------------------------------------
            -- TOTAL EN DÓLARES
            ---------------------------------------------------------------
            R.USD =
                ISNULL(
                    CASE
                        WHEN T.TipoTarifa = 'SUR'
                        THEN
                            CASE
                                WHEN T.Moneda = 'LPS'
                                THEN
                                    (
                                        T.CostoKg *
                                        CASE
                                            WHEN ISNULL(R.KGS_BASCULA, 0) < 10000
                                                THEN 10000
                                            ELSE R.KGS_BASCULA
                                        END
                                    )
                                    / NULLIF(R.TASA, 0)

                                WHEN T.Moneda = 'USD'
                                THEN
                                    T.CostoKg *
                                    CASE
                                        WHEN ISNULL(R.KGS_BASCULA, 0) < 10000
                                            THEN 10000
                                        ELSE R.KGS_BASCULA
                                    END
                            END
                    END,
                    0
                ) 
        FROM dbo.ResumenGeneral AS R 
        INNER JOIN dbo.TarifaProveedor AS T
            ON R.COD_PROVEEDOR_TRANS = T.CodProveedor
           AND R.RUTA_ENVIO = T.CodRuta
           AND R.REMOLQUE = T.TipoVehiculo
           AND T.TipoTarifa = 'SUR'
           AND REPLACE(R.FECHA_ENV, '-', '')
               BETWEEN T.FechaInicio AND T.FechaFin

        LEFT JOIN dbo.DatoMaestroRutas AS M
            ON M.CODIGO_RUTA = R.RUTA_ENVIO

        WHERE
            R.VAL_TIPO_FLOTA = 'ALQUILADO'
            AND (R.DESC_STATUS_ENV = 'CD' OR 
				R.TIPO = 'S');



        /* ================================================================
           3. BONO ADICIONAL SUR
           ================================================================ */

        UPDATE R
        SET
            R.FINALBONO =
                ISNULL(CASE
                    WHEN R.TIPO = 'S'
                    THEN
                        (ISNULL(T.Valor, 0) / 1000.0)
                        *
                        CASE
                            WHEN ISNULL(R.KGS_BASCULA, 0) < 10000
                                THEN 10000
                            ELSE R.KGS_BASCULA
                        END

                    ELSE ISNULL(T.Valor, 0)
                END,0)

        FROM dbo.ResumenGeneral AS R

        INNER JOIN dbo.TarifaProveedorBono AS T
            ON R.COD_PROVEEDOR_TRANS = T.CodProveedor
           AND R.RUTA_ENVIO = T.CodRuta
           AND R.REMOLQUE = T.TipoVehiculo
           AND T.TIPOTARIFA = 'SUR'
           AND REPLACE(R.FECHA_ENV, '-', '')
               BETWEEN T.FechaInicio AND T.FechaFin

        WHERE
            R.VAL_TIPO_FLOTA = 'ALQUILADO'
            AND (R.DESC_STATUS_ENV = 'CD' OR 
				R.TIPO = 'S');



        /* ================================================================
           4. CD EN RUTAS SIN TARIFA SUR: usar la tarifa PESO vigente
           TarifasAlquilados_v2 omite los CD y el paso 2 solo aplica SUR.
           El peso es el del paso 1 (KGS), con el minimo de 10,000 KG.
           ================================================================ */

        UPDATE R
        SET
            R.TIPO_TARIFA = ISNULL(RTRIM(T.TipoFlota), '- RUTA SIN TARIFA -'),
            R.TIPO = 'P',
            R.VIAJE_LPS = 0,
            R.VIAJE_USD = 0,
            R.PESO_LPS = ISNULL(V.KG_LPS, 0),
            R.PESO_USD = ISNULL(V.KG_LPS / NULLIF(R.TASA, 0), 0),
            R.MND_FLT = ISNULL(RTRIM(T.Moneda), ''),
            R.CUOTA_GLN = 0,
            R.CUOTA_KMS = ISNULL(M.KMS, 0),
            R.FINAL = ISNULL(V.KG_LPS, 0),
            R.LPS = ISNULL(V.KG_LPS * K.KG, 0),
            R.USD = ISNULL(V.KG_LPS * K.KG / NULLIF(R.TASA, 0), 0),
            R.FINALBONO = ISNULL(B.Valor / 1000.0 * K.KG, 0)
        FROM dbo.ResumenGeneral AS R
        CROSS APPLY
        (
            SELECT TOP (1) X.TipoFlota, X.Moneda, X.CostoKg
            FROM dbo.TarifaProveedor AS X
            WHERE X.CodProveedor = R.COD_PROVEEDOR_TRANS
              AND X.CodRuta = R.RUTA_ENVIO
              AND X.TipoVehiculo = R.REMOLQUE
              AND X.TipoTarifa = 'PESO'
              AND REPLACE(R.FECHA_ENV, '-', '') BETWEEN X.FechaInicio AND X.FechaFin
            ORDER BY X.FechaInicio DESC, X.FechaModificacion DESC
        ) AS T
        CROSS APPLY (SELECT CASE WHEN T.Moneda = 'USD' THEN T.CostoKg * R.TASA ELSE T.CostoKg END AS KG_LPS) AS V
        CROSS APPLY (SELECT CASE WHEN ISNULL(R.KGS_BASCULA, 0) < 10000 THEN 10000 ELSE R.KGS_BASCULA END AS KG) AS K
        OUTER APPLY
        (
            SELECT TOP (1) X.Valor
            FROM dbo.TarifaProveedorBono AS X
            WHERE X.CodProveedor = R.COD_PROVEEDOR_TRANS
              AND X.CodRuta = R.RUTA_ENVIO
              AND X.TipoVehiculo = R.REMOLQUE
              AND X.TipoTarifa = 'PESO'
              AND REPLACE(R.FECHA_ENV, '-', '') BETWEEN X.FechaInicio AND X.FechaFin
            ORDER BY X.FechaInicio DESC, X.FechaModificacion DESC
        ) AS B
        LEFT JOIN dbo.DatoMaestroRutas AS M ON M.CODIGO_RUTA = R.RUTA_ENVIO
        WHERE
            R.VAL_TIPO_FLOTA = 'ALQUILADO'
            AND R.DESC_STATUS_ENV = 'CD'
            AND NOT EXISTS
            (
                SELECT 1
                FROM dbo.TarifaProveedor AS S
                WHERE S.CodProveedor = R.COD_PROVEEDOR_TRANS
                  AND S.CodRuta = R.RUTA_ENVIO
                  AND S.TipoVehiculo = R.REMOLQUE
                  AND S.TipoTarifa = 'SUR'
                  AND REPLACE(R.FECHA_ENV, '-', '') BETWEEN S.FechaInicio AND S.FechaFin
            );



        COMMIT TRANSACTION;

    END TRY
    BEGIN CATCH

        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        THROW;

    END CATCH;

END;