-- 285: merge Bronze -> Silver de dimProducto con la clasificacion (reemplaza la version de la 008).
-- Solo los repuestos (IITYP R y A) llevan familia y area; en los demas quedan NULL.
-- FuenteFamilia: REVISADO (mantenimiento, siempre manda), REGLA (patron sobre la descripcion) o
-- NULL cuando la familia es 'Sin clasificar'. IDSCE se guarda tal cual para todos los productos.

CREATE OR ALTER PROCEDURE [int].usp_MergeDimProducto
    @RunId INT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @FilasLeidas INT = (SELECT COUNT(*) FROM stg.dimProducto);

    CREATE TABLE #AccionesMerge (Accion VARCHAR(20) NOT NULL);

    ;WITH StgDeduplicado AS (
        SELECT s.*,
               ROW_NUMBER() OVER (
                   PARTITION BY RTRIM(s.IPROD)
                   ORDER BY s.IMMNDT DESC, s.IMMNTM DESC
               ) AS rn
        FROM stg.dimProducto s
        WHERE RTRIM(ISNULL(s.IPROD, '')) <> ''
    ),
    StgNormalizado AS (
        SELECT
            RTRIM(s.IPROD)                                                      AS IPROD,
            NULLIF(RTRIM(s.IDESC), '')                                          AS IDESC,
            NULLIF(RTRIM(s.ICLAS), '')                                          AS ICLAS,
            NULLIF(RTRIM(s.IUMS), '')                                           AS IUMS,
            NULLIF(RTRIM(s.IUMP), '')                                           AS IUMP,
            TRY_CONVERT(DATE, CONVERT(CHAR(8), CAST(s.ILDTE AS BIGINT)))        AS ILDTE,
            TRY_CONVERT(DATE, CONVERT(CHAR(8), CAST(s.IMMNDT AS BIGINT)))       AS IMMNDT,
            TRY_CONVERT(TIME(0), STUFF(STUFF(RIGHT('000000' + CONVERT(VARCHAR(6), CAST(s.IMMNTM AS BIGINT)), 6), 3, 0, ':'), 6, 0, ':')) AS IMMNTM,
            NULLIF(RTRIM(s.IITYP), '')                                          AS IITYP,
            NULLIF(LTRIM(RTRIM(s.IDSCE)), '')                                   AS IDSCE
        FROM StgDeduplicado s
        WHERE s.rn = 1
    ),
    StgClasificado AS (
        SELECT
            n.*,
            t.Descripcion AS DescripcionTipoItem,
            CASE WHEN n.IITYP IN ('R', 'A')
                 THEN COALESCE(rev.Familia, regla.Familia, N'Sin clasificar') END AS FamiliaRepuesto,
            CASE WHEN n.IITYP IN ('R', 'A')
                 THEN CASE WHEN rev.Familia IS NOT NULL THEN N'REVISADO'
                           WHEN regla.Familia IS NOT NULL THEN N'REGLA' END END   AS FuenteFamilia,
            CASE WHEN n.IITYP IN ('R', 'A') THEN a.Area END                       AS AreaEquipo
        FROM StgNormalizado n
        LEFT JOIN ref.TipoItem t                  ON t.TipoItem = n.IITYP
        LEFT JOIN ref.ProductoFamiliaRevisada rev ON rev.CodigoProducto = n.IPROD
        LEFT JOIN ref.ProductoClaseBpcs b         ON b.CodigoProducto = n.IPROD
        LEFT JOIN ref.AreaClaseBpcs a             ON a.ClaseBpcs = b.ClaseBpcs
        OUTER APPLY (
            SELECT TOP (1) r.Familia
            FROM ref.ReglaFamiliaRepuesto r
            WHERE n.IITYP IN ('R', 'A')
              AND (r.ClaseItem IS NULL OR r.ClaseItem = n.ICLAS)
              AND LTRIM(REPLACE(n.IDESC, '"', ' ')) + N' ' LIKE r.Patron
            ORDER BY r.Orden, r.ReglaId
        ) regla
    ),
    StgConHash AS (
        SELECT
            n.*,
            HASHBYTES('SHA2_256', (SELECT n.* FOR XML RAW, BINARY BASE64)) AS HashDiff
        FROM StgClasificado n
    )
    MERGE [int].dimProducto AS destino
    USING StgConHash AS origen
        ON destino.IPROD = origen.IPROD
    WHEN MATCHED AND destino.HashDiff <> origen.HashDiff THEN
        UPDATE SET
            IDESC         = origen.IDESC,
            ICLAS         = origen.ICLAS,
            IUMS          = origen.IUMS,
            IUMP          = origen.IUMP,
            ILDTE         = origen.ILDTE,
            IMMNDT        = origen.IMMNDT,
            IMMNTM        = origen.IMMNTM,
            IITYP = origen.IITYP,
            IDSCE = origen.IDSCE,
            DescripcionTipoItem = origen.DescripcionTipoItem,
            FamiliaRepuesto = origen.FamiliaRepuesto,
            FuenteFamilia = origen.FuenteFamilia,
            AreaEquipo = origen.AreaEquipo,
            EsVigente     = 1,
            HashDiff      = origen.HashDiff,
            FechaCargaInt = SYSDATETIME(),
            RunId         = @RunId
    WHEN NOT MATCHED BY TARGET THEN
        INSERT (IPROD, IDESC, ICLAS, IUMS, IUMP, ILDTE, IMMNDT, IMMNTM,
                IITYP, IDSCE, DescripcionTipoItem, FamiliaRepuesto, FuenteFamilia, AreaEquipo, HashDiff, RunId)
        VALUES (origen.IPROD, origen.IDESC, origen.ICLAS, origen.IUMS, origen.IUMP,
                origen.ILDTE, origen.IMMNDT, origen.IMMNTM,
                origen.IITYP, origen.IDSCE, origen.DescripcionTipoItem, origen.FamiliaRepuesto, origen.FuenteFamilia, origen.AreaEquipo,
                origen.HashDiff, @RunId)
    WHEN NOT MATCHED BY SOURCE AND destino.EsVigente = 1 THEN
        UPDATE SET EsVigente = 0, FechaCargaInt = SYSDATETIME(), RunId = @RunId
    OUTPUT $action INTO #AccionesMerge;

    SELECT
        @FilasLeidas                                                                 AS FilasLeidas,
        ISNULL(SUM(CASE WHEN Accion = 'INSERT' THEN 1 ELSE 0 END), 0)                AS FilasInsertadas,
        ISNULL(SUM(CASE WHEN Accion = 'UPDATE' THEN 1 ELSE 0 END), 0)                AS FilasActualizadas,
        @FilasLeidas - ISNULL(SUM(CASE WHEN Accion = 'INSERT' THEN 1 ELSE 0 END), 0)
                      - ISNULL(SUM(CASE WHEN Accion = 'UPDATE' THEN 1 ELSE 0 END), 0) AS FilasIgnoradas
    FROM #AccionesMerge;
END
GO
