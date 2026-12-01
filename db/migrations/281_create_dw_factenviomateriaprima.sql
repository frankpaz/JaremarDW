-- 281: dw.factEnvioMateriaPrima -- envios de materia prima y graneles (SCD Tipo 1: una fila = estado actual
-- del envio), a partir de [int].factEnvioMateriaPrima (PROLXUSRF.ENVU0008B). Nombres de negocio.
--
-- Una fila por envio (NumeroEnvio). Incluye viajes de entrada y de salida (filtrar por ruta o proveedor).
-- No tiene fecha propia: la fecha es la del envio (dw.factEnvios por EnvioKey).
-- Llaves (LEFT JOIN, NULL si el codigo no existe; se rellenan en cada corrida si llegan despues):
--   EnvioKey     -> dw.factEnvios.NumeroEnvio (100 % en el origen)
--   ProveedorKey -> dw.dimProveedor (100 %)
--   ProductoKey  -> dw.dimProducto (~99 % de las filas con producto; ~11 % no trae producto)
--   VehiculoKey  -> dw.dimVehiculo por CodigoCamion
-- CodigoRuta / DescripcionRuta son del catalogo de rutas de transporte (ENVU0100, 8xxx), no del de
-- dw.dimRuta: quedan como codigo y descripcion.
-- Pesos tal cual del origen, con la unidad en el nombre: PesoNetoKg (siempre); PesoTaraTon y PesoBrutoTon
-- solo en ~5 % de los envios, en toneladas. NumeroBoleta es la boleta de origen tal cual (en ~28 % viene
-- 1-99, no es una boleta real) y no cruza con dw.factBasculaBufalo; la boleta de bascula se busca por
-- NumeroEnvio.
-- EnvioMateriaPrimaKey es estable: nunca se borra; lo que desaparece del AS400 queda con EsVigente = 0.
-- **Las consultas deben filtrar EsVigente = 1.**
-- Compatible con SQL Server 2016.

IF NOT EXISTS (
    SELECT 1 FROM sys.tables t JOIN sys.schemas s ON t.schema_id = s.schema_id
    WHERE s.name = 'dw' AND t.name = 'factEnvioMateriaPrima'
)
BEGIN
    CREATE TABLE dw.factEnvioMateriaPrima (
        EnvioMateriaPrimaKey  INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_dw_factEnvioMateriaPrima PRIMARY KEY,
        EnvioKey              INT            NULL,
        ProveedorKey          INT            NULL CONSTRAINT FK_dw_factEnvioMateriaPrima_ProveedorKey REFERENCES dw.dimProveedor(ProveedorKey),
        ProductoKey           INT            NULL CONSTRAINT FK_dw_factEnvioMateriaPrima_ProductoKey REFERENCES dw.dimProducto(ProductoKey),
        VehiculoKey           INT            NULL CONSTRAINT FK_dw_factEnvioMateriaPrima_VehiculoKey REFERENCES dw.dimVehiculo(VehiculoKey),
        NumeroEnvio           INT            NOT NULL,
        NumeroPlaca           NVARCHAR(10)   NULL,
        CodigoCamion          NVARCHAR(6)    NULL,
        CodigoMotorista       INT            NULL,
        NombreMotorista       NVARCHAR(50)   NULL,
        CodigoRuta            INT            NULL,
        DescripcionRuta       NVARCHAR(40)   NULL,
        NumeroOrden           INT            NULL,
        CodigoProveedor       INT            NULL,
        CodigoProducto        NVARCHAR(35)   NULL,
        NumeroBoleta          BIGINT         NULL,
        PesoTaraTon           DECIMAL(9,3)   NULL,
        PesoBrutoTon          DECIMAL(9,3)   NULL,
        PesoNetoKg            DECIMAL(9,3)   NULL,
        UsuarioGenero         NVARCHAR(10)   NULL,
        PantallaGeneracion    NVARCHAR(10)   NULL,
        NumeroCisterna        NVARCHAR(10)   NULL,
        EsVigente             BIT            NOT NULL CONSTRAINT DF_dw_factEnvioMateriaPrima_EsVigente DEFAULT (1),
        HashDiff              BINARY(32)     NOT NULL,
        FechaAlta             DATETIME2(7)   NOT NULL,
        FechaUltimoCambio     DATETIME2(7)   NULL,
        FechaCargaDw          DATETIME2(7)   NOT NULL CONSTRAINT DF_dw_factEnvioMateriaPrima_FechaCargaDw DEFAULT (SYSDATETIME()),
        RunId                 INT            NULL,
        CONSTRAINT UQ_dw_factEnvioMateriaPrima_NumeroEnvio UNIQUE (NumeroEnvio)
    );
    CREATE INDEX IX_dw_factEnvioMateriaPrima_EnvioKey ON dw.factEnvioMateriaPrima (EnvioKey);
END
GO
