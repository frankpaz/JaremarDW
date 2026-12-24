-- =============================================================================
-- Materiales con movimiento de inventario en los ultimos 18 meses (LX / AS400)
-- Se corre directo contra el AS400 (DB2 for i). No toca JAREMAR.
--
-- Fuente: historial de transacciones de inventario (ITH). PROLX835F.ITH se purga
-- (al 2026-12-02 solo guarda desde 2026-07-01), asi que se completa con las
-- copias de PROLXUSRF que se encadenan sin huecos. Cada periodo se toma de la
-- copia mas reciente que lo contiene (trae las correcciones con fecha atrasada):
--
--   PROLXUSRF.ITH251229   2025-06-02 .. 2025-09-30   (la copia empieza el 2025-06-02)
--   PROLXUSRF.ITH260331   2025-10-01 .. 2026-02-28
--   PROLXUSRF.ITH260812   2026-03-01 .. 2026-06-30
--   PROLXUSRF.ITH261128   2026-07-01 .. dia anterior al inicio de ITH (respaldo por si ITH se purga mas)
--   PROLX835F.ITH         desde su primer dia hasta hoy
--
-- No se usa IIM.ILDTE ("Last Transaction Date"): en 4.046 de 8.951 productos con
-- movimiento es anterior al ultimo movimiento real de ITH.
--
-- Movimiento = transaccion con cantidad distinta de 0 (deja fuera ajustes solo de
-- costo como '#', 'CM', 'IP', y las de ingenieria/proyectos). TQTY > 0 entra,
-- TQTY < 0 sale. Las cantidades estan en la UM de inventario del producto.
--
-- La ventana de 18 meses es movil (CURRENT DATE - 18 MONTHS) pero no puede
-- empezar antes del 2025-06-02 (inicio de la copia mas antigua).
-- =============================================================================
WITH
DESDE AS (
    SELECT DEC(VARCHAR_FORMAT(CURRENT DATE - 18 MONTHS, 'YYYYMMDD'), 8, 0) AS F
    FROM SYSIBM.SYSDUMMY1
),
INICIO_ITH AS (
    SELECT MIN(TTDTE) AS F
    FROM PROLX835F.ITH
    WHERE TTDTE BETWEEN 20000101 AND 20991231
),
MOV AS (
    SELECT TPROD, TWHS, TTDTE, TTYPE, TQTY FROM PROLXUSRF.ITH251229
    WHERE TTDTE BETWEEN 20250602 AND 20250930
    UNION ALL
    SELECT TPROD, TWHS, TTDTE, TTYPE, TQTY FROM PROLXUSRF.ITH260331
    WHERE TTDTE BETWEEN 20251001 AND 20260228
    UNION ALL
    SELECT TPROD, TWHS, TTDTE, TTYPE, TQTY FROM PROLXUSRF.ITH260812
    WHERE TTDTE BETWEEN 20260301 AND 20260630
    UNION ALL
    SELECT TPROD, TWHS, TTDTE, TTYPE, TQTY FROM PROLXUSRF.ITH261128
    WHERE TTDTE >= 20260701 AND TTDTE < (SELECT F FROM INICIO_ITH)
    UNION ALL
    SELECT TPROD, TWHS, TTDTE, TTYPE, TQTY FROM PROLX835F.ITH
    WHERE TTDTE BETWEEN 20000101 AND 20991231
),
RESUMEN AS (
    SELECT
        M.TPROD,
        MIN(M.TTDTE)                                       AS PRIMER_MOV,
        MAX(M.TTDTE)                                       AS ULTIMO_MOV,
        COUNT(*)                                           AS TRANSACCIONES,
        COUNT(DISTINCT M.TWHS)                             AS ALMACENES,
        COUNT(DISTINCT INTEGER(M.TTDTE / 100))                     AS MESES_CON_MOV,
        SUM(CASE WHEN M.TQTY > 0 THEN M.TQTY ELSE 0 END)   AS CANT_ENTRADAS,
        SUM(CASE WHEN M.TQTY < 0 THEN -M.TQTY ELSE 0 END)  AS CANT_SALIDAS
    FROM MOV M
    WHERE M.TQTY <> 0
      AND M.TTDTE >= (SELECT F FROM DESDE)
    GROUP BY M.TPROD
)
SELECT
    TRIM(R.TPROD)        AS CODIGO_PRODUCTO,
    TRIM(I.IDESC)        AS DESCRIPCION,
    I.ICLAS              AS CLASE,
    I.IITYP              AS TIPO_ITEM,
    I.IUMS               AS UM_INVENTARIO,
    CASE I.IID WHEN 'IM' THEN 'ACTIVO' WHEN 'IZ' THEN 'BAJA'
               ELSE COALESCE(I.IID, 'NO ESTA EN IIM') END AS ESTADO,
    R.PRIMER_MOV,
    R.ULTIMO_MOV,
    R.TRANSACCIONES,
    R.MESES_CON_MOV,
    R.ALMACENES,
    R.CANT_ENTRADAS,
    R.CANT_SALIDAS,
    R.CANT_ENTRADAS - R.CANT_SALIDAS AS CANT_NETA
FROM RESUMEN R
LEFT JOIN PROLX835F.IIM I ON I.IPROD = R.TPROD
-- Solo materias primas (grupo del usuario): descomentar
-- WHERE I.ICLAS IN ('MA', 'MF', 'MP', 'MS', 'OM')
ORDER BY R.ULTIMO_MOV DESC, CODIGO_PRODUCTO