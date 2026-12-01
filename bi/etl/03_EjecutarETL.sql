/*=============================================================================
  PROYECTO   : DataSalud Peru
  PASO 05    : Data Warehouse y procesos ETL
  ARCHIVO    : 03_EjecutarETL.sql
  PROPOSITO  : Ejecutar la primera carga completa y mostrar su evidencia.

  IMPORTANTE : Ejecutar despues de 00, 01 y 02.
=============================================================================*/

USE DataSaludPeru_DW;
GO

SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

/* Validacion previa de las fuentes. */
SELECT
    DB_NAME() AS BaseDestino,
    DB_ID(N'DataSaludPeru') AS BaseFuenteID,
    OBJECT_ID(N'DataSaludPeru.salud.AnemiaAtencion', N'U') AS TablaAtencionID,
    OBJECT_ID(N'DataSaludPeru.salud.Establecimiento', N'U') AS TablaEstablecimientoID;
GO

/* Primera ejecucion: carga completa y reproducible. */
EXEC etl.usp_CargarDataWarehouse
    @RecargaCompleta = 1;
GO

/* Resumen dimensional posterior a la carga. */
SELECT 'dw.DimFecha' AS Objeto, COUNT_BIG(*) AS Cantidad
FROM dw.DimFecha
UNION ALL
SELECT 'dw.DimEstablecimiento', COUNT_BIG(*)
FROM dw.DimEstablecimiento
UNION ALL
SELECT 'dw.DimPerfilDemografico', COUNT_BIG(*)
FROM dw.DimPerfilDemografico
UNION ALL
SELECT 'dw.DimDiagnostico', COUNT_BIG(*)
FROM dw.DimDiagnostico
UNION ALL
SELECT 'dw.FactAtencionAnemia', COUNT_BIG(*)
FROM dw.FactAtencionAnemia;
GO

/* Ultima ejecucion registrada. */
DECLARE @UltimaEjecucionID BIGINT =
(
    SELECT MAX(EjecucionID)
    FROM etl.LogEjecucion
);

SELECT *
FROM etl.LogEjecucion
WHERE EjecucionID = @UltimaEjecucionID;

SELECT
    NumeroPaso,
    TipoEtapa,
    NombreEtapa,
    RegistrosAfectados,
    Estado,
    Descripcion
FROM etl.LogDetalle
WHERE EjecucionID = @UltimaEjecucionID
ORDER BY NumeroPaso, LogDetalleID;
GO

/*
  PRUEBA INCREMENTAL OPCIONAL
  Descomentar solo despues de capturar la primera carga. Debe completar sin
  duplicar hechos y mostrar HechosInsertados = 0.
  */
EXEC etl.usp_CargarDataWarehouse
    @RecargaCompleta = 0;
GO

