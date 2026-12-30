-- BIOP: tarifa y bono SUR para la ruta 033150 (NACAOME VALLE), copiados de la 033600
-- (NACAOME VALLE *DETALLE): son el mismo destino. Se puede correr mas de una vez.
SET XACT_ABORT ON;
BEGIN TRANSACTION;

INSERT INTO dbo.TarifaProveedor
    (CodProveedor, Proveedor, CodRuta, Ruta, TipoVehiculo, TipoFlota, TipoTarifa, Moneda, CostoKg, CostoTm, CostoViaje,
     Estado, CreadoPor, ModificadoPor, FechaCreacion, FechaModificacion, FechaInicio, FechaFin)
SELECT S.CodProveedor, S.Proveedor, '033150', 'NACAOME VALLE', S.TipoVehiculo, S.TipoFlota, S.TipoTarifa, S.Moneda,
       S.CostoKg, S.CostoTm, S.CostoViaje, S.Estado, 'fsanchez', 'fsanchez',
       CONVERT(char(8), GETDATE(), 112), CONVERT(char(8), GETDATE(), 112), S.FechaInicio, S.FechaFin
FROM dbo.TarifaProveedor AS S
WHERE S.CodRuta = '033600' AND S.TipoTarifa = 'SUR'
  AND NOT EXISTS (SELECT 1 FROM dbo.TarifaProveedor AS X
                  WHERE X.CodProveedor = S.CodProveedor AND X.CodRuta = '033150' AND X.TipoVehiculo = S.TipoVehiculo
                    AND X.TipoTarifa = 'SUR' AND X.FechaInicio <= S.FechaFin AND X.FechaFin >= S.FechaInicio);

INSERT INTO dbo.TarifaProveedorBono
    (CodProveedor, Proveedor, CodRuta, Ruta, TipoVehiculo, TipoFlota, TipoBono, Moneda, Porcentaje, Valor,
     Estado, CreadoPor, ModificadoPor, FechaCreacion, FechaModificacion, FechaInicio, FechaFin, TipoTarifa)
SELECT S.CodProveedor, S.Proveedor, '033150', 'NACAOME VALLE', S.TipoVehiculo, S.TipoFlota, S.TipoBono, S.Moneda,
       S.Porcentaje, S.Valor, S.Estado, 'fsanchez', 'fsanchez',
       CONVERT(char(8), GETDATE(), 112), CONVERT(char(8), GETDATE(), 112), S.FechaInicio, S.FechaFin, S.TipoTarifa
FROM dbo.TarifaProveedorBono AS S
WHERE S.CodRuta = '033600' AND S.TipoTarifa = 'SUR'
  AND NOT EXISTS (SELECT 1 FROM dbo.TarifaProveedorBono AS X
                  WHERE X.CodProveedor = S.CodProveedor AND X.CodRuta = '033150' AND X.TipoVehiculo = S.TipoVehiculo
                    AND X.TipoBono = S.TipoBono AND X.TipoTarifa = 'SUR'
                    AND X.FechaInicio <= S.FechaFin AND X.FechaFin >= S.FechaInicio);

COMMIT TRANSACTION;
