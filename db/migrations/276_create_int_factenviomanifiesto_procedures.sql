-- 276: Bronze -> Silver para factEnvioManifiesto. El extract trae ENVU0012 completa en cada corrida
-- (son solo las dos columnas de la llave), asi que se compara todo:
--   llave nueva                 -> INSERT (FechaAlta)
--   llave que estaba de baja    -> EsVigente = 1 (FechaUltimoCambio)
--   llave que falta en el AS400 -> EsVigente = 0 (nunca se borra)
-- No hay HashDiff: la fila es solo la llave, no hay nada mas que pueda cambiar.
-- Resguardo: si la corrida daria de baja mas de @MaxBajas relaciones aborta sin tocar nada (un extract
-- incompleto o una purga del origen no deben dar de baja la historia).
-- Se ignoran la fila basura del origen (ENVENV 99999999 / ENCONS 999999) y las llaves en 0.
-- Compatible con SQL Server 2016.

CREATE OR ALTER PROCEDURE [int].usp_MergeFactEnvioManifiesto
    @RunId     INT,
    @MaxBajas  INT = 200
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @FilasLeidas INT = (SELECT COUNT(*) FROM stg.factEnvioManifiesto);
    IF @FilasLeidas = 0
        THROW 50001, 'stg.factEnvioManifiesto esta vacio: no se procesa (revisar el extract).', 1;

    SELECT DISTINCT CAST(s.[ENVENV] AS INT) AS ENVENV, CAST(s.[ENCONS] AS INT) AS ENCONS
    INTO #Origen
    FROM stg.factEnvioManifiesto s
    WHERE s.[ENVENV] IS NOT NULL AND s.[ENCONS] IS NOT NULL
      AND s.[ENVENV] NOT IN (0, 99999999) AND s.[ENCONS] NOT IN (0, 999999);

    CREATE UNIQUE CLUSTERED INDEX IX_Origen ON #Origen (ENVENV, ENCONS);
    DECLARE @Llaves INT = (SELECT COUNT(*) FROM #Origen);

    DECLARE @Bajas INT = (
        SELECT COUNT(*) FROM [int].factEnvioManifiesto d
        WHERE d.EsVigente = 1
          AND NOT EXISTS (SELECT 1 FROM #Origen o WHERE o.ENVENV = d.ENVENV AND o.ENCONS = d.ENCONS)
    );
    IF @Bajas > @MaxBajas
    BEGIN
        DECLARE @Msg NVARCHAR(400) = CONCAT(N'La corrida daria de baja ', @Bajas, N' relaciones envio-manifiesto (limite ',
            @MaxBajas, N'): se aborta sin cambios. Revisar el extract; si las bajas son reales, correr silver con --max-bajas.');
        THROW 50003, @Msg, 1;
    END

    CREATE TABLE #AccionesMerge (Accion VARCHAR(20) NOT NULL, EsVigente BIT NULL);

    MERGE [int].factEnvioManifiesto AS destino
        USING #Origen AS origen
        ON destino.ENVENV = origen.ENVENV AND destino.ENCONS = origen.ENCONS
    WHEN MATCHED AND destino.EsVigente = 0 THEN
        UPDATE SET EsVigente = 1, FechaUltimoCambio = SYSDATETIME(), FechaCargaInt = SYSDATETIME(), RunId = @RunId
    WHEN NOT MATCHED BY TARGET THEN
        INSERT (ENVENV, ENCONS, RunId) VALUES (origen.ENVENV, origen.ENCONS, @RunId)
    WHEN NOT MATCHED BY SOURCE AND destino.EsVigente = 1 THEN
        UPDATE SET EsVigente = 0, FechaUltimoCambio = SYSDATETIME(), FechaCargaInt = SYSDATETIME(), RunId = @RunId
    OUTPUT $action, inserted.EsVigente INTO #AccionesMerge;

    DECLARE @Ins INT = (SELECT COUNT(*) FROM #AccionesMerge WHERE Accion = 'INSERT');
    DECLARE @Act INT = (SELECT COUNT(*) FROM #AccionesMerge WHERE Accion = 'UPDATE' AND EsVigente = 1);
    DECLARE @Baj INT = (SELECT COUNT(*) FROM #AccionesMerge WHERE Accion = 'UPDATE' AND EsVigente = 0);

    SELECT
        @FilasLeidas            AS FilasLeidas,
        @Ins                    AS FilasInsertadas,
        @Act                    AS FilasReactivadas,
        @Llaves - @Ins - @Act   AS FilasIgnoradas,
        @Baj                    AS FilasDadasDeBaja,
        @FilasLeidas - @Llaves  AS FilasDescartadas;

    DROP TABLE #Origen;
END
GO
