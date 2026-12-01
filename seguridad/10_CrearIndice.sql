/*==============================================================
  10_CrearIndice.sql
  Crear únicamente el índice de la comparación de rendimiento.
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
/* Ejecutar solo DESPUÉS de guardar las mediciones de 09.
   Índice de cobertura: filtro/unión por establecimiento y fecha;
   Etapa y Sexo permiten resolver la agregación sin buscar esas columnas aparte.
   No se elimina automáticamente un índice existente.
*/
IF EXISTS(SELECT 1 FROM sys.indexes
    WHERE object_id=OBJECT_ID(N'salud.AnemiaAtencion')
      AND name=N'IX_AnemiaAtencion_Establecimiento_Fecha')
    THROW 55022, 'El índice ya existe. No se creó otro.', 1;
CREATE INDEX IX_AnemiaAtencion_Establecimiento_Fecha
ON salud.AnemiaAtencion(EstablecimientoID,FechaAtencion)
INCLUDE(Etapa,Sexo);
SELECT I.name,C.name AS Columna,IC.key_ordinal,IC.is_included_column
FROM sys.indexes I
JOIN sys.index_columns IC ON IC.object_id=I.object_id AND IC.index_id=I.index_id
JOIN sys.columns C ON C.object_id=IC.object_id AND C.column_id=IC.column_id
WHERE I.object_id=OBJECT_ID(N'salud.AnemiaAtencion')
  AND I.name=N'IX_AnemiaAtencion_Establecimiento_Fecha'
ORDER BY IC.is_included_column,IC.key_ordinal;
GO
