-- 275: [int].factEnvioManifiesto -- puente envio <-> manifiesto (consolidacion), version Silver de
-- stg.factEnvioManifiesto (PROLXUSRF.ENVU0012).
--
-- Grano: una fila por envio x consolidacion. Llave ENVENV + ENCONS (unica en el origen, discovery
-- 2026-12-01); la relacion es muchos a muchos (un envio lleva hasta 9 consolidaciones y una
-- consolidacion sale en hasta 13 envios). ENCONS = UNDIS002.D02CON = dw.factManifiestos.NumeroConsolidacion.
--
-- Solo se guarda la relacion (decision del usuario): ENVCIA, ENVFEC, ENVPES, ENVVAF y ENVNOE no se
-- cargan porque vienen en 0 en ~20-40 % de las filas y son datos de la consolidacion repetidos en cada
-- envio; la compania, la fecha y el peso se toman del manifiesto o del envio.
--
-- Nunca se borra (ver 276): lo que desaparece del AS400 queda con EsVigente = 0. ENVU0012 se purga (sus
-- respaldos al 2023-06 tienen 110 k relaciones de 2017-2020 que ya no estan), asi que [int] es la unica
-- copia de lo que se vaya purgando.
-- Compatible con SQL Server 2016.

IF NOT EXISTS (
    SELECT 1 FROM sys.tables t JOIN sys.schemas s ON t.schema_id = s.schema_id
    WHERE s.name = 'int' AND t.name = 'factEnvioManifiesto'
)
BEGIN
    CREATE TABLE [int].factEnvioManifiesto (
        [ENVENV]          INT            NOT NULL,
        [ENCONS]          INT            NOT NULL,
        EsVigente         BIT            NOT NULL CONSTRAINT DF_Int_factEnvioManifiesto_EsVigente DEFAULT (1),
        FechaAlta         DATETIME2(7)   NOT NULL CONSTRAINT DF_Int_factEnvioManifiesto_FechaAlta DEFAULT (SYSDATETIME()),
        FechaUltimoCambio DATETIME2(7)   NULL,
        FechaCargaInt     DATETIME2(7)   NOT NULL CONSTRAINT DF_Int_factEnvioManifiesto_FechaCargaInt DEFAULT (SYSDATETIME()),
        RunId             INT            NULL,
        CONSTRAINT PK_Int_factEnvioManifiesto PRIMARY KEY (ENVENV, ENCONS)
    );
    CREATE INDEX IX_Int_factEnvioManifiesto_FechaCargaInt ON [int].factEnvioManifiesto (FechaCargaInt);
END
GO
