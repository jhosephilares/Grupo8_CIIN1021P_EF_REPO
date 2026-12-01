/*
Paso 07 — Consulta equivalente a Spark SQL.
Base: DataSaludPeru. Ejecutar en SSMS, solo lectura.
Primero verificar que salud.AnemiaAtencion tenga 405273 filas. Si no coincide,
detener la comparación y conciliar las fuentes.

Ejecución: una vez de calentamiento y tres veces medidas. Para cada ejecución,
registrar "elapsed time" en la pestaña Mensajes (SET STATISTICS TIME ON).
No incluir el tiempo de carga del archivo ni el inicio de Spark.
*/
USE DataSaludPeru;
GO

SELECT COUNT_BIG(*) AS FilasSQL
FROM salud.AnemiaAtencion;
GO

SET STATISTICS TIME ON;
GO

PRINT 'Calentamiento: no registrar este tiempo';
SELECT
    YEAR(FechaAtencion) AS Anio,
    Etapa,
    Sexo,
    COUNT_BIG(*) AS Atenciones
FROM salud.AnemiaAtencion
GROUP BY YEAR(FechaAtencion), Etapa, Sexo
ORDER BY Anio, Etapa, Sexo;
GO

PRINT 'Medición SQL 1';
SELECT YEAR(FechaAtencion) AS Anio, Etapa, Sexo, COUNT_BIG(*) AS Atenciones
FROM salud.AnemiaAtencion
GROUP BY YEAR(FechaAtencion), Etapa, Sexo
ORDER BY Anio, Etapa, Sexo;
GO

PRINT 'Medición SQL 2';
SELECT YEAR(FechaAtencion) AS Anio, Etapa, Sexo, COUNT_BIG(*) AS Atenciones
FROM salud.AnemiaAtencion
GROUP BY YEAR(FechaAtencion), Etapa, Sexo
ORDER BY Anio, Etapa, Sexo;
GO

PRINT 'Medición SQL 3';
SELECT YEAR(FechaAtencion) AS Anio, Etapa, Sexo, COUNT_BIG(*) AS Atenciones
FROM salud.AnemiaAtencion
GROUP BY YEAR(FechaAtencion), Etapa, Sexo
ORDER BY Anio, Etapa, Sexo;
GO

SET STATISTICS TIME OFF;
GO
