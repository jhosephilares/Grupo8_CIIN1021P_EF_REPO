/*==============================================================
  08_BackupRestore.sql
  FULL + cambio demostrable + DIFFERENTIAL + restauración separada.
  Activar Consulta > Modo SQLCMD. No ejecutar dentro de una transacción.
  No hay WITH REPLACE, INIT ni DROP DATABASE. Los archivos usan un UUID.
  El marcador técnico permanece: constituye evidencia, no datos clínicos.
==============================================================*/
:ON ERROR EXIT
USE master;
GO
SET NOCOUNT ON;
SET XACT_ABORT ON;

DECLARE @Origen SYSNAME=N'DataSaludPeru';
DECLARE @Destino SYSNAME=N'DataSaludPeru_RestoreTest';
/* NULL usa las carpetas de la instancia. Se pueden indicar rutas del servidor. */
DECLARE @CarpetaBackup NVARCHAR(4000)=NULL;
DECLARE @CarpetaDatos NVARCHAR(4000)=NULL;
DECLARE @CarpetaLog NVARCHAR(4000)=NULL;
DECLARE @Sql NVARCHAR(MAX), @Id UNIQUEIDENTIFIER=NEWID();
DECLARE @ArchivoFull NVARCHAR(4000),@ArchivoDiff NVARCHAR(4000),@ArchivoLog NVARCHAR(4000);
DECLARE @Mdf NVARCHAR(4000),@Ldf NVARCHAR(4000),@NombreDatos SYSNAME,@NombreLog SYSNAME;
DECLARE @Prefijo NVARCHAR(100)=N'DataSaludPeru_'+REPLACE(CONVERT(NVARCHAR(36),@Id),N'-',N'');
DECLARE @A BIGINT,@E BIGINT,@Au BIGINT,@L BIGINT,@AR BIGINT,@ER BIGINT,@AuR BIGINT,@LR BIGINT;
DECLARE @Marcador INT,@Roles INT;

IF @@TRANCOUNT<>0 THROW 55030,'El respaldo requiere una sesión sin transacción abierta.',1;
IF DB_ID(@Origen) IS NULL THROW 55031,'No existe la base de entrega.',1;
IF NOT EXISTS(SELECT 1 FROM DataSaludPeru.sys.extended_properties
              WHERE class=0 AND name=N'DataSaludPaquete'
                AND CONVERT(NVARCHAR(100),value)=N'Entrega-20260918')
    THROW 55002,'Esta base no corresponde a la instalación de entrega. No se modificó.',1;
IF DB_ID(@Destino) IS NOT NULL
    THROW 55032,'La base de restauración ya existe; no se sobrescribirá.',1;
IF NOT EXISTS(SELECT 1 FROM sys.databases WHERE name=@Origen AND recovery_model_desc='FULL')
    THROW 55033,'La base de entrega debe usar recuperación FULL para esta demostración.',1;
IF (SELECT COUNT(*) FROM sys.master_files WHERE database_id=DB_ID(@Origen))<>2
    THROW 55034,'Esta demostración espera un archivo de datos y uno de log.',1;

SELECT @NombreDatos=name FROM sys.master_files WHERE database_id=DB_ID(@Origen) AND type=0;
SELECT @NombreLog=name FROM sys.master_files WHERE database_id=DB_ID(@Origen) AND type=1;
SET @CarpetaBackup=COALESCE(@CarpetaBackup,CONVERT(NVARCHAR(4000),SERVERPROPERTY('InstanceDefaultBackupPath')));
SET @CarpetaDatos=COALESCE(@CarpetaDatos,CONVERT(NVARCHAR(4000),SERVERPROPERTY('InstanceDefaultDataPath')));
SET @CarpetaLog=COALESCE(@CarpetaLog,CONVERT(NVARCHAR(4000),SERVERPROPERTY('InstanceDefaultLogPath')));
IF NULLIF(@CarpetaBackup,N'') IS NULL OR NULLIF(@CarpetaDatos,N'') IS NULL OR NULLIF(@CarpetaLog,N'') IS NULL
    THROW 55035,'No se obtuvieron las carpetas; configúrelas al inicio del archivo.',1;
IF RIGHT(@CarpetaBackup,1)<>N'\' SET @CarpetaBackup+=N'\';
IF RIGHT(@CarpetaDatos,1)<>N'\' SET @CarpetaDatos+=N'\';
IF RIGHT(@CarpetaLog,1)<>N'\' SET @CarpetaLog+=N'\';
SET @ArchivoFull=@CarpetaBackup+@Prefijo+N'_FULL.bak';
SET @ArchivoDiff=@CarpetaBackup+@Prefijo+N'_DIFF.bak';
SET @ArchivoLog=@CarpetaBackup+@Prefijo+N'_LOG.trn';
SET @Mdf=@CarpetaDatos+@Prefijo+N'_Restore.mdf';
SET @Ldf=@CarpetaLog+@Prefijo+N'_Restore_log.ldf';

BEGIN TRY
    /* No realizar cargas simultáneas durante esta prueba. */
    SELECT @A=COUNT_BIG(*) FROM DataSaludPeru.salud.AnemiaAtencion;
    SELECT @E=COUNT_BIG(*) FROM DataSaludPeru.salud.Establecimiento;
    SELECT @Au=COUNT_BIG(*) FROM DataSaludPeru.aud.AuditoriaAnemia;
    SELECT @L=COUNT_BIG(*) FROM DataSaludPeru.etl.LoteCarga;
    IF @A=0 OR @E=0 THROW 55036,'Complete las cargas antes de probar el respaldo.',1;

    /* FULL normal, no COPY_ONLY: es la base del diferencial posterior. */
    BACKUP DATABASE @Origen TO DISK=@ArchivoFull
        WITH COMPRESSION,CHECKSUM,STATS=10;
    RESTORE VERIFYONLY FROM DISK=@ArchivoFull WITH CHECKSUM;

    /* Cambio posterior al FULL: el diferencial debe recuperar esta fila. */
    INSERT INTO DataSaludPeru.dbo.ControlPruebaRespaldo(PruebaID,Descripcion)
    VALUES(@Id,N'Marcador creado después del FULL y antes del DIFFERENTIAL.');

    BACKUP DATABASE @Origen TO DISK=@ArchivoDiff
        WITH DIFFERENTIAL,COMPRESSION,CHECKSUM,STATS=10;
    RESTORE VERIFYONLY FROM DISK=@ArchivoDiff WITH CHECKSUM;

    /* Modelo FULL: también respaldar el log. No se necesita para restaurar al DIFF. */
    BACKUP LOG @Origen TO DISK=@ArchivoLog WITH COMPRESSION,CHECKSUM,STATS=10;
    RESTORE VERIFYONLY FROM DISK=@ArchivoLog WITH CHECKSUM;

    RESTORE DATABASE @Destino FROM DISK=@ArchivoFull
        WITH MOVE @NombreDatos TO @Mdf,MOVE @NombreLog TO @Ldf,
             NORECOVERY,CHECKSUM,STATS=10;
    RESTORE DATABASE @Destino FROM DISK=@ArchivoDiff WITH RECOVERY,CHECKSUM,STATS=10;

    /* CHECKDB completo. VERIFYONLY por sí solo no demuestra integridad lógica. */
    SET @Sql=N'DBCC CHECKDB ('+QUOTENAME(@Destino)+N') WITH NO_INFOMSGS, ALL_ERRORMSGS;';
    EXEC sys.sp_executesql @Sql;

    SET @Sql=N'SELECT @A=COUNT_BIG(*) FROM '+QUOTENAME(@Destino)+N'.salud.AnemiaAtencion;
      SELECT @E=COUNT_BIG(*) FROM '+QUOTENAME(@Destino)+N'.salud.Establecimiento;
      SELECT @Au=COUNT_BIG(*) FROM '+QUOTENAME(@Destino)+N'.aud.AuditoriaAnemia;
      SELECT @L=COUNT_BIG(*) FROM '+QUOTENAME(@Destino)+N'.etl.LoteCarga;
      SELECT @M=COUNT(*) FROM '+QUOTENAME(@Destino)+N'.dbo.ControlPruebaRespaldo WHERE PruebaID=@Id;
      SELECT @R=COUNT(*) FROM '+QUOTENAME(@Destino)+N'.sys.database_principals
        WHERE type=''R'' AND name IN (''rol_admin_datos'',''rol_analista_datos'',''rol_auditor_datos'');';
    EXEC sys.sp_executesql @Sql,
      N'@A BIGINT OUTPUT,@E BIGINT OUTPUT,@Au BIGINT OUTPUT,@L BIGINT OUTPUT,@M INT OUTPUT,@R INT OUTPUT,@Id UNIQUEIDENTIFIER',
      @A=@AR OUTPUT,@E=@ER OUTPUT,@Au=@AuR OUTPUT,@L=@LR OUTPUT,@M=@Marcador OUTPUT,@R=@Roles OUTPUT,@Id=@Id;
    IF @A<>@AR OR @E<>@ER OR @Au<>@AuR OR @L<>@LR OR @Marcador<>1 OR @Roles<>3
        THROW 55037,'La comprobación restaurada no coincide; conservar mensajes e investigar.',1;

    SELECT @Destino AS BaseRestaurada,@AR AS Atenciones,@ER AS Establecimientos,
           @AuR AS Auditorias,@LR AS Lotes,@Roles AS Roles,@Marcador AS MarcadorDiferencialRecuperado,
           @Id AS PruebaID;
    SELECT @ArchivoFull AS ArchivoFull,@ArchivoDiff AS ArchivoDiferencial,@ArchivoLog AS ArchivoLog;
    SELECT name,state_desc,recovery_model_desc FROM sys.databases WHERE name=@Destino;
    /* Conservar también Mensajes de BACKUP/RESTORE/CHECKDB. No son jobs programados. */
END TRY
BEGIN CATCH
    SELECT ERROR_NUMBER() AS NumeroError,ERROR_MESSAGE() AS Mensaje,
           @ArchivoFull AS ArchivoFull,@ArchivoDiff AS ArchivoDiferencial,@Destino AS BaseRestauracion;
    /* Si falló la restauración se conserva su estado para diagnóstico. Nunca borrarla aquí. */
    THROW;
END CATCH;
GO
