-- 277: dw.factEnvioManifiesto -- puente Gold envio <-> manifiesto (consolidacion), a partir de
-- [int].factEnvioManifiesto (PROLXUSRF.ENVU0012).
--
-- Una fila por envio x consolidacion (muchos a muchos). Solo la relacion: la compania, la fecha y el
-- peso se toman de dw.factManifiestos (por NumeroConsolidacion) o de dw.factEnvios (por EnvioKey).
--   EnvioKey            -> dw.factEnvios (NULL si el envio todavia no esta; se rellena en cada corrida)
--   NumeroConsolidacion -> dw.factManifiestos.NumeroConsolidacion. No hay llave sustituta porque
--                          ManifiestoKey cambia en cada reemplazo de la ventana de manifiestos.
-- Solo ~1/3 de las consolidaciones de UNDIS002 tiene envio (las companias 94/95/63 y las rutas
-- GT/SA/SL/SP casi nunca); los manifiestos sin envio no estan aqui.
-- EnvioManifiestoKey es estable: el MERGE nunca borra; las relaciones que desaparecen del AS400 quedan
-- con EsVigente = 0. **Las consultas deben filtrar EsVigente = 1.**
-- Compatible con SQL Server 2016.

IF NOT EXISTS (
    SELECT 1 FROM sys.tables t JOIN sys.schemas s ON t.schema_id = s.schema_id
    WHERE s.name = 'dw' AND t.name = 'factEnvioManifiesto'
)
BEGIN
    CREATE TABLE dw.factEnvioManifiesto (
        EnvioManifiestoKey   INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_dw_factEnvioManifiesto PRIMARY KEY,
        EnvioKey             INT            NULL,
        NumeroEnvio          INT            NOT NULL,
        NumeroConsolidacion  INT            NOT NULL,
        EsVigente            BIT            NOT NULL CONSTRAINT DF_dw_factEnvioManifiesto_EsVigente DEFAULT (1),
        FechaAlta            DATETIME2(7)   NOT NULL,
        FechaUltimoCambio    DATETIME2(7)   NULL,
        FechaCargaDw         DATETIME2(7)   NOT NULL CONSTRAINT DF_dw_factEnvioManifiesto_FechaCargaDw DEFAULT (SYSDATETIME()),
        RunId                INT            NULL,
        CONSTRAINT UQ_dw_factEnvioManifiesto_Relacion UNIQUE (NumeroEnvio, NumeroConsolidacion)
    );
    CREATE INDEX IX_dw_factEnvioManifiesto_NumeroConsolidacion ON dw.factEnvioManifiesto (NumeroConsolidacion) INCLUDE (NumeroEnvio, EnvioKey, EsVigente);
    CREATE INDEX IX_dw_factEnvioManifiesto_EnvioKey ON dw.factEnvioManifiesto (EnvioKey);
END
GO
