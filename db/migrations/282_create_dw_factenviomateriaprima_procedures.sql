-- 282: merge Silver -> Gold para factEnvioMateriaPrima. SCD Tipo 1, MERGE por NumeroEnvio (nunca borra,
-- EnvioMateriaPrimaKey estable).
-- Incremental igual que bascula: procesa las filas de [int] con FechaCargaInt > watermark (truncado a
-- milisegundo) y devuelve como NuevoWatermark el MAX(FechaCargaInt) visto. Ademas toma los envios cuya
-- llave (EnvioKey, ProveedorKey, ProductoKey, VehiculoKey) en gold no coincide con la que se resuelve hoy
-- (envio o codigo que llego despues); esas filas no mueven el watermark. @Reconciliar = 1 recorre todo [int].
-- Compatible con SQL Server 2016.

CREATE OR ALTER PROCEDURE dw.usp_MergeFactEnvioMateriaPrima
    @RunId            INT,
    @UltimoWatermark  DATETIME2(7) = NULL,
    @NuevoWatermark   DATETIME2(7) = NULL OUTPUT,
    @Reconciliar      BIT          = 0
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @Desde DATETIME2(3) = CONVERT(DATETIME2(3), ISNULL(@UltimoWatermark, '1900-01-01'));

    CREATE TABLE #AccionesMerge (Accion VARCHAR(20) NOT NULL);

    ;WITH Resuelto AS (
        SELECT
            e.EnvioKey,
            p.ProveedorKey,
            pr.ProductoKey,
            v.VehiculoKey,
            i.[ENVIOC]  AS NumeroEnvio,
            i.[ENVPLA]  AS NumeroPlaca,
            i.[ECMCARR] AS CodigoCamion,
            i.[ENUMOT]  AS CodigoMotorista,
            i.[ENMOTO]  AS NombreMotorista,
            i.[ENRUTA]  AS CodigoRuta,
            i.[ENDESR]  AS DescripcionRuta,
            i.[ENORDEN] AS NumeroOrden,
            i.[ENPROV]  AS CodigoProveedor,
            i.[ENPROD]  AS CodigoProducto,
            i.[ENTIKE]  AS NumeroBoleta,
            i.[ENPEST]  AS PesoTaraTon,
            i.[ENPESB]  AS PesoBrutoTon,
            i.[ENPESN]  AS PesoNetoKg,
            i.[ENUSER]  AS UsuarioGenero,
            i.[ENWRKS]  AS PantallaGeneracion,
            i.[ECISTER] AS NumeroCisterna,
            i.EsVigente,
            i.HashDiff,
            i.FechaAlta,
            i.FechaUltimoCambio,
            i.FechaCargaInt
        FROM [int].factEnvioMateriaPrima i
        LEFT JOIN dw.factEnvios   e  ON e.NumeroEnvio     = i.[ENVIOC]
        LEFT JOIN dw.dimProveedor p  ON p.CodigoProveedor = i.[ENPROV]
        LEFT JOIN dw.dimProducto  pr ON pr.CodigoProducto = i.[ENPROD]
        LEFT JOIN dw.dimVehiculo  v  ON v.CodigoVehiculo  = i.[ECMCARR]
    )
    SELECT * INTO #Origen FROM Resuelto o
    WHERE @Reconciliar = 1
       OR CONVERT(DATETIME2(3), o.FechaCargaInt) > @Desde
       OR EXISTS (SELECT 1 FROM dw.factEnvioMateriaPrima d
                  WHERE d.NumeroEnvio = o.NumeroEnvio
                    AND (ISNULL(d.EnvioKey, -1) <> ISNULL(o.EnvioKey, -1)
                        OR ISNULL(d.ProveedorKey, -1) <> ISNULL(o.ProveedorKey, -1)
                        OR ISNULL(d.ProductoKey, -1) <> ISNULL(o.ProductoKey, -1)
                        OR ISNULL(d.VehiculoKey, -1) <> ISNULL(o.VehiculoKey, -1)));

    DECLARE @FilasLeidas INT = (SELECT COUNT(*) FROM #Origen);

    MERGE dw.factEnvioMateriaPrima AS destino
        USING #Origen AS origen
        ON destino.NumeroEnvio = origen.NumeroEnvio
    WHEN MATCHED AND (destino.HashDiff <> origen.HashDiff
                      OR destino.EsVigente <> origen.EsVigente
                      OR ISNULL(destino.EnvioKey, -1) <> ISNULL(origen.EnvioKey, -1)
                      OR ISNULL(destino.ProveedorKey, -1) <> ISNULL(origen.ProveedorKey, -1)
                      OR ISNULL(destino.ProductoKey, -1) <> ISNULL(origen.ProductoKey, -1)
                      OR ISNULL(destino.VehiculoKey, -1) <> ISNULL(origen.VehiculoKey, -1)) THEN
        UPDATE SET
            EnvioKey           = origen.EnvioKey,
            ProveedorKey       = origen.ProveedorKey,
            ProductoKey        = origen.ProductoKey,
            VehiculoKey        = origen.VehiculoKey,
            NumeroPlaca        = origen.NumeroPlaca,
            CodigoCamion       = origen.CodigoCamion,
            CodigoMotorista    = origen.CodigoMotorista,
            NombreMotorista    = origen.NombreMotorista,
            CodigoRuta         = origen.CodigoRuta,
            DescripcionRuta    = origen.DescripcionRuta,
            NumeroOrden        = origen.NumeroOrden,
            CodigoProveedor    = origen.CodigoProveedor,
            CodigoProducto     = origen.CodigoProducto,
            NumeroBoleta       = origen.NumeroBoleta,
            PesoTaraTon        = origen.PesoTaraTon,
            PesoBrutoTon       = origen.PesoBrutoTon,
            PesoNetoKg         = origen.PesoNetoKg,
            UsuarioGenero      = origen.UsuarioGenero,
            PantallaGeneracion = origen.PantallaGeneracion,
            NumeroCisterna     = origen.NumeroCisterna,
            EsVigente          = origen.EsVigente,
            HashDiff           = origen.HashDiff,
            FechaAlta          = origen.FechaAlta,
            FechaUltimoCambio  = origen.FechaUltimoCambio,
            FechaCargaDw       = SYSDATETIME(),
            RunId              = @RunId
    WHEN NOT MATCHED BY TARGET THEN
        INSERT (EnvioKey, ProveedorKey, ProductoKey, VehiculoKey, NumeroEnvio, NumeroPlaca, CodigoCamion, CodigoMotorista,
                NombreMotorista, CodigoRuta, DescripcionRuta, NumeroOrden, CodigoProveedor, CodigoProducto, NumeroBoleta,
                PesoTaraTon, PesoBrutoTon, PesoNetoKg, UsuarioGenero, PantallaGeneracion, NumeroCisterna,
                EsVigente, HashDiff, FechaAlta, FechaUltimoCambio, RunId)
        VALUES (origen.EnvioKey, origen.ProveedorKey, origen.ProductoKey, origen.VehiculoKey, origen.NumeroEnvio,
                origen.NumeroPlaca, origen.CodigoCamion, origen.CodigoMotorista, origen.NombreMotorista, origen.CodigoRuta,
                origen.DescripcionRuta, origen.NumeroOrden, origen.CodigoProveedor, origen.CodigoProducto, origen.NumeroBoleta,
                origen.PesoTaraTon, origen.PesoBrutoTon, origen.PesoNetoKg, origen.UsuarioGenero, origen.PantallaGeneracion,
                origen.NumeroCisterna, origen.EsVigente, origen.HashDiff, origen.FechaAlta, origen.FechaUltimoCambio, @RunId)
    OUTPUT $action INTO #AccionesMerge;

    -- Solo lo nuevo avanza el watermark (las filas que entraron por llave son anteriores).
    SELECT @NuevoWatermark = CONVERT(DATETIME2(3), MAX(FechaCargaInt))
    FROM #Origen WHERE CONVERT(DATETIME2(3), FechaCargaInt) > @Desde;
    SET @NuevoWatermark = ISNULL(@NuevoWatermark, @Desde);

    SELECT
        @FilasLeidas                                                                 AS FilasLeidas,
        ISNULL(SUM(CASE WHEN Accion = 'INSERT' THEN 1 ELSE 0 END), 0)                AS FilasInsertadas,
        ISNULL(SUM(CASE WHEN Accion = 'UPDATE' THEN 1 ELSE 0 END), 0)                AS FilasActualizadas,
        @FilasLeidas - ISNULL(SUM(CASE WHEN Accion = 'INSERT' THEN 1 ELSE 0 END), 0)
                      - ISNULL(SUM(CASE WHEN Accion = 'UPDATE' THEN 1 ELSE 0 END), 0) AS FilasIgnoradas,
        @NuevoWatermark                                                              AS NuevoWatermark
    FROM #AccionesMerge;

    DROP TABLE #Origen;
END
GO
