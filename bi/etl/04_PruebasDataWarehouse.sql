/*=============================================================================
  PROYECTO   : DataSalud Peru
  PASO 05    : Data Warehouse y procesos ETL
  ARCHIVO    : 04_PruebasDataWarehouse.sql
  PROPOSITO  : Probar conciliacion, unicidad e integridad del modelo estrella.
=============================================================================*/

USE DataSaludPeru_DW;
GO

SET NOCOUNT ON;
GO

DECLARE @Fuente BIGINT;
DECLARE @Hechos BIGINT;
DECLARE @AtencionesDistintas BIGINT;
DECLARE @Duplicados BIGINT;
DECLARE @HuerfanosFecha BIGINT;
DECLARE @HuerfanosEstablecimiento BIGINT;
DECLARE @HuerfanosPerfil BIGINT;
DECLARE @HuerfanosDiagnostico BIGINT;
DECLARE @SinVinculacionFuente BIGINT;
DECLARE @SinVinculacionDW BIGINT;

SELECT @Fuente = COUNT_BIG(*)
FROM DataSaludPeru.salud.AnemiaAtencion;

SELECT
    @Hechos = COUNT_BIG(*),
    @AtencionesDistintas = COUNT_BIG(DISTINCT AtencionIDOrigen)
FROM dw.FactAtencionAnemia;

SELECT @Duplicados = COUNT_BIG(*)
FROM
(
    SELECT AtencionIDOrigen
    FROM dw.FactAtencionAnemia
    GROUP BY AtencionIDOrigen
    HAVING COUNT_BIG(*) > 1
) AS D;

SELECT @HuerfanosFecha = COUNT_BIG(*)
FROM dw.FactAtencionAnemia AS F
LEFT JOIN dw.DimFecha AS D
    ON D.FechaKey = F.FechaKey
WHERE D.FechaKey IS NULL;

SELECT @HuerfanosEstablecimiento = COUNT_BIG(*)
FROM dw.FactAtencionAnemia AS F
LEFT JOIN dw.DimEstablecimiento AS D
    ON D.EstablecimientoKey = F.EstablecimientoKey
WHERE D.EstablecimientoKey IS NULL;

SELECT @HuerfanosPerfil = COUNT_BIG(*)
FROM dw.FactAtencionAnemia AS F
LEFT JOIN dw.DimPerfilDemografico AS D
    ON D.PerfilDemograficoKey = F.PerfilDemograficoKey
WHERE D.PerfilDemograficoKey IS NULL;

SELECT @HuerfanosDiagnostico = COUNT_BIG(*)
FROM dw.FactAtencionAnemia AS F
LEFT JOIN dw.DimDiagnostico AS D
    ON D.DiagnosticoKey = F.DiagnosticoKey
WHERE D.DiagnosticoKey IS NULL;

SELECT @SinVinculacionFuente = COUNT_BIG(*)
FROM DataSaludPeru.salud.AnemiaAtencion
WHERE EstablecimientoID IS NULL;

SELECT @SinVinculacionDW = COUNT_BIG(*)
FROM dw.FactAtencionAnemia
WHERE EstablecimientoKey = -1
  AND TieneEstablecimientoVinculado = 0;

DECLARE @Pruebas TABLE
(
    Orden       INT,
    Prueba      VARCHAR(100),
    Esperado    VARCHAR(50),
    Obtenido    VARCHAR(50),
    Resultado   VARCHAR(10)
);

INSERT INTO @Pruebas
VALUES
(1, 'Conciliacion fuente versus hechos',
 CONVERT(VARCHAR(50), @Fuente),
 CONVERT(VARCHAR(50), @Hechos),
 CASE WHEN @Fuente = @Hechos THEN 'APROBADO' ELSE 'FALLO' END),
(2, 'Unicidad de AtencionIDOrigen',
 CONVERT(VARCHAR(50), @Hechos),
 CONVERT(VARCHAR(50), @AtencionesDistintas),
 CASE WHEN @Hechos = @AtencionesDistintas AND @Duplicados = 0
      THEN 'APROBADO' ELSE 'FALLO' END),
(3, 'Claves fecha sin huerfanos', '0',
 CONVERT(VARCHAR(50), @HuerfanosFecha),
 CASE WHEN @HuerfanosFecha = 0 THEN 'APROBADO' ELSE 'FALLO' END),
(4, 'Claves establecimiento sin huerfanos', '0',
 CONVERT(VARCHAR(50), @HuerfanosEstablecimiento),
 CASE WHEN @HuerfanosEstablecimiento = 0 THEN 'APROBADO' ELSE 'FALLO' END),
(5, 'Claves perfil sin huerfanos', '0',
 CONVERT(VARCHAR(50), @HuerfanosPerfil),
 CASE WHEN @HuerfanosPerfil = 0 THEN 'APROBADO' ELSE 'FALLO' END),
(6, 'Claves diagnostico sin huerfanos', '0',
 CONVERT(VARCHAR(50), @HuerfanosDiagnostico),
 CASE WHEN @HuerfanosDiagnostico = 0 THEN 'APROBADO' ELSE 'FALLO' END),
(7, 'Conservacion de atenciones no vinculadas',
 CONVERT(VARCHAR(50), @SinVinculacionFuente),
 CONVERT(VARCHAR(50), @SinVinculacionDW),
 CASE WHEN @SinVinculacionFuente = @SinVinculacionDW
      THEN 'APROBADO' ELSE 'FALLO' END);

SELECT Orden, Prueba, Esperado, Obtenido, Resultado
FROM @Pruebas
ORDER BY Orden;
GO

/* Totales de control para el caso DIRESA La Libertad. */
SELECT
    SUM(CONVERT(BIGINT, F.CantidadAtenciones)) AS AtencionesLaLibertad,
    COUNT(DISTINCT CASE
        WHEN E.EstablecimientoKey <> -1 THEN E.EstablecimientoKey
    END) AS EstablecimientosConAtenciones,
    COUNT(DISTINCT E.Provincia) AS ProvinciasConAtenciones
FROM dw.FactAtencionAnemia AS F
INNER JOIN dw.DimEstablecimiento AS E
    ON E.EstablecimientoKey = F.EstablecimientoKey
WHERE E.EsLaLibertad = 1;
GO

/* Estado del ETL y detalle de transformaciones. */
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
    Estado
FROM etl.LogDetalle
WHERE EjecucionID = @UltimaEjecucionID
ORDER BY NumeroPaso, LogDetalleID;

SELECT COUNT_BIG(*) AS ErroresUltimaEjecucion
FROM etl.ErrorCargaDW
WHERE EjecucionID = @UltimaEjecucionID;
GO
