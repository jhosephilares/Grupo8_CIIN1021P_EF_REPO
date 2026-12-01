-- Complemento nuevo: exportar solo los campos requeridos por el análisis.
-- Guardar fuera de Git, como CSV UTF-8 con encabezados Anio,Etapa,Sexo.
USE DataSaludPeru;
GO
SELECT YEAR(FechaAtencion) AS Anio, Etapa, Sexo
FROM salud.AnemiaAtencion;
