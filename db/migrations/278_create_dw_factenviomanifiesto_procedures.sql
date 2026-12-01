-- 278: merge Silver -> Gold para factEnvioManifiesto. MERGE por la llave de negocio (NumeroEnvio +
-- NumeroConsolidacion), nunca borra y EnvioManifiestoKey es estable.
-- Incremental igual que bascula: procesa las filas de [int] con FechaCargaInt > watermark (truncado a
-- milisegundo) y devuelve como NuevoWatermark el MAX(FechaCargaInt) visto. Ademas toma las relaciones
-- cuya EnvioKey en gold no coincide con la que resuelve hoy dw.factEnvios (envio que llego despues);
-- esas filas no mueven el watermark. @Reconciliar = 1 recorre todo [int].
-- Compatible con SQL Server 2016.

CREATE OR ALTER PROCEDURE dw.usp_MergeFactEnvioManifiesto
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
            i.ENVENV AS NumeroEnvio,
            i.ENCONS AS NumeroConsolidacion,
            i.EsVigente,
            i.FechaAlta,
            i.FechaUltimoCambio,
            i.FechaCargaInt
        FROM [int].factEnvioManifiesto i
        LEFT JOIN dw.factEnvios e ON e.NumeroEnvio = i.ENVENV
    )
    SELECT * INTO #Origen FROM Resuelto o
    WHERE @Reconciliar = 1
       OR CONVERT(DATETIME2(3), o.FechaCargaInt) > @Desde
       OR EXISTS (SELECT 1 FROM dw.factEnvioManifiesto d
                  WHERE d.NumeroEnvio = o.NumeroEnvio AND d.NumeroConsolidacion = o.NumeroConsolidacion
                    AND ISNULL(d.EnvioKey, -1) <> ISNULL(o.EnvioKey, -1));

    DECLARE @FilasLeidas INT = (SELECT COUNT(*) FROM #Origen);

    MERGE dw.factEnvioManifiesto AS destino
        USING #Origen AS origen
        ON destino.NumeroEnvio = origen.NumeroEnvio AND destino.NumeroConsolidacion = origen.NumeroConsolidacion
    WHEN MATCHED AND (ISNULL(destino.EnvioKey, -1) <> ISNULL(origen.EnvioKey, -1)
                      OR destino.EsVigente <> origen.EsVigente
                      OR ISNULL(destino.FechaUltimoCambio, '1900-01-01') <> ISNULL(origen.FechaUltimoCambio, '1900-01-01')) THEN
        UPDATE SET
            EnvioKey          = origen.EnvioKey,
            EsVigente         = origen.EsVigente,
            FechaAlta         = origen.FechaAlta,
            FechaUltimoCambio = origen.FechaUltimoCambio,
            FechaCargaDw      = SYSDATETIME(),
            RunId             = @RunId
    WHEN NOT MATCHED BY TARGET THEN
        INSERT (EnvioKey, NumeroEnvio, NumeroConsolidacion, EsVigente, FechaAlta, FechaUltimoCambio, RunId)
        VALUES (origen.EnvioKey, origen.NumeroEnvio, origen.NumeroConsolidacion, origen.EsVigente,
                origen.FechaAlta, origen.FechaUltimoCambio, @RunId)
    OUTPUT $action INTO #AccionesMerge;

    -- Solo lo nuevo avanza el watermark (las filas que entraron por EnvioKey son anteriores).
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
