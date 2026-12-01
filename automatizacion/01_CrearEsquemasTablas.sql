/*==============================================================
  01_CrearEsquemasTablas.sql
  Crear tablas, restricciones, índices de soporte y vistas de carga.
  Base de entrega: DataSaludPeru. Instalación limpia; no sobrescribir una base existente.
  SSMS: activar Consulta > Modo SQLCMD. Ejecutar un archivo a la vez.
  :ON ERROR EXIT impide continuar con los siguientes GO si algo falla.
  Paquete de entrega: obtener evidencias reales al ejecutar en SQL Server.
==============================================================*/
:ON ERROR EXIT
USE [DataSaludPeru];
GO
IF NOT EXISTS
(
    SELECT 1 FROM sys.extended_properties
    WHERE class=0 AND name=N'DataSaludPaquete'
      AND CONVERT(NVARCHAR(100),value)=N'Entrega-20260918'
)
    THROW 55002, 'Esta base no corresponde a la instalación de entrega. No se modificó.', 1;
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;
GO
/* Instalación limpia: si existe algún esquema, detenerse; no ocultar diferencias. */
IF SCHEMA_ID(N'etl') IS NOT NULL OR SCHEMA_ID(N'salud') IS NOT NULL
   OR SCHEMA_ID(N'aud') IS NOT NULL
    THROW 55001, 'Los esquemas ya existen. Este archivo es de instalación inicial.', 1;
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC(N'CREATE SCHEMA etl AUTHORIZATION dbo');
    EXEC(N'CREATE SCHEMA salud AUTHORIZATION dbo');
    EXEC(N'CREATE SCHEMA aud AUTHORIZATION dbo');
/* etl.LoteCarga: recepción y trazabilidad */
CREATE TABLE etl.LoteCarga
(
    LoteID BIGINT IDENTITY(1,1) NOT NULL,

    Dataset VARCHAR(20) NOT NULL,
    NombreArchivo NVARCHAR(260) NOT NULL,
    HashArchivo VARBINARY(32) NULL,

    FechaInicio DATETIME2(0) NOT NULL
        CONSTRAINT DF_LoteCarga_FechaInicio
        DEFAULT SYSDATETIME(),

    FechaFin DATETIME2(0) NULL,

    Estado VARCHAR(25) NOT NULL
        CONSTRAINT DF_LoteCarga_Estado
        DEFAULT ('INICIADO'),

    RegistrosRecibidos INT NOT NULL
        CONSTRAINT DF_LoteCarga_Recibidos
        DEFAULT (0),

    RegistrosAceptados INT NOT NULL
        CONSTRAINT DF_LoteCarga_Aceptados
        DEFAULT (0),

    RegistrosRechazados INT NOT NULL
        CONSTRAINT DF_LoteCarga_Rechazados
        DEFAULT (0),

    RegistrosObservados INT NOT NULL
        CONSTRAINT DF_LoteCarga_Observados
        DEFAULT (0),

    UsuarioCarga SYSNAME NOT NULL
        CONSTRAINT DF_LoteCarga_Usuario
        DEFAULT SUSER_SNAME(),

    Mensaje NVARCHAR(1000) NULL,

    CONSTRAINT PK_LoteCarga
        PRIMARY KEY (LoteID),

    CONSTRAINT CK_LoteCarga_Dataset
        CHECK (Dataset IN ('ANEMIA', 'IPRESS')),

    CONSTRAINT CK_LoteCarga_Estado
        CHECK
        (
            Estado IN
            (
                'INICIADO',
                'CARGADO',
                'PROCESANDO',
                'COMPLETADO',
                'CON OBSERVACIONES',
                'FALLIDO'
            )
        ),

    CONSTRAINT CK_LoteCarga_Contadores
        CHECK
        (
            RegistrosRecibidos >= 0
            AND RegistrosAceptados >= 0
            AND RegistrosRechazados >= 0
            AND RegistrosObservados >= 0
            AND RegistrosAceptados <= RegistrosRecibidos
            AND RegistrosRechazados <= RegistrosRecibidos
            AND RegistrosObservados <= RegistrosRecibidos
        ),

    CONSTRAINT CK_LoteCarga_Fechas
        CHECK
        (
            FechaFin IS NULL
            OR FechaFin >= FechaInicio
        )
);

/* etl.AnemiaStaging: recepción y trazabilidad */
CREATE TABLE etl.AnemiaStaging
(
    StagingID BIGINT IDENTITY(1,1) NOT NULL,
    LoteID BIGINT NOT NULL,
    NumeroFila INT NOT NULL,

    id_ubigeo      NVARCHAR(100) NULL,
    id_persona     NVARCHAR(100) NULL,
    Edad           NVARCHAR(100) NULL,
    Tipo_edad      NVARCHAR(100) NULL,
    Sexo           NVARCHAR(100) NULL,
    Fecha_atencion NVARCHAR(100) NULL,
    Etapa          NVARCHAR(100) NULL,
    Diagnostico    NVARCHAR(100) NULL,
    Tipo_Dx        NVARCHAR(100) NULL,
    id_eess        NVARCHAR(100) NULL,

    EstadoValidacion VARCHAR(15) NOT NULL
        CONSTRAINT DF_AnemiaStaging_Estado
        DEFAULT ('PENDIENTE'),

    TieneObservaciones BIT NOT NULL
        CONSTRAINT DF_AnemiaStaging_Observaciones
        DEFAULT (0),

    HashRegistro VARBINARY(32) NULL,

    FechaRecepcion DATETIME2(0) NOT NULL
        CONSTRAINT DF_AnemiaStaging_FechaRecepcion
        DEFAULT SYSDATETIME(),

    FechaValidacion DATETIME2(0) NULL,

    CONSTRAINT PK_AnemiaStaging
        PRIMARY KEY (StagingID),

    CONSTRAINT FK_AnemiaStaging_LoteCarga
        FOREIGN KEY (LoteID)
        REFERENCES etl.LoteCarga (LoteID),

    CONSTRAINT UQ_AnemiaStaging_LoteFila
        UNIQUE (LoteID, NumeroFila),

    CONSTRAINT CK_AnemiaStaging_NumeroFila
        CHECK (NumeroFila > 0),

    CONSTRAINT CK_AnemiaStaging_Estado
        CHECK
        (
            EstadoValidacion IN
            (
                'PENDIENTE',
                'VALIDANDO',
                'ACEPTADO',
                'RECHAZADO'
            )
        )
);

/* etl.ErrorAnemia: recepción y trazabilidad */
CREATE TABLE etl.ErrorAnemia
(
    ErrorID BIGINT IDENTITY(1,1) NOT NULL,
    StagingID BIGINT NOT NULL,

    TipoHallazgo VARCHAR(15) NOT NULL,
    CodigoHallazgo VARCHAR(20) NOT NULL,
    Campo SYSNAME NULL,

    ValorOriginal NVARCHAR(4000) NULL,
    Descripcion NVARCHAR(500) NOT NULL,

    FechaRegistro DATETIME2(0) NOT NULL
        CONSTRAINT DF_ErrorAnemia_Fecha
        DEFAULT SYSDATETIME(),

    CONSTRAINT PK_ErrorAnemia
        PRIMARY KEY (ErrorID),

    CONSTRAINT FK_ErrorAnemia_Staging
        FOREIGN KEY (StagingID)
        REFERENCES etl.AnemiaStaging (StagingID),

    CONSTRAINT CK_ErrorAnemia_Tipo
        CHECK
        (
            TipoHallazgo IN ('ERROR', 'ADVERTENCIA')
        )
);

/* etl.IpressStaging: recepción y trazabilidad */
CREATE TABLE etl.IpressStaging
(
    IpressStagingID BIGINT IDENTITY(1,1) NOT NULL,
    LoteID BIGINT NOT NULL,
    NumeroFila INT NOT NULL,

    Institucion NVARCHAR(100) NULL,
    CodigoUnico NVARCHAR(100) NULL,
    NombreEstablecimiento NVARCHAR(200) NULL,
    Clasificacion NVARCHAR(200) NULL,
    Tipo NVARCHAR(100) NULL,
    Departamento NVARCHAR(100) NULL,
    Provincia NVARCHAR(100) NULL,
    Distrito NVARCHAR(100) NULL,
    Ubigeo NVARCHAR(100) NULL,
    Direccion NVARCHAR(500) NULL,

    CodigoDisa NVARCHAR(100) NULL,
    CodigoRed NVARCHAR(100) NULL,
    CodigoMicrorred NVARCHAR(100) NULL,
    Disa NVARCHAR(100) NULL,
    Red NVARCHAR(200) NULL,
    Microrred NVARCHAR(200) NULL,
    CodigoUE NVARCHAR(100) NULL,
    UnidadEjecutora NVARCHAR(200) NULL,

    Categoria NVARCHAR(100) NULL,
    Telefono NVARCHAR(100) NULL,
    TipoDocumentoCategorizacion NVARCHAR(100) NULL,
    NumeroDocumentoCategorizacion NVARCHAR(100) NULL,
    Horario NVARCHAR(200) NULL,
    InicioActividad NVARCHAR(100) NULL,
    DirectorResponsable NVARCHAR(200) NULL,

    Estado NVARCHAR(100) NULL,
    Situacion NVARCHAR(100) NULL,
    Condicion NVARCHAR(100) NULL,
    Inspeccion NVARCHAR(100) NULL,

    Norte NVARCHAR(100) NULL,
    Este NVARCHAR(100) NULL,
    Cota NVARCHAR(100) NULL,
    Camas NVARCHAR(100) NULL,

    EstadoValidacion VARCHAR(15) NOT NULL
        CONSTRAINT DF_IpressStaging_Estado
        DEFAULT ('PENDIENTE'),

    TieneObservaciones BIT NOT NULL
        CONSTRAINT DF_IpressStaging_Observaciones
        DEFAULT (0),

    HashRegistro VARBINARY(32) NULL,

    FechaRecepcion DATETIME2(0) NOT NULL
        CONSTRAINT DF_IpressStaging_FechaRecepcion
        DEFAULT SYSDATETIME(),

    FechaValidacion DATETIME2(0) NULL,

    CONSTRAINT PK_IpressStaging
        PRIMARY KEY (IpressStagingID),

    CONSTRAINT FK_IpressStaging_LoteCarga
        FOREIGN KEY (LoteID)
        REFERENCES etl.LoteCarga (LoteID),

    CONSTRAINT UQ_IpressStaging_LoteFila
        UNIQUE (LoteID, NumeroFila),

    CONSTRAINT CK_IpressStaging_NumeroFila
        CHECK (NumeroFila > 0),

    CONSTRAINT CK_IpressStaging_Estado
        CHECK
        (
            EstadoValidacion IN
            (
                'PENDIENTE',
                'VALIDANDO',
                'ACEPTADO',
                'RECHAZADO'
            )
        )
);

/* etl.ErrorIpress: recepción y trazabilidad */
CREATE TABLE etl.ErrorIpress
(
    ErrorIpressID      BIGINT IDENTITY(1,1) NOT NULL,
    IPRESSStagingID    BIGINT NOT NULL,
    TipoHallazgo       VARCHAR(11) NOT NULL,
    CodigoHallazgo     VARCHAR(20) NOT NULL,
    Campo              SYSNAME NULL,
    ValorOriginal      NVARCHAR(4000) NULL,
    Descripcion        NVARCHAR(500) NOT NULL,
    FechaRegistro      DATETIME2(0) NOT NULL
        CONSTRAINT DF_ErrorIpress_FechaRegistro
        DEFAULT SYSDATETIME(),

    CONSTRAINT PK_ErrorIpress
        PRIMARY KEY CLUSTERED (ErrorIpressID),

    CONSTRAINT FK_ErrorIpress_IpressStaging
        FOREIGN KEY (IPRESSStagingID)
        REFERENCES etl.IpressStaging (IPRESSStagingID),

    CONSTRAINT CK_ErrorIpress_TipoHallazgo
        CHECK (TipoHallazgo IN ('ERROR', 'ADVERTENCIA')),

    CONSTRAINT UQ_ErrorIpress_Hallazgo
        UNIQUE (IPRESSStagingID, CodigoHallazgo, Campo)
);

/* salud.Establecimiento: datos publicados */
CREATE TABLE salud.Establecimiento
(
    EstablecimientoID                   INT IDENTITY(1,1) NOT NULL,
    CodigoUnico                         CHAR(8) NOT NULL,

    Institucion                         NVARCHAR(150) NOT NULL,
    NombreEstablecimiento               NVARCHAR(250) NOT NULL,
    Clasificacion                       NVARCHAR(150) NULL,
    TipoEstablecimiento                 NVARCHAR(150) NULL,

    Departamento                        NVARCHAR(100) NOT NULL,
    Provincia                           NVARCHAR(100) NOT NULL,
    Distrito                            NVARCHAR(100) NOT NULL,
    Ubigeo                              CHAR(6) NOT NULL,
    Direccion                           NVARCHAR(300) NULL,

    CodigoDisa                          VARCHAR(10) NULL,
    CodigoRed                           VARCHAR(10) NULL,
    CodigoMicrored                      VARCHAR(10) NULL,
    Disa                                NVARCHAR(150) NULL,
    Red                                 NVARCHAR(150) NULL,
    Microred                            NVARCHAR(150) NULL,

    CodigoUnidadEjecutora               VARCHAR(10) NULL,
    UnidadEjecutora                     NVARCHAR(200) NULL,

    Categoria                           VARCHAR(20) NULL,
    Telefono                            NVARCHAR(100) NULL,
    TipoDocumentoCategorizacion         NVARCHAR(100) NULL,
    NumeroDocumentoCategorizacion       NVARCHAR(100) NULL,
    Horario                             NVARCHAR(500) NULL,
    FechaInicioActividad                DATE NULL,
    DirectorResponsable                 NVARCHAR(250) NULL,

    Estado                              VARCHAR(30) NOT NULL,
    Situacion                           NVARCHAR(100) NULL,
    Condicion                           NVARCHAR(100) NOT NULL,
    Inspeccion                          NVARCHAR(100) NULL,

    Longitud                            DECIMAL(9,6) NULL,
    Latitud                             DECIMAL(9,6) NULL,
    Cota                                DECIMAL(10,2) NULL,
    Camas                               INT NULL,
    TieneConflictoCoordenadas           BIT NOT NULL
        CONSTRAINT DF_Establecimiento_ConflictoCoordenadas
        DEFAULT (0),

    LoteID                              BIGINT NOT NULL,
    IPRESSStagingID                     BIGINT NOT NULL,
    FechaCarga                          DATETIME2(0) NOT NULL
        CONSTRAINT DF_Establecimiento_FechaCarga
        DEFAULT SYSDATETIME(),

    CONSTRAINT PK_Establecimiento
        PRIMARY KEY CLUSTERED (EstablecimientoID),

    CONSTRAINT UQ_Establecimiento_CodigoUnico
        UNIQUE (CodigoUnico),

    CONSTRAINT UQ_Establecimiento_IPRESSStaging
        UNIQUE (IPRESSStagingID),

    CONSTRAINT FK_Establecimiento_LoteCarga
        FOREIGN KEY (LoteID)
        REFERENCES etl.LoteCarga (LoteID),

    CONSTRAINT FK_Establecimiento_IPRESSStaging
        FOREIGN KEY (IPRESSStagingID)
        REFERENCES etl.IpressStaging (IPRESSStagingID),

    CONSTRAINT CK_Establecimiento_CodigoUnico
        CHECK
        (
            LEN(CodigoUnico) = 8
            AND CodigoUnico NOT LIKE '%[^0-9]%'
        ),

    CONSTRAINT CK_Establecimiento_Ubigeo
        CHECK
        (
            LEN(Ubigeo) = 6
            AND Ubigeo NOT LIKE '%[^0-9]%'
        ),

    CONSTRAINT CK_Establecimiento_CoordenadasCompletas
        CHECK
        (
            (Longitud IS NULL AND Latitud IS NULL)
            OR
            (Longitud IS NOT NULL AND Latitud IS NOT NULL)
        ),

    CONSTRAINT CK_Establecimiento_Longitud
        CHECK
        (
            Longitud IS NULL
            OR Longitud BETWEEN -82.000000 AND -68.000000
        ),

    CONSTRAINT CK_Establecimiento_Latitud
        CHECK
        (
            Latitud IS NULL
            OR Latitud BETWEEN -19.000000 AND 1.000000
        ),

    CONSTRAINT CK_Establecimiento_Camas
        CHECK (Camas IS NULL OR Camas >= 0),

    CONSTRAINT CK_Establecimiento_FechaInicio
        CHECK
        (
            FechaInicioActividad IS NULL
            OR FechaInicioActividad >= '18000101'
        )
);

/* salud.AnemiaAtencion: datos publicados */
CREATE TABLE salud.AnemiaAtencion
(
    AtencionID              BIGINT IDENTITY(1,1) NOT NULL,
    AnemiaStagingID         BIGINT NOT NULL,
    LoteID                  BIGINT NOT NULL,

    IdUbigeoFuente          INT NULL,
    IdPersona               INT NOT NULL,
    Edad                    TINYINT NOT NULL,
    TipoEdad                CHAR(1) NOT NULL,
    Sexo                    CHAR(1) NOT NULL,
    FechaAtencion           DATE NOT NULL,
    Etapa                   VARCHAR(10) NOT NULL,
    Diagnostico             VARCHAR(10) NOT NULL,
    TipoDx                  CHAR(1) NOT NULL,

    CodigoEessFuente        CHAR(8) NOT NULL,
    EstablecimientoID       INT NULL,

    FechaCarga              DATETIME2(0) NOT NULL
        CONSTRAINT DF_AnemiaAtencion_FechaCarga
        DEFAULT SYSDATETIME(),

    CONSTRAINT PK_AnemiaAtencion
        PRIMARY KEY CLUSTERED (AtencionID),

    CONSTRAINT UQ_AnemiaAtencion_Staging
        UNIQUE (AnemiaStagingID),

    CONSTRAINT FK_AnemiaAtencion_AnemiaStaging
        FOREIGN KEY (AnemiaStagingID)
        REFERENCES etl.AnemiaStaging (StagingID),

    CONSTRAINT FK_AnemiaAtencion_LoteCarga
        FOREIGN KEY (LoteID)
        REFERENCES etl.LoteCarga (LoteID),

    CONSTRAINT FK_AnemiaAtencion_Establecimiento
        FOREIGN KEY (EstablecimientoID)
        REFERENCES salud.Establecimiento (EstablecimientoID),

    CONSTRAINT CK_AnemiaAtencion_IdUbigeo
        CHECK
        (
            IdUbigeoFuente IS NULL
            OR IdUbigeoFuente > 0
        ),

    CONSTRAINT CK_AnemiaAtencion_IdPersona
        CHECK (IdPersona > 0),

    CONSTRAINT CK_AnemiaAtencion_Edad
        CHECK (Edad BETWEEN 0 AND 130),

    CONSTRAINT CK_AnemiaAtencion_TipoEdad
        CHECK (TipoEdad IN ('A', 'M', 'D')),

    CONSTRAINT CK_AnemiaAtencion_Sexo
        CHECK (Sexo IN ('M', 'F')),

    CONSTRAINT CK_AnemiaAtencion_TipoDx
        CHECK (TipoDx IN ('D', 'P', 'R')),

    CONSTRAINT CK_AnemiaAtencion_CodigoEess
        CHECK
        (
            LEN(CodigoEessFuente) = 8
            AND CodigoEessFuente NOT LIKE '%[^0-9]%'
        )
);

/* aud.AuditoriaAnemia: historial de cambios */
CREATE TABLE aud.AuditoriaAnemia
(
    AuditoriaID        BIGINT IDENTITY(1,1) NOT NULL,
    AtencionID         BIGINT NOT NULL,
    Operacion          VARCHAR(10) NOT NULL,

    FechaEvento        DATETIME2(0) NOT NULL
        CONSTRAINT DF_AuditoriaAnemia_FechaEvento
        DEFAULT SYSDATETIME(),

    UsuarioBaseDatos   SYSNAME NOT NULL
        CONSTRAINT DF_AuditoriaAnemia_Usuario
        DEFAULT USER_NAME(),

    LoginOriginal      SYSNAME NOT NULL
        CONSTRAINT DF_AuditoriaAnemia_LoginOriginal
        DEFAULT ORIGINAL_LOGIN(),

    EquipoOrigen       NVARCHAR(128) NULL
        CONSTRAINT DF_AuditoriaAnemia_Equipo
        DEFAULT HOST_NAME(),

    AplicacionOrigen   NVARCHAR(128) NULL
        CONSTRAINT DF_AuditoriaAnemia_Aplicacion
        DEFAULT APP_NAME(),

    DatosAnteriores    NVARCHAR(MAX) NULL,
    DatosNuevos        NVARCHAR(MAX) NULL,

    CONSTRAINT PK_AuditoriaAnemia
        PRIMARY KEY CLUSTERED (AuditoriaID),

    CONSTRAINT CK_AuditoriaAnemia_AtencionID
        CHECK (AtencionID > 0),

    CONSTRAINT CK_AuditoriaAnemia_Operacion
        CHECK (Operacion IN ('INSERT', 'UPDATE', 'DELETE')),

    CONSTRAINT CK_AuditoriaAnemia_JSONAnterior
        CHECK
        (
            DatosAnteriores IS NULL
            OR ISJSON(DatosAnteriores) = 1
        ),

    CONSTRAINT CK_AuditoriaAnemia_JSONNuevo
        CHECK
        (
            DatosNuevos IS NULL
            OR ISJSON(DatosNuevos) = 1
        ),

    CONSTRAINT CK_AuditoriaAnemia_Coherencia
        CHECK
        (
            (
                Operacion = 'INSERT'
                AND DatosAnteriores IS NULL
                AND DatosNuevos IS NOT NULL
            )
            OR
            (
                Operacion = 'UPDATE'
                AND DatosAnteriores IS NOT NULL
                AND DatosNuevos IS NOT NULL
            )
            OR
            (
                Operacion = 'DELETE'
                AND DatosAnteriores IS NOT NULL
                AND DatosNuevos IS NULL
            )
        )
);

/* etl.AnemiaFuente: recepción y trazabilidad */
CREATE TABLE etl.AnemiaFuente
(
    FuenteID           BIGINT IDENTITY(1,1) NOT NULL,

    id_ubigeo          NVARCHAR(100) NULL,
    id_persona         NVARCHAR(100) NULL,
    Edad               NVARCHAR(100) NULL,
    Tipo_edad          NVARCHAR(100) NULL,
    Sexo               NVARCHAR(100) NULL,
    Fecha_atencion     NVARCHAR(100) NULL,
    Etapa              NVARCHAR(100) NULL,
    Diagnostico        NVARCHAR(100) NULL,
    Tipo_Dx            NVARCHAR(100) NULL,
    id_eess            NVARCHAR(100) NULL,

    FechaImportacion   DATETIME2(0) NOT NULL
        CONSTRAINT DF_AnemiaFuente_FechaImportacion
        DEFAULT SYSDATETIME(),

    CONSTRAINT PK_AnemiaFuente
        PRIMARY KEY CLUSTERED (FuenteID)
);

/* etl.IpressFuente: recepción y trazabilidad */
CREATE TABLE etl.IpressFuente
(
    IpressFuenteID BIGINT IDENTITY(1,1) NOT NULL
        CONSTRAINT PK_IpressFuente PRIMARY KEY,
    Institucion                        NVARCHAR(100) NULL,
    CodigoUnico                        NVARCHAR(100) NULL,
    NombreEstablecimiento              NVARCHAR(200) NULL,
    Clasificacion                      NVARCHAR(200) NULL,
    Tipo                               NVARCHAR(100) NULL,
    Departamento                       NVARCHAR(100) NULL,
    Provincia                          NVARCHAR(100) NULL,
    Distrito                           NVARCHAR(100) NULL,
    Ubigeo                             NVARCHAR(100) NULL,
    Direccion                          NVARCHAR(500) NULL,

    CodigoDisa                         NVARCHAR(100) NULL,
    CodigoRed                          NVARCHAR(100) NULL,
    CodigoMicrorred                    NVARCHAR(100) NULL,
    Disa                               NVARCHAR(100) NULL,
    Red                                NVARCHAR(200) NULL,
    Microrred                          NVARCHAR(200) NULL,
    CodigoUE                           NVARCHAR(100) NULL,
    UnidadEjecutora                    NVARCHAR(200) NULL,

    Categoria                          NVARCHAR(100) NULL,
    Telefono                           NVARCHAR(100) NULL,
    TipoDocumentoCategorizacion        NVARCHAR(100) NULL,
    NumeroDocumentoCategorizacion      NVARCHAR(100) NULL,
    Horario                            NVARCHAR(200) NULL,
    InicioActividad                    NVARCHAR(100) NULL,
    DirectorResponsable                NVARCHAR(200) NULL,

    Estado                             NVARCHAR(100) NULL,
    Situacion                          NVARCHAR(100) NULL,
    Condicion                          NVARCHAR(100) NULL,
    Inspeccion                         NVARCHAR(100) NULL,

    Norte                              NVARCHAR(100) NULL,
    Este                               NVARCHAR(100) NULL,
    Cota                               NVARCHAR(100) NULL,
    Camas                              NVARCHAR(100) NULL
);

CREATE INDEX IX_AnemiaStaging_LoteEstado
ON etl.AnemiaStaging
(
    LoteID,
    EstadoValidacion
)
INCLUDE
(
    StagingID,
    NumeroFila
);

CREATE UNIQUE INDEX UX_ErrorAnemia_RegistroHallazgo
ON etl.ErrorAnemia
(
    StagingID,
    CodigoHallazgo,
    Campo
);

CREATE INDEX IX_ErrorAnemia_StagingTipo
ON etl.ErrorAnemia
(
    StagingID,
    TipoHallazgo
)
INCLUDE
(
    CodigoHallazgo,
    Campo,
    Descripcion
);

CREATE INDEX IX_IpressStaging_LoteEstado
ON etl.IpressStaging
(
    LoteID,
    EstadoValidacion
)
INCLUDE
(
    IpressStagingID,
    NumeroFila,
    CodigoUnico
);

CREATE INDEX IX_ErrorIpress_Staging_Tipo
ON etl.ErrorIpress
(
    IPRESSStagingID,
    TipoHallazgo
)
INCLUDE
(
    CodigoHallazgo,
    Campo,
    FechaRegistro
);

CREATE INDEX IX_Establecimiento_Ubicacion_Estado
ON salud.Establecimiento
(
    Departamento,
    Provincia,
    Distrito,
    Estado
)
INCLUDE
(
    CodigoUnico,
    NombreEstablecimiento,
    Ubigeo,
    Condicion,
    Categoria
);

CREATE INDEX IX_Establecimiento_Ubigeo
ON salud.Establecimiento (Ubigeo)
INCLUDE
(
    CodigoUnico,
    NombreEstablecimiento,
    Departamento,
    Provincia,
    Distrito
);

CREATE INDEX IX_AuditoriaAnemia_Atencion_Fecha
ON aud.AuditoriaAnemia
(
    AtencionID,
    FechaEvento DESC
)
INCLUDE
(
    Operacion,
    UsuarioBaseDatos,
    LoginOriginal
);

CREATE INDEX IX_AuditoriaAnemia_Operacion_Fecha
ON aud.AuditoriaAnemia
(
    Operacion,
    FechaEvento DESC
)
INCLUDE
(
    AtencionID,
    UsuarioBaseDatos
);

/* Marcador técnico sin datos personales para demostrar el diferencial. */
CREATE TABLE dbo.ControlPruebaRespaldo
(
    PruebaID UNIQUEIDENTIFIER NOT NULL PRIMARY KEY,
    FechaRegistro DATETIME2(0) NOT NULL DEFAULT SYSDATETIME(),
    Descripcion NVARCHAR(200) NOT NULL
);

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
GO
CREATE OR ALTER VIEW etl.vw_AnemiaFuenteCarga
AS
    SELECT
        id_ubigeo,
        id_persona,
        Edad,
        Tipo_edad,
        Sexo,
        Fecha_atencion,
        Etapa,
        Diagnostico,
        Tipo_Dx,
        id_eess
    FROM etl.AnemiaFuente;
GO

/* Vista de carga: exactamente las 33 columnas del CSV, sin IDENTITY. */
CREATE OR ALTER VIEW etl.vw_IpressFuenteCarga
AS
SELECT Institucion,
       CodigoUnico,
       NombreEstablecimiento,
       Clasificacion,
       Tipo,
       Departamento,
       Provincia,
       Distrito,
       Ubigeo,
       Direccion,
       CodigoDisa,
       CodigoRed,
       CodigoMicrorred,
       Disa,
       Red,
       Microrred,
       CodigoUE,
       UnidadEjecutora,
       Categoria,
       Telefono,
       TipoDocumentoCategorizacion,
       NumeroDocumentoCategorizacion,
       Horario,
       InicioActividad,
       DirectorResponsable,
       Estado,
       Situacion,
       Condicion,
       Inspeccion,
       Norte,
       Este,
       Cota,
       Camas
FROM etl.IpressFuente;
GO
SELECT SCHEMA_NAME(schema_id) AS Esquema, name AS Tabla FROM sys.tables ORDER BY Esquema, Tabla;
GO
