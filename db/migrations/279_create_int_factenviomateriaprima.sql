-- 279: [int].factEnvioMateriaPrima -- version Silver de stg.factEnvioMateriaPrima (PROLXUSRF.ENVU0008B,
-- "Detalle de pesos por bascula segun envio": envios de materia prima y graneles con su proveedor,
-- producto, boleta de origen y peso).
--
-- Grano: una fila por envio (ENVIOC, unica en el origen; discovery 2026-12-01). Incluye viajes de
-- entrada (ej. EL RAMA NICARAGUA - BUFALO) y de salida (ej. SAN ALEJO - TEGUCIGALPA, exportaciones).
-- El origen no tiene fecha propia ni de modificacion (ENFECG/ENFECGM siempre 0): la fecha es la del
-- envio (dw.factEnvios). Se cargan las 17 columnas con datos; las 15 vacias (fechas, campos libres
-- ENNUM/ENVAL/ENCAR y los de modificacion) no.
-- Pesos tal cual del origen: ENPESN en kg; ENPEST/ENPESB (solo ~5 % de las filas) en toneladas.
-- ENVU0008 (sin B) no se carga: 6 filas de 2024, todas tambien en la B.
--
-- Carga por MERGE con HashDiff (ver 280): nunca se borra; lo que desaparece del AS400 queda con
-- EsVigente = 0.
-- Compatible con SQL Server 2016.

IF NOT EXISTS (
    SELECT 1 FROM sys.tables t JOIN sys.schemas s ON t.schema_id = s.schema_id
    WHERE s.name = 'int' AND t.name = 'factEnvioMateriaPrima'
)
BEGIN
    CREATE TABLE [int].factEnvioMateriaPrima (
        [ENVIOC]          INT            NOT NULL,
        [ENVPLA]          NVARCHAR(10)   NULL,
        [ECMCARR]         NVARCHAR(6)    NULL,
        [ENUMOT]          INT            NULL,
        [ENMOTO]          NVARCHAR(50)   NULL,
        [ENRUTA]          INT            NULL,
        [ENDESR]          NVARCHAR(40)   NULL,
        [ENORDEN]         INT            NULL,
        [ENPROV]          INT            NULL,
        [ENPROD]          NVARCHAR(35)   NULL,
        [ENTIKE]          BIGINT         NULL,
        [ENPEST]          DECIMAL(9,3)   NULL,
        [ENPESB]          DECIMAL(9,3)   NULL,
        [ENPESN]          DECIMAL(9,3)   NULL,
        [ENUSER]          NVARCHAR(10)   NULL,
        [ENWRKS]          NVARCHAR(10)   NULL,
        [ECISTER]         NVARCHAR(10)   NULL,
        EsVigente         BIT            NOT NULL CONSTRAINT DF_Int_factEnvioMateriaPrima_EsVigente DEFAULT (1),
        HashDiff          BINARY(32)     NOT NULL,
        FechaAlta         DATETIME2(7)   NOT NULL CONSTRAINT DF_Int_factEnvioMateriaPrima_FechaAlta DEFAULT (SYSDATETIME()),
        FechaUltimoCambio DATETIME2(7)   NULL,
        FechaCargaInt     DATETIME2(7)   NOT NULL CONSTRAINT DF_Int_factEnvioMateriaPrima_FechaCargaInt DEFAULT (SYSDATETIME()),
        RunId             INT            NULL,
        CONSTRAINT PK_Int_factEnvioMateriaPrima PRIMARY KEY (ENVIOC)
    );
    CREATE INDEX IX_Int_factEnvioMateriaPrima_FechaCargaInt ON [int].factEnvioMateriaPrima (FechaCargaInt);
END
GO
