/*=============================================================================
  PROYECTO   : DataSalud Peru
  PASO 05    : Data Warehouse y procesos ETL
  ARCHIVO    : 01_CrearModeloDimensional.sql
  PROPOSITO  : Crear un modelo estrella Kimball.

  GRANO      : Una fila de dw.FactAtencionAnemia representa una atencion
               validada de salud.AnemiaAtencion.

  DIMENSIONES:
    - dw.DimFecha
    - dw.DimEstablecimiento
    - dw.DimPerfilDemografico
    - dw.DimDiagnostico

  PRIVACIDAD : IdPersona no se copia al Data Warehouse.
=============================================================================*/

USE DataSaludPeru_DW;
GO

SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF SCHEMA_ID(N'dw') IS NULL
    EXEC(N'CREATE SCHEMA dw AUTHORIZATION dbo;');
GO

IF SCHEMA_ID(N'etl') IS NULL
    EXEC(N'CREATE SCHEMA etl AUTHORIZATION dbo;');
GO

/*=============================================================================
  1. DIMENSION FECHA
=============================================================================*/
IF OBJECT_ID(N'dw.DimFecha', N'U') IS NULL
BEGIN
    CREATE TABLE dw.DimFecha
    (
        FechaKey           INT          NOT NULL,
        Fecha              DATE         NOT NULL,
        Dia                TINYINT      NOT NULL,
        NumeroDiaSemana    TINYINT      NOT NULL,
        NombreDia          VARCHAR(12)  NOT NULL,
        Mes                TINYINT      NOT NULL,
        NombreMes          VARCHAR(12)  NOT NULL,
        Trimestre          TINYINT      NOT NULL,
        Anio               SMALLINT     NOT NULL,
        EsFinSemana        BIT          NOT NULL,

        CONSTRAINT PK_DimFecha PRIMARY KEY CLUSTERED (FechaKey),
        CONSTRAINT UQ_DimFecha_Fecha UNIQUE (Fecha),
        CONSTRAINT CK_DimFecha_Mes CHECK (Mes BETWEEN 1 AND 12),
        CONSTRAINT CK_DimFecha_Trimestre CHECK (Trimestre BETWEEN 1 AND 4),
        CONSTRAINT CK_DimFecha_DiaSemana CHECK (NumeroDiaSemana BETWEEN 1 AND 7)
    );
END;
GO

/*=============================================================================
  2. DIMENSION ESTABLECIMIENTO
  Tipo de cambio aplicado: SCD Tipo 1 para el alcance academico. Los cambios
  corrigen el atributo vigente sin conservar versiones historicas.
=============================================================================*/
IF OBJECT_ID(N'dw.DimEstablecimiento', N'U') IS NULL
BEGIN
    CREATE TABLE dw.DimEstablecimiento
    (
        EstablecimientoKey          INT IDENTITY(1,1) NOT NULL,
        EstablecimientoIDOrigen     INT                NULL,
        CodigoUnico                 CHAR(8)            NOT NULL,
        NombreEstablecimiento       NVARCHAR(250)      NOT NULL,
        Institucion                 NVARCHAR(150)      NOT NULL,
        Categoria                   VARCHAR(20)        NULL,
        Departamento                NVARCHAR(100)      NOT NULL,
        Provincia                   NVARCHAR(100)      NOT NULL,
        Distrito                    NVARCHAR(100)      NOT NULL,
        Estado                      VARCHAR(30)        NOT NULL,
        Condicion                   NVARCHAR(100)      NOT NULL,
        Camas                       INT                NULL,
        TieneCoordenadas            BIT                NOT NULL,
        EsLaLibertad                BIT                NOT NULL,
        EsGobiernoRegionalActivo    BIT                NOT NULL,
        FechaActualizacionDW        DATETIME2(0)       NOT NULL
            CONSTRAINT DF_DimEstablecimiento_FechaActualizacion
            DEFAULT SYSDATETIME(),

        CONSTRAINT PK_DimEstablecimiento
            PRIMARY KEY CLUSTERED (EstablecimientoKey),
        CONSTRAINT CK_DimEstablecimiento_Camas
            CHECK (Camas IS NULL OR Camas >= 0)
    );

    CREATE UNIQUE INDEX UX_DimEstablecimiento_IDOrigen
        ON dw.DimEstablecimiento (EstablecimientoIDOrigen)
        WHERE EstablecimientoIDOrigen IS NOT NULL;

    CREATE INDEX IX_DimEstablecimiento_Territorio
        ON dw.DimEstablecimiento (Departamento, Provincia, Distrito)
        INCLUDE (CodigoUnico, NombreEstablecimiento, Categoria);
END;
GO

/*=============================================================================
  3. DIMENSION PERFIL DEMOGRAFICO
  No contiene IdPersona. Agrupa atributos no identificatorios necesarios para
  el analisis de edad, sexo y etapa de vida.
=============================================================================*/
IF OBJECT_ID(N'dw.DimPerfilDemografico', N'U') IS NULL
BEGIN
    CREATE TABLE dw.DimPerfilDemografico
    (
        PerfilDemograficoKey    INT IDENTITY(1,1) NOT NULL,
        Edad                    SMALLINT           NOT NULL,
        TipoEdad                CHAR(1)            NOT NULL,
        Sexo                    CHAR(1)            NOT NULL,
        EtapaVida               VARCHAR(20)        NOT NULL,
        FechaActualizacionDW    DATETIME2(0)       NOT NULL
            CONSTRAINT DF_DimPerfilDemografico_FechaActualizacion
            DEFAULT SYSDATETIME(),

        CONSTRAINT PK_DimPerfilDemografico
            PRIMARY KEY CLUSTERED (PerfilDemograficoKey),
        CONSTRAINT UQ_DimPerfilDemografico
            UNIQUE (Edad, TipoEdad, Sexo, EtapaVida),
        CONSTRAINT CK_DimPerfilDemografico_Edad
            CHECK (Edad = -1 OR Edad BETWEEN 0 AND 130),
        CONSTRAINT CK_DimPerfilDemografico_TipoEdad
            CHECK (TipoEdad IN ('A', 'M', 'D', 'N')),
        CONSTRAINT CK_DimPerfilDemografico_Sexo
            CHECK (Sexo IN ('M', 'F', 'N'))
    );
END;
GO

/*=============================================================================
  4. DIMENSION DIAGNOSTICO
=============================================================================*/
IF OBJECT_ID(N'dw.DimDiagnostico', N'U') IS NULL
BEGIN
    CREATE TABLE dw.DimDiagnostico
    (
        DiagnosticoKey              INT IDENTITY(1,1) NOT NULL,
        CodigoDiagnostico           VARCHAR(10)       NOT NULL,
        TipoDx                      CHAR(1)           NOT NULL,
        TipoDiagnosticoDescripcion  VARCHAR(30)       NOT NULL,
        GrupoDiagnostico            VARCHAR(80)       NOT NULL,
        FechaActualizacionDW        DATETIME2(0)      NOT NULL
            CONSTRAINT DF_DimDiagnostico_FechaActualizacion
            DEFAULT SYSDATETIME(),

        CONSTRAINT PK_DimDiagnostico
            PRIMARY KEY CLUSTERED (DiagnosticoKey),
        CONSTRAINT UQ_DimDiagnostico
            UNIQUE (CodigoDiagnostico, TipoDx),
        CONSTRAINT CK_DimDiagnostico_TipoDx
            CHECK (TipoDx IN ('D', 'P', 'R', 'N'))
    );
END;
GO

/*=============================================================================
  5. TABLA DE HECHOS
=============================================================================*/
IF OBJECT_ID(N'dw.FactAtencionAnemia', N'U') IS NULL
BEGIN
    CREATE TABLE dw.FactAtencionAnemia
    (
        AtencionFactKey                 BIGINT IDENTITY(1,1) NOT NULL,
        AtencionIDOrigen                BIGINT               NOT NULL,
        LoteIDOrigen                    BIGINT               NOT NULL,
        FechaKey                        INT                  NOT NULL,
        EstablecimientoKey              INT                  NOT NULL,
        PerfilDemograficoKey            INT                  NOT NULL,
        DiagnosticoKey                  INT                  NOT NULL,
        CodigoEessFuente                CHAR(8)              NOT NULL,
        CantidadAtenciones              TINYINT              NOT NULL
            CONSTRAINT DF_FactAtencion_Cantidad DEFAULT (1),
        TieneEstablecimientoVinculado   BIT                  NOT NULL,
        FechaCargaDW                    DATETIME2(0)         NOT NULL
            CONSTRAINT DF_FactAtencion_FechaCarga DEFAULT SYSDATETIME(),

        CONSTRAINT PK_FactAtencionAnemia
            PRIMARY KEY CLUSTERED (AtencionFactKey),
        CONSTRAINT UQ_FactAtencion_AtencionIDOrigen
            UNIQUE (AtencionIDOrigen),
        CONSTRAINT FK_FactAtencion_DimFecha
            FOREIGN KEY (FechaKey) REFERENCES dw.DimFecha (FechaKey),
        CONSTRAINT FK_FactAtencion_DimEstablecimiento
            FOREIGN KEY (EstablecimientoKey)
            REFERENCES dw.DimEstablecimiento (EstablecimientoKey),
        CONSTRAINT FK_FactAtencion_DimPerfilDemografico
            FOREIGN KEY (PerfilDemograficoKey)
            REFERENCES dw.DimPerfilDemografico (PerfilDemograficoKey),
        CONSTRAINT FK_FactAtencion_DimDiagnostico
            FOREIGN KEY (DiagnosticoKey)
            REFERENCES dw.DimDiagnostico (DiagnosticoKey),
        CONSTRAINT CK_FactAtencion_Cantidad
            CHECK (CantidadAtenciones = 1)
    );

    CREATE INDEX IX_FactAtencion_Fecha_Establecimiento
        ON dw.FactAtencionAnemia (FechaKey, EstablecimientoKey)
        INCLUDE (PerfilDemograficoKey, DiagnosticoKey, CantidadAtenciones);

    CREATE INDEX IX_FactAtencion_Diagnostico_Perfil
        ON dw.FactAtencionAnemia (DiagnosticoKey, PerfilDemograficoKey)
        INCLUDE (FechaKey, EstablecimientoKey, CantidadAtenciones);
END;
GO

/*=============================================================================
  6. LOG GENERAL DE EJECUCION ETL
=============================================================================*/
IF OBJECT_ID(N'etl.LogEjecucion', N'U') IS NULL
BEGIN
    CREATE TABLE etl.LogEjecucion
    (
        EjecucionID                         BIGINT IDENTITY(1,1) NOT NULL,
        Proceso                             VARCHAR(100)         NOT NULL,
        TipoCarga                           VARCHAR(20)          NOT NULL,
        Estado                              VARCHAR(20)          NOT NULL,
        FechaInicio                         DATETIME2(0)         NOT NULL,
        FechaFin                            DATETIME2(0)         NULL,
        RegistrosFuente                     BIGINT               NOT NULL DEFAULT (0),
        FechasInsertadas                    INT                  NOT NULL DEFAULT (0),
        EstablecimientosInsertados          INT                  NOT NULL DEFAULT (0),
        EstablecimientosActualizados        INT                  NOT NULL DEFAULT (0),
        PerfilesInsertados                  INT                  NOT NULL DEFAULT (0),
        DiagnosticosInsertados              INT                  NOT NULL DEFAULT (0),
        HechosInsertados                    BIGINT               NOT NULL DEFAULT (0),
        HechosOmitidos                      BIGINT               NOT NULL DEFAULT (0),
        RegistrosSinEstablecimiento         BIGINT               NOT NULL DEFAULT (0),
        NumeroError                         INT                  NULL,
        LineaError                          INT                  NULL,
        Mensaje                             NVARCHAR(2000)       NULL,

        CONSTRAINT PK_LogEjecucion PRIMARY KEY CLUSTERED (EjecucionID),
        CONSTRAINT CK_LogEjecucion_TipoCarga
            CHECK (TipoCarga IN ('COMPLETA', 'INCREMENTAL')),
        CONSTRAINT CK_LogEjecucion_Estado
            CHECK (Estado IN ('EJECUTANDO', 'COMPLETADO', 'ERROR'))
    );
END;
GO

/*=============================================================================
  7. DETALLE DE TRANSFORMACIONES
  Cada fila demuestra una etapa concreta de extraccion, transformacion, carga
  o validacion solicitada por la rubrica.
=============================================================================*/
IF OBJECT_ID(N'etl.LogDetalle', N'U') IS NULL
BEGIN
    CREATE TABLE etl.LogDetalle
    (
        LogDetalleID       BIGINT IDENTITY(1,1) NOT NULL,
        EjecucionID        BIGINT               NOT NULL,
        NumeroPaso         SMALLINT             NOT NULL,
        TipoEtapa          VARCHAR(20)          NOT NULL,
        NombreEtapa        VARCHAR(150)         NOT NULL,
        Descripcion        NVARCHAR(1000)       NOT NULL,
        RegistrosAfectados BIGINT               NULL,
        Estado             VARCHAR(20)          NOT NULL,
        FechaRegistro      DATETIME2(0)         NOT NULL
            CONSTRAINT DF_LogDetalle_Fecha DEFAULT SYSDATETIME(),

        CONSTRAINT PK_LogDetalle PRIMARY KEY CLUSTERED (LogDetalleID),
        CONSTRAINT FK_LogDetalle_LogEjecucion
            FOREIGN KEY (EjecucionID) REFERENCES etl.LogEjecucion (EjecucionID),
        CONSTRAINT CK_LogDetalle_TipoEtapa
            CHECK (TipoEtapa IN ('EXTRACCION', 'LIMPIEZA', 'NORMALIZACION',
                                 'ENRIQUECIMIENTO', 'CARGA', 'VALIDACION')),
        CONSTRAINT CK_LogDetalle_Estado
            CHECK (Estado IN ('COMPLETADO', 'ERROR'))
    );

    CREATE INDEX IX_LogDetalle_Ejecucion_Paso
        ON etl.LogDetalle (EjecucionID, NumeroPaso);
END;
GO

/*=============================================================================
  8. ERRORES DE CALIDAD DETECTADOS POR EL ETL DEL DW
=============================================================================*/
IF OBJECT_ID(N'etl.ErrorCargaDW', N'U') IS NULL
BEGIN
    CREATE TABLE etl.ErrorCargaDW
    (
        ErrorCargaID       BIGINT IDENTITY(1,1) NOT NULL,
        EjecucionID        BIGINT               NOT NULL,
        AtencionIDOrigen   BIGINT               NULL,
        CodigoError        VARCHAR(30)          NOT NULL,
        Campo              VARCHAR(100)         NULL,
        Descripcion        NVARCHAR(1000)       NOT NULL,
        FechaRegistro      DATETIME2(0)         NOT NULL
            CONSTRAINT DF_ErrorCargaDW_Fecha DEFAULT SYSDATETIME(),

        CONSTRAINT PK_ErrorCargaDW PRIMARY KEY CLUSTERED (ErrorCargaID),
        CONSTRAINT FK_ErrorCargaDW_LogEjecucion
            FOREIGN KEY (EjecucionID) REFERENCES etl.LogEjecucion (EjecucionID)
    );
END;
GO

/*=============================================================================
  9. MIEMBROS DESCONOCIDOS
  Permiten conservar hechos sin correspondencia de establecimiento sin usar
  valores NULL en las claves foraneas del modelo estrella.
=============================================================================*/
IF NOT EXISTS (SELECT 1 FROM dw.DimFecha WHERE FechaKey = 0)
BEGIN
    INSERT INTO dw.DimFecha
    (
        FechaKey, Fecha, Dia, NumeroDiaSemana, NombreDia,
        Mes, NombreMes, Trimestre, Anio, EsFinSemana
    )
    VALUES
    (0, CONVERT(DATE, '19000101', 112), 1, 1, 'DESCONOCIDO',
     1, 'DESCONOCIDO', 1, 1900, 0);
END;
GO

IF NOT EXISTS
(
    SELECT 1
    FROM dw.DimEstablecimiento
    WHERE EstablecimientoKey = -1
)
BEGIN
    SET IDENTITY_INSERT dw.DimEstablecimiento ON;

    INSERT INTO dw.DimEstablecimiento
    (
        EstablecimientoKey, EstablecimientoIDOrigen, CodigoUnico,
        NombreEstablecimiento, Institucion, Categoria, Departamento,
        Provincia, Distrito, Estado, Condicion, Camas, TieneCoordenadas,
        EsLaLibertad, EsGobiernoRegionalActivo
    )
    VALUES
    (
        -1, NULL, '00000000', N'NO VINCULADO', N'NO DETERMINADA', NULL,
        N'NO DETERMINADO', N'NO DETERMINADA', N'NO DETERMINADO',
        'NO DETERMINADO', N'NO DETERMINADA', NULL, 0, 0, 0
    );

    SET IDENTITY_INSERT dw.DimEstablecimiento OFF;
END;
GO

IF NOT EXISTS
(
    SELECT 1
    FROM dw.DimPerfilDemografico
    WHERE PerfilDemograficoKey = -1
)
BEGIN
    SET IDENTITY_INSERT dw.DimPerfilDemografico ON;

    INSERT INTO dw.DimPerfilDemografico
    (
        PerfilDemograficoKey, Edad, TipoEdad, Sexo, EtapaVida
    )
    VALUES (-1, -1, 'N', 'N', 'NO DETERMINADA');

    SET IDENTITY_INSERT dw.DimPerfilDemografico OFF;
END;
GO

IF NOT EXISTS
(
    SELECT 1
    FROM dw.DimDiagnostico
    WHERE DiagnosticoKey = -1
)
BEGIN
    SET IDENTITY_INSERT dw.DimDiagnostico ON;

    INSERT INTO dw.DimDiagnostico
    (
        DiagnosticoKey, CodigoDiagnostico, TipoDx,
        TipoDiagnosticoDescripcion, GrupoDiagnostico
    )
    VALUES (-1, 'NO_DEF', 'N', 'NO DETERMINADO', 'NO DETERMINADO');

    SET IDENTITY_INSERT dw.DimDiagnostico OFF;
END;
GO

/* Inventario verificable del modelo creado. */
SELECT
    S.name AS Esquema,
    T.name AS Tabla,
    SUM(P.rows) AS FilasIniciales
FROM sys.tables AS T
INNER JOIN sys.schemas AS S
    ON S.schema_id = T.schema_id
LEFT JOIN sys.partitions AS P
    ON P.object_id = T.object_id
   AND P.index_id IN (0, 1)
WHERE S.name IN (N'dw', N'etl')
GROUP BY S.name, T.name
ORDER BY S.name, T.name;
GO
