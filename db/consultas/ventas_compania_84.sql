-- Ventas de la compania 84 en dw.factVentas, con las descripciones de sus dimensiones.
-- Solo lineas vigentes (EsVigente = 1): las dadas de baja ya no existen en el AS400.
-- Compatible con SQL Server 2016 (PROD).

DECLARE @CodigoEmpresa DECIMAL(2,0) = 84;
DECLARE @FechaDesde    DATE = '2026-01-01';   -- fecha de factura (FechaUltimaTransaccion = ILDATE)
DECLARE @FechaHasta    DATE = '2026-12-31';

SELECT
    -- Empresa
    v.CodigoEmpresa,
    e.RazonSocial                      AS Empresa,

    -- Documento
    v.PrefijoDocumento,
    v.NumeroDocumento,
    v.AnioDocumento,
    v.TipoDocumento,
    v.NumeroLinea,
    v.NumeroOrden,
    v.NumeroDocumentoOriginal,
    v.FechaUltimaTransaccion           AS FechaFactura,
    v.FechaEnvio,
    v.ClaseOrden,
    v.TipoLinea,

    -- Cliente (el que recibe y el de facturacion)
    v.CodigoCliente,
    c.NombreCliente,
    c.EsActivo                         AS ClienteActivo,
    v.CodigoClienteFacturacion,
    cf.NombreCliente                   AS NombreClienteFacturacion,

    -- Producto
    v.CodigoProducto,
    p.Descripcion                      AS Producto,
    p.ClaseItem,

    -- Almacen
    v.Bodega,
    a.Descripcion                      AS Almacen,

    -- Terminos, ruta y vendedores
    v.CodigoTerminos,
    t.Descripcion                      AS Terminos,
    t.DiasVencimiento,
    v.Ruta,
    r.NombreRuta,
    v.Vendedor1,
    v.Vendedor3,

    -- Cantidades y montos
    v.Cantidad,
    v.UnidadMedida,
    v.CantidadUMVenta,
    v.UnidadMedidaVentaOriginal,
    v.PrecioListaBase,
    v.PrecioListaTransaccion,
    v.PrecioNetoVenta,
    v.PrecioNetoStocking,
    v.MontoExtendido,
    v.MontoIngreso,
    v.ILPCST,                          -- sin renombrar: significado no confirmado
    v.CodigoImpuesto1,
    v.MontoImpuesto1,
    v.CodigoImpuesto2,
    v.MontoImpuesto2,
    v.CodigoMoneda,
    v.TasaCambioMoneda,

    -- Otros
    v.OrdenCompraCliente,
    v.Transportista,
    v.FechaCreacion,
    v.HoraCreacion,
    v.UsuarioCreacion
FROM dw.factVentas v
LEFT JOIN dw.dimEmpresas      e  ON e.EmpresaKey  = v.EmpresaKey
LEFT JOIN dw.dimProducto      p  ON p.ProductoKey = v.ProductoKey
LEFT JOIN dw.dimAlmacen       a  ON a.AlmacenKey  = v.AlmacenKey
LEFT JOIN dw.dimCliente       c  ON c.CodigoCliente  = v.CodigoCliente
LEFT JOIN dw.dimCliente       cf ON cf.CodigoCliente = v.CodigoClienteFacturacion
LEFT JOIN dw.dimTerminosVenta t  ON t.CodigoEmpresa  = v.CodigoEmpresa
                                AND t.CodigoTerminos = v.CodigoTerminos
LEFT JOIN dw.dimRuta          r  ON r.CodigoRuta     = v.Ruta
WHERE v.CodigoEmpresa = @CodigoEmpresa
  AND v.EsVigente = 1
  AND v.FechaUltimaTransaccion BETWEEN @FechaDesde AND @FechaHasta
ORDER BY v.FechaUltimaTransaccion, v.PrefijoDocumento, v.NumeroDocumento, v.NumeroLinea;
