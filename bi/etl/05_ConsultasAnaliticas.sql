/*=============================================================================
  PROYECTO   : DataSalud Peru
  PASO 05    : Data Warehouse y procesos ETL
  ARCHIVO    : 05_ConsultasAnaliticas.sql
  PROPOSITO  : Demostrar que el modelo sirve para BI y preparar el Paso 06.
=============================================================================*/

USE DataSaludPeru_DW;
GO

SET NOCOUNT ON;
GO

/*=============================================================================
  CONSULTA 1. KPI GENERALES DE LA LIBERTAD
=============================================================================*/
SELECT
    SUM(CONVERT(BIGINT, F.CantidadAtenciones)) AS TotalAtenciones,
    COUNT(DISTINCT E.EstablecimientoKey) AS EstablecimientosAtendidos,
    COUNT(DISTINCT E.Provincia) AS Provincias,
    MIN(T.Fecha) AS PrimeraAtencion,
    MAX(T.Fecha) AS UltimaAtencion
FROM dw.FactAtencionAnemia AS F
INNER JOIN dw.DimFecha AS T
    ON T.FechaKey = F.FechaKey
INNER JOIN dw.DimEstablecimiento AS E
    ON E.EstablecimientoKey = F.EstablecimientoKey
WHERE E.EsLaLibertad = 1;
GO

/*=============================================================================
  CONSULTA 2. EVOLUCION MENSUAL POR PROVINCIA
=============================================================================*/
SELECT
    T.Anio,
    T.Mes,
    T.NombreMes,
    E.Provincia,
    SUM(CONVERT(BIGINT, F.CantidadAtenciones)) AS TotalAtenciones
FROM dw.FactAtencionAnemia AS F
INNER JOIN dw.DimFecha AS T
    ON T.FechaKey = F.FechaKey
INNER JOIN dw.DimEstablecimiento AS E
    ON E.EstablecimientoKey = F.EstablecimientoKey
WHERE E.EsLaLibertad = 1
GROUP BY T.Anio, T.Mes, T.NombreMes, E.Provincia
ORDER BY T.Anio, T.Mes, E.Provincia;
GO

/*=============================================================================
  CONSULTA 3. DISTRIBUCION POR ETAPA DE VIDA Y SEXO
=============================================================================*/
SELECT
    P.EtapaVida,
    P.Sexo,
    SUM(CONVERT(BIGINT, F.CantidadAtenciones)) AS TotalAtenciones,
    CAST
    (
        100.0 * SUM(CONVERT(BIGINT, F.CantidadAtenciones))
        / NULLIF
          (
              SUM(SUM(CONVERT(BIGINT, F.CantidadAtenciones))) OVER (),
              0
          )
        AS DECIMAL(6,2)
    ) AS Porcentaje
FROM dw.FactAtencionAnemia AS F
INNER JOIN dw.DimPerfilDemografico AS P
    ON P.PerfilDemograficoKey = F.PerfilDemograficoKey
INNER JOIN dw.DimEstablecimiento AS E
    ON E.EstablecimientoKey = F.EstablecimientoKey
WHERE E.EsLaLibertad = 1
GROUP BY P.EtapaVida, P.Sexo
ORDER BY P.EtapaVida, P.Sexo;
GO

/*=============================================================================
  CONSULTA 4. ESTABLECIMIENTOS CON MAS ATENCIONES
=============================================================================*/
SELECT TOP (10)
    E.CodigoUnico,
    E.NombreEstablecimiento,
    E.Provincia,
    E.Distrito,
    E.Categoria,
    SUM(CONVERT(BIGINT, F.CantidadAtenciones)) AS TotalAtenciones
FROM dw.FactAtencionAnemia AS F
INNER JOIN dw.DimEstablecimiento AS E
    ON E.EstablecimientoKey = F.EstablecimientoKey
WHERE E.EsLaLibertad = 1
GROUP BY
    E.CodigoUnico,
    E.NombreEstablecimiento,
    E.Provincia,
    E.Distrito,
    E.Categoria
ORDER BY TotalAtenciones DESC, E.NombreEstablecimiento;
GO

/*=============================================================================
  CONSULTA 5. OPERACION OLAP ROLL-UP
  Resume desde establecimiento hacia distrito, provincia y total regional.
=============================================================================*/
SELECT
    CASE WHEN GROUPING(E.Provincia) = 1
         THEN 'TOTAL LA LIBERTAD' ELSE E.Provincia END AS Provincia,
    CASE WHEN GROUPING(E.Distrito) = 1
         THEN 'TODOS' ELSE E.Distrito END AS Distrito,
    CASE WHEN GROUPING(E.NombreEstablecimiento) = 1
         THEN 'TODOS' ELSE E.NombreEstablecimiento END AS Establecimiento,
    SUM(CONVERT(BIGINT, F.CantidadAtenciones)) AS TotalAtenciones,
    GROUPING_ID(E.Provincia, E.Distrito, E.NombreEstablecimiento)
        AS NivelAgregacion
FROM dw.FactAtencionAnemia AS F
INNER JOIN dw.DimEstablecimiento AS E
    ON E.EstablecimientoKey = F.EstablecimientoKey
WHERE E.EsLaLibertad = 1
GROUP BY ROLLUP
(
    E.Provincia,
    E.Distrito,
    E.NombreEstablecimiento
)
ORDER BY
    GROUPING_ID(E.Provincia, E.Distrito, E.NombreEstablecimiento) DESC,
    E.Provincia,
    E.Distrito,
    TotalAtenciones DESC;
GO

/*=============================================================================
  CONSULTA 6. COBERTURA DE VINCULACION
=============================================================================*/
SELECT
    CASE WHEN F.TieneEstablecimientoVinculado = 1
         THEN 'VINCULADA' ELSE 'NO VINCULADA' END AS EstadoVinculacion,
    SUM(CONVERT(BIGINT, F.CantidadAtenciones)) AS TotalAtenciones,
    CAST
    (
        100.0 * SUM(CONVERT(BIGINT, F.CantidadAtenciones))
        / NULLIF
          (
              SUM(SUM(CONVERT(BIGINT, F.CantidadAtenciones))) OVER (),
              0
          )
        AS DECIMAL(6,2)
    ) AS Porcentaje
FROM dw.FactAtencionAnemia AS F
GROUP BY F.TieneEstablecimientoVinculado
ORDER BY F.TieneEstablecimientoVinculado DESC;
GO
