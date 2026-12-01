/*==============================================================
  11_PruebaRendimiento_Despues.sql
  Medición despues: misma consulta y opciones en ambas fases.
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
/* Activar Ctrl+M (plan real) ANTES de ejecutar.
   Haga una ejecución de calentamiento y tres mediciones por fase.
   Guarde Resultados, Mensajes y .sqlplan con nombre de fase/repetición.
   No vaciar cachés del servidor. No cargar ni cambiar datos entre fases.
*/
IF NOT EXISTS(SELECT 1 FROM sys.indexes
    WHERE object_id=OBJECT_ID(N'salud.AnemiaAtencion')
      AND name=N'IX_AnemiaAtencion_Establecimiento_Fecha')
    THROW 55020, 'El estado del índice no corresponde a esta fase. No se midió.', 1;
IF NOT EXISTS(SELECT 1 FROM salud.AnemiaAtencion WHERE EstablecimientoID IS NOT NULL)
    THROW 55021, 'Primero complete ambas cargas y la vinculación.', 1;
SET STATISTICS IO ON;
SET STATISTICS TIME ON;
SELECT
    E.Provincia,
    A.Etapa,
    A.Sexo,
    COUNT_BIG(*) AS TotalAtenciones
FROM salud.AnemiaAtencion AS A
INNER JOIN salud.Establecimiento AS E
    ON E.EstablecimientoID = A.EstablecimientoID
WHERE E.Departamento = N'LA LIBERTAD'
  AND A.FechaAtencion >= CONVERT(DATE, '20230101', 112)
  AND A.FechaAtencion <  CONVERT(DATE, '20230801', 112)
GROUP BY
    E.Provincia,
    A.Etapa,
    A.Sexo
ORDER BY
    E.Provincia,
    A.Etapa,
    A.Sexo
OPTION
(
    RECOMPILE,
    MAXDOP 1
);
SET STATISTICS IO OFF;
SET STATISTICS TIME OFF;
GO
