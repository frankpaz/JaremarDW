-- 283: tablas de referencia para clasificar dimProducto (tipo de item, familia de repuesto y area).
-- LX no tiene catalogo de familias de repuestos: la familia sale de reglas LIKE sobre la
-- descripcion y lo revisado por mantenimiento (ref.ProductoFamiliaRevisada) siempre manda.
-- Las reglas son datos: se corrigen con INSERT/UPDATE/DELETE y la siguiente carga las aplica.
-- Compatible con SQL Server 2016.

IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = 'ref')
    EXEC('CREATE SCHEMA ref');
GO

-- Tipos de PROLX835F.ZPA (PKEY = 'ITEMTYP' + tipo); alli vienen cortados a 12 caracteres.
IF OBJECT_ID('ref.TipoItem') IS NULL
BEGIN
    CREATE TABLE ref.TipoItem (
        TipoItem     NVARCHAR(1)  NOT NULL CONSTRAINT PK_ref_TipoItem PRIMARY KEY,
        Descripcion  NVARCHAR(50) NOT NULL
    );
    INSERT INTO ref.TipoItem (TipoItem, Descripcion) VALUES
        ('A', N'Repuestos de seguridad'),
        ('B', N'Suministros de seguridad'),
        ('D', N'Promociones'),
        ('E', N'Empaque'),
        ('F', N'Producto terminado de terceros'),
        ('J', N'Servicios'),
        ('M', N'Materia prima'),
        ('N', N'Otras materias primas'),
        ('P', N'Producto en proceso'),
        ('R', N'Repuestos industriales'),
        ('S', N'Otros suministros'),
        ('T', N'Producto terminado'),
        ('U', N'Repuestos y materiales usados'),
        ('0', N'Phantom'),
        ('3', N'Surtido'),
        ('4', N'Kit'),
        ('5', N'Lista de planificacion'),
        ('6', N'No inventariable');
END
GO

-- Gana la regla de menor Orden. Familia NULL = coincide pero se deja sin clasificar.
-- ClaseItem NULL = cualquier clase. La descripcion se compara sin comillas y con un espacio al final.
IF OBJECT_ID('ref.ReglaFamiliaRepuesto') IS NULL
BEGIN
    CREATE TABLE ref.ReglaFamiliaRepuesto (
        ReglaId    INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_ref_ReglaFamiliaRepuesto PRIMARY KEY,
        Orden      INT           NOT NULL,
        ClaseItem  NVARCHAR(4)   NULL,
        Patron     NVARCHAR(100) NOT NULL,
        Familia    NVARCHAR(50)  NULL
    );
    INSERT INTO ref.ReglaFamiliaRepuesto (Orden, ClaseItem, Patron, Familia) VALUES
        (10, 'RN', N'%', N'Llantas y rines'),
        (11, NULL, N'%CABLE DE ACERO%', NULL),
        (12, NULL, N'%ENCENDIDO%', N'Electrico y control'),
        (20, NULL, N'%BALIN%', N'Rodamientos y chumaceras'),
        (20, NULL, N'%RODAMIENT%', N'Rodamientos y chumaceras'),
        (20, NULL, N'%CHUMACER%', N'Rodamientos y chumaceras'),
        (20, NULL, N'%CHUAMAC%', N'Rodamientos y chumaceras'),
        (20, NULL, N'%CHUMAC%', N'Rodamientos y chumaceras'),
        (20, NULL, N'%COJINET%', N'Rodamientos y chumaceras'),
        (20, NULL, N'%BEARING%', N'Rodamientos y chumaceras'),
        (20, NULL, N'%MANGUITO%', N'Rodamientos y chumaceras'),
        (30, NULL, N'SELLO%', N'Sellos, retenedores y empaques'),
        (30, NULL, N'SEAL%', N'Sellos, retenedores y empaques'),
        (30, NULL, N'%RETENED%', N'Sellos, retenedores y empaques'),
        (30, NULL, N'RETEN%', N'Sellos, retenedores y empaques'),
        (30, NULL, N'%O-RING%', N'Sellos, retenedores y empaques'),
        (30, NULL, N'%ORING%', N'Sellos, retenedores y empaques'),
        (30, NULL, N'%D-RING%', N'Sellos, retenedores y empaques'),
        (30, NULL, N'%EMPAQ%', N'Sellos, retenedores y empaques'),
        (30, NULL, N'%GASKET%', N'Sellos, retenedores y empaques'),
        (30, NULL, N'%JUNTA%', N'Sellos, retenedores y empaques'),
        (30, NULL, N'%GUARNICION%', N'Sellos, retenedores y empaques'),
        (30, NULL, N'ANILLO%', N'Sellos, retenedores y empaques'),
        (30, NULL, N'RING%', N'Sellos, retenedores y empaques'),
        (40, NULL, N'BANDA%', N'Bandas, cadenas y transmision'),
        (40, NULL, N'CORREA%', N'Bandas, cadenas y transmision'),
        (40, NULL, N'%CADENA%', N'Bandas, cadenas y transmision'),
        (40, NULL, N'%POLEA%', N'Bandas, cadenas y transmision'),
        (40, NULL, N'%SPROCKET%', N'Bandas, cadenas y transmision'),
        (40, NULL, N'%CATARINA%', N'Bandas, cadenas y transmision'),
        (40, NULL, N'%PI_ON%', N'Bandas, cadenas y transmision'),
        (40, NULL, N'%ENGRANAJ%', N'Bandas, cadenas y transmision'),
        (40, NULL, N'%ENGRANE%', N'Bandas, cadenas y transmision'),
        (40, NULL, N'%REDUCTOR%', N'Bandas, cadenas y transmision'),
        (40, NULL, N'%ACOPLE%', N'Bandas, cadenas y transmision'),
        (40, NULL, N'%CARDAN%', N'Bandas, cadenas y transmision'),
        (40, NULL, N'CRUZ%', N'Bandas, cadenas y transmision'),
        (40, NULL, N'EJE%', N'Bandas, cadenas y transmision'),
        (40, NULL, N'%SHAFT%', N'Bandas, cadenas y transmision'),
        (40, NULL, N'BUJE%', N'Bandas, cadenas y transmision'),
        (40, NULL, N'%BUSHING%', N'Bandas, cadenas y transmision'),
        (40, NULL, N'%MANZANA%', N'Bandas, cadenas y transmision'),
        (50, NULL, N'%FILTRO%', N'Filtros y mallas'),
        (50, NULL, N'FILT%', N'Filtros y mallas'),
        (50, NULL, N'%CARTUCHO%', N'Filtros y mallas'),
        (50, NULL, N'%MALLA%', N'Filtros y mallas'),
        (50, NULL, N'%NYTAL%', N'Filtros y mallas'),
        (50, NULL, N'TELA%', N'Filtros y mallas'),
        (50, NULL, N'%FILTER%', N'Filtros y mallas'),
        (60, NULL, N'%V[AÁ]LV%', N'Valvulas y trampas'),
        (60, NULL, N'%TRAMPA%', N'Valvulas y trampas'),
        (60, NULL, N'%SELENOID%', N'Valvulas y trampas'),
        (60, NULL, N'%SOLENOID%', N'Valvulas y trampas'),
        (70, NULL, N'%BOMBA%', N'Bombas y compresores'),
        (70, NULL, N'%IMPULSOR%', N'Bombas y compresores'),
        (70, NULL, N'%PUMP%', N'Bombas y compresores'),
        (70, NULL, N'%COMPRESOR%', N'Bombas y compresores'),
        (80, NULL, N'%CONTACTOR%', N'Electrico y control'),
        (80, NULL, N'%FUSIBLE%', N'Electrico y control'),
        (80, NULL, N'%BREAKER%', N'Electrico y control'),
        (80, NULL, N'%RELE[^A-Z0-9]%', N'Electrico y control'),
        (80, NULL, N'%RELAY%', N'Electrico y control'),
        (80, NULL, N'%GUARDAMOTOR%', N'Electrico y control'),
        (80, NULL, N'%INTERRUPTOR%', N'Electrico y control'),
        (80, NULL, N'%BOBINA%', N'Electrico y control'),
        (80, NULL, N'%VARIADOR%', N'Electrico y control'),
        (80, NULL, N'%MODULO%', N'Electrico y control'),
        (80, NULL, N'%TARJETA%', N'Electrico y control'),
        (80, NULL, N'%TRANSFORMADOR%', N'Electrico y control'),
        (80, NULL, N'%CAPACITOR%', N'Electrico y control'),
        (80, NULL, N'%CABLE%', N'Electrico y control'),
        (80, NULL, N'%CONECTOR%', N'Electrico y control'),
        (80, NULL, N'%TERMINAL%', N'Electrico y control'),
        (80, NULL, N'%BATERIA%', N'Electrico y control'),
        (80, NULL, N'%ALTERNADOR%', N'Electrico y control'),
        (80, NULL, N'%ELECTRODO%', N'Electrico y control'),
        (80, NULL, N'%BULBO%', N'Electrico y control'),
        (80, NULL, N'%LAMPARA%', N'Electrico y control'),
        (80, NULL, N'%FOCO%', N'Electrico y control'),
        (80, NULL, N'%SWITCH%', N'Electrico y control'),
        (80, NULL, N'%PLC[^A-Z0-9]%', N'Electrico y control'),
        (80, NULL, N'%RESISTENCIA%', N'Electrico y control'),
        (80, NULL, N'%FUENTE%', N'Electrico y control'),
        (90, NULL, N'%SENSOR%', N'Instrumentacion y sensores'),
        (90, NULL, N'%MANOMETRO%', N'Instrumentacion y sensores'),
        (90, NULL, N'%TERMOMETRO%', N'Instrumentacion y sensores'),
        (90, NULL, N'%TERMOSTATO%', N'Instrumentacion y sensores'),
        (90, NULL, N'%TRANSMISOR%', N'Instrumentacion y sensores'),
        (90, NULL, N'%TERMOCUPLA%', N'Instrumentacion y sensores'),
        (90, NULL, N'%TERMOPAR%', N'Instrumentacion y sensores'),
        (90, NULL, N'%REGULADOR%', N'Instrumentacion y sensores'),
        (90, NULL, N'%INDICADOR%', N'Instrumentacion y sensores'),
        (90, NULL, N'%CONTROLADOR%', N'Instrumentacion y sensores'),
        (90, NULL, N'%PRESOSTATO%', N'Instrumentacion y sensores'),
        (90, NULL, N'%MEDIDOR%', N'Instrumentacion y sensores'),
        (100, NULL, N'MOTOR%', N'Motores y motorreductores'),
        (100, NULL, N'%MOTORRED%', N'Motores y motorreductores'),
        (100, NULL, N'%MOTOREDUC%', N'Motores y motorreductores'),
        (110, NULL, N'%MANGUER%', N'Tuberia, mangueras y conexiones'),
        (110, NULL, N'%TUBO%', N'Tuberia, mangueras y conexiones'),
        (110, NULL, N'%TUBER%', N'Tuberia, mangueras y conexiones'),
        (110, NULL, N'%BRIDA%', N'Tuberia, mangueras y conexiones'),
        (110, NULL, N'%CODO%', N'Tuberia, mangueras y conexiones'),
        (110, NULL, N'%UNION%', N'Tuberia, mangueras y conexiones'),
        (110, NULL, N'%ADAPTADOR%', N'Tuberia, mangueras y conexiones'),
        (110, NULL, N'%ABRAZADER%', N'Tuberia, mangueras y conexiones'),
        (110, NULL, N'%NIPLE%', N'Tuberia, mangueras y conexiones'),
        (110, NULL, N'%TAPON%', N'Tuberia, mangueras y conexiones'),
        (110, NULL, N'%BOQUILLA%', N'Tuberia, mangueras y conexiones'),
        (110, NULL, N'TEE%', N'Tuberia, mangueras y conexiones'),
        (120, NULL, N'%TORNILL%', N'Tornilleria y sujecion'),
        (120, NULL, N'%TUERCA%', N'Tornilleria y sujecion'),
        (120, NULL, N'%ARANDELA%', N'Tornilleria y sujecion'),
        (120, NULL, N'%ESPARRAG%', N'Tornilleria y sujecion'),
        (120, NULL, N'%PERNO%', N'Tornilleria y sujecion'),
        (120, NULL, N'%PASADOR%', N'Tornilleria y sujecion'),
        (120, NULL, N'%GRAPA%', N'Tornilleria y sujecion'),
        (120, NULL, N'PIN[^A-Z0-9]%', N'Tornilleria y sujecion'),
        (120, NULL, N'%SCREW%', N'Tornilleria y sujecion'),
        (120, NULL, N'%WASHER%', N'Tornilleria y sujecion'),
        (120, NULL, N'NUT%', N'Tornilleria y sujecion'),
        (120, NULL, N'%RESORTE%', N'Tornilleria y sujecion'),
        (120, NULL, N'%SPRING%', N'Tornilleria y sujecion'),
        (120, NULL, N'%PRISIONER%', N'Tornilleria y sujecion'),
        (130, NULL, N'%CILINDRO%', N'Neumatica e hidraulica'),
        (130, NULL, N'%PISTON%', N'Neumatica e hidraulica'),
        (130, NULL, N'%ACTUADOR%', N'Neumatica e hidraulica'),
        (130, NULL, N'%NEUMATIC%', N'Neumatica e hidraulica'),
        (140, NULL, N'%LLANTA%', N'Llantas y rines'),
        (140, NULL, N'RIN[^A-Z0-9]%', N'Llantas y rines'),
        (140, NULL, N'%CAMARA%', N'Llantas y rines'),
        (140, NULL, N'%PROTECTOR P/LL%', N'Llantas y rines'),
        (150, NULL, N'%CUCHILL%', N'Corte'),
        (150, NULL, N'%NAVAJA%', N'Corte'),
        (150, NULL, N'%KNIFE%', N'Corte');
END
GO

-- Familia confirmada por mantenimiento (db/etl/dimProducto/familias_repuestos.py --cargar).
IF OBJECT_ID('ref.ProductoFamiliaRevisada') IS NULL
    CREATE TABLE ref.ProductoFamiliaRevisada (
        CodigoProducto  NVARCHAR(70)  NOT NULL CONSTRAINT PK_ref_ProductoFamiliaRevisada PRIMARY KEY,
        Familia         NVARCHAR(50)  NOT NULL,
        ArchivoOrigen   NVARCHAR(260) NOT NULL,
        FechaCarga      DATETIME2(7)  NOT NULL CONSTRAINT DF_ref_ProductoFamiliaRevisada_FechaCarga DEFAULT (SYSDATETIME())
    );
GO

-- Area segun la clase que tenia el repuesto en BPCS (nombres de PROLXUSRF.IICLXBPCS, CORIGEN = 'BP').
-- Solo las clases que dicen donde se usa; RR, RM, RS... son genericas y no estan.
IF OBJECT_ID('ref.AreaClaseBpcs') IS NULL
BEGIN
    CREATE TABLE ref.AreaClaseBpcs (
        ClaseBpcs  NVARCHAR(2)  NOT NULL CONSTRAINT PK_ref_AreaClaseBpcs PRIMARY KEY,
        Area       NVARCHAR(50) NOT NULL
    );
    INSERT INTO ref.AreaClaseBpcs (ClaseBpcs, Area) VALUES
        ('SR', N'Rastras y camiones'),
        ('SM', N'Rastras y camiones'),
        ('ST', N'Tractores'),
        ('SG', N'Generacion de energia'),
        ('RY', N'Refineria'),
        ('SL', N'Lowboy y patroles'),
        ('SP', N'Prensas'),
        ('SK', N'Planta PKO'),
        ('SC', N'Clarificadores'),
        ('SV', N'Vehiculo liviano'),
        ('SB', N'Vagones'),
        ('SF', N'Recepcion de fruta'),
        ('SD', N'Desfrutacion'),
        ('SE', N'Esterilizadores'),
        ('SS', N'Chapeadoras'),
        ('SA', N'Sistema de agua');
END
GO

-- Clase anterior por producto (db/etl/dimProducto/cargar_clase_bpcs.py; BPCS ya no cambia).
IF OBJECT_ID('ref.ProductoClaseBpcs') IS NULL
    CREATE TABLE ref.ProductoClaseBpcs (
        CodigoProducto  NVARCHAR(70) NOT NULL CONSTRAINT PK_ref_ProductoClaseBpcs PRIMARY KEY,
        ClaseBpcs       NVARCHAR(2)  NOT NULL,
        FechaCarga      DATETIME2(7) NOT NULL CONSTRAINT DF_ref_ProductoClaseBpcs_FechaCarga DEFAULT (SYSDATETIME())
    );
GO
