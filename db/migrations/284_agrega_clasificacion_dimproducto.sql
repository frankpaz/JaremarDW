-- 284: columnas de clasificacion en dimProducto (stg, [int] y dw). ProductoKey no cambia.
-- OJO al desplegar: actualizar primero el codigo del servidor (git pull) y despues migrar. El extract
-- anterior recrea stg.dimProducto sin IITYP/IDSCE y el SP de la 285 fallaria.

IF OBJECT_ID('stg.dimProducto') IS NOT NULL AND COL_LENGTH('stg.dimProducto', 'IITYP') IS NULL
    ALTER TABLE stg.dimProducto ADD IITYP NVARCHAR(1) NULL;
GO
IF OBJECT_ID('stg.dimProducto') IS NOT NULL AND COL_LENGTH('stg.dimProducto', 'IDSCE') IS NULL
    ALTER TABLE stg.dimProducto ADD IDSCE NVARCHAR(50) NULL;
GO
IF COL_LENGTH('int.dimProducto', 'IITYP') IS NULL
    ALTER TABLE [int].dimProducto ADD
        IITYP                NVARCHAR(1)  NULL,
        IDSCE                NVARCHAR(50) NULL,
        DescripcionTipoItem  NVARCHAR(50) NULL,
        FamiliaRepuesto      NVARCHAR(50) NULL,
        FuenteFamilia        NVARCHAR(10) NULL,
        AreaEquipo           NVARCHAR(50) NULL;
GO
IF COL_LENGTH('dw.dimProducto', 'TipoItem') IS NULL
    ALTER TABLE dw.dimProducto ADD
        TipoItem             NVARCHAR(1)  NULL,
        DescripcionTipoItem  NVARCHAR(50) NULL,
        FamiliaRepuesto      NVARCHAR(50) NULL,
        FuenteFamilia        NVARCHAR(10) NULL,
        EquipoReferencia     NVARCHAR(50) NULL,
        AreaEquipo           NVARCHAR(50) NULL;
GO
