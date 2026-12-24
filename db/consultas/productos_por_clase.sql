-- Productos por clase, en forma encabezado / detalle.
-- La clase del producto es dw.dimProducto.ClaseItem, cruzada con
-- dw.dimClasesProducto.CodigoClase.
--
-- Encabezado: un renglon por grupo de la operacion, con su participacion (%),
--             las clases que lo forman y la cantidad de productos.
-- Detalle:    debajo de cada encabezado, los productos de esas clases, con
--             TipoProducto (PRODUCTO TERMINADO / MATERIA PRIMA / INSUMO).
--
-- Reglas de TipoProducto (en este orden):
--   INSUMO:        ClaseItem que empieza con 'R' (suministros: repuestos,
--                  lubricantes, agroquimicos, fertilizantes, limpieza...). Con la
--                  clase tomada de ClaseItem no caen en los grupos de la lista;
--                  la regla queda por si se agregan clases R*.
--   MATERIA PRIMA: por la descripcion: aceites crudos (palma, coquito/PKO, soya,
--                  almendra), sebo desproteinizado, aceite para concentrado o para
--                  jabon, bases (manteca, harina) y harina a granel; ademas
--                  ClaseItem 'PP' (producto en proceso).
--   PRODUCTO TERMINADO: el resto (incluye RBD, oleinas, estearinas y los
--                  servicios de maquila, que se venden).
--
-- Participacion definida por el usuario. "Aceites Industriales" (5.9 %) es el
-- grupo 35+37+38+39; Jabon Max Poder = clase 50 completa (Jabones de lavar).
-- Al final va el grupo "Materias Primas" (clases MA, MF, MP, MS, OM), sin
-- participacion: todos sus productos son TipoProducto = MATERIA PRIMA.
-- Compatible con SQL Server 2016 (sin TRIM ni STRING_AGG).

WITH Participacion AS (
    SELECT CodigoClase, GrupoOperacion, ParticipacionOperacion, OrdenImportancia
    FROM (VALUES
        ('30', N'Aceite Domestico',         CAST(20.7 AS DECIMAL(5,1)), 1),
        ('50', N'Jabon Max Poder',          19.4, 2),
        ('40', N'Harina de Trigo',          10.0, 3),
        ('10', N'Manteca Liquida',           9.6, 4),
        ('07', N'Manteca Bulk Industrial',   7.7, 5),
        ('35', N'Aceites Industriales',      5.9, 6),
        ('37', N'Aceites Industriales',      5.9, 6),
        ('38', N'Aceites Industriales',      5.9, 6),
        ('39', N'Aceites Industriales',      5.9, 6),
        ('01', N'Manteca Domestica',         5.5, 7),
        ('20', N'Margarina Domestica',       4.0, 8),
        ('80', N'Pasta de Tomate',           3.1, 9),
        -- Materias primas: sin participacion definida (NULL)
        ('MA', N'Materias Primas',          NULL, 10),
        ('MF', N'Materias Primas',          NULL, 10),
        ('MP', N'Materias Primas',          NULL, 10),
        ('MS', N'Materias Primas',          NULL, 10),
        ('OM', N'Materias Primas',          NULL, 10)
    ) AS v (CodigoClase, GrupoOperacion, ParticipacionOperacion, OrdenImportancia)
),
Productos AS (
    SELECT
        pa.OrdenImportancia,
        pa.GrupoOperacion,
        pa.ParticipacionOperacion,
        pa.CodigoClase,
        c.DescripcionClase,
        p.CodigoProducto,
        p.Descripcion,
        p.UMAlmacen,
        p.EsVigente,
        CASE
            WHEN p.ClaseItem LIKE 'R%' THEN 'INSUMO'
            WHEN LTRIM(RTRIM(p.ClaseItem)) IN ('MA', 'MF', 'MP', 'MS', 'OM', 'PP')
              OR p.Descripcion LIKE 'ACEITE CRUDO%'
              OR p.Descripcion LIKE 'CRUDE PALM OIL%'
              OR p.Descripcion LIKE 'PALM KERNEL OIL%'
              OR p.Descripcion LIKE 'ACEITE DE ALMENDRA%'
              OR p.Descripcion LIKE 'SEBO DESPROTEINIZADO%'
              OR p.Descripcion LIKE '%P/CONCENTRADO%'
              OR p.Descripcion LIKE '%PARA JABON%'
              OR p.Descripcion LIKE 'BASE %'
              OR p.Descripcion LIKE 'HARINA A GRANEL%' THEN 'MATERIA PRIMA'
            ELSE 'PRODUCTO TERMINADO'
        END                                   AS TipoProducto
    FROM dw.dimProducto AS p
    JOIN Participacion AS pa
      ON pa.CodigoClase = LTRIM(RTRIM(p.ClaseItem))
    LEFT JOIN dw.dimClasesProducto AS c
      ON LTRIM(RTRIM(c.CodigoClase)) = pa.CodigoClase
    -- WHERE p.EsVigente = 1               -- descomentar para solo vigentes
)

-- Encabezados
SELECT
    g.OrdenImportancia,
    0                                         AS OrdenFila,
    'ENCABEZADO'                              AS TipoFila,
    g.GrupoOperacion,
    g.ParticipacionOperacion,
    STUFF((SELECT ', ' + pa.CodigoClase
           FROM Participacion AS pa
           WHERE pa.GrupoOperacion = g.GrupoOperacion
           ORDER BY pa.CodigoClase
           FOR XML PATH('')), 1, 2, '')       AS Clases,
    (SELECT COUNT(*) FROM Productos AS pr
     WHERE pr.GrupoOperacion = g.GrupoOperacion) AS CantidadProductos,
    (SELECT COUNT(*) FROM Productos AS pr
     WHERE pr.GrupoOperacion = g.GrupoOperacion
       AND pr.TipoProducto = 'PRODUCTO TERMINADO') AS ProductosTerminados,
    (SELECT COUNT(*) FROM Productos AS pr
     WHERE pr.GrupoOperacion = g.GrupoOperacion
       AND pr.TipoProducto = 'MATERIA PRIMA') AS MateriasPrimas,
    (SELECT COUNT(*) FROM Productos AS pr
     WHERE pr.GrupoOperacion = g.GrupoOperacion
       AND pr.TipoProducto = 'INSUMO')    AS Insumos,
    CAST(NULL AS NVARCHAR(4))                 AS Clase,
    CAST(NULL AS NVARCHAR(30))                AS DescripcionClase,
    CAST(NULL AS NVARCHAR(70))                AS CodigoProducto,
    CAST(NULL AS NVARCHAR(100))               AS DescripcionProducto,
    CAST(NULL AS VARCHAR(18))                 AS TipoProducto,
    CAST(NULL AS NVARCHAR(4))                 AS UMAlmacen,
    CAST(NULL AS BIT)                         AS EsVigente
FROM (SELECT DISTINCT OrdenImportancia, GrupoOperacion, ParticipacionOperacion
      FROM Participacion) AS g

UNION ALL

-- Detalle
SELECT
    pr.OrdenImportancia,
    1,
    'DETALLE',
    NULL,
    NULL,
    NULL,
    NULL,
    NULL,
    NULL,
    NULL,
    pr.CodigoClase,
    pr.DescripcionClase,
    pr.CodigoProducto,
    pr.Descripcion,
    pr.TipoProducto,
    pr.UMAlmacen,
    pr.EsVigente
FROM Productos AS pr

ORDER BY OrdenImportancia, OrdenFila, Clase, CodigoProducto;
