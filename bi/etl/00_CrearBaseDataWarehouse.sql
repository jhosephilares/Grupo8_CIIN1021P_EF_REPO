/*=============================================================================
  PROYECTO   : DataSalud Peru
  PASO 05    : Data Warehouse y procesos ETL
  ARCHIVO    : 00_CrearBaseDataWarehouse.sql
  PROPOSITO  : Crear la base analitica sin eliminar una instalacion existente.

  EJECUCION  : 1 de 5
  REQUISITO  : SQL Server 2017 o superior.
=============================================================================*/

USE master;
GO

SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

IF DB_ID(N'DataSaludPeru_DW') IS NULL
BEGIN
    PRINT N'Creando la base DataSaludPeru_DW...';
    CREATE DATABASE DataSaludPeru_DW;
END
ELSE
BEGIN
    PRINT N'La base DataSaludPeru_DW ya existe. No se reemplazara.';
END;
GO

/*
  SIMPLE es suficiente para el prototipo academico del Data Warehouse.
  La base operacional DataSaludPeru conserva su propia politica de respaldo.
*/
ALTER DATABASE DataSaludPeru_DW SET RECOVERY SIMPLE;
GO

ALTER DATABASE DataSaludPeru_DW SET READ_COMMITTED_SNAPSHOT ON WITH ROLLBACK IMMEDIATE;
GO

SELECT
    D.name AS BaseDatos,
    D.state_desc AS Estado,
    D.recovery_model_desc AS ModeloRecuperacion,
    D.is_read_committed_snapshot_on AS ReadCommittedSnapshot
FROM sys.databases AS D
WHERE D.name = N'DataSaludPeru_DW';
GO
