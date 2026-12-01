/*==============================================================
  99_PruebasControladas.sql
  Ejecutar tras 07 (puede hacerse antes del respaldo).
  Pruebas sintéticas y reversibles: cada bloque revierte sus cambios.
  Los IDENTITY consumidos NO se recuperan con ROLLBACK: los saltos son normales.
  Los errores esperados se validan por número; cualquier otro error detiene.
  No ejecutar mientras otro usuario modifica esta base.
==============================================================*/
:ON ERROR EXIT
USE DataSaludPeru;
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
IF @@TRANCOUNT<>0 THROW 55100,'Cierre la transacción anterior antes de ejecutar las pruebas.',1;
GO

/* 1. Objetos requeridos. No confundir existencia con prueba funcional. */
DECLARE @Objetos TABLE(Nombre SYSNAME,Tipo CHAR(2));
INSERT INTO @Objetos VALUES
('etl.usp_IniciarLote','P'),('etl.usp_RegistrarAnemiaStaging','P'),
('etl.usp_CargarAnemiaFuenteEnStaging','P'),('etl.usp_ValidarLoteAnemia','P'),
('etl.usp_PublicarLoteAnemia','P'),('etl.usp_CargarIpressFuenteEnStaging','P'),
('etl.usp_ValidarLoteIpress','P'),('etl.usp_PublicarLoteIpress','P'),
('salud.fn_ClasificarEtapaVida','FN'),('salud.trg_AnemiaAtencion_Integridad','TR'),
('salud.trg_AnemiaAtencion_Auditoria','TR');
IF EXISTS(SELECT 1 FROM @Objetos WHERE OBJECT_ID(Nombre,Tipo) IS NULL)
    THROW 55101,'Falta al menos un objeto requerido.',1;
IF EXISTS(SELECT 1 FROM sys.triggers WHERE parent_id=OBJECT_ID(N'salud.AnemiaAtencion') AND is_disabled=1)
    THROW 55102,'Hay un trigger deshabilitado.',1;
SELECT Nombre,Tipo,N'EXISTE' AS Resultado FROM @Objetos;
GO

/* 2. Función: extremos e inválidos. NULL no se compara con =. */
DECLARE @Casos TABLE(Edad SMALLINT,Tipo CHAR(1),Esperado VARCHAR(10));
INSERT INTO @Casos VALUES
(0,'A','00a-11a'),(11,'A','00a-11a'),(12,'A','12a-17a'),
(17,'A','12a-17a'),(18,'A','18a-29a'),(29,'A','18a-29a'),
(30,'A','30a-59a'),(59,'A','30a-59a'),(60,'A','60a+'),(130,'A','60a+'),
(6,'M','00a-11a'),(15,'D','00a-11a'),(-1,'A',NULL),
(131,'A',NULL),(10,NULL,NULL),(NULL,'A',NULL),(10,'X',NULL);
IF EXISTS(SELECT 1 FROM @Casos
          WHERE ISNULL(salud.fn_ClasificarEtapaVida(Edad,Tipo),'#')<>ISNULL(Esperado,'#'))
    THROW 55103,'Falló un caso de la función.',1;
SELECT Edad,Tipo,Esperado,salud.fn_ClasificarEtapaVida(Edad,Tipo) AS Obtenido,N'OK' AS Resultado
FROM @Casos;
GO

/* 3. Flujo ANEMIA completo: 2 válidos y 1 Sexo DESCONOCIDO, sin truncarlo.
   Incluye INSERT/UPDATE/DELETE multirregistro y JSON de auditoría.
   La transacción exterior obliga a los procedimientos a usar SAVEPOINT.
*/
DECLARE @Lote BIGINT,@Fila BIGINT,@A INT,@R INT,@O INT,@H INT,@P INT;
DECLARE @AudAntes BIGINT=(SELECT COUNT_BIG(*) FROM aud.AuditoriaAnemia);
DECLARE @LotesAntes BIGINT=(SELECT COUNT_BIG(*) FROM etl.LoteCarga);
DECLARE @Nombre NVARCHAR(260)=N'PRUEBA_'+CONVERT(NVARCHAR(36),NEWID())+N'.csv';
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC etl.usp_IniciarLote @Dataset=' anemia ',@NombreArchivo=@Nombre,@LoteID=@Lote OUTPUT;
    EXEC etl.usp_RegistrarAnemiaStaging @LoteID=@Lote,@NumeroFila=1,
        @id_ubigeo=N'1',@id_persona=N'999999901',@Edad=N'10',@Tipo_edad=N'A',
        @Sexo=N'F',@Fecha_atencion=N'20230115',@Etapa=N'00a-11a',
        @Diagnostico=N'D509',@Tipo_Dx=N'D',@id_eess=N'99999999',@StagingID=@Fila OUTPUT;
    EXEC etl.usp_RegistrarAnemiaStaging @LoteID=@Lote,@NumeroFila=2,
        @id_ubigeo=N'1',@id_persona=N'999999902',@Edad=N'20',@Tipo_edad=N'A',
        @Sexo=N'M',@Fecha_atencion=N'20230115',@Etapa=N'18a-29a',
        @Diagnostico=N'D509',@Tipo_Dx=N'D',@id_eess=N'99999999',@StagingID=@Fila OUTPUT;
    EXEC etl.usp_RegistrarAnemiaStaging @LoteID=@Lote,@NumeroFila=3,
        @id_ubigeo=N'1',@id_persona=N'999999903',@Edad=N'20',@Tipo_edad=N'A',
        @Sexo=N'DESCONOCIDO',@Fecha_atencion=N'20230115',@Etapa=N'18a-29a',
        @Diagnostico=N'D509',@Tipo_Dx=N'D',@id_eess=N'99999999',@StagingID=@Fila OUTPUT;
    EXEC etl.usp_ValidarLoteAnemia @LoteID=@Lote,@FilasAceptadas=@A OUTPUT,
        @FilasRechazadas=@R OUTPUT,@FilasObservadas=@O OUTPUT,@TotalHallazgos=@H OUTPUT;
    IF @A<>2 OR @R<>1 OR @H<>1 THROW 55104,'La validación sintética no dio 2 aceptadas y 1 rechazo.',1;
    EXEC etl.usp_PublicarLoteAnemia @LoteID=@Lote,@FilasPublicadas=@P OUTPUT;
    IF @P<>2 THROW 55105,'La publicación sintética no devolvió dos filas.',1;
    IF @@TRANCOUNT<>1 THROW 55106,'El procedimiento alteró la transacción del llamador.',1;

    DECLARE @Ids TABLE(AtencionID BIGINT PRIMARY KEY);
    INSERT INTO @Ids SELECT AtencionID FROM salud.AnemiaAtencion WHERE LoteID=@Lote;
    UPDATE salud.AnemiaAtencion SET Diagnostico='D508' WHERE LoteID=@Lote;
    DELETE FROM salud.AnemiaAtencion WHERE LoteID=@Lote;
    IF (SELECT COUNT(*) FROM aud.AuditoriaAnemia A JOIN @Ids I ON I.AtencionID=A.AtencionID)<>6
        THROW 55107,'Se esperaban seis eventos: dos INSERT, dos UPDATE y dos DELETE.',1;
    SELECT A.Operacion,COUNT(*) AS Eventos FROM aud.AuditoriaAnemia A
    JOIN @Ids I ON I.AtencionID=A.AtencionID GROUP BY A.Operacion;
    SELECT @A AS Aceptadas,@R AS Rechazadas,@P AS Publicadas,N'OK: flujo y auditoría' AS Resultado;
    ROLLBACK TRANSACTION;
    IF (SELECT COUNT_BIG(*) FROM aud.AuditoriaAnemia)<>@AudAntes
       OR (SELECT COUNT_BIG(*) FROM etl.LoteCarga)<>@LotesAntes
        THROW 55108,'No se recuperaron los contadores iniciales.',1;
    SELECT N'OK: prueba revertida, sin filas clínicas ni auditorías de prueba persistentes' AS Resultado;
END TRY
BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
GO

/* 4. Restricción CHECK: Dataset OTRO debe dar 547. */
DECLARE @Error INT=NULL;
BEGIN TRY
    BEGIN TRANSACTION;
    INSERT INTO etl.LoteCarga(Dataset,NombreArchivo) VALUES('OTRO',N'PRUEBA_CHECK.csv');
    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    SET @Error=ERROR_NUMBER();
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    IF @Error<>547 THROW;
END CATCH;
IF ISNULL(@Error,0)<>547 THROW 55109,'La restricción CHECK no rechazó el dataset.',1;
SELECT N'OK: CHECK rechazó OTRO' AS Resultado,@Error AS ErrorEsperado;
GO

/* 5. Validación de entrada del procedimiento: error esperado 53001. */
DECLARE @Error INT=NULL,@Lote BIGINT;
BEGIN TRY
    EXEC etl.usp_IniciarLote @Dataset='OTRO',@NombreArchivo=N'PRUEBA.csv',@LoteID=@Lote OUTPUT;
END TRY
BEGIN CATCH
    SET @Error=ERROR_NUMBER();
    IF @Error<>53001 THROW;
END CATCH;
IF ISNULL(@Error,0)<>53001 THROW 55110,'El procedimiento aceptó un dataset inválido.',1;
SELECT N'OK: validación de entrada' AS Resultado,@Error AS ErrorEsperado;
GO

/* 5.b. No registrar dos veces la misma fila de un lote: error 53107. */
DECLARE @L BIGINT,@S BIGINT,@Error INT=NULL;
DECLARE @Nombre NVARCHAR(260)=N'DUPLICADO_'+CONVERT(NVARCHAR(36),NEWID());
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC etl.usp_IniciarLote @Dataset='ANEMIA',@NombreArchivo=@Nombre,@LoteID=@L OUTPUT;
    EXEC etl.usp_RegistrarAnemiaStaging @LoteID=@L,@NumeroFila=1,@StagingID=@S OUTPUT;
    EXEC etl.usp_RegistrarAnemiaStaging @LoteID=@L,@NumeroFila=1,@StagingID=@S OUTPUT;
    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    SET @Error=ERROR_NUMBER();
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    IF @Error<>53107 THROW;
END CATCH;
IF ISNULL(@Error,0)<>53107 THROW 55122,'Se permitió registrar dos veces la fila.',1;
SELECT N'OK: fila duplicada rechazada' AS Resultado,@Error AS ErrorEsperado;
GO

/* 6. Trigger: lote válido por FK pero distinto del staging -> 51001.
   Demuestra una regla entre tablas, no una restricción de edad o sexo.
*/
DECLARE @L1 BIGINT,@L2 BIGINT,@S BIGINT,@Error INT=NULL;
DECLARE @N1 NVARCHAR(260)=N'TRIGGER_A_'+CONVERT(NVARCHAR(36),NEWID());
DECLARE @N2 NVARCHAR(260)=N'TRIGGER_B_'+CONVERT(NVARCHAR(36),NEWID());
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC etl.usp_IniciarLote @Dataset='ANEMIA',@NombreArchivo=@N1,@LoteID=@L1 OUTPUT;
    EXEC etl.usp_IniciarLote @Dataset='ANEMIA',@NombreArchivo=@N2,@LoteID=@L2 OUTPUT;
    EXEC etl.usp_RegistrarAnemiaStaging @LoteID=@L1,@NumeroFila=1,@StagingID=@S OUTPUT;
    INSERT INTO salud.AnemiaAtencion
        (AnemiaStagingID,LoteID,IdPersona,Edad,TipoEdad,Sexo,FechaAtencion,Etapa,Diagnostico,TipoDx,CodigoEessFuente)
    VALUES(@S,@L2,999999904,10,'A','F','20230115','00a-11a','D509','D','99999999');
    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    SET @Error=ERROR_NUMBER();
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    IF @Error<>51001 THROW;
END CATCH;
IF ISNULL(@Error,0)<>51001 THROW 55111,'El trigger no rechazó el lote incoherente.',1;
SELECT N'OK: trigger de integridad' AS Resultado,@Error AS ErrorEsperado;
GO

/* 7. SAVEPOINT explícito: se revierte la segunda fila, se conserva la primera
   dentro de la transacción; finalmente se revierte todo. No hay COMMIT de prueba.
*/
DECLARE @L BIGINT,@S BIGINT,@Nombre NVARCHAR(260)=N'SAVE_'+CONVERT(NVARCHAR(36),NEWID());
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC etl.usp_IniciarLote @Dataset='ANEMIA',@NombreArchivo=@Nombre,@LoteID=@L OUTPUT;
    EXEC etl.usp_RegistrarAnemiaStaging @LoteID=@L,@NumeroFila=1,@StagingID=@S OUTPUT;
    SAVE TRANSACTION PruebaPuntoRecuperacion;
    EXEC etl.usp_RegistrarAnemiaStaging @LoteID=@L,@NumeroFila=2,@StagingID=@S OUTPUT;
    ROLLBACK TRANSACTION PruebaPuntoRecuperacion;
    IF (SELECT COUNT(*) FROM etl.AnemiaStaging WHERE LoteID=@L)<>1
       OR (SELECT RegistrosRecibidos FROM etl.LoteCarga WHERE LoteID=@L)<>1
        THROW 55112,'El SAVEPOINT no dejó exactamente una fila y su contador.',1;
    SELECT N'OK: reversión parcial' AS Resultado,@@TRANCOUNT AS TransaccionesAbiertas;
    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
GO

/* 8. IPRESS: 0,0 y 1900 se publican NULL; 1799 se rechaza;
   1875 se conserva; el código repetido se rechaza. Todo se revierte.
*/
DECLARE @L BIGINT,@A INT,@R INT,@O INT,@H INT,@P INT;
DECLARE @Nombre NVARCHAR(260)=N'IPRESS_PRUEBA_'+CONVERT(NVARCHAR(36),NEWID());
IF EXISTS(SELECT 1 FROM salud.Establecimiento WHERE CodigoUnico IN ('99999991','99999992','99999993'))
    THROW 55117,'Los códigos reservados para la prueba ya existen. No se modificaron.',1;
BEGIN TRY
    BEGIN TRANSACTION;
    EXEC etl.usp_IniciarLote @Dataset='IPRESS',@NombreArchivo=@Nombre,@LoteID=@L OUTPUT;
    INSERT INTO etl.IpressStaging
        (LoteID,NumeroFila,Institucion,CodigoUnico,NombreEstablecimiento,
         Departamento,Provincia,Distrito,Ubigeo,Estado,Condicion,InicioActividad,Norte,Este)
    VALUES
    (@L,1,N'PRUEBA','99999991',N'PRUEBA CERO',N'LA LIBERTAD',N'TRUJILLO',N'TRUJILLO','130101','ACTIVO',N'FUNCIONANDO','01/01/1900','0','0'),
    (@L,2,N'PRUEBA','99999992',N'PRUEBA ANTIGUA',N'LA LIBERTAD',N'TRUJILLO',N'TRUJILLO','130101','ACTIVO',N'FUNCIONANDO','01/01/1799','-79','-8'),
    (@L,3,N'PRUEBA','99999993',N'PRUEBA HISTORICA',N'LA LIBERTAD',N'TRUJILLO',N'TRUJILLO','130101','ACTIVO',N'FUNCIONANDO','28/02/1875','-79','-8'),
    (@L,4,N'PRUEBA','99999991',N'PRUEBA CERO',N'LA LIBERTAD',N'TRUJILLO',N'TRUJILLO','130101','ACTIVO',N'FUNCIONANDO','01/01/1900','0','0');
    UPDATE etl.LoteCarga SET Estado='CARGADO',RegistrosRecibidos=4 WHERE LoteID=@L;
    EXEC etl.usp_ValidarLoteIpress @LoteID=@L,@FilasAceptadas=@A OUTPUT,
        @FilasRechazadas=@R OUTPUT,@FilasObservadas=@O OUTPUT,@TotalHallazgos=@H OUTPUT;
    IF @A<>2 OR @R<>2 THROW 55118,'IPRESS sintético debe aceptar dos filas y rechazar dos.',1;
    EXEC etl.usp_PublicarLoteIpress @LoteID=@L,@EstablecimientosPublicados=@P OUTPUT;
    IF @P<>2 THROW 55119,'La publicación IPRESS sintética debe contener dos filas.',1;
    IF NOT EXISTS(SELECT 1 FROM salud.Establecimiento WHERE LoteID=@L AND CodigoUnico='99999991'
                  AND Longitud IS NULL AND Latitud IS NULL AND FechaInicioActividad IS NULL)
        THROW 55120,'No se transformaron los marcadores 0,0 / 1900.',1;
    IF NOT EXISTS(SELECT 1 FROM salud.Establecimiento WHERE LoteID=@L AND CodigoUnico='99999993'
                  AND FechaInicioActividad=CONVERT(DATE,'18750228',112))
        THROW 55121,'No se conservó la fecha histórica.',1;
    SELECT CodigoUnico,FechaInicioActividad,Longitud,Latitud FROM salud.Establecimiento WHERE LoteID=@L;
    SELECT @A AS Aceptadas,@R AS Rechazadas,N'OK: reglas IPRESS integradas' AS Resultado;
    ROLLBACK TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
GO

/* 9. Seguridad efectiva: usuarios temporales sin login.
   UPDATE y DELETE se intentan con WHERE 1=0: prueba real de autorización
   sin tocar registros si el permiso estuviese mal configurado.
   No afirmar que se borró una fila; debe observarse el error de permiso 229.
*/
IF DATABASE_PRINCIPAL_ID(N'usuario_prueba_admin') IS NOT NULL
 OR DATABASE_PRINCIPAL_ID(N'usuario_prueba_analista') IS NOT NULL
 OR DATABASE_PRINCIPAL_ID(N'usuario_prueba_auditor') IS NOT NULL
    THROW 55113,'Ya existen usuarios de prueba. No se modificaron.',1;
GO
/* Las denegaciones 229 son el resultado esperado de esta prueba. Con
   XACT_ABORT activado, SQL Server puede dejar inutilizable la transacción
   que contiene a los usuarios temporales antes de poder hacer REVERT. */
SET XACT_ABORT OFF;
DECLARE @Suplantado BIT=0,@ErrorUpdate INT=NULL,@ErrorDelete INT=NULL;
DECLARE @Control INT,@Lee INT,@Modifica INT;
BEGIN TRY
    BEGIN TRANSACTION;
    CREATE USER usuario_prueba_admin WITHOUT LOGIN;
    CREATE USER usuario_prueba_analista WITHOUT LOGIN;
    CREATE USER usuario_prueba_auditor WITHOUT LOGIN;
    ALTER ROLE rol_admin_datos ADD MEMBER usuario_prueba_admin;
    ALTER ROLE rol_analista_datos ADD MEMBER usuario_prueba_analista;
    ALTER ROLE rol_auditor_datos ADD MEMBER usuario_prueba_auditor;

    EXECUTE AS USER='usuario_prueba_admin';
    SET @Suplantado=1;
    SELECT @Control=HAS_PERMS_BY_NAME(DB_NAME(),'DATABASE','CONTROL');
    SELECT USER_NAME() AS Usuario,@Control AS ControlBase;
    REVERT;
    SET @Suplantado=0;
    IF ISNULL(@Control,0)<>1 THROW 55114,'El administrador no tiene CONTROL.',1;

    EXECUTE AS USER='usuario_prueba_analista';
    SET @Suplantado=1;
    SELECT @Lee=HAS_PERMS_BY_NAME('salud.AnemiaAtencion','OBJECT','SELECT'),
           @Modifica=HAS_PERMS_BY_NAME('salud.AnemiaAtencion','OBJECT','UPDATE');
    SELECT USER_NAME() AS Usuario,@Lee AS PuedeLeer,@Modifica AS PuedeActualizar;
    EXEC(N'SELECT COUNT_BIG(*) AS AtencionesVisibles FROM salud.AnemiaAtencion;');
    BEGIN TRY
        EXEC(N'UPDATE salud.AnemiaAtencion SET Sexo=Sexo WHERE 1=0;');
    END TRY
    BEGIN CATCH
        SET @ErrorUpdate=ERROR_NUMBER();
    END CATCH;
    REVERT;
    SET @Suplantado=0;
    /* La transacción podría quedar irrecuperable por XACT_ABORT. Revertir antes
       de continuar las pruebas del auditor; también elimina los tres usuarios. */
    ROLLBACK TRANSACTION;
    IF ISNULL(@Lee,0)<>1 OR ISNULL(@Modifica,1)<>0 OR ISNULL(@ErrorUpdate,0)<>229
        THROW 55115,'Los permisos efectivos del analista no coinciden.',1;

    BEGIN TRANSACTION;
    CREATE USER usuario_prueba_auditor WITHOUT LOGIN;
    ALTER ROLE rol_auditor_datos ADD MEMBER usuario_prueba_auditor;
    EXECUTE AS USER='usuario_prueba_auditor';
    SET @Suplantado=1;
    SELECT USER_NAME() AS Usuario,
        HAS_PERMS_BY_NAME('aud.AuditoriaAnemia','OBJECT','SELECT') AS PuedeLeerAuditoria,
        HAS_PERMS_BY_NAME('salud.AnemiaAtencion','OBJECT','DELETE') AS PuedeEliminar;
    EXEC(N'SELECT COUNT_BIG(*) AS EventosVisibles FROM aud.AuditoriaAnemia;');
    BEGIN TRY
        EXEC(N'DELETE FROM salud.AnemiaAtencion WHERE 1=0;');
    END TRY
    BEGIN CATCH
        SET @ErrorDelete=ERROR_NUMBER();
    END CATCH;
    REVERT;
    SET @Suplantado=0;
    ROLLBACK TRANSACTION;
    IF ISNULL(@ErrorDelete,0)<>229 THROW 55116,'El auditor no recibió la denegación esperada.',1;
    SELECT N'OK: denegaciones reales y usuarios revertidos' AS Resultado,
           @ErrorUpdate AS ErrorUpdateAnalista,@ErrorDelete AS ErrorDeleteAuditor;
END TRY
BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    IF @Suplantado=1 REVERT;
    THROW;
END CATCH;
GO
SET XACT_ABORT ON;

/* 10. Resumen de datos reales (sin exigir IDs históricos ni resultados inventados). */
SELECT LoteID,Dataset,Estado,RegistrosRecibidos,RegistrosAceptados,
       RegistrosRechazados,RegistrosObservados,Mensaje FROM etl.LoteCarga ORDER BY LoteID;
SELECT name AS UsuarioTemporalRestante FROM sys.database_principals
WHERE name IN (N'usuario_prueba_admin',N'usuario_prueba_analista',N'usuario_prueba_auditor');
SELECT @@TRANCOUNT AS TransaccionesPendientes,N'FIN DE PRUEBAS CONTROLADAS' AS Resultado;
GO
