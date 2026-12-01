-- 280: Bronze -> Silver para factEnvioMateriaPrima. El extract trae ENVU0008B completa en cada corrida
-- (~11 k filas), asi que se compara todo; MERGE por ENVIOC con HashDiff sobre todas las columnas:
--   envio nuevo             -> INSERT (FechaAlta)
--   hash distinto o de baja -> UPDATE (FechaUltimoCambio, EsVigente = 1)
--   hash igual              -> se ignora
--   envio que falta         -> EsVigente = 0 (nunca se borra)
-- Resguardo: si la corrida daria de baja mas de @MaxBajas envios aborta sin tocar nada.
-- Codigos en 0 (motorista, orden) y textos vacios pasan a NULL; los pesos y la boleta van tal cual.
-- Compatible con SQL Server 2016.

CREATE OR ALTER PROCEDURE [int].usp_MergeFactEnvioMateriaPrima
    @RunId     INT,
    @MaxBajas  INT = 200
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @FilasLeidas INT = (SELECT COUNT(*) FROM stg.factEnvioMateriaPrima);
    IF @FilasLeidas = 0
        THROW 50001, 'stg.factEnvioMateriaPrima esta vacio: no se procesa (revisar el extract).', 1;

    ;WITH Normalizado AS (
        SELECT
            CAST(s.[ENVIOC] AS INT)                        AS [ENVIOC],
            NULLIF(LTRIM(RTRIM(s.[ENVPLA])), '')           AS [ENVPLA],
            NULLIF(LTRIM(RTRIM(s.[ECMCARR])), '')          AS [ECMCARR],
            CAST(NULLIF(s.[ENUMOT], 0) AS INT)             AS [ENUMOT],
            NULLIF(LTRIM(RTRIM(s.[ENMOTO])), '')           AS [ENMOTO],
            CAST(s.[ENRUTA] AS INT)                        AS [ENRUTA],
            NULLIF(LTRIM(RTRIM(s.[ENDESR])), '')           AS [ENDESR],
            CAST(NULLIF(s.[ENORDEN], 0) AS INT)            AS [ENORDEN],
            CAST(NULLIF(s.[ENPROV], 0) AS INT)             AS [ENPROV],
            NULLIF(LTRIM(RTRIM(s.[ENPROD])), '')           AS [ENPROD],
            CAST(s.[ENTIKE] AS BIGINT)                     AS [ENTIKE],
            CAST(s.[ENPEST] AS DECIMAL(9,3))               AS [ENPEST],
            CAST(s.[ENPESB] AS DECIMAL(9,3))               AS [ENPESB],
            CAST(s.[ENPESN] AS DECIMAL(9,3))               AS [ENPESN],
            NULLIF(LTRIM(RTRIM(s.[ENUSER])), '')           AS [ENUSER],
            NULLIF(LTRIM(RTRIM(s.[ENWRKS])), '')           AS [ENWRKS],
            NULLIF(LTRIM(RTRIM(s.[ECISTER])), '')          AS [ECISTER],
            ROW_NUMBER() OVER (PARTITION BY s.[ENVIOC] ORDER BY s.[ENTIKE] DESC) AS rn
        FROM stg.factEnvioMateriaPrima s
        WHERE s.[ENVIOC] IS NOT NULL AND s.[ENVIOC] <> 0
    ),
    Unico AS (
        SELECT [ENVIOC], [ENVPLA], [ECMCARR], [ENUMOT], [ENMOTO], [ENRUTA], [ENDESR], [ENORDEN], [ENPROV],
               [ENPROD], [ENTIKE], [ENPEST], [ENPESB], [ENPESN], [ENUSER], [ENWRKS], [ECISTER]
        FROM Normalizado WHERE rn = 1
    )
    SELECT u.*, HASHBYTES('SHA2_256', (SELECT u.* FOR XML RAW, BINARY BASE64)) AS HashDiff
    INTO #Origen
    FROM Unico u;

    CREATE UNIQUE CLUSTERED INDEX IX_Origen ON #Origen (ENVIOC);
    DECLARE @Llaves INT = (SELECT COUNT(*) FROM #Origen);

    DECLARE @Bajas INT = (
        SELECT COUNT(*) FROM [int].factEnvioMateriaPrima d
        WHERE d.EsVigente = 1 AND NOT EXISTS (SELECT 1 FROM #Origen o WHERE o.ENVIOC = d.ENVIOC)
    );
    IF @Bajas > @MaxBajas
    BEGIN
        DECLARE @Msg NVARCHAR(400) = CONCAT(N'La corrida daria de baja ', @Bajas, N' envios de materia prima (limite ',
            @MaxBajas, N'): se aborta sin cambios. Revisar el extract; si las bajas son reales, correr silver con --max-bajas.');
        THROW 50003, @Msg, 1;
    END

    CREATE TABLE #AccionesMerge (Accion VARCHAR(20) NOT NULL, EsVigente BIT NULL);

    MERGE [int].factEnvioMateriaPrima AS destino
        USING #Origen AS origen
        ON destino.ENVIOC = origen.ENVIOC
    WHEN MATCHED AND (destino.HashDiff <> origen.HashDiff OR destino.EsVigente = 0) THEN
        UPDATE SET
            [ENVPLA]  = origen.[ENVPLA],
            [ECMCARR] = origen.[ECMCARR],
            [ENUMOT]  = origen.[ENUMOT],
            [ENMOTO]  = origen.[ENMOTO],
            [ENRUTA]  = origen.[ENRUTA],
            [ENDESR]  = origen.[ENDESR],
            [ENORDEN] = origen.[ENORDEN],
            [ENPROV]  = origen.[ENPROV],
            [ENPROD]  = origen.[ENPROD],
            [ENTIKE]  = origen.[ENTIKE],
            [ENPEST]  = origen.[ENPEST],
            [ENPESB]  = origen.[ENPESB],
            [ENPESN]  = origen.[ENPESN],
            [ENUSER]  = origen.[ENUSER],
            [ENWRKS]  = origen.[ENWRKS],
            [ECISTER] = origen.[ECISTER],
            EsVigente = 1,
            HashDiff  = origen.HashDiff,
            FechaUltimoCambio = SYSDATETIME(),
            FechaCargaInt = SYSDATETIME(),
            RunId     = @RunId
    WHEN NOT MATCHED BY TARGET THEN
        INSERT ([ENVIOC], [ENVPLA], [ECMCARR], [ENUMOT], [ENMOTO], [ENRUTA], [ENDESR], [ENORDEN], [ENPROV], [ENPROD],
                [ENTIKE], [ENPEST], [ENPESB], [ENPESN], [ENUSER], [ENWRKS], [ECISTER], HashDiff, RunId)
        VALUES (origen.[ENVIOC], origen.[ENVPLA], origen.[ECMCARR], origen.[ENUMOT], origen.[ENMOTO], origen.[ENRUTA],
                origen.[ENDESR], origen.[ENORDEN], origen.[ENPROV], origen.[ENPROD], origen.[ENTIKE], origen.[ENPEST],
                origen.[ENPESB], origen.[ENPESN], origen.[ENUSER], origen.[ENWRKS], origen.[ECISTER], origen.HashDiff, @RunId)
    WHEN NOT MATCHED BY SOURCE AND destino.EsVigente = 1 THEN
        UPDATE SET EsVigente = 0, FechaUltimoCambio = SYSDATETIME(), FechaCargaInt = SYSDATETIME(), RunId = @RunId
    OUTPUT $action, inserted.EsVigente INTO #AccionesMerge;

    DECLARE @Ins INT = (SELECT COUNT(*) FROM #AccionesMerge WHERE Accion = 'INSERT');
    DECLARE @Act INT = (SELECT COUNT(*) FROM #AccionesMerge WHERE Accion = 'UPDATE' AND EsVigente = 1);
    DECLARE @Baj INT = (SELECT COUNT(*) FROM #AccionesMerge WHERE Accion = 'UPDATE' AND EsVigente = 0);

    SELECT
        @FilasLeidas            AS FilasLeidas,
        @Ins                    AS FilasInsertadas,
        @Act                    AS FilasActualizadas,
        @Llaves - @Ins - @Act   AS FilasIgnoradas,
        @Baj                    AS FilasDadasDeBaja,
        @FilasLeidas - @Llaves  AS FilasDescartadas;

    DROP TABLE #Origen;
END
GO
