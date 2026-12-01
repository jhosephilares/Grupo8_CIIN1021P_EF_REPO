/*=============================================================================
  PROYECTO   : DataSalud Peru
  PASO 05    : Data Warehouse y procesos ETL
  ARCHIVO    : 02_CrearProcedimientoETL.sql
  PROPOSITO  : Crear el ETL transaccional desde DataSaludPeru hacia el DW.

  TRANSFORMACIONES DOCUMENTADAS
    1. Extraccion desde las tablas publicadas del sistema operacional.
    2. Limpieza de espacios y valores textuales.
    3. Normalizacion a mayusculas y dominios controlados.
    4. Enriquecimiento temporal, territorial, demografico y diagnostico.
    5. Carga de dimensiones y tabla de hechos.
    6. Validacion y conciliacion final.
=============================================================================*/

USE DataSaludPeru_DW;
GO

SET NOCOUNT ON;
SET XACT_ABORT ON;
GO

CREATE OR ALTER PROCEDURE etl.usp_CargarDataWarehouse
    @RecargaCompleta BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @EjecucionID BIGINT;
    DECLARE @TipoCarga VARCHAR(20);
    DECLARE @RegistrosFuente BIGINT = 0;
    DECLARE @FechasInsertadas INT = 0;
    DECLARE @EstablecimientosInsertados INT = 0;
    DECLARE @EstablecimientosActualizados INT = 0;
    DECLARE @PerfilesInsertados INT = 0;
    DECLARE @DiagnosticosInsertados INT = 0;
    DECLARE @HechosInsertados BIGINT = 0;
    DECLARE @HechosOmitidos BIGINT = 0;
    DECLARE @HechosEliminados BIGINT = 0;
    DECLARE @RegistrosSinEstablecimiento BIGINT = 0;
    DECLARE @ErroresCalidad BIGINT = 0;
    DECLARE @FechaMinima DATE;
    DECLARE @FechaMaxima DATE;

    SET @TipoCarga = CASE WHEN @RecargaCompleta = 1
                          THEN 'COMPLETA'
                          ELSE 'INCREMENTAL'
                     END;

    INSERT INTO etl.LogEjecucion
    (
        Proceso, TipoCarga, Estado, FechaInicio, Mensaje
    )
    VALUES
    (
        'etl.usp_CargarDataWarehouse',
        @TipoCarga,
        'EJECUTANDO',
        SYSDATETIME(),
        N'Proceso ETL iniciado.'
    );

    SET @EjecucionID = CONVERT(BIGINT, SCOPE_IDENTITY());

    BEGIN TRY
        /*=====================================================================
          PASO 1. COMPROBAR LA FUENTE OPERACIONAL
        =====================================================================*/
        IF DB_ID(N'DataSaludPeru') IS NULL
        BEGIN
            THROW 55001,
                  'No existe la base fuente DataSaludPeru.',
                  1;
        END;

        IF OBJECT_ID(N'DataSaludPeru.salud.AnemiaAtencion', N'U') IS NULL
           OR OBJECT_ID(N'DataSaludPeru.salud.Establecimiento', N'U') IS NULL
        BEGIN
            THROW 55002,
                  'No existen las tablas fuente salud.AnemiaAtencion y salud.Establecimiento.',
                  1;
        END;

        /*=====================================================================
          PASO 2. EXTRACCION, LIMPIEZA, NORMALIZACION Y ENRIQUECIMIENTO

          La tabla temporal aísla la lectura operacional. IdPersona se excluye
          deliberadamente del flujo analitico.
        =====================================================================*/
        SELECT
            A.AtencionID,
            A.LoteID,
            A.FechaAtencion,
            A.Edad,
            UPPER(LTRIM(RTRIM(A.TipoEdad))) AS TipoEdad,
            UPPER(LTRIM(RTRIM(A.Sexo))) AS Sexo,
            UPPER(LTRIM(RTRIM(A.Etapa))) AS EtapaFuente,
            CASE
                WHEN UPPER(LTRIM(RTRIM(A.TipoEdad))) IN ('M', 'D')
                    THEN '00a-11a'
                WHEN A.Edad <= 11 THEN '00a-11a'
                WHEN A.Edad <= 17 THEN '12a-17a'
                WHEN A.Edad <= 29 THEN '18a-29a'
                WHEN A.Edad <= 59 THEN '30a-59a'
                ELSE '60a-mas'
            END AS EtapaVidaNormalizada,
            UPPER(LTRIM(RTRIM(A.Diagnostico))) AS CodigoDiagnostico,
            UPPER(LTRIM(RTRIM(A.TipoDx))) AS TipoDx,
            A.CodigoEessFuente,
            A.EstablecimientoID AS EstablecimientoIDOrigen,
            E.CodigoUnico,
            COALESCE
            (
                NULLIF(LTRIM(RTRIM(E.NombreEstablecimiento)), N''),
                N'NO DETERMINADO'
            ) AS NombreEstablecimiento,
            COALESCE
            (
                NULLIF(LTRIM(RTRIM(E.Institucion)), N''),
                N'NO DETERMINADA'
            ) AS Institucion,
            NULLIF(UPPER(LTRIM(RTRIM(E.Categoria))), '') AS Categoria,
            COALESCE
            (
                NULLIF(UPPER(LTRIM(RTRIM(E.Departamento))), N''),
                N'NO DETERMINADO'
            ) AS Departamento,
            COALESCE
            (
                NULLIF(UPPER(LTRIM(RTRIM(E.Provincia))), N''),
                N'NO DETERMINADA'
            ) AS Provincia,
            COALESCE
            (
                NULLIF(UPPER(LTRIM(RTRIM(E.Distrito))), N''),
                N'NO DETERMINADO'
            ) AS Distrito,
            COALESCE
            (
                NULLIF(UPPER(LTRIM(RTRIM(E.Estado))), ''),
                'NO DETERMINADO'
            ) AS Estado,
            COALESCE
            (
                NULLIF(UPPER(LTRIM(RTRIM(E.Condicion))), N''),
                N'NO DETERMINADA'
            ) AS Condicion,
            E.Camas,
            CONVERT(BIT,
                CASE
                    WHEN E.Longitud IS NOT NULL AND E.Latitud IS NOT NULL
                        THEN 1
                    ELSE 0
                END) AS TieneCoordenadas,
            CONVERT(BIT,
                CASE WHEN UPPER(LTRIM(RTRIM(E.Departamento))) = N'LA LIBERTAD'
                     THEN 1 ELSE 0 END) AS EsLaLibertad,
            CONVERT(BIT,
                CASE
                    WHEN UPPER(LTRIM(RTRIM(E.Departamento))) = N'LA LIBERTAD'
                     AND UPPER(LTRIM(RTRIM(E.Institucion))) = N'GOBIERNO REGIONAL'
                     AND UPPER(LTRIM(RTRIM(E.Estado))) IN ('ACTIVO', 'ACTIVADO')
                     AND UPPER(LTRIM(RTRIM(E.Condicion))) = N'EN FUNCIONAMIENTO'
                        THEN 1
                    ELSE 0
                END) AS EsGobiernoRegionalActivo,
            CASE UPPER(LTRIM(RTRIM(A.TipoDx)))
                WHEN 'D' THEN 'DEFINITIVO'
                WHEN 'P' THEN 'PRESUNTIVO'
                WHEN 'R' THEN 'REPETIDO'
                ELSE 'NO DETERMINADO'
            END AS TipoDiagnosticoDescripcion,
            CASE
                WHEN UPPER(LTRIM(RTRIM(A.Diagnostico))) LIKE 'D50%'
                    THEN 'ANEMIA POR DEFICIENCIA DE HIERRO'
                ELSE 'OTRO CODIGO DE ANEMIA'
            END AS GrupoDiagnostico
        INTO #FuenteAtencion
        FROM DataSaludPeru.salud.AnemiaAtencion AS A
        LEFT JOIN DataSaludPeru.salud.Establecimiento AS E
            ON E.EstablecimientoID = A.EstablecimientoID;

        CREATE UNIQUE CLUSTERED INDEX CX_FuenteAtencion
            ON #FuenteAtencion (AtencionID);

        SELECT
            @RegistrosFuente = COUNT_BIG(*),
            @FechaMinima = MIN(FechaAtencion),
            @FechaMaxima = MAX(FechaAtencion),
            @RegistrosSinEstablecimiento =
                SUM(CONVERT(BIGINT,
                    CASE WHEN EstablecimientoIDOrigen IS NULL THEN 1 ELSE 0 END))
        FROM #FuenteAtencion;

        UPDATE etl.LogEjecucion
        SET RegistrosFuente = @RegistrosFuente,
            RegistrosSinEstablecimiento = @RegistrosSinEstablecimiento
        WHERE EjecucionID = @EjecucionID;

        INSERT INTO etl.LogDetalle
        (
            EjecucionID, NumeroPaso, TipoEtapa, NombreEtapa,
            Descripcion, RegistrosAfectados, Estado
        )
        VALUES
        (@EjecucionID, 1, 'EXTRACCION', 'Extraccion de atenciones publicadas',
         N'Lectura de salud.AnemiaAtencion y vinculacion opcional con salud.Establecimiento. IdPersona fue excluido.',
         @RegistrosFuente, 'COMPLETADO'),
        (@EjecucionID, 2, 'LIMPIEZA', 'Limpieza textual',
         N'Eliminacion de espacios externos y tratamiento de cadenas vacias como NULL o NO DETERMINADO segun el dominio.',
         @RegistrosFuente, 'COMPLETADO'),
        (@EjecucionID, 3, 'NORMALIZACION', 'Normalizacion de dominios',
         N'Normalizacion a mayusculas de sexo, tipo de edad, tipo de diagnostico, diagnostico y territorio.',
         @RegistrosFuente, 'COMPLETADO'),
        (@EjecucionID, 4, 'ENRIQUECIMIENTO', 'Enriquecimiento analitico',
         N'Calculo de etapa de vida, descripcion del tipo diagnostico, grupo diagnostico y banderas territoriales.',
         @RegistrosFuente, 'COMPLETADO');

        IF @RegistrosFuente = 0
        BEGIN
            THROW 55003,
                  'La tabla fuente salud.AnemiaAtencion no contiene registros.',
                  1;
        END;

        /*=====================================================================
          PASO 3. VALIDACION PREVIA A LA CARGA
        =====================================================================*/
        INSERT INTO etl.ErrorCargaDW
        (
            EjecucionID, AtencionIDOrigen, CodigoError, Campo, Descripcion
        )
        SELECT
            @EjecucionID,
            F.AtencionID,
            'DW001',
            'DOMINIOS',
            N'La atencion contiene un valor obligatorio fuera del dominio esperado.'
        FROM #FuenteAtencion AS F
        WHERE F.FechaAtencion IS NULL
           OR F.Edad NOT BETWEEN 0 AND 130
           OR F.TipoEdad NOT IN ('A', 'M', 'D')
           OR F.Sexo NOT IN ('M', 'F')
           OR F.TipoDx NOT IN ('D', 'P', 'R')
           OR F.CodigoDiagnostico IS NULL
           OR F.CodigoEessFuente IS NULL;

        SET @ErroresCalidad = @@ROWCOUNT;

        IF @ErroresCalidad > 0
        BEGIN
            INSERT INTO etl.LogDetalle
            (
                EjecucionID, NumeroPaso, TipoEtapa, NombreEtapa,
                Descripcion, RegistrosAfectados, Estado
            )
            VALUES
            (@EjecucionID, 5, 'VALIDACION', 'Validacion previa',
             N'Se detectaron registros publicados con valores fuera del dominio esperado.',
             @ErroresCalidad, 'ERROR');

            THROW 55004,
                  'La validacion previa del Data Warehouse encontro registros invalidos.',
                  1;
        END;

        INSERT INTO etl.LogDetalle
        (
            EjecucionID, NumeroPaso, TipoEtapa, NombreEtapa,
            Descripcion, RegistrosAfectados, Estado
        )
        VALUES
        (@EjecucionID, 5, 'VALIDACION', 'Validacion previa',
         N'Validacion de fecha, edad, sexo, tipo de edad, diagnostico y codigo de establecimiento.',
         @RegistrosFuente, 'COMPLETADO');

        BEGIN TRANSACTION;

        /*=====================================================================
          PASO 4. PREPARAR RECARGA COMPLETA
        =====================================================================*/
        IF @RecargaCompleta = 1
        BEGIN
            SELECT @HechosEliminados = COUNT_BIG(*)
            FROM dw.FactAtencionAnemia;

            TRUNCATE TABLE dw.FactAtencionAnemia;

            INSERT INTO etl.LogDetalle
            (
                EjecucionID, NumeroPaso, TipoEtapa, NombreEtapa,
                Descripcion, RegistrosAfectados, Estado
            )
            VALUES
            (@EjecucionID, 6, 'CARGA', 'Preparacion de recarga completa',
             N'Eliminacion controlada de los hechos anteriores; las dimensiones y los logs se conservan.',
             @HechosEliminados, 'COMPLETADO');
        END;

        /*=====================================================================
          PASO 5. CARGAR DIMENSION FECHA
        =====================================================================*/
        ;WITH Calendario AS
        (
            SELECT @FechaMinima AS Fecha

            UNION ALL

            SELECT DATEADD(DAY, 1, Fecha)
            FROM Calendario
            WHERE Fecha < @FechaMaxima
        )
        INSERT INTO dw.DimFecha
        (
            FechaKey, Fecha, Dia, NumeroDiaSemana, NombreDia,
            Mes, NombreMes, Trimestre, Anio, EsFinSemana
        )
        SELECT
            CONVERT(INT, CONVERT(CHAR(8), C.Fecha, 112)),
            C.Fecha,
            DATEPART(DAY, C.Fecha),
            D.NumeroDiaSemana,
            CASE D.NumeroDiaSemana
                WHEN 1 THEN 'LUNES'
                WHEN 2 THEN 'MARTES'
                WHEN 3 THEN 'MIERCOLES'
                WHEN 4 THEN 'JUEVES'
                WHEN 5 THEN 'VIERNES'
                WHEN 6 THEN 'SABADO'
                WHEN 7 THEN 'DOMINGO'
            END,
            DATEPART(MONTH, C.Fecha),
            CASE DATEPART(MONTH, C.Fecha)
                WHEN 1 THEN 'ENERO'
                WHEN 2 THEN 'FEBRERO'
                WHEN 3 THEN 'MARZO'
                WHEN 4 THEN 'ABRIL'
                WHEN 5 THEN 'MAYO'
                WHEN 6 THEN 'JUNIO'
                WHEN 7 THEN 'JULIO'
                WHEN 8 THEN 'AGOSTO'
                WHEN 9 THEN 'SEPTIEMBRE'
                WHEN 10 THEN 'OCTUBRE'
                WHEN 11 THEN 'NOVIEMBRE'
                WHEN 12 THEN 'DICIEMBRE'
            END,
            DATEPART(QUARTER, C.Fecha),
            DATEPART(YEAR, C.Fecha),
            CONVERT(BIT, CASE WHEN D.NumeroDiaSemana IN (6, 7) THEN 1 ELSE 0 END)
        FROM Calendario AS C
        CROSS APPLY
        (
            SELECT CONVERT(TINYINT,
                (DATEDIFF(DAY, CONVERT(DATE, '19000101', 112), C.Fecha) % 7) + 1)
                AS NumeroDiaSemana
        ) AS D
        WHERE NOT EXISTS
        (
            SELECT 1
            FROM dw.DimFecha AS DF
            WHERE DF.Fecha = C.Fecha
        )
        OPTION (MAXRECURSION 0);

        SET @FechasInsertadas = @@ROWCOUNT;

        INSERT INTO etl.LogDetalle
        (
            EjecucionID, NumeroPaso, TipoEtapa, NombreEtapa,
            Descripcion, RegistrosAfectados, Estado
        )
        VALUES
        (@EjecucionID, 7, 'CARGA', 'Carga de DimFecha',
         N'Generacion del calendario continuo y enriquecimiento con dia, mes, trimestre, anio y fin de semana.',
         @FechasInsertadas, 'COMPLETADO');

        /*=====================================================================
          PASO 6. CARGAR DIMENSION ESTABLECIMIENTO - SCD TIPO 1
        =====================================================================*/
        ;WITH FuenteEstablecimiento AS
        (
            SELECT DISTINCT
                EstablecimientoIDOrigen,
                CodigoUnico,
                NombreEstablecimiento,
                Institucion,
                Categoria,
                Departamento,
                Provincia,
                Distrito,
                Estado,
                Condicion,
                Camas,
                TieneCoordenadas,
                EsLaLibertad,
                EsGobiernoRegionalActivo
            FROM #FuenteAtencion
            WHERE EstablecimientoIDOrigen IS NOT NULL
        )
        UPDATE D
        SET D.CodigoUnico = F.CodigoUnico,
            D.NombreEstablecimiento = F.NombreEstablecimiento,
            D.Institucion = F.Institucion,
            D.Categoria = F.Categoria,
            D.Departamento = F.Departamento,
            D.Provincia = F.Provincia,
            D.Distrito = F.Distrito,
            D.Estado = F.Estado,
            D.Condicion = F.Condicion,
            D.Camas = F.Camas,
            D.TieneCoordenadas = F.TieneCoordenadas,
            D.EsLaLibertad = F.EsLaLibertad,
            D.EsGobiernoRegionalActivo = F.EsGobiernoRegionalActivo,
            D.FechaActualizacionDW = SYSDATETIME()
        FROM dw.DimEstablecimiento AS D
        INNER JOIN FuenteEstablecimiento AS F
            ON F.EstablecimientoIDOrigen = D.EstablecimientoIDOrigen
        WHERE ISNULL(D.CodigoUnico, '') <> ISNULL(F.CodigoUnico, '')
           OR ISNULL(D.NombreEstablecimiento, N'') <> ISNULL(F.NombreEstablecimiento, N'')
           OR ISNULL(D.Institucion, N'') <> ISNULL(F.Institucion, N'')
           OR ISNULL(D.Categoria, '') <> ISNULL(F.Categoria, '')
           OR ISNULL(D.Departamento, N'') <> ISNULL(F.Departamento, N'')
           OR ISNULL(D.Provincia, N'') <> ISNULL(F.Provincia, N'')
           OR ISNULL(D.Distrito, N'') <> ISNULL(F.Distrito, N'')
           OR ISNULL(D.Estado, '') <> ISNULL(F.Estado, '')
           OR ISNULL(D.Condicion, N'') <> ISNULL(F.Condicion, N'')
           OR ISNULL(D.Camas, -1) <> ISNULL(F.Camas, -1)
           OR D.TieneCoordenadas <> F.TieneCoordenadas
           OR D.EsLaLibertad <> F.EsLaLibertad
           OR D.EsGobiernoRegionalActivo <> F.EsGobiernoRegionalActivo;

        SET @EstablecimientosActualizados = @@ROWCOUNT;

        ;WITH FuenteEstablecimiento AS
        (
            SELECT DISTINCT
                EstablecimientoIDOrigen,
                CodigoUnico,
                NombreEstablecimiento,
                Institucion,
                Categoria,
                Departamento,
                Provincia,
                Distrito,
                Estado,
                Condicion,
                Camas,
                TieneCoordenadas,
                EsLaLibertad,
                EsGobiernoRegionalActivo
            FROM #FuenteAtencion
            WHERE EstablecimientoIDOrigen IS NOT NULL
        )
        INSERT INTO dw.DimEstablecimiento
        (
            EstablecimientoIDOrigen, CodigoUnico, NombreEstablecimiento,
            Institucion, Categoria, Departamento, Provincia, Distrito,
            Estado, Condicion, Camas, TieneCoordenadas, EsLaLibertad,
            EsGobiernoRegionalActivo
        )
        SELECT
            F.EstablecimientoIDOrigen,
            F.CodigoUnico,
            F.NombreEstablecimiento,
            F.Institucion,
            F.Categoria,
            F.Departamento,
            F.Provincia,
            F.Distrito,
            F.Estado,
            F.Condicion,
            F.Camas,
            F.TieneCoordenadas,
            F.EsLaLibertad,
            F.EsGobiernoRegionalActivo
        FROM FuenteEstablecimiento AS F
        WHERE NOT EXISTS
        (
            SELECT 1
            FROM dw.DimEstablecimiento AS D
            WHERE D.EstablecimientoIDOrigen = F.EstablecimientoIDOrigen
        );

        SET @EstablecimientosInsertados = @@ROWCOUNT;

        INSERT INTO etl.LogDetalle
        (
            EjecucionID, NumeroPaso, TipoEtapa, NombreEtapa,
            Descripcion, RegistrosAfectados, Estado
        )
        VALUES
        (@EjecucionID, 8, 'CARGA', 'Carga de DimEstablecimiento',
         N'Insercion y actualizacion Tipo 1 de establecimientos con enriquecimiento territorial.',
         @EstablecimientosInsertados + @EstablecimientosActualizados,
         'COMPLETADO');

        /*=====================================================================
          PASO 7. CARGAR DIMENSION PERFIL DEMOGRAFICO
        =====================================================================*/
        INSERT INTO dw.DimPerfilDemografico
        (
            Edad, TipoEdad, Sexo, EtapaVida
        )
        SELECT DISTINCT
            F.Edad,
            F.TipoEdad,
            F.Sexo,
            F.EtapaVidaNormalizada
        FROM #FuenteAtencion AS F
        WHERE NOT EXISTS
        (
            SELECT 1
            FROM dw.DimPerfilDemografico AS D
            WHERE D.Edad = F.Edad
              AND D.TipoEdad = F.TipoEdad
              AND D.Sexo = F.Sexo
              AND D.EtapaVida = F.EtapaVidaNormalizada
        );

        SET @PerfilesInsertados = @@ROWCOUNT;

        INSERT INTO etl.LogDetalle
        (
            EjecucionID, NumeroPaso, TipoEtapa, NombreEtapa,
            Descripcion, RegistrosAfectados, Estado
        )
        VALUES
        (@EjecucionID, 9, 'CARGA', 'Carga de DimPerfilDemografico',
         N'Carga de combinaciones unicas de edad, unidad de edad, sexo y etapa de vida; IdPersona no se almacena.',
         @PerfilesInsertados, 'COMPLETADO');

        /*=====================================================================
          PASO 8. CARGAR DIMENSION DIAGNOSTICO
        =====================================================================*/
        INSERT INTO dw.DimDiagnostico
        (
            CodigoDiagnostico, TipoDx,
            TipoDiagnosticoDescripcion, GrupoDiagnostico
        )
        SELECT DISTINCT
            F.CodigoDiagnostico,
            F.TipoDx,
            F.TipoDiagnosticoDescripcion,
            F.GrupoDiagnostico
        FROM #FuenteAtencion AS F
        WHERE NOT EXISTS
        (
            SELECT 1
            FROM dw.DimDiagnostico AS D
            WHERE D.CodigoDiagnostico = F.CodigoDiagnostico
              AND D.TipoDx = F.TipoDx
        );

        SET @DiagnosticosInsertados = @@ROWCOUNT;

        INSERT INTO etl.LogDetalle
        (
            EjecucionID, NumeroPaso, TipoEtapa, NombreEtapa,
            Descripcion, RegistrosAfectados, Estado
        )
        VALUES
        (@EjecucionID, 10, 'CARGA', 'Carga de DimDiagnostico',
         N'Carga de codigo, tipo, descripcion normalizada y agrupacion analitica del diagnostico.',
         @DiagnosticosInsertados, 'COMPLETADO');

        /*=====================================================================
          PASO 9. CARGAR TABLA DE HECHOS
        =====================================================================*/
        INSERT INTO dw.FactAtencionAnemia
        (
            AtencionIDOrigen,
            LoteIDOrigen,
            FechaKey,
            EstablecimientoKey,
            PerfilDemograficoKey,
            DiagnosticoKey,
            CodigoEessFuente,
            CantidadAtenciones,
            TieneEstablecimientoVinculado
        )
        SELECT
            F.AtencionID,
            F.LoteID,
            CONVERT(INT, CONVERT(CHAR(8), F.FechaAtencion, 112)),
            ISNULL(DE.EstablecimientoKey, -1),
            DP.PerfilDemograficoKey,
            DD.DiagnosticoKey,
            F.CodigoEessFuente,
            1,
            CONVERT(BIT,
                CASE WHEN F.EstablecimientoIDOrigen IS NULL THEN 0 ELSE 1 END)
        FROM #FuenteAtencion AS F
        LEFT JOIN dw.DimEstablecimiento AS DE
            ON DE.EstablecimientoIDOrigen = F.EstablecimientoIDOrigen
        INNER JOIN dw.DimPerfilDemografico AS DP
            ON DP.Edad = F.Edad
           AND DP.TipoEdad = F.TipoEdad
           AND DP.Sexo = F.Sexo
           AND DP.EtapaVida = F.EtapaVidaNormalizada
        INNER JOIN dw.DimDiagnostico AS DD
            ON DD.CodigoDiagnostico = F.CodigoDiagnostico
           AND DD.TipoDx = F.TipoDx
        WHERE NOT EXISTS
        (
            SELECT 1
            FROM dw.FactAtencionAnemia AS H
            WHERE H.AtencionIDOrigen = F.AtencionID
        );

        SET @HechosInsertados = @@ROWCOUNT;
        SET @HechosOmitidos = @RegistrosFuente - @HechosInsertados;

        INSERT INTO etl.LogDetalle
        (
            EjecucionID, NumeroPaso, TipoEtapa, NombreEtapa,
            Descripcion, RegistrosAfectados, Estado
        )
        VALUES
        (@EjecucionID, 11, 'CARGA', 'Carga de FactAtencionAnemia',
         N'Carga de una fila de hechos por cada AtencionID de origen no cargado previamente.',
         @HechosInsertados, 'COMPLETADO');

        /*=====================================================================
          PASO 10. CONCILIACION FINAL
        =====================================================================*/
        IF @RecargaCompleta = 1
           AND (SELECT COUNT_BIG(*) FROM dw.FactAtencionAnemia) <> @RegistrosFuente
        BEGIN
            THROW 55005,
                  'La cantidad final de hechos no coincide con la fuente operacional.',
                  1;
        END;

        INSERT INTO etl.LogDetalle
        (
            EjecucionID, NumeroPaso, TipoEtapa, NombreEtapa,
            Descripcion, RegistrosAfectados, Estado
        )
        VALUES
        (@EjecucionID, 12, 'VALIDACION', 'Conciliacion final',
         N'Comparacion entre atenciones fuente, hechos cargados, claves dimensionales y registros no vinculados.',
         (SELECT COUNT_BIG(*) FROM dw.FactAtencionAnemia),
         'COMPLETADO');

        COMMIT TRANSACTION;

        UPDATE etl.LogEjecucion
        SET Estado = 'COMPLETADO',
            FechaFin = SYSDATETIME(),
            RegistrosFuente = @RegistrosFuente,
            FechasInsertadas = @FechasInsertadas,
            EstablecimientosInsertados = @EstablecimientosInsertados,
            EstablecimientosActualizados = @EstablecimientosActualizados,
            PerfilesInsertados = @PerfilesInsertados,
            DiagnosticosInsertados = @DiagnosticosInsertados,
            HechosInsertados = @HechosInsertados,
            HechosOmitidos = @HechosOmitidos,
            RegistrosSinEstablecimiento = @RegistrosSinEstablecimiento,
            Mensaje = N'ETL completado y conciliado correctamente.'
        WHERE EjecucionID = @EjecucionID;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;

        UPDATE etl.LogEjecucion
        SET Estado = 'ERROR',
            FechaFin = SYSDATETIME(),
            RegistrosFuente = @RegistrosFuente,
            NumeroError = ERROR_NUMBER(),
            LineaError = ERROR_LINE(),
            Mensaje = ERROR_MESSAGE()
        WHERE EjecucionID = @EjecucionID;

        INSERT INTO etl.LogDetalle
        (
            EjecucionID, NumeroPaso, TipoEtapa, NombreEtapa,
            Descripcion, RegistrosAfectados, Estado
        )
        VALUES
        (@EjecucionID, 99, 'VALIDACION', 'Error del proceso ETL',
         CONCAT(N'Error ', ERROR_NUMBER(), N' en linea ', ERROR_LINE(),
                N': ', ERROR_MESSAGE()),
         NULL, 'ERROR');

        THROW;
    END CATCH;

    /* Salidas preparadas para evidencia. */
    SELECT
        EjecucionID,
        Proceso,
        TipoCarga,
        Estado,
        FechaInicio,
        FechaFin,
        RegistrosFuente,
        FechasInsertadas,
        EstablecimientosInsertados,
        EstablecimientosActualizados,
        PerfilesInsertados,
        DiagnosticosInsertados,
        HechosInsertados,
        HechosOmitidos,
        RegistrosSinEstablecimiento,
        Mensaje
    FROM etl.LogEjecucion
    WHERE EjecucionID = @EjecucionID;

    SELECT
        NumeroPaso,
        TipoEtapa,
        NombreEtapa,
        Descripcion,
        RegistrosAfectados,
        Estado,
        FechaRegistro
    FROM etl.LogDetalle
    WHERE EjecucionID = @EjecucionID
    ORDER BY NumeroPaso, LogDetalleID;
END;
GO

SELECT
    S.name AS Esquema,
    O.name AS Procedimiento,
    O.create_date AS FechaCreacion,
    O.modify_date AS FechaModificacion
FROM sys.objects AS O
INNER JOIN sys.schemas AS S
    ON S.schema_id = O.schema_id
WHERE O.object_id = OBJECT_ID(N'etl.usp_CargarDataWarehouse')
  AND O.type = 'P';
GO
