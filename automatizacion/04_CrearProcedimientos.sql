/*==============================================================
  04_CrearProcedimientos.sql
  Crear los ocho procedimientos completos, sin llamadas de prueba intercaladas.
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
/* FLUJO: iniciar -> recibir -> validar -> publicar.
   Las cargas 05/06 llaman a estos procedimientos con el LoteID OUTPUT.
   Los procedimientos participan en la transacción del llamador mediante SAVEPOINT.
   Si XACT_STATE()=-1 en una transacción externa, el llamador hace ROLLBACK total.
   HashArchivo identifica bytes; no se afirma deduplicación global por hash.
   Observados cuenta filas con advertencias (pueden ser también rechazadas).
   IdUbigeoFuente se conserva como ID interno numérico, NO se equipara al UBIGEO
   geográfico de seis dígitos de IPRESS sin un diccionario que lo demuestre.
*/
CREATE OR ALTER PROCEDURE etl.usp_IniciarLote
    @Dataset VARCHAR(100),
    @NombreArchivo NVARCHAR(4000),
    @HashArchivo VARBINARY(MAX) = NULL,
    @LoteID BIGINT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @DatasetNormalizado VARCHAR(100);
    DECLARE @NombreNormalizado NVARCHAR(4000);
    DECLARE @TransaccionInicial INT;

    SET @LoteID = NULL;
    SET @DatasetNormalizado = UPPER(LTRIM(RTRIM(@Dataset)));
    SET @NombreNormalizado = LTRIM(RTRIM(@NombreArchivo));
    SET @TransaccionInicial = @@TRANCOUNT;

    IF @DatasetNormalizado IS NULL
       OR @DatasetNormalizado NOT IN ('ANEMIA', 'IPRESS')
    BEGIN
        THROW 53001, 'El dataset debe ser ANEMIA o IPRESS.', 1;
    END;
    IF @NombreNormalizado IS NULL OR @NombreNormalizado = N''
    BEGIN
        THROW 53002, 'El nombre del archivo es obligatorio.', 1;
    END;
    IF LEN(@NombreNormalizado) > 260
    BEGIN
        THROW 53003, 'El nombre del archivo no puede superar 260 caracteres.', 1;
    END;
    IF @HashArchivo IS NOT NULL AND DATALENGTH(@HashArchivo) <> 32
    BEGIN
        THROW 53004, 'El hash SHA-256 debe contener exactamente 32 bytes.', 1;
    END;

    BEGIN TRY
        IF @TransaccionInicial = 0
            BEGIN TRANSACTION;
        ELSE
            SAVE TRANSACTION IniciarLote_Save;

        IF EXISTS
        (
            SELECT 1
            FROM etl.LoteCarga WITH (UPDLOCK, HOLDLOCK)
            WHERE Dataset = @DatasetNormalizado
              AND NombreArchivo = CONVERT(NVARCHAR(260), @NombreNormalizado)
              AND Estado IN ('INICIADO', 'CARGADO', 'PROCESANDO')
        )
        BEGIN
            THROW 53005, 'Ya existe un lote activo para ese dataset y archivo.', 1;
        END;

        INSERT INTO etl.LoteCarga
        (
            Dataset, NombreArchivo, HashArchivo, Estado,
            RegistrosRecibidos, RegistrosAceptados,
            RegistrosRechazados, RegistrosObservados, Mensaje
        )
        VALUES
        (
            CONVERT(VARCHAR(20), @DatasetNormalizado),
            CONVERT(NVARCHAR(260), @NombreNormalizado),
            CONVERT(VARBINARY(32), @HashArchivo),
            'INICIADO', 0, 0, 0, 0,
            N'Lote creado correctamente. Pendiente de recepción de datos.'
        );

        SET @LoteID = CONVERT(BIGINT, SCOPE_IDENTITY());
        IF @TransaccionInicial = 0
            COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        /* Una transacción externa irrecuperable debe revertirla el llamador. */
        IF @TransaccionInicial = 0 AND XACT_STATE() <> 0
            ROLLBACK TRANSACTION;
        ELSE IF @TransaccionInicial > 0 AND XACT_STATE() = 1
            ROLLBACK TRANSACTION IniciarLote_Save;

        SET @LoteID = NULL;
        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE etl.usp_RegistrarAnemiaStaging
    @LoteID           BIGINT,
    @NumeroFila       INT,

    @id_ubigeo        NVARCHAR(4000) = NULL,
    @id_persona       NVARCHAR(4000) = NULL,
    @Edad             NVARCHAR(4000) = NULL,
    @Tipo_edad        NVARCHAR(4000) = NULL,
    @Sexo             NVARCHAR(4000) = NULL,
    @Fecha_atencion   NVARCHAR(4000) = NULL,
    @Etapa            NVARCHAR(4000) = NULL,
    @Diagnostico      NVARCHAR(4000) = NULL,
    @Tipo_Dx          NVARCHAR(4000) = NULL,
    @id_eess          NVARCHAR(4000) = NULL,

    @StagingID        BIGINT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @TransaccionInicial INT;
    DECLARE @DatasetLote VARCHAR(20);
    DECLARE @EstadoLote VARCHAR(25);
    DECLARE @RegistroJson NVARCHAR(MAX);
    DECLARE @HashRegistro VARBINARY(32);

    SET @TransaccionInicial = @@TRANCOUNT;
    SET @StagingID = NULL;

    /*==========================================================
      1. VALIDACIONES BÁSICAS
    ==========================================================*/

    IF @LoteID IS NULL
    BEGIN
        THROW 53101,
              'El LoteID es obligatorio.',
              1;
    END;

    IF @NumeroFila IS NULL
       OR @NumeroFila <= 0
    BEGIN
        THROW 53102,
              'El número de fila debe ser mayor que cero.',
              1;
    END;

    /*
      La tabla staging admite como máximo 100 caracteres en
      cada campo crudo. DATALENGTH también detecta espacios
      finales que LEN no contabiliza.
    */
    IF EXISTS
    (
        SELECT 1
        FROM
        (
            VALUES
                (N'id_ubigeo',      @id_ubigeo),
                (N'id_persona',     @id_persona),
                (N'Edad',           @Edad),
                (N'Tipo_edad',      @Tipo_edad),
                (N'Sexo',           @Sexo),
                (N'Fecha_atencion', @Fecha_atencion),
                (N'Etapa',          @Etapa),
                (N'Diagnostico',    @Diagnostico),
                (N'Tipo_Dx',        @Tipo_Dx),
                (N'id_eess',        @id_eess)
        ) AS V (Campo, Valor)
        WHERE DATALENGTH(V.Valor) > 200
    )
    BEGIN
        THROW 53103,
              'Ningún campo crudo puede superar 100 caracteres.',
              1;
    END;

    /*==========================================================
      2. CREAR UNA REPRESENTACIÓN ESTABLE PARA EL HASH
    ==========================================================*/

    SELECT @RegistroJson =
    (
        SELECT
            @id_ubigeo AS id_ubigeo,
            @id_persona AS id_persona,
            @Edad AS Edad,
            @Tipo_edad AS Tipo_edad,
            @Sexo AS Sexo,
            @Fecha_atencion AS Fecha_atencion,
            @Etapa AS Etapa,
            @Diagnostico AS Diagnostico,
            @Tipo_Dx AS Tipo_Dx,
            @id_eess AS id_eess
        FOR JSON PATH,
                 WITHOUT_ARRAY_WRAPPER,
                 INCLUDE_NULL_VALUES
    );

    SET @HashRegistro = HASHBYTES
    (
        'SHA2_256',
        CONVERT(VARBINARY(MAX), @RegistroJson)
    );

    BEGIN TRY
        /*======================================================
          3. CONTROL DE TRANSACCIÓN
        ======================================================*/

        IF @TransaccionInicial = 0
        BEGIN
            BEGIN TRANSACTION;
        END;
        ELSE
        BEGIN
            SAVE TRANSACTION RegistrarAnemia_Save;
        END;

        /*======================================================
          4. VALIDAR EL LOTE
        ======================================================*/

        SELECT
            @DatasetLote = L.Dataset,
            @EstadoLote = L.Estado
        FROM etl.LoteCarga AS L WITH (UPDLOCK, HOLDLOCK)
        WHERE L.LoteID = @LoteID;

        IF @DatasetLote IS NULL
        BEGIN
            THROW 53104,
                  'El lote indicado no existe.',
                  1;
        END;

        IF @DatasetLote <> 'ANEMIA'
        BEGIN
            THROW 53105,
                  'El lote indicado no pertenece al dataset ANEMIA.',
                  1;
        END;

        IF @EstadoLote NOT IN ('INICIADO', 'CARGADO')
        BEGIN
            THROW 53106,
                  'El lote no se encuentra disponible para recibir filas.',
                  1;
        END;

        IF EXISTS
        (
            SELECT 1
            FROM etl.AnemiaStaging WITH (UPDLOCK, HOLDLOCK)
            WHERE LoteID = @LoteID
              AND NumeroFila = @NumeroFila
        )
        BEGIN
            THROW 53107,
                  'El número de fila ya fue registrado en ese lote.',
                  1;
        END;

        /*======================================================
          5. REGISTRAR LA FILA CRUDA
        ======================================================*/

        INSERT INTO etl.AnemiaStaging
        (
            LoteID,
            NumeroFila,
            id_ubigeo,
            id_persona,
            Edad,
            Tipo_edad,
            Sexo,
            Fecha_atencion,
            Etapa,
            Diagnostico,
            Tipo_Dx,
            id_eess,
            EstadoValidacion,
            TieneObservaciones,
            HashRegistro
        )
        VALUES
        (
            @LoteID,
            @NumeroFila,
            CONVERT(NVARCHAR(100), @id_ubigeo),
            CONVERT(NVARCHAR(100), @id_persona),
            CONVERT(NVARCHAR(100), @Edad),
            CONVERT(NVARCHAR(100), @Tipo_edad),
            CONVERT(NVARCHAR(100), @Sexo),
            CONVERT(NVARCHAR(100), @Fecha_atencion),
            CONVERT(NVARCHAR(100), @Etapa),
            CONVERT(NVARCHAR(100), @Diagnostico),
            CONVERT(NVARCHAR(100), @Tipo_Dx),
            CONVERT(NVARCHAR(100), @id_eess),
            'PENDIENTE',
            0,
            @HashRegistro
        );

        SET @StagingID =
            CONVERT(BIGINT, SCOPE_IDENTITY());

        /*======================================================
          6. ACTUALIZAR EL LOTE
        ======================================================*/

        UPDATE etl.LoteCarga
        SET
            Estado = 'CARGADO',
            RegistrosRecibidos =
                RegistrosRecibidos + 1,
            Mensaje =
                N'Datos recibidos en staging. Pendiente de validación.'
        WHERE LoteID = @LoteID;

        IF @TransaccionInicial = 0
        BEGIN
            COMMIT TRANSACTION;
        END;
    END TRY
    BEGIN CATCH
        IF @TransaccionInicial = 0
           AND XACT_STATE() <> 0
        BEGIN
            ROLLBACK TRANSACTION;
        END;
        ELSE IF @TransaccionInicial > 0
                AND XACT_STATE() = 1
        BEGIN
            ROLLBACK TRANSACTION RegistrarAnemia_Save;
        END;

        SET @StagingID = NULL;

        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE etl.usp_CargarAnemiaFuenteEnStaging
    @LoteID          BIGINT,
    @FilasCargadas   INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @TransaccionInicial INT;
    DECLARE @DatasetLote VARCHAR(20);
    DECLARE @EstadoLote VARCHAR(25);
    DECLARE @TotalFuente BIGINT;

    SET @TransaccionInicial = @@TRANCOUNT;
    SET @FilasCargadas = 0;

    IF @LoteID IS NULL
    BEGIN
        THROW 53301,
              'El LoteID es obligatorio.',
              1;
    END;

    BEGIN TRY
        IF @TransaccionInicial = 0
        BEGIN
            BEGIN TRANSACTION;
        END;
        ELSE
        BEGIN
            SAVE TRANSACTION CargarAnemiaFuente_Save;
        END;

        /* Validar y bloquear el lote durante la carga */
        SELECT
            @DatasetLote = L.Dataset,
            @EstadoLote = L.Estado
        FROM etl.LoteCarga AS L WITH (UPDLOCK, HOLDLOCK)
        WHERE L.LoteID = @LoteID;

        IF @DatasetLote IS NULL
        BEGIN
            THROW 53302,
                  'El lote indicado no existe.',
                  1;
        END;

        IF @DatasetLote <> 'ANEMIA'
        BEGIN
            THROW 53303,
                  'El lote no pertenece al dataset ANEMIA.',
                  1;
        END;

        IF @EstadoLote <> 'INICIADO'
        BEGIN
            THROW 53304,
                  'El lote debe encontrarse en estado INICIADO.',
                  1;
        END;

        IF EXISTS
        (
            SELECT 1
            FROM etl.AnemiaStaging
            WHERE LoteID = @LoteID
        )
        BEGIN
            THROW 53305,
                  'El lote ya contiene filas en AnemiaStaging.',
                  1;
        END;

        SELECT @TotalFuente = COUNT_BIG(*)
        FROM etl.AnemiaFuente WITH (HOLDLOCK);

        IF @TotalFuente = 0
        BEGIN
            THROW 53306,
                  'AnemiaFuente no contiene datos para cargar.',
                  1;
        END;

        IF @TotalFuente > 2147483647
        BEGIN
            THROW 53307,
                  'La cantidad de filas supera la capacidad de NumeroFila.',
                  1;
        END;

        /*======================================================
          CARGA MASIVA BASADA EN CONJUNTOS
        ======================================================*/

        ;WITH FuenteNumerada AS
        (
            SELECT
                ROW_NUMBER() OVER
                (
                    ORDER BY FuenteID
                ) AS NumeroFila,

                id_ubigeo,
                id_persona,
                Edad,
                Tipo_edad,
                Sexo,
                Fecha_atencion,
                Etapa,
                Diagnostico,
                Tipo_Dx,
                id_eess
            FROM etl.AnemiaFuente
        )
        INSERT INTO etl.AnemiaStaging
        (
            LoteID,
            NumeroFila,
            id_ubigeo,
            id_persona,
            Edad,
            Tipo_edad,
            Sexo,
            Fecha_atencion,
            Etapa,
            Diagnostico,
            Tipo_Dx,
            id_eess,
            EstadoValidacion,
            TieneObservaciones,
            HashRegistro
        )
        SELECT
            @LoteID,
            CONVERT(INT, F.NumeroFila),
            F.id_ubigeo,
            F.id_persona,
            F.Edad,
            F.Tipo_edad,
            F.Sexo,
            F.Fecha_atencion,
            F.Etapa,
            F.Diagnostico,
            F.Tipo_Dx,
            F.id_eess,
            'PENDIENTE',
            0,

            HASHBYTES('SHA2_256', CONVERT(VARBINARY(MAX),
                (SELECT F.id_ubigeo, F.id_persona, F.Edad, F.Tipo_edad, F.Sexo, F.Fecha_atencion, F.Etapa, F.Diagnostico, F.Tipo_Dx, F.id_eess
                 FOR JSON PATH, WITHOUT_ARRAY_WRAPPER, INCLUDE_NULL_VALUES)))
        FROM FuenteNumerada AS F;

        SET @FilasCargadas = @@ROWCOUNT;

        IF CONVERT(BIGINT, @FilasCargadas) <> @TotalFuente
        BEGIN
            THROW 53308,
                  'No todas las filas fuente fueron trasladadas a staging.',
                  1;
        END;

        UPDATE etl.LoteCarga
        SET
            Estado = 'CARGADO',
            RegistrosRecibidos = @FilasCargadas,
            RegistrosAceptados = 0,
            RegistrosRechazados = 0,
            RegistrosObservados = 0,
            Mensaje =
                N'Carga masiva recibida en staging. Pendiente de validación.'
        WHERE LoteID = @LoteID;

        IF @TransaccionInicial = 0
        BEGIN
            COMMIT TRANSACTION;
        END;
    END TRY
    BEGIN CATCH
        IF @TransaccionInicial = 0
           AND XACT_STATE() <> 0
        BEGIN
            ROLLBACK TRANSACTION;
        END;
        ELSE IF @TransaccionInicial > 0
                AND XACT_STATE() = 1
        BEGIN
            ROLLBACK TRANSACTION CargarAnemiaFuente_Save;
        END;

        SET @FilasCargadas = 0;

        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE etl.usp_ValidarLoteAnemia
    @LoteID             BIGINT,
    @FilasAceptadas     INT OUTPUT,
    @FilasRechazadas    INT OUTPUT,
    @FilasObservadas    INT OUTPUT,
    @TotalHallazgos     INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @TransaccionInicial INT;
    DECLARE @Dataset VARCHAR(20);
    DECLARE @Estado VARCHAR(25);
    DECLARE @RegistrosRecibidos INT;
    DECLARE @TotalStaging BIGINT;

    SET @TransaccionInicial = @@TRANCOUNT;
    SET @FilasAceptadas = 0;
    SET @FilasRechazadas = 0;
    SET @FilasObservadas = 0;
    SET @TotalHallazgos = 0;

    IF @LoteID IS NULL
    BEGIN
        THROW 53401,
              'El LoteID es obligatorio.',
              1;
    END;

    BEGIN TRY
        IF @TransaccionInicial = 0
        BEGIN
            BEGIN TRANSACTION;
        END;
        ELSE
        BEGIN
            SAVE TRANSACTION ValidarAnemia_Save;
        END;

        /*======================================================
          1. VALIDAR EL LOTE
        ======================================================*/

        SELECT
            @Dataset = L.Dataset,
            @Estado = L.Estado,
            @RegistrosRecibidos = L.RegistrosRecibidos
        FROM etl.LoteCarga AS L WITH (UPDLOCK, HOLDLOCK)
        WHERE L.LoteID = @LoteID;

        IF @Dataset IS NULL
        BEGIN
            THROW 53402,
                  'El lote indicado no existe.',
                  1;
        END;

        IF @Dataset <> 'ANEMIA'
        BEGIN
            THROW 53403,
                  'El lote no pertenece al dataset ANEMIA.',
                  1;
        END;

        IF @Estado <> 'CARGADO'
        BEGIN
            THROW 53404,
                  'El lote debe encontrarse en estado CARGADO.',
                  1;
        END;

        SELECT @TotalStaging = COUNT_BIG(*)
        FROM etl.AnemiaStaging WITH (HOLDLOCK)
        WHERE LoteID = @LoteID;

        IF @TotalStaging = 0 OR @TotalStaging <> @RegistrosRecibidos
        BEGIN
            THROW 53405,
                  'El total de staging no coincide con los registros recibidos.',
                  1;
        END;

        IF EXISTS
        (
            SELECT 1
            FROM etl.AnemiaStaging
            WHERE LoteID = @LoteID
              AND EstadoValidacion <> 'PENDIENTE'
        )
        BEGIN
            THROW 53406,
                  'El lote contiene filas que ya fueron validadas.',
                  1;
        END;

        IF EXISTS
        (
            SELECT 1
            FROM etl.ErrorAnemia AS E
            INNER JOIN etl.AnemiaStaging AS S
                ON S.StagingID = E.StagingID
            WHERE S.LoteID = @LoteID
        )
        BEGIN
            THROW 53407,
                  'El lote ya contiene hallazgos de validación.',
                  1;
        END;

        UPDATE etl.LoteCarga
        SET
            Estado = 'PROCESANDO',
            Mensaje = N'Validación de calidad en ejecución.'
        WHERE LoteID = @LoteID;

        /*======================================================
          2. NORMALIZAR TEMPORALMENTE SIN ALTERAR STAGING
        ======================================================*/

        CREATE TABLE #ValidacionAnemia
        (
            StagingID          BIGINT NOT NULL
                PRIMARY KEY CLUSTERED,

            UbigeoTexto        NVARCHAR(100) NULL,
            PersonaTexto       NVARCHAR(100) NULL,
            EdadTexto          NVARCHAR(100) NULL,
            TipoEdadTexto      NVARCHAR(100) NULL,
            SexoTexto          NVARCHAR(100) NULL,
            FechaTexto         NVARCHAR(100) NULL,
            EtapaTexto         NVARCHAR(100) NULL,
            DiagnosticoTexto   NVARCHAR(100) NULL,
            TipoDxTexto        NVARCHAR(100) NULL,
            EessTexto          NVARCHAR(100) NULL,

            UbigeoInt          INT NULL,
            PersonaInt         INT NULL,
            EdadInt            INT NULL,
            TipoEdadNorm       NVARCHAR(100) NULL,
            SexoNorm           NVARCHAR(100) NULL,
            FechaNorm          DATE NULL,
            EtapaCalculada     VARCHAR(10) NULL,
            DiagnosticoNorm    NVARCHAR(100) NULL,
            TipoDxNorm         NVARCHAR(100) NULL,
            EessNumero         BIGINT NULL,
            CodigoEess         CHAR(8) NULL
        );

        INSERT INTO #ValidacionAnemia
        (
            StagingID,
            UbigeoTexto,
            PersonaTexto,
            EdadTexto,
            TipoEdadTexto,
            SexoTexto,
            FechaTexto,
            EtapaTexto,
            DiagnosticoTexto,
            TipoDxTexto,
            EessTexto,
            UbigeoInt,
            PersonaInt,
            EdadInt,
            TipoEdadNorm,
            SexoNorm,
            FechaNorm,
            DiagnosticoNorm,
            TipoDxNorm,
            EessNumero
        )
        SELECT
            S.StagingID,
            T.UbigeoTexto,
            T.PersonaTexto,
            T.EdadTexto,
            T.TipoEdadTexto,
            T.SexoTexto,
            T.FechaTexto,
            T.EtapaTexto,
            T.DiagnosticoTexto,
            T.TipoDxTexto,
            T.EessTexto,

            TRY_CONVERT(INT, T.UbigeoTexto),
            TRY_CONVERT(INT, T.PersonaTexto),
            TRY_CONVERT(INT, T.EdadTexto),
            UPPER(T.TipoEdadTexto),
            UPPER(T.SexoTexto),

            CASE
                WHEN LEN(T.FechaTexto) = 8
                 AND T.FechaTexto NOT LIKE '%[^0-9]%'
                THEN TRY_CONVERT(DATE, T.FechaTexto, 112)
            END,

            UPPER(T.DiagnosticoTexto),
            UPPER(T.TipoDxTexto),
            TRY_CONVERT(BIGINT, T.EessTexto)
        FROM etl.AnemiaStaging AS S
        CROSS APPLY
        (
            SELECT
                NULLIF(LTRIM(RTRIM(S.id_ubigeo)), N''),
                NULLIF(LTRIM(RTRIM(S.id_persona)), N''),
                NULLIF(LTRIM(RTRIM(S.Edad)), N''),
                NULLIF(LTRIM(RTRIM(S.Tipo_edad)), N''),
                NULLIF(LTRIM(RTRIM(S.Sexo)), N''),
                NULLIF(LTRIM(RTRIM(S.Fecha_atencion)), N''),
                NULLIF(LTRIM(RTRIM(S.Etapa)), N''),
                NULLIF(LTRIM(RTRIM(S.Diagnostico)), N''),
                NULLIF(LTRIM(RTRIM(S.Tipo_Dx)), N''),
                NULLIF(LTRIM(RTRIM(S.id_eess)), N'')
        ) AS T
        (
            UbigeoTexto,
            PersonaTexto,
            EdadTexto,
            TipoEdadTexto,
            SexoTexto,
            FechaTexto,
            EtapaTexto,
            DiagnosticoTexto,
            TipoDxTexto,
            EessTexto
        )
        WHERE S.LoteID = @LoteID;

        UPDATE #ValidacionAnemia
        SET
            EtapaCalculada =
                salud.fn_ClasificarEtapaVida
                (
                    CONVERT(SMALLINT, EdadInt),
                    CONVERT(CHAR(1), TipoEdadNorm)
                )
        WHERE EdadInt BETWEEN 0 AND 130
          AND TipoEdadNorm IN ('A', 'M', 'D');

        UPDATE #ValidacionAnemia
        SET CodigoEess =
            RIGHT
            (
                REPLICATE('0', 8) + EessTexto,
                8
            )
        WHERE EessNumero BETWEEN 1 AND 99999999
          AND EessTexto NOT LIKE '%[^0-9]%';

        /*======================================================
          3. ERRORES Y ADVERTENCIAS GENERALES
        ======================================================*/

        INSERT INTO etl.ErrorAnemia
        (
            StagingID,
            TipoHallazgo,
            CodigoHallazgo,
            Campo,
            ValorOriginal,
            Descripcion
        )
        SELECT
            V.StagingID,
            H.TipoHallazgo,
            H.CodigoHallazgo,
            H.Campo,
            H.ValorOriginal,
            H.Descripcion
        FROM #ValidacionAnemia AS V
        CROSS APPLY
        (
            VALUES
            (
                CASE
                    WHEN V.PersonaTexto IS NULL
                      OR V.PersonaTexto LIKE '%[^0-9]%'
                      OR V.PersonaInt IS NULL
                      OR V.PersonaInt <= 0
                    THEN 'ERROR'
                END,
                'ANE001',
                N'id_persona',
                V.PersonaTexto,
                N'El identificador de persona debe ser un entero positivo.'
            ),
            (
                CASE
                    WHEN V.EdadTexto IS NULL
                      OR V.EdadTexto LIKE '%[^0-9]%'
                      OR V.EdadInt IS NULL
                      OR V.EdadInt NOT BETWEEN 0 AND 130
                    THEN 'ERROR'
                END,
                'ANE002',
                N'Edad',
                V.EdadTexto,
                N'La edad debe ser un entero entre 0 y 130.'
            ),
            (
                CASE
                    WHEN V.FechaNorm IS NULL
                    THEN 'ERROR'
                END,
                'ANE003',
                N'Fecha_atencion',
                V.FechaTexto,
                N'La fecha debe ser válida y utilizar AAAAMMDD.'
            ),
            (
                CASE
                    WHEN V.SexoNorm IS NULL
                      OR V.SexoNorm NOT IN ('M', 'F')
                    THEN 'ERROR'
                END,
                'ANE004',
                N'Sexo',
                V.SexoTexto,
                N'El sexo debe corresponder a M o F.'
            ),
            (
                CASE
                    WHEN V.DiagnosticoNorm IS NULL
                      OR LEN(V.DiagnosticoNorm) > 10
                    THEN 'ERROR'
                END,
                'ANE005',
                N'Diagnostico',
                V.DiagnosticoTexto,
                N'El diagnóstico es obligatorio y admite hasta 10 caracteres.'
            ),
            (
                CASE
                    WHEN V.TipoDxNorm IS NULL
                      OR V.TipoDxNorm NOT IN ('D', 'P', 'R')
                    THEN 'ERROR'
                END,
                'ANE006',
                N'Tipo_Dx',
                V.TipoDxTexto,
                N'El tipo de diagnóstico debe corresponder a D, P o R.'
            ),
            (
                CASE
                    WHEN V.EessTexto IS NULL
                      OR V.EessTexto LIKE '%[^0-9]%'
                      OR V.EessNumero IS NULL
                      OR V.EessNumero NOT BETWEEN 1 AND 99999999
                      OR LEN(V.EessTexto) > 8
                    THEN 'ERROR'
                END,
                'ANE007',
                N'id_eess',
                V.EessTexto,
                N'El establecimiento debe ser un número positivo de hasta ocho dígitos.'
            ),
            (
                CASE
                    WHEN V.TipoEdadNorm IS NULL
                      OR V.TipoEdadNorm NOT IN ('A', 'M', 'D')
                    THEN 'ERROR'
                END,
                'ANE008',
                N'Tipo_edad',
                V.TipoEdadTexto,
                N'El tipo de edad debe corresponder a A, M o D.'
            ),
            (
                CASE
                    WHEN V.UbigeoTexto IS NOT NULL
                     AND
                     (
                        V.UbigeoTexto LIKE '%[^0-9]%'
                        OR V.UbigeoInt IS NULL
                        OR V.UbigeoInt <= 0
                     )
                    THEN 'ERROR'
                END,
                'ANE009',
                N'id_ubigeo',
                V.UbigeoTexto,
                N'El UBIGEO informado debe ser un entero positivo.'
            ),
            (
                CASE
                    WHEN V.UbigeoTexto IS NULL
                    THEN 'ADVERTENCIA'
                END,
                'ANE101',
                N'id_ubigeo',
                V.UbigeoTexto,
                N'La fuente no proporcionó un UBIGEO.'
            ),
            (
                CASE
                    WHEN V.TipoEdadTexto COLLATE Latin1_General_100_BIN2
                         <>
                         UPPER(V.TipoEdadTexto)
                         COLLATE Latin1_General_100_BIN2
                    THEN 'ADVERTENCIA'
                END,
                'ANE102',
                N'Tipo_edad',
                V.TipoEdadTexto,
                N'El tipo de edad será normalizado a mayúscula.'
            ),
            (
                CASE
                    WHEN V.TipoDxTexto COLLATE Latin1_General_100_BIN2
                         <>
                         UPPER(V.TipoDxTexto)
                         COLLATE Latin1_General_100_BIN2
                    THEN 'ADVERTENCIA'
                END,
                'ANE102',
                N'Tipo_Dx',
                V.TipoDxTexto,
                N'El tipo de diagnóstico será normalizado a mayúscula.'
            ),
            (
                CASE
                    WHEN V.EtapaCalculada IS NOT NULL
                     AND
                     (
                        V.EtapaTexto IS NULL
                        OR V.EtapaTexto <> V.EtapaCalculada
                     )
                    THEN 'ADVERTENCIA'
                END,
                'ANE103',
                N'Etapa',
                V.EtapaTexto,
                N'La etapa informada no coincide con la edad y será recalculada.'
            )
        ) AS H
        (
            TipoHallazgo,
            CodigoHallazgo,
            Campo,
            ValorOriginal,
            Descripcion
        )
        WHERE H.TipoHallazgo IS NOT NULL;

        /*======================================================
          4. POSIBLES CONFLICTOS ENTRE REGISTROS
        ======================================================*/

        ;WITH GruposConConflicto AS
        (
            SELECT
                V.PersonaInt,
                V.FechaNorm,
                V.DiagnosticoNorm,
                V.TipoDxNorm,
                V.CodigoEess
            FROM #ValidacionAnemia AS V
            WHERE NOT EXISTS
            (
                SELECT 1
                FROM etl.ErrorAnemia AS E
                WHERE E.StagingID = V.StagingID
                  AND E.TipoHallazgo = 'ERROR'
            )
            GROUP BY
                V.PersonaInt,
                V.FechaNorm,
                V.DiagnosticoNorm,
                V.TipoDxNorm,
                V.CodigoEess
            HAVING
                COUNT_BIG(*) > 1
                AND COUNT
                (
                    DISTINCT CONCAT
                    (
                        COALESCE
                        (
                            CONVERT
                            (
                                NVARCHAR(20),
                                V.UbigeoInt
                            ),
                            N'<NULL>'
                        ),
                        N'|',
                        V.EdadInt,
                        N'|',
                        V.TipoEdadNorm
                    )
                ) > 1
        )
        INSERT INTO etl.ErrorAnemia
        (
            StagingID,
            TipoHallazgo,
            CodigoHallazgo,
            Campo,
            ValorOriginal,
            Descripcion
        )
        SELECT
            V.StagingID,
            'ADVERTENCIA',
            'ANE104',
            N'ClaveClinica',
            CONCAT
            (
                V.PersonaInt,
                N'|',
                CONVERT
                (
                    CHAR(8),
                    V.FechaNorm,
                    112
                ),
                N'|',
                V.DiagnosticoNorm,
                N'|',
                V.TipoDxNorm,
                N'|',
                V.CodigoEess
            ),
            N'Existen registros con la misma clave clínica y atributos demográficos diferentes.'
        FROM #ValidacionAnemia AS V
        INNER JOIN GruposConConflicto AS G
            ON G.PersonaInt = V.PersonaInt
           AND G.FechaNorm = V.FechaNorm
           AND G.DiagnosticoNorm = V.DiagnosticoNorm
           AND G.TipoDxNorm = V.TipoDxNorm
           AND G.CodigoEess = V.CodigoEess;

        /*======================================================
          5. CLASIFICAR CADA FILA
        ======================================================*/

        UPDATE S
        SET
            EstadoValidacion =
                CASE
                    WHEN EXISTS
                    (
                        SELECT 1
                        FROM etl.ErrorAnemia AS E
                        WHERE E.StagingID = S.StagingID
                          AND E.TipoHallazgo = 'ERROR'
                    )
                    THEN 'RECHAZADO'
                    ELSE 'ACEPTADO'
                END,

            TieneObservaciones =
                CASE
                    WHEN EXISTS
                    (
                        SELECT 1
                        FROM etl.ErrorAnemia AS E
                        WHERE E.StagingID = S.StagingID
                          AND E.TipoHallazgo = 'ADVERTENCIA'
                    )
                    THEN 1
                    ELSE 0
                END,

            FechaValidacion = SYSDATETIME()
        FROM etl.AnemiaStaging AS S
        WHERE S.LoteID = @LoteID;

        SELECT
            @FilasAceptadas =
                SUM
                (
                    CASE
                        WHEN EstadoValidacion = 'ACEPTADO'
                        THEN 1
                        ELSE 0
                    END
                ),

            @FilasRechazadas =
                SUM
                (
                    CASE
                        WHEN EstadoValidacion = 'RECHAZADO'
                        THEN 1
                        ELSE 0
                    END
                )
        FROM etl.AnemiaStaging
        WHERE LoteID = @LoteID;

        /* Filas únicas que contienen por lo menos una advertencia */
SELECT
    @FilasObservadas =
        COUNT(DISTINCT E.StagingID)
FROM etl.ErrorAnemia AS E
INNER JOIN etl.AnemiaStaging AS S
    ON S.StagingID = E.StagingID
WHERE S.LoteID = @LoteID
  AND E.TipoHallazgo = 'ADVERTENCIA';

/* Total de errores y advertencias registrados */
SELECT
    @TotalHallazgos =
        COUNT(*)
FROM etl.ErrorAnemia AS E
INNER JOIN etl.AnemiaStaging AS S
    ON S.StagingID = E.StagingID
WHERE S.LoteID = @LoteID;

        IF @FilasAceptadas + @FilasRechazadas
           <> @RegistrosRecibidos
        BEGIN
            THROW 53408,
                  'La clasificación no coincide con los registros recibidos.',
                  1;
        END;

        UPDATE etl.LoteCarga
        SET
            Estado = 'PROCESANDO',
            RegistrosAceptados = @FilasAceptadas,
            RegistrosRechazados = @FilasRechazadas,
            RegistrosObservados = @FilasObservadas,
            Mensaje =
                N'Validación terminada. Pendiente de publicación en la tabla definitiva.'
        WHERE LoteID = @LoteID;

        IF @TransaccionInicial = 0
        BEGIN
            COMMIT TRANSACTION;
        END;
    END TRY
    BEGIN CATCH
        IF @TransaccionInicial = 0
           AND XACT_STATE() <> 0
        BEGIN
            ROLLBACK TRANSACTION;
        END;
        ELSE IF @TransaccionInicial > 0
                AND XACT_STATE() = 1
        BEGIN
            ROLLBACK TRANSACTION ValidarAnemia_Save;
        END;

        SET @FilasAceptadas = 0;
        SET @FilasRechazadas = 0;
        SET @FilasObservadas = 0;
        SET @TotalHallazgos = 0;

        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE etl.usp_PublicarLoteAnemia
    @LoteID             BIGINT,
    @FilasPublicadas    INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @TransaccionInicial INT;
    DECLARE @Dataset VARCHAR(20);
    DECLARE @Estado VARCHAR(25);
    DECLARE @RegistrosRecibidos INT;
    DECLARE @RegistrosAceptados INT;
    DECLARE @RegistrosRechazados INT;
    DECLARE @RegistrosObservados INT;
    DECLARE @AceptadosStaging BIGINT;

    SET @TransaccionInicial = @@TRANCOUNT;
    SET @FilasPublicadas = 0;

    IF @LoteID IS NULL
    BEGIN
        THROW 53501,
              'El LoteID es obligatorio.',
              1;
    END;

    BEGIN TRY
        IF @TransaccionInicial = 0
        BEGIN
            BEGIN TRANSACTION;
        END;
        ELSE
        BEGIN
            SAVE TRANSACTION PublicarAnemia_Save;
        END;

        /*======================================================
          1. VALIDAR EL ESTADO DEL LOTE
        ======================================================*/

        SELECT
            @Dataset = L.Dataset,
            @Estado = L.Estado,
            @RegistrosRecibidos = L.RegistrosRecibidos,
            @RegistrosAceptados = L.RegistrosAceptados,
            @RegistrosRechazados = L.RegistrosRechazados,
            @RegistrosObservados = L.RegistrosObservados
        FROM etl.LoteCarga AS L WITH (UPDLOCK, HOLDLOCK)
        WHERE L.LoteID = @LoteID;

        IF @Dataset IS NULL
        BEGIN
            THROW 53502,
                  'El lote indicado no existe.',
                  1;
        END;

        IF @Dataset <> 'ANEMIA'
        BEGIN
            THROW 53503,
                  'El lote no pertenece al dataset ANEMIA.',
                  1;
        END;

        IF @Estado <> 'PROCESANDO'
        BEGIN
            THROW 53504,
                  'El lote debe estar validado y en estado PROCESANDO.',
                  1;
        END;

        IF @RegistrosAceptados + @RegistrosRechazados
           <> @RegistrosRecibidos
        BEGIN
            THROW 53505,
                  'Los contadores del lote no son coherentes.',
                  1;
        END;

        SELECT
            @AceptadosStaging = COUNT_BIG(*)
        FROM etl.AnemiaStaging WITH (HOLDLOCK)
        WHERE LoteID = @LoteID
          AND EstadoValidacion = 'ACEPTADO';

        IF @AceptadosStaging <> @RegistrosAceptados
        BEGIN
            THROW 53506,
                  'Las filas aceptadas de staging no coinciden con el lote.',
                  1;
        END;

        IF EXISTS
        (
            SELECT 1
            FROM salud.AnemiaAtencion
            WHERE LoteID = @LoteID
        )
        BEGIN
            THROW 53507,
                  'El lote ya fue publicado en AnemiaAtencion.',
                  1;
        END;

        /*======================================================
          2. PUBLICAR LAS FILAS ACEPTADAS
        ======================================================*/

        INSERT INTO salud.AnemiaAtencion
        (
            AnemiaStagingID,
            LoteID,
            IdUbigeoFuente,
            IdPersona,
            Edad,
            TipoEdad,
            Sexo,
            FechaAtencion,
            Etapa,
            Diagnostico,
            TipoDx,
            CodigoEessFuente,
            EstablecimientoID
        )
        SELECT
            S.StagingID,
            S.LoteID,

            TRY_CONVERT
            (
                INT,
                NULLIF
                (
                    LTRIM(RTRIM(S.id_ubigeo)),
                    N''
                )
            ),

            CONVERT
            (
                INT,
                LTRIM(RTRIM(S.id_persona))
            ),

            CONVERT
            (
                TINYINT,
                LTRIM(RTRIM(S.Edad))
            ),

            CONVERT
            (
                CHAR(1),
                UPPER(LTRIM(RTRIM(S.Tipo_edad)))
            ),

            CONVERT
            (
                CHAR(1),
                UPPER(LTRIM(RTRIM(S.Sexo)))
            ),

            CONVERT
            (
                DATE,
                LTRIM(RTRIM(S.Fecha_atencion)),
                112
            ),

            salud.fn_ClasificarEtapaVida
            (
                CONVERT
                (
                    SMALLINT,
                    LTRIM(RTRIM(S.Edad))
                ),
                CONVERT
                (
                    CHAR(1),
                    UPPER(LTRIM(RTRIM(S.Tipo_edad)))
                )
            ),

            CONVERT
            (
                VARCHAR(10),
                UPPER(LTRIM(RTRIM(S.Diagnostico)))
            ),

            CONVERT
            (
                CHAR(1),
                UPPER(LTRIM(RTRIM(S.Tipo_Dx)))
            ),

            C.CodigoEess,

            E.EstablecimientoID
        FROM etl.AnemiaStaging AS S
        CROSS APPLY
        (
            SELECT
                CONVERT
                (
                    CHAR(8),
                    RIGHT
                    (
                        REPLICATE('0', 8)
                        + LTRIM(RTRIM(S.id_eess)),
                        8
                    )
                ) AS CodigoEess
        ) AS C
        LEFT JOIN salud.Establecimiento AS E
            ON E.CodigoUnico = C.CodigoEess
        WHERE S.LoteID = @LoteID
          AND S.EstadoValidacion = 'ACEPTADO';

        /*
          Se cuenta desde la tabla porque los triggers también
          ejecutan sentencias y podrían modificar @@ROWCOUNT.
        */
        SELECT
            @FilasPublicadas =
                COUNT(*)
        FROM salud.AnemiaAtencion
        WHERE LoteID = @LoteID;

        IF @FilasPublicadas <> @RegistrosAceptados
        BEGIN
            THROW 53508,
                  'La cantidad publicada no coincide con las filas aceptadas.',
                  1;
        END;

        /*======================================================
          3. FINALIZAR EL LOTE
        ======================================================*/

        UPDATE etl.LoteCarga
        SET
            Estado =
                CASE
                    WHEN @RegistrosRechazados > 0
                      OR @RegistrosObservados > 0
                    THEN 'CON OBSERVACIONES'
                    ELSE 'COMPLETADO'
                END,

            FechaFin = SYSDATETIME(),

            Mensaje =
                CONCAT
                (
                    N'Proceso finalizado. Publicadas: ',
                    @FilasPublicadas,
                    N'; rechazadas: ',
                    @RegistrosRechazados,
                    N'; observadas: ',
                    @RegistrosObservados,
                    N'.'
                )
        WHERE LoteID = @LoteID;

        IF @TransaccionInicial = 0
        BEGIN
            COMMIT TRANSACTION;
        END;
    END TRY
    BEGIN CATCH
        IF @TransaccionInicial = 0
           AND XACT_STATE() <> 0
        BEGIN
            ROLLBACK TRANSACTION;
        END;
        ELSE IF @TransaccionInicial > 0
                AND XACT_STATE() = 1
        BEGIN
            ROLLBACK TRANSACTION PublicarAnemia_Save;
        END;

        SET @FilasPublicadas = 0;

        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE etl.usp_CargarIpressFuenteEnStaging
    @LoteID         BIGINT,
    @FilasCargadas  INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @TransaccionInicial INT;
    DECLARE @DatasetLote VARCHAR(20);
    DECLARE @EstadoLote VARCHAR(25);
    DECLARE @TotalFuente BIGINT;

    SET @TransaccionInicial = @@TRANCOUNT;
    SET @FilasCargadas = 0;

    /* 1. Validación básica del parámetro */
    IF @LoteID IS NULL
    BEGIN
        THROW 53610,
              'El LoteID es obligatorio.',
              1;
    END;

    BEGIN TRY
        /* 2. Iniciar o proteger la transacción existente */
        IF @TransaccionInicial = 0
        BEGIN
            BEGIN TRANSACTION;
        END;
        ELSE
        BEGIN
            SAVE TRANSACTION CargarIpressFuente_Save;
        END;

        /* 3. Consultar y bloquear el lote durante la carga */
        SELECT
            @DatasetLote = L.Dataset,
            @EstadoLote = L.Estado
        FROM etl.LoteCarga AS L WITH (UPDLOCK, HOLDLOCK)
        WHERE L.LoteID = @LoteID;

        IF @DatasetLote IS NULL
        BEGIN
            THROW 53611,
                  'El lote indicado no existe.',
                  1;
        END;

        IF @DatasetLote <> 'IPRESS'
        BEGIN
            THROW 53612,
                  'El lote indicado no pertenece al dataset IPRESS.',
                  1;
        END;

        IF @EstadoLote <> 'INICIADO'
        BEGIN
            THROW 53613,
                  'El lote IPRESS debe encontrarse en estado INICIADO.',
                  1;
        END;

        /* 4. Verificar la fuente */
        SELECT
            @TotalFuente = COUNT_BIG(*)
        FROM etl.IpressFuente;

        IF @TotalFuente = 0
        BEGIN
            THROW 53614,
                  'La tabla etl.IpressFuente no contiene registros.',
                  1;
        END;

        IF @TotalFuente > 2147483647
        BEGIN
            THROW 53615,
                  'La cantidad de filas supera la capacidad de NumeroFila.',
                  1;
        END;

        /* 5. Evitar una carga duplicada */
        IF EXISTS
        (
            SELECT 1
            FROM etl.IpressStaging
            WHERE LoteID = @LoteID
        )
        BEGIN
            THROW 53616,
                  'El lote ya contiene registros en IpressStaging.',
                  1;
        END;

        /* 6. Trasladar los datos originales hacia staging */
        INSERT INTO etl.IpressStaging
        (
            LoteID,
            NumeroFila,
            Institucion,
            CodigoUnico,
            NombreEstablecimiento,
            Clasificacion,
            Tipo,
            Departamento,
            Provincia,
            Distrito,
            Ubigeo,
            Direccion,
            CodigoDisa,
            CodigoRed,
            CodigoMicrorred,
            Disa,
            Red,
            Microrred,
            CodigoUE,
            UnidadEjecutora,
            Categoria,
            Telefono,
            TipoDocumentoCategorizacion,
            NumeroDocumentoCategorizacion,
            Horario,
            InicioActividad,
            DirectorResponsable,
            Estado,
            Situacion,
            Condicion,
            Inspeccion,
            Norte,
            Este,
            Cota,
            Camas,
            HashRegistro
        )
        SELECT
            @LoteID,
            CONVERT(INT, F.IpressFuenteID),
            F.Institucion,
            F.CodigoUnico,
            F.NombreEstablecimiento,
            F.Clasificacion,
            F.Tipo,
            F.Departamento,
            F.Provincia,
            F.Distrito,
            F.Ubigeo,
            F.Direccion,
            F.CodigoDisa,
            F.CodigoRed,
            F.CodigoMicrorred,
            F.Disa,
            F.Red,
            F.Microrred,
            F.CodigoUE,
            F.UnidadEjecutora,
            F.Categoria,
            F.Telefono,
            F.TipoDocumentoCategorizacion,
            F.NumeroDocumentoCategorizacion,
            F.Horario,
            F.InicioActividad,
            F.DirectorResponsable,
            F.Estado,
            F.Situacion,
            F.Condicion,
            F.Inspeccion,
            F.Norte,
            F.Este,
            F.Cota,
            F.Camas,

            HASHBYTES
            (
                'SHA2_256',
                CONVERT
                (
                    VARBINARY(MAX),
                    (
                        SELECT
                            F.Institucion,
                            F.CodigoUnico,
                            F.NombreEstablecimiento,
                            F.Clasificacion,
                            F.Tipo,
                            F.Departamento,
                            F.Provincia,
                            F.Distrito,
                            F.Ubigeo,
                            F.Direccion,
                            F.CodigoDisa,
                            F.CodigoRed,
                            F.CodigoMicrorred,
                            F.Disa,
                            F.Red,
                            F.Microrred,
                            F.CodigoUE,
                            F.UnidadEjecutora,
                            F.Categoria,
                            F.Telefono,
                            F.TipoDocumentoCategorizacion,
                            F.NumeroDocumentoCategorizacion,
                            F.Horario,
                            F.InicioActividad,
                            F.DirectorResponsable,
                            F.Estado,
                            F.Situacion,
                            F.Condicion,
                            F.Inspeccion,
                            F.Norte,
                            F.Este,
                            F.Cota,
                            F.Camas
                        FOR JSON PATH,
                            WITHOUT_ARRAY_WRAPPER,
                            INCLUDE_NULL_VALUES
                    )
                )
            )
        FROM etl.IpressFuente AS F;

        /* 7. Comprobar la cantidad realmente trasladada */
        SELECT
            @FilasCargadas = COUNT(*)
        FROM etl.IpressStaging
        WHERE LoteID = @LoteID;

        IF @FilasCargadas <> @TotalFuente
        BEGIN
            THROW 53617,
                  'La cantidad cargada en staging no coincide con la fuente.',
                  1;
        END;

        /* 8. Actualizar el control del lote */
        UPDATE etl.LoteCarga
        SET
            Estado = 'CARGADO',
            RegistrosRecibidos = @FilasCargadas,
            Mensaje = CONCAT
            (
                N'Recepción IPRESS completada. Filas recibidas: ',
                @FilasCargadas,
                N'. Pendiente de validación.'
            )
        WHERE LoteID = @LoteID;

        /* 9. Confirmar la transacción propia */
        IF @TransaccionInicial = 0
        BEGIN
            COMMIT TRANSACTION;
        END;
    END TRY
    BEGIN CATCH
        IF @TransaccionInicial = 0
           AND XACT_STATE() <> 0
        BEGIN
            ROLLBACK TRANSACTION;
        END;
        ELSE IF @TransaccionInicial > 0
                AND XACT_STATE() = 1
        BEGIN
            ROLLBACK TRANSACTION CargarIpressFuente_Save;
        END;

        SET @FilasCargadas = 0;

        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE etl.usp_ValidarLoteIpress
    @LoteID              BIGINT,
    @FilasAceptadas      INT OUTPUT,
    @FilasRechazadas     INT OUTPUT,
    @FilasObservadas     INT OUTPUT,
    @TotalHallazgos      INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @TransaccionInicial INT;
    DECLARE @Dataset VARCHAR(20);
    DECLARE @Estado VARCHAR(25);
    DECLARE @RegistrosRecibidos INT;
    DECLARE @TotalStaging BIGINT;

    SET @TransaccionInicial = @@TRANCOUNT;
    SET @FilasAceptadas = 0;
    SET @FilasRechazadas = 0;
    SET @FilasObservadas = 0;
    SET @TotalHallazgos = 0;

    IF @LoteID IS NULL
    BEGIN
        THROW 53701,
              'El LoteID es obligatorio.',
              1;
    END;

    BEGIN TRY
        IF @TransaccionInicial = 0
        BEGIN
            BEGIN TRANSACTION;
        END;
        ELSE
        BEGIN
            SAVE TRANSACTION ValidarIpress_Save;
        END;

        /* 1. Validar y bloquear el lote */
        SELECT
            @Dataset = L.Dataset,
            @Estado = L.Estado,
            @RegistrosRecibidos = L.RegistrosRecibidos
        FROM etl.LoteCarga AS L WITH (UPDLOCK, HOLDLOCK)
        WHERE L.LoteID = @LoteID;

        IF @Dataset IS NULL
        BEGIN
            THROW 53702,
                  'El lote indicado no existe.',
                  1;
        END;

        IF @Dataset <> 'IPRESS'
        BEGIN
            THROW 53703,
                  'El lote no pertenece al dataset IPRESS.',
                  1;
        END;

        IF @Estado <> 'CARGADO'
        BEGIN
            THROW 53704,
                  'El lote IPRESS debe encontrarse en estado CARGADO.',
                  1;
        END;

        /* 2. Comprobar el staging */
        SELECT
            @TotalStaging = COUNT_BIG(*)
        FROM etl.IpressStaging
        WHERE LoteID = @LoteID;

        IF @TotalStaging = 0
        BEGIN
            THROW 53705,
                  'El lote no contiene registros en IpressStaging.',
                  1;
        END;

        IF @TotalStaging <> @RegistrosRecibidos
        BEGIN
            THROW 53706,
                  'La cantidad de staging no coincide con el lote.',
                  1;
        END;

        IF EXISTS
        (
            SELECT 1
            FROM etl.ErrorIpress AS E
            INNER JOIN etl.IpressStaging AS S
                ON S.IpressStagingID = E.IPRESSStagingID
            WHERE S.LoteID = @LoteID
        )
        BEGIN
            THROW 53707,
                  'El lote ya contiene hallazgos de validación.',
                  1;
        END;

        /* 3. Analizar códigos repetidos */
        ;WITH Base AS
        (
            SELECT
                S.IpressStagingID,
                NULLIF
                (
                    LTRIM
                    (
                        RTRIM
                        (
                            REPLACE
                            (
                                S.CodigoUnico,
                                NCHAR(13),
                                N''
                            )
                        )
                    ),
                    N''
                ) AS CodigoUnicoLimpio,
                S.HashRegistro
            FROM etl.IpressStaging AS S
            WHERE S.LoteID = @LoteID
        ),
        Numerada AS
        (
            SELECT
                B.IpressStagingID,
                B.CodigoUnicoLimpio,
                B.HashRegistro,
                ROW_NUMBER() OVER
                (
                    PARTITION BY B.CodigoUnicoLimpio
                    ORDER BY B.IpressStagingID
                ) AS NumeroRepeticion
            FROM Base AS B
        ),
        Grupos AS
        (
            SELECT
                B.CodigoUnicoLimpio,
                COUNT_BIG(*) AS Repeticiones,
                COUNT(DISTINCT B.HashRegistro) AS VersionesDistintas
            FROM Base AS B
            WHERE B.CodigoUnicoLimpio IS NOT NULL
            GROUP BY B.CodigoUnicoLimpio
        )
        SELECT
            N.IpressStagingID,
            N.CodigoUnicoLimpio,
            N.NumeroRepeticion,
            G.Repeticiones,
            CASE
                WHEN G.VersionesDistintas > 1 THEN 1
                ELSE 0
            END AS TieneConflicto
        INTO #DuplicadosIpress
        FROM Numerada AS N
        LEFT JOIN Grupos AS G
            ON G.CodigoUnicoLimpio = N.CodigoUnicoLimpio;

        /* 4. Validar contenido y formatos */
        INSERT INTO etl.ErrorIpress
        (
            IPRESSStagingID,
            TipoHallazgo,
            CodigoHallazgo,
            Campo,
            ValorOriginal,
            Descripcion
        )
        SELECT
            S.IpressStagingID,
            H.TipoHallazgo,
            H.CodigoHallazgo,
            H.Campo,
            H.ValorOriginal,
            H.Descripcion
        FROM etl.IpressStaging AS S
        CROSS APPLY
        (
            SELECT
                NULLIF(LTRIM(RTRIM(REPLACE(S.Institucion, NCHAR(13), N''))), N'')
                    AS Institucion,
                NULLIF(LTRIM(RTRIM(REPLACE(S.CodigoUnico, NCHAR(13), N''))), N'')
                    AS CodigoUnico,
                NULLIF(LTRIM(RTRIM(REPLACE(S.NombreEstablecimiento, NCHAR(13), N''))), N'')
                    AS NombreEstablecimiento,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Clasificacion, NCHAR(13), N''))), N'')
                    AS Clasificacion,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Tipo, NCHAR(13), N''))), N'')
                    AS Tipo,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Departamento, NCHAR(13), N''))), N'')
                    AS Departamento,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Provincia, NCHAR(13), N''))), N'')
                    AS Provincia,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Distrito, NCHAR(13), N''))), N'')
                    AS Distrito,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Ubigeo, NCHAR(13), N''))), N'')
                    AS Ubigeo,
                NULLIF(LTRIM(RTRIM(REPLACE(S.InicioActividad, NCHAR(13), N''))), N'')
                    AS InicioActividad,
                NULLIF(LTRIM(RTRIM(REPLACE(S.DirectorResponsable, NCHAR(13), N''))), N'')
                    AS DirectorResponsable,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Estado, NCHAR(13), N''))), N'')
                    AS Estado,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Condicion, NCHAR(13), N''))), N'')
                    AS Condicion,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Horario, NCHAR(13), N''))), N'')
                    AS Horario,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Norte, NCHAR(13), N''))), N'')
                    AS Norte,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Este, NCHAR(13), N''))), N'')
                    AS Este,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Cota, NCHAR(13), N''))), N'')
                    AS Cota,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Camas, NCHAR(13), N''))), N'')
                    AS Camas
        ) AS N
        CROSS APPLY
        (
            VALUES
            (
                'ERROR',
                'IPR001',
                N'CodigoUnico',
                S.CodigoUnico,
                N'El código único es obligatorio.',
                CASE WHEN N.CodigoUnico IS NULL THEN 1 ELSE 0 END
            ),
            (
                'ERROR',
                'IPR002',
                N'CodigoUnico',
                S.CodigoUnico,
                N'El código único debe contener exactamente ocho dígitos.',
                CASE
                    WHEN N.CodigoUnico IS NOT NULL
                     AND
                     (
                         LEN(N.CodigoUnico) <> 8
                         OR N.CodigoUnico LIKE '%[^0-9]%'
                     )
                    THEN 1 ELSE 0
                END
            ),
            (
                'ERROR',
                'IPR003',
                N'Institucion',
                S.Institucion,
                N'La institución es obligatoria.',
                CASE WHEN N.Institucion IS NULL THEN 1 ELSE 0 END
            ),
            (
                'ERROR',
                'IPR004',
                N'NombreEstablecimiento',
                S.NombreEstablecimiento,
                N'El nombre del establecimiento es obligatorio.',
                CASE WHEN N.NombreEstablecimiento IS NULL THEN 1 ELSE 0 END
            ),
            (
                'ERROR',
                'IPR005',
                N'Departamento',
                S.Departamento,
                N'El departamento es obligatorio.',
                CASE WHEN N.Departamento IS NULL THEN 1 ELSE 0 END
            ),
            (
                'ERROR',
                'IPR006',
                N'Provincia',
                S.Provincia,
                N'La provincia es obligatoria.',
                CASE WHEN N.Provincia IS NULL THEN 1 ELSE 0 END
            ),
            (
                'ERROR',
                'IPR007',
                N'Distrito',
                S.Distrito,
                N'El distrito es obligatorio.',
                CASE WHEN N.Distrito IS NULL THEN 1 ELSE 0 END
            ),
            (
                'ERROR',
                'IPR008',
                N'Ubigeo',
                S.Ubigeo,
                N'El UBIGEO debe contener exactamente seis dígitos.',
                CASE
                    WHEN N.Ubigeo IS NULL
                      OR LEN(N.Ubigeo) <> 6
                      OR N.Ubigeo LIKE '%[^0-9]%'
                    THEN 1 ELSE 0
                END
            ),
            (
                'ERROR',
                'IPR009',
                N'Estado',
                S.Estado,
                N'El estado del establecimiento es obligatorio.',
                CASE WHEN N.Estado IS NULL THEN 1 ELSE 0 END
            ),
            (
                'ERROR',
                'IPR010',
                N'Condicion',
                S.Condicion,
                N'La condición del establecimiento es obligatoria.',
                CASE WHEN N.Condicion IS NULL THEN 1 ELSE 0 END
            ),
            (
                'ERROR',
                'IPR011',
                N'InicioActividad',
                S.InicioActividad,
                N'La fecha de inicio no tiene formato dd/mm/aaaa válido.',
                CASE
                    WHEN N.InicioActividad IS NOT NULL
                     AND TRY_CONVERT(DATE, N.InicioActividad, 103) IS NULL
                    THEN 1 ELSE 0
                END
            ),
            (
                'ERROR', 'IPR019', N'InicioActividad', S.InicioActividad,
                N'Fecha anterior a 1800: umbral de plausibilidad del proyecto, no una norma legal.',
                CASE WHEN TRY_CONVERT(DATE, N.InicioActividad, 103)
                          < CONVERT(DATE, '18000101', 112) THEN 1 ELSE 0 END
            ),
            (
                'ADVERTENCIA', 'IPR207', N'InicioActividad', S.InicioActividad,
                N'01/01/1900 se interpreta como marcador desconocido y se publica NULL; fuente conservada.',
                CASE WHEN TRY_CONVERT(DATE, N.InicioActividad, 103)
                          = CONVERT(DATE, '19000101', 112) THEN 1 ELSE 0 END
            ),
            (
                'ERROR',
                'IPR012',
                N'Coordenadas',
                CONCAT(N.Norte, N' | ', N.Este),
                N'Las coordenadas deben estar ambas presentes o ambas ausentes.',
                CASE
                    WHEN
                    (
                        N.Norte IS NULL
                        AND N.Este IS NOT NULL
                    )
                    OR
                    (
                        N.Norte IS NOT NULL
                        AND N.Este IS NULL
                    )
                    THEN 1 ELSE 0
                END
            ),
            (
                'ERROR',
                'IPR013',
                N'Norte',
                S.Norte,
                N'El campo NORTE debe contener una longitud numérica.',
                CASE
                    WHEN N.Norte IS NOT NULL
                     AND TRY_CONVERT(DECIMAL(9,6), N.Norte) IS NULL
                    THEN 1 ELSE 0
                END
            ),
            (
                'ERROR',
                'IPR014',
                N'Este',
                S.Este,
                N'El campo ESTE debe contener una latitud numérica.',
                CASE
                    WHEN N.Este IS NOT NULL
                     AND TRY_CONVERT(DECIMAL(9,6), N.Este) IS NULL
                    THEN 1 ELSE 0
                END
            ),
            (
                'ERROR',
                'IPR015',
                N'Norte',
                S.Norte,
                N'La longitud está fuera del rango territorial esperado para Perú.',
                CASE
                    WHEN NOT (TRY_CONVERT(DECIMAL(9,6), N.Norte) = 0
                              AND TRY_CONVERT(DECIMAL(9,6), N.Este) = 0)
                     AND TRY_CONVERT(DECIMAL(9,6), N.Norte)
                         NOT BETWEEN -82.000000 AND -68.000000
                    THEN 1 ELSE 0
                END
            ),
            (
                'ERROR',
                'IPR016',
                N'Este',
                S.Este,
                N'La latitud está fuera del rango territorial esperado para Perú.',
                CASE
                    WHEN TRY_CONVERT(DECIMAL(9,6), N.Este)
                         NOT BETWEEN -19.000000 AND 1.000000
                    THEN 1 ELSE 0
                END
            ),
            (
                'ERROR',
                'IPR017',
                N'Cota',
                S.Cota,
                N'La cota debe ser numérica cuando está informada.',
                CASE
                    WHEN N.Cota IS NOT NULL
                     AND TRY_CONVERT(DECIMAL(10,2), N.Cota) IS NULL
                    THEN 1 ELSE 0
                END
            ),
            (
                'ERROR',
                'IPR018',
                N'Camas',
                S.Camas,
                N'La cantidad de camas debe ser un entero no negativo.',
                CASE
                    WHEN N.Camas IS NOT NULL
                     AND
                     (
                         TRY_CONVERT(INT, N.Camas) IS NULL
                         OR TRY_CONVERT(INT, N.Camas) < 0
                     )
                    THEN 1 ELSE 0
                END
            ),
            (
                'ADVERTENCIA',
                'IPR201',
                N'Coordenadas',
                NULL,
                N'Coordenadas ausentes o par 0,0; se publican como NULL, sin inventar ubicación.',
                CASE
                    WHEN (N.Norte IS NULL AND N.Este IS NULL)
                      OR (TRY_CONVERT(DECIMAL(9,6), N.Norte) = 0
                          AND TRY_CONVERT(DECIMAL(9,6), N.Este) = 0)
                    THEN 1 ELSE 0
                END
            ),
            (
                'ADVERTENCIA',
                'IPR202',
                N'Camas',
                S.Camas,
                N'Un establecimiento con internamiento no informa cantidad de camas.',
                CASE
                    WHEN N.Camas IS NULL
                     AND UPPER(N.Tipo) LIKE '%CON INTERNAMIENTO%'
                    THEN 1 ELSE 0
                END
            ),
            (
                'ADVERTENCIA',
                'IPR203',
                N'Clasificacion',
                S.Clasificacion,
                N'La clasificación del establecimiento está vacía.',
                CASE WHEN N.Clasificacion IS NULL THEN 1 ELSE 0 END
            ),
            (
                'ADVERTENCIA',
                'IPR204',
                N'DirectorResponsable',
                S.DirectorResponsable,
                N'No se informa director médico o responsable.',
                CASE WHEN N.DirectorResponsable IS NULL THEN 1 ELSE 0 END
            ),
            (
                'ADVERTENCIA',
                'IPR205',
                N'Horario',
                S.Horario,
                N'No se informa el horario de atención.',
                CASE WHEN N.Horario IS NULL THEN 1 ELSE 0 END
            )
        ) AS H
        (
            TipoHallazgo,
            CodigoHallazgo,
            Campo,
            ValorOriginal,
            Descripcion,
            Aplica
        )
        WHERE S.LoteID = @LoteID
          AND H.Aplica = 1;

        /* Longitudes de destino: rechazar, nunca cortar datos silenciosamente. */
        INSERT INTO etl.ErrorIpress
            (IPRESSStagingID, TipoHallazgo, CodigoHallazgo, Campo, ValorOriginal, Descripcion)
        SELECT S.IpressStagingID, 'ERROR', 'IPR021', V.Campo, V.Valor,
               CONCAT(N'El texto supera la longitud de destino: ', V.Limite, N' caracteres.')
        FROM etl.IpressStaging AS S
        CROSS APPLY (VALUES
            (N'Institucion', S.Institucion, 150),
            (N'NombreEstablecimiento', S.NombreEstablecimiento, 250),
            (N'Clasificacion', S.Clasificacion, 150),
            (N'Tipo', S.Tipo, 150),
            (N'Departamento', S.Departamento, 100),
            (N'Provincia', S.Provincia, 100),
            (N'Distrito', S.Distrito, 100),
            (N'Direccion', S.Direccion, 300),
            (N'CodigoDisa', S.CodigoDisa, 10),
            (N'CodigoRed', S.CodigoRed, 10),
            (N'CodigoMicrorred', S.CodigoMicrorred, 10),
            (N'Disa', S.Disa, 150),
            (N'Red', S.Red, 150),
            (N'Microrred', S.Microrred, 150),
            (N'CodigoUE', S.CodigoUE, 10),
            (N'UnidadEjecutora', S.UnidadEjecutora, 200),
            (N'Categoria', S.Categoria, 20),
            (N'Telefono', S.Telefono, 100),
            (N'TipoDocumentoCategorizacion', S.TipoDocumentoCategorizacion, 100),
            (N'NumeroDocumentoCategorizacion', S.NumeroDocumentoCategorizacion, 100),
            (N'Horario', S.Horario, 500),
            (N'DirectorResponsable', S.DirectorResponsable, 250),
            (N'Estado', S.Estado, 30),
            (N'Situacion', S.Situacion, 100),
            (N'Condicion', S.Condicion, 100),
            (N'Inspeccion', S.Inspeccion, 100)
        ) V(Campo, Valor, Limite)
        WHERE S.LoteID=@LoteID
          AND DATALENGTH(LTRIM(RTRIM(REPLACE(V.Valor,NCHAR(13),N'')))) > V.Limite*2;

        /* 5. Rechazar las repeticiones posteriores */
        INSERT INTO etl.ErrorIpress
        (
            IPRESSStagingID,
            TipoHallazgo,
            CodigoHallazgo,
            Campo,
            ValorOriginal,
            Descripcion
        )
        SELECT
            D.IpressStagingID,
            'ERROR',
            'IPR020',
            N'CodigoUnico',
            D.CodigoUnicoLimpio,
            N'El código IPRESS está repetido; se conservará únicamente su primera aparición.'
        FROM #DuplicadosIpress AS D
        WHERE D.CodigoUnicoLimpio IS NOT NULL
          AND D.NumeroRepeticion > 1;

        /* 6. Advertir cuando el código repetido tenga datos diferentes */
        INSERT INTO etl.ErrorIpress
        (
            IPRESSStagingID,
            TipoHallazgo,
            CodigoHallazgo,
            Campo,
            ValorOriginal,
            Descripcion
        )
        SELECT
            D.IpressStagingID,
            'ADVERTENCIA',
            'IPR206',
            N'CodigoUnico',
            D.CodigoUnicoLimpio,
            N'El código IPRESS aparece con versiones diferentes; se conservó la primera para revisión.'
        FROM #DuplicadosIpress AS D
        WHERE D.CodigoUnicoLimpio IS NOT NULL
          AND D.NumeroRepeticion = 1
          AND D.TieneConflicto = 1;

        /* 7. Clasificar cada registro */
        UPDATE S
        SET
            EstadoValidacion =
                CASE
                    WHEN EXISTS
                    (
                        SELECT 1
                        FROM etl.ErrorIpress AS E
                        WHERE E.IPRESSStagingID = S.IpressStagingID
                          AND E.TipoHallazgo = 'ERROR'
                    )
                    THEN 'RECHAZADO'
                    ELSE 'ACEPTADO'
                END,

            TieneObservaciones =
                CASE
                    WHEN EXISTS
                    (
                        SELECT 1
                        FROM etl.ErrorIpress AS E
                        WHERE E.IPRESSStagingID = S.IpressStagingID
                          AND E.TipoHallazgo = 'ADVERTENCIA'
                    )
                    THEN 1
                    ELSE 0
                END,

            FechaValidacion = SYSDATETIME()
        FROM etl.IpressStaging AS S
        WHERE S.LoteID = @LoteID;

        /* 8. Calcular los resultados */
        SELECT
            @FilasAceptadas =
                SUM
                (
                    CASE
                        WHEN EstadoValidacion = 'ACEPTADO' THEN 1
                        ELSE 0
                    END
                ),

            @FilasRechazadas =
                SUM
                (
                    CASE
                        WHEN EstadoValidacion = 'RECHAZADO' THEN 1
                        ELSE 0
                    END
                ),

            @FilasObservadas =
                SUM
                (
                    CASE
                        WHEN TieneObservaciones = 1
                        THEN 1
                        ELSE 0
                    END
                )
        FROM etl.IpressStaging
        WHERE LoteID = @LoteID;

        SELECT
            @TotalHallazgos = COUNT(*)
        FROM etl.ErrorIpress AS E
        INNER JOIN etl.IpressStaging AS S
            ON S.IpressStagingID = E.IPRESSStagingID
        WHERE S.LoteID = @LoteID;

        IF @FilasAceptadas + @FilasRechazadas
           <> @RegistrosRecibidos
        BEGIN
            THROW 53708,
                  'Los resultados de validación no coinciden con las filas recibidas.',
                  1;
        END;

        /* 9. Actualizar el lote */
        UPDATE etl.LoteCarga
        SET
            Estado = 'PROCESANDO',
            RegistrosAceptados = @FilasAceptadas,
            RegistrosRechazados = @FilasRechazadas,
            RegistrosObservados = @FilasObservadas,
            Mensaje = CONCAT
            (
                N'Validación IPRESS completada. Aceptadas: ',
                @FilasAceptadas,
                N'; rechazadas: ',
                @FilasRechazadas,
                N'; observadas: ',
                @FilasObservadas,
                N'; hallazgos: ',
                @TotalHallazgos,
                N'.'
            )
        WHERE LoteID = @LoteID;

        IF @TransaccionInicial = 0
        BEGIN
            COMMIT TRANSACTION;
        END;
    END TRY
    BEGIN CATCH
        IF @TransaccionInicial = 0
           AND XACT_STATE() <> 0
        BEGIN
            ROLLBACK TRANSACTION;
        END;
        ELSE IF @TransaccionInicial > 0
                AND XACT_STATE() = 1
        BEGIN
            ROLLBACK TRANSACTION ValidarIpress_Save;
        END;

        SET @FilasAceptadas = 0;
        SET @FilasRechazadas = 0;
        SET @FilasObservadas = 0;
        SET @TotalHallazgos = 0;

        THROW;
    END CATCH;
END;
GO

CREATE OR ALTER PROCEDURE etl.usp_PublicarLoteIpress
    @LoteID                       BIGINT,
    @EstablecimientosPublicados   INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @TransaccionInicial INT;
    DECLARE @Dataset VARCHAR(20);
    DECLARE @Estado VARCHAR(25);
    DECLARE @RegistrosRecibidos INT;
    DECLARE @RegistrosAceptados INT;
    DECLARE @RegistrosRechazados INT;
    DECLARE @RegistrosObservados INT;
    DECLARE @AceptadosStaging BIGINT;

    SET @TransaccionInicial = @@TRANCOUNT;
    SET @EstablecimientosPublicados = 0;

    IF @LoteID IS NULL
    BEGIN
        THROW 53801,
              'El LoteID es obligatorio.',
              1;
    END;

    BEGIN TRY
        IF @TransaccionInicial = 0
        BEGIN
            BEGIN TRANSACTION;
        END;
        ELSE
        BEGIN
            SAVE TRANSACTION PublicarIpress_Save;
        END;

        /* 1. Validar y bloquear el lote */
        SELECT
            @Dataset = L.Dataset,
            @Estado = L.Estado,
            @RegistrosRecibidos = L.RegistrosRecibidos,
            @RegistrosAceptados = L.RegistrosAceptados,
            @RegistrosRechazados = L.RegistrosRechazados,
            @RegistrosObservados = L.RegistrosObservados
        FROM etl.LoteCarga AS L WITH (UPDLOCK, HOLDLOCK)
        WHERE L.LoteID = @LoteID;

        IF @Dataset IS NULL
        BEGIN
            THROW 53802,
                  'El lote indicado no existe.',
                  1;
        END;

        IF @Dataset <> 'IPRESS'
        BEGIN
            THROW 53803,
                  'El lote no pertenece al dataset IPRESS.',
                  1;
        END;

        IF @Estado <> 'PROCESANDO'
        BEGIN
            THROW 53804,
                  'El lote debe estar validado y en estado PROCESANDO.',
                  1;
        END;

        IF @RegistrosAceptados + @RegistrosRechazados
           <> @RegistrosRecibidos
        BEGIN
            THROW 53805,
                  'Los contadores del lote no son coherentes.',
                  1;
        END;

        SELECT
            @AceptadosStaging = COUNT_BIG(*)
        FROM etl.IpressStaging WITH (HOLDLOCK)
        WHERE LoteID = @LoteID
          AND EstadoValidacion = 'ACEPTADO';

        IF @AceptadosStaging <> @RegistrosAceptados
        BEGIN
            THROW 53806,
                  'Las filas aceptadas de staging no coinciden con el lote.',
                  1;
        END;

        IF EXISTS
        (
            SELECT 1
            FROM salud.Establecimiento
            WHERE LoteID = @LoteID
        )
        BEGIN
            THROW 53807,
                  'El lote ya fue publicado en salud.Establecimiento.',
                  1;
        END;

        /* 2. Limpiar, convertir y publicar las filas aceptadas */
        INSERT INTO salud.Establecimiento
        (
            CodigoUnico,
            Institucion,
            NombreEstablecimiento,
            Clasificacion,
            TipoEstablecimiento,
            Departamento,
            Provincia,
            Distrito,
            Ubigeo,
            Direccion,
            CodigoDisa,
            CodigoRed,
            CodigoMicrored,
            Disa,
            Red,
            Microred,
            CodigoUnidadEjecutora,
            UnidadEjecutora,
            Categoria,
            Telefono,
            TipoDocumentoCategorizacion,
            NumeroDocumentoCategorizacion,
            Horario,
            FechaInicioActividad,
            DirectorResponsable,
            Estado,
            Situacion,
            Condicion,
            Inspeccion,
            Longitud,
            Latitud,
            Cota,
            Camas,
            TieneConflictoCoordenadas,
            LoteID,
            IPRESSStagingID
        )
        SELECT
            CONVERT(CHAR(8), N.CodigoUnico),
            CONVERT(NVARCHAR(150), N.Institucion),
            CONVERT(NVARCHAR(250), N.NombreEstablecimiento),
            CONVERT(NVARCHAR(150), N.Clasificacion),
            CONVERT(NVARCHAR(150), N.Tipo),
            CONVERT(NVARCHAR(100), N.Departamento),
            CONVERT(NVARCHAR(100), N.Provincia),
            CONVERT(NVARCHAR(100), N.Distrito),
            CONVERT(CHAR(6), N.Ubigeo),
            CONVERT(NVARCHAR(300), N.Direccion),
            CONVERT(VARCHAR(10), N.CodigoDisa),
            CONVERT(VARCHAR(10), N.CodigoRed),
            CONVERT(VARCHAR(10), N.CodigoMicrorred),
            CONVERT(NVARCHAR(150), N.Disa),
            CONVERT(NVARCHAR(150), N.Red),
            CONVERT(NVARCHAR(150), N.Microrred),
            CONVERT(VARCHAR(10), N.CodigoUE),
            CONVERT(NVARCHAR(200), N.UnidadEjecutora),
            CONVERT(VARCHAR(20), N.Categoria),
            CONVERT(NVARCHAR(100), N.Telefono),
            CONVERT(NVARCHAR(100), N.TipoDocumentoCategorizacion),
            CONVERT(NVARCHAR(100), N.NumeroDocumentoCategorizacion),
            CONVERT(NVARCHAR(500), N.Horario),
            NULLIF(TRY_CONVERT(DATE, N.InicioActividad, 103),
                   CONVERT(DATE, '19000101', 112)),
            CONVERT(NVARCHAR(250), N.DirectorResponsable),
            CONVERT(VARCHAR(30), N.Estado),
            CONVERT(NVARCHAR(100), N.Situacion),
            CONVERT(NVARCHAR(100), N.Condicion),
            CONVERT(NVARCHAR(100), N.Inspeccion),

            CASE
                WHEN TRY_CONVERT(DECIMAL(9,6), N.Norte) = 0
                 AND TRY_CONVERT(DECIMAL(9,6), N.Este) = 0
                THEN NULL
                ELSE TRY_CONVERT(DECIMAL(9,6), N.Norte)
            END,

            CASE
                WHEN TRY_CONVERT(DECIMAL(9,6), N.Norte) = 0
                 AND TRY_CONVERT(DECIMAL(9,6), N.Este) = 0
                THEN NULL
                ELSE TRY_CONVERT(DECIMAL(9,6), N.Este)
            END,

            TRY_CONVERT(DECIMAL(10,2), N.Cota),
            TRY_CONVERT(INT, N.Camas),

            CASE
                WHEN TRY_CONVERT(DECIMAL(9,6), N.Norte) = 0
                 AND TRY_CONVERT(DECIMAL(9,6), N.Este) = 0
                THEN 1
                ELSE 0
            END,

            S.LoteID,
            S.IpressStagingID
        FROM etl.IpressStaging AS S
        CROSS APPLY
        (
            SELECT
                NULLIF(LTRIM(RTRIM(REPLACE(S.Institucion, NCHAR(13), N''))), N'')
                    AS Institucion,
                NULLIF(LTRIM(RTRIM(REPLACE(S.CodigoUnico, NCHAR(13), N''))), N'')
                    AS CodigoUnico,
                NULLIF(LTRIM(RTRIM(REPLACE(S.NombreEstablecimiento, NCHAR(13), N''))), N'')
                    AS NombreEstablecimiento,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Clasificacion, NCHAR(13), N''))), N'')
                    AS Clasificacion,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Tipo, NCHAR(13), N''))), N'')
                    AS Tipo,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Departamento, NCHAR(13), N''))), N'')
                    AS Departamento,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Provincia, NCHAR(13), N''))), N'')
                    AS Provincia,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Distrito, NCHAR(13), N''))), N'')
                    AS Distrito,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Ubigeo, NCHAR(13), N''))), N'')
                    AS Ubigeo,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Direccion, NCHAR(13), N''))), N'')
                    AS Direccion,
                NULLIF(LTRIM(RTRIM(REPLACE(S.CodigoDisa, NCHAR(13), N''))), N'')
                    AS CodigoDisa,
                NULLIF(LTRIM(RTRIM(REPLACE(S.CodigoRed, NCHAR(13), N''))), N'')
                    AS CodigoRed,
                NULLIF(LTRIM(RTRIM(REPLACE(S.CodigoMicrorred, NCHAR(13), N''))), N'')
                    AS CodigoMicrorred,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Disa, NCHAR(13), N''))), N'')
                    AS Disa,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Red, NCHAR(13), N''))), N'')
                    AS Red,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Microrred, NCHAR(13), N''))), N'')
                    AS Microrred,
                NULLIF(LTRIM(RTRIM(REPLACE(S.CodigoUE, NCHAR(13), N''))), N'')
                    AS CodigoUE,
                NULLIF(LTRIM(RTRIM(REPLACE(S.UnidadEjecutora, NCHAR(13), N''))), N'')
                    AS UnidadEjecutora,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Categoria, NCHAR(13), N''))), N'')
                    AS Categoria,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Telefono, NCHAR(13), N''))), N'')
                    AS Telefono,
                NULLIF(LTRIM(RTRIM(REPLACE(S.TipoDocumentoCategorizacion, NCHAR(13), N''))), N'')
                    AS TipoDocumentoCategorizacion,
                NULLIF(LTRIM(RTRIM(REPLACE(S.NumeroDocumentoCategorizacion, NCHAR(13), N''))), N'')
                    AS NumeroDocumentoCategorizacion,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Horario, NCHAR(13), N''))), N'')
                    AS Horario,
                NULLIF(LTRIM(RTRIM(REPLACE(S.InicioActividad, NCHAR(13), N''))), N'')
                    AS InicioActividad,
                NULLIF(LTRIM(RTRIM(REPLACE(S.DirectorResponsable, NCHAR(13), N''))), N'')
                    AS DirectorResponsable,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Estado, NCHAR(13), N''))), N'')
                    AS Estado,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Situacion, NCHAR(13), N''))), N'')
                    AS Situacion,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Condicion, NCHAR(13), N''))), N'')
                    AS Condicion,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Inspeccion, NCHAR(13), N''))), N'')
                    AS Inspeccion,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Norte, NCHAR(13), N''))), N'')
                    AS Norte,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Este, NCHAR(13), N''))), N'')
                    AS Este,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Cota, NCHAR(13), N''))), N'')
                    AS Cota,
                NULLIF(LTRIM(RTRIM(REPLACE(S.Camas, NCHAR(13), N''))), N'')
                    AS Camas
        ) AS N
        WHERE S.LoteID = @LoteID
          AND S.EstadoValidacion = 'ACEPTADO';

        /* 3. Verificar la publicación */
        SELECT
            @EstablecimientosPublicados = COUNT(*)
        FROM salud.Establecimiento
        WHERE LoteID = @LoteID;

        IF @EstablecimientosPublicados <> @RegistrosAceptados
        BEGIN
            THROW 53808,
                  'La cantidad publicada no coincide con las filas aceptadas.',
                  1;
        END;

        /* 4. Finalizar el lote */
        UPDATE etl.LoteCarga
        SET
            Estado =
                CASE
                    WHEN @RegistrosRechazados > 0
                      OR @RegistrosObservados > 0
                    THEN 'CON OBSERVACIONES'
                    ELSE 'COMPLETADO'
                END,

            FechaFin = SYSDATETIME(),

            Mensaje = CONCAT
            (
                N'Proceso IPRESS finalizado. Publicados: ',
                @EstablecimientosPublicados,
                N'; rechazados: ',
                @RegistrosRechazados,
                N'; observados: ',
                @RegistrosObservados,
                N'.'
            )
        WHERE LoteID = @LoteID;

        IF @TransaccionInicial = 0
        BEGIN
            COMMIT TRANSACTION;
        END;
    END TRY
    BEGIN CATCH
        IF @TransaccionInicial = 0
           AND XACT_STATE() <> 0
        BEGIN
            ROLLBACK TRANSACTION;
        END;
        ELSE IF @TransaccionInicial > 0
                AND XACT_STATE() = 1
        BEGIN
            ROLLBACK TRANSACTION PublicarIpress_Save;
        END;

        SET @EstablecimientosPublicados = 0;

        THROW;
    END CATCH;
END;
GO

SELECT SCHEMA_NAME(schema_id) AS Esquema,name FROM sys.procedures WHERE schema_id=SCHEMA_ID(N'etl') ORDER BY name;
GO
