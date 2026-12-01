IF NOT EXISTS (
    SELECT 1 FROM sys.tables t JOIN sys.schemas s ON t.schema_id = s.schema_id
    WHERE s.name = 'stg' AND t.name = 'factEnvioManifiesto'
)
BEGIN
    CREATE TABLE stg.factEnvioManifiesto (
    [ENVENV] DECIMAL(8,0) NULL,
    [ENCONS] DECIMAL(6,0) NULL,
    [FechaCargaStg] DATETIME2(7) NOT NULL CONSTRAINT DF_factEnvioManifiesto_FechaCargaStg DEFAULT (SYSDATETIME()),
    [RunId] INT NULL
    );
END
