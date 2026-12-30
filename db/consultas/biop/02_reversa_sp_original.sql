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



        COMMIT TRANSACTION;

    END TRY
    BEGIN CATCH

        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        THROW;

    END CATCH;

END;