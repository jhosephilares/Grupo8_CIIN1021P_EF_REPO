/*==============================================================
  03_CrearTriggers.sql
  Integridad entre tablas y auditoría por conjuntos de INSERT/UPDATE/DELETE.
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
CREATE OR ALTER TRIGGER salud.trg_AnemiaAtencion_Integridad
ON salud.AnemiaAtencion
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    /*----------------------------------------------------------
      REGLA 1:
      La fila de staging debe pertenecer al mismo lote indicado
      en la atención definitiva.
    ----------------------------------------------------------*/
    IF EXISTS
    (
        SELECT 1
        FROM inserted AS I
        INNER JOIN etl.AnemiaStaging AS S
            ON S.StagingID = I.AnemiaStagingID
        WHERE S.LoteID <> I.LoteID
    )
    BEGIN
        THROW 51001,
              'El lote de la atención no coincide con el lote de su registro de staging.',
              1;
    END;

    /*----------------------------------------------------------
      REGLA 2:
      El lote relacionado debe corresponder al dataset ANEMIA.
    ----------------------------------------------------------*/
    IF EXISTS
    (
        SELECT 1
        FROM inserted AS I
        INNER JOIN etl.LoteCarga AS L
            ON L.LoteID = I.LoteID
        WHERE L.Dataset <> 'ANEMIA'
    )
    BEGIN
        THROW 51002,
              'Una atención de anemia solo puede relacionarse con un lote del dataset ANEMIA.',
              1;
    END;

    /*----------------------------------------------------------
      REGLA 3:
      Si existe una relación con IPRESS, el código almacenado
      en la atención debe coincidir con el Código Único del
      establecimiento relacionado.
    ----------------------------------------------------------*/
    IF EXISTS
    (
        SELECT 1
        FROM inserted AS I
        INNER JOIN salud.Establecimiento AS E
            ON E.EstablecimientoID = I.EstablecimientoID
        WHERE E.CodigoUnico <> I.CodigoEessFuente
    )
    BEGIN
        THROW 51003,
              'El código de establecimiento de la atención no coincide con la IPRESS relacionada.',
              1;
    END;
END;
GO

CREATE OR ALTER TRIGGER salud.trg_AnemiaAtencion_Auditoria
ON salud.AnemiaAtencion
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;

    /*==========================================================
      1. REGISTRO DE INSERCIONES
      La fila existe en inserted, pero no en deleted.
    ==========================================================*/
    INSERT INTO aud.AuditoriaAnemia
    (
        AtencionID,
        Operacion,
        DatosAnteriores,
        DatosNuevos
    )
    SELECT
        I.AtencionID,
        'INSERT',
        NULL,
        (
            SELECT
                I.AtencionID,
                I.AnemiaStagingID,
                I.LoteID,
                I.IdUbigeoFuente,
                I.IdPersona,
                I.Edad,
                I.TipoEdad,
                I.Sexo,
                I.FechaAtencion,
                I.Etapa,
                I.Diagnostico,
                I.TipoDx,
                I.CodigoEessFuente,
                I.EstablecimientoID,
                I.FechaCarga
            FOR JSON PATH, WITHOUT_ARRAY_WRAPPER
        )
    FROM inserted AS I
    LEFT JOIN deleted AS D
        ON D.AtencionID = I.AtencionID
    WHERE D.AtencionID IS NULL;

    /*==========================================================
      2. REGISTRO DE MODIFICACIONES
      La fila existe tanto en inserted como en deleted.
    ==========================================================*/
    INSERT INTO aud.AuditoriaAnemia
    (
        AtencionID,
        Operacion,
        DatosAnteriores,
        DatosNuevos
    )
    SELECT
        I.AtencionID,
        'UPDATE',
        (
            SELECT
                D.AtencionID,
                D.AnemiaStagingID,
                D.LoteID,
                D.IdUbigeoFuente,
                D.IdPersona,
                D.Edad,
                D.TipoEdad,
                D.Sexo,
                D.FechaAtencion,
                D.Etapa,
                D.Diagnostico,
                D.TipoDx,
                D.CodigoEessFuente,
                D.EstablecimientoID,
                D.FechaCarga
            FOR JSON PATH, WITHOUT_ARRAY_WRAPPER
        ),
        (
            SELECT
                I.AtencionID,
                I.AnemiaStagingID,
                I.LoteID,
                I.IdUbigeoFuente,
                I.IdPersona,
                I.Edad,
                I.TipoEdad,
                I.Sexo,
                I.FechaAtencion,
                I.Etapa,
                I.Diagnostico,
                I.TipoDx,
                I.CodigoEessFuente,
                I.EstablecimientoID,
                I.FechaCarga
            FOR JSON PATH, WITHOUT_ARRAY_WRAPPER
        )
    FROM inserted AS I
    INNER JOIN deleted AS D
        ON D.AtencionID = I.AtencionID;

    /*==========================================================
      3. REGISTRO DE ELIMINACIONES
      La fila existe en deleted, pero no en inserted.
    ==========================================================*/
    INSERT INTO aud.AuditoriaAnemia
    (
        AtencionID,
        Operacion,
        DatosAnteriores,
        DatosNuevos
    )
    SELECT
        D.AtencionID,
        'DELETE',
        (
            SELECT
                D.AtencionID,
                D.AnemiaStagingID,
                D.LoteID,
                D.IdUbigeoFuente,
                D.IdPersona,
                D.Edad,
                D.TipoEdad,
                D.Sexo,
                D.FechaAtencion,
                D.Etapa,
                D.Diagnostico,
                D.TipoDx,
                D.CodigoEessFuente,
                D.EstablecimientoID,
                D.FechaCarga
            FOR JSON PATH, WITHOUT_ARRAY_WRAPPER
        ),
        NULL
    FROM deleted AS D
    LEFT JOIN inserted AS I
        ON I.AtencionID = D.AtencionID
    WHERE I.AtencionID IS NULL;
END;
GO

EXEC sys.sp_settriggerorder
    @triggername = N'salud.trg_AnemiaAtencion_Integridad',
    @order       = N'First',
    @stmttype    = N'INSERT';
GO

EXEC sys.sp_settriggerorder
    @triggername = N'salud.trg_AnemiaAtencion_Auditoria',
    @order       = N'Last',
    @stmttype    = N'INSERT';
GO

EXEC sys.sp_settriggerorder
    @triggername = N'salud.trg_AnemiaAtencion_Integridad',
    @order       = N'First',
    @stmttype    = N'UPDATE';
GO

EXEC sys.sp_settriggerorder
    @triggername = N'salud.trg_AnemiaAtencion_Auditoria',
    @order       = N'Last',
    @stmttype    = N'UPDATE';
GO
