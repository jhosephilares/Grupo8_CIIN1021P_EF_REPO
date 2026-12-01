/*==============================================================
  05_CargarAnemia.sql
  Importar, validar y publicar ANEMIA con lote dinámico y registro de fallos.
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
/* CONFIGURACIÓN: ruta vista por el servicio SQL Server, no por SSMS.
   Mantenga inmóvil el CSV durante toda la carga. No use una carpeta sincronizándose.
   FilasEsperadas corresponde al archivo histórico. Para otra versión, revise primero
   el CSV y actualice el valor; NULL desactiva solo esa comparación, no las reglas.
   La fuente debe estar vacía. No hay DELETE ni TRUNCATE automáticos.
*/
DECLARE @Ruta NVARCHAR(4000)=N'C:\Program Files\Microsoft SQL Server\MSSQL17.MSSQLSERVER\MSSQL\DATA\TB_DIGTEL_ANEMIA_ATENDIDOS.csv';
DECLARE @FilasEsperadas BIGINT=405273;
DECLARE @LoteID BIGINT, @Hash VARBINARY(32), @HashFinal VARBINARY(32), @Sql NVARCHAR(MAX);
DECLARE @Cargadas INT, @Aceptadas INT, @Rechazadas INT, @Observadas INT, @Hallazgos INT, @Publicadas INT;
DECLARE @Total BIGINT;

IF @@TRANCOUNT<>0 THROW 55010, 'Ejecute la carga sin una transacción externa abierta.', 1;
IF EXISTS(SELECT 1 FROM etl.AnemiaFuente)
    THROW 55011, 'La tabla fuente ya contiene datos. No se volverá a cargar.', 1;
IF EXISTS(SELECT 1 FROM etl.LoteCarga WHERE Dataset='ANEMIA' AND Estado<>'FALLIDO')
    THROW 55012, 'Ya existe un lote de este dataset. Revise el resultado; no duplique la carga.', 1;

BEGIN TRY
    /* Huella SHA-256 de los bytes del CSV. La ruta se escapa como literal SQL. */
    SET @Sql=N'SELECT @H=HASHBYTES(''SHA2_256'', BulkColumn)
        FROM OPENROWSET(BULK N'''+REPLACE(@Ruta,'''','''''')+N''', SINGLE_BLOB) AS F;';
    EXEC sys.sp_executesql @Sql,N'@H VARBINARY(32) OUTPUT',@H=@Hash OUTPUT;
    EXEC etl.usp_IniciarLote @Dataset='ANEMIA', @NombreArchivo=N'TB_DIGTEL_ANEMIA_ATENDIDOS.csv',
        @HashArchivo=@Hash, @LoteID=@LoteID OUTPUT;

    BEGIN TRANSACTION;
    SET @Sql=N'BULK INSERT etl.vw_AnemiaFuenteCarga FROM '''+REPLACE(@Ruta,'''','''''')+N'''
       WITH (FORMAT=''CSV'', FIRSTROW=2, FIELDQUOTE=''"'', FIELDTERMINATOR='','',
             CODEPAGE=''65001'', ROWTERMINATOR=''0x0A'', TABLOCK, KEEPNULLS, MAXERRORS=0);';
    EXEC sys.sp_executesql @Sql;
    SELECT @Total=COUNT_BIG(*) FROM etl.AnemiaFuente;
    IF @Total=0 OR (@FilasEsperadas IS NOT NULL AND @Total<>@FilasEsperadas)
        THROW 55013, 'La cantidad importada está vacía o difiere de la configuración.', 1;
    /* Detecta cambios de archivo durante la carga. */
    SET @Sql=N'SELECT @H=HASHBYTES(''SHA2_256'', BulkColumn)
        FROM OPENROWSET(BULK N'''+REPLACE(@Ruta,'''','''''')+N''', SINGLE_BLOB) AS F;';
    EXEC sys.sp_executesql @Sql,N'@H VARBINARY(32) OUTPUT',@H=@HashFinal OUTPUT;
    IF @HashFinal<>@Hash THROW 55014, 'El archivo cambió durante la carga.', 1;
    /* Retirar exclusivamente CR de terminación; no abreviar categorías como Sexo. */
    UPDATE etl.AnemiaFuente SET id_eess=REPLACE(id_eess,NCHAR(13),N'')
    WHERE CHARINDEX(NCHAR(13),id_eess)>0;
    EXEC etl.usp_CargarAnemiaFuenteEnStaging @LoteID=@LoteID, @FilasCargadas=@Cargadas OUTPUT;
    EXEC etl.usp_ValidarLoteAnemia @LoteID=@LoteID,
        @FilasAceptadas=@Aceptadas OUTPUT,@FilasRechazadas=@Rechazadas OUTPUT,
        @FilasObservadas=@Observadas OUTPUT,@TotalHallazgos=@Hallazgos OUTPUT;
    EXEC etl.usp_PublicarLoteAnemia @LoteID=@LoteID,@FilasPublicadas=@Publicadas OUTPUT;
    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE()<>0 ROLLBACK TRANSACTION;
    IF @LoteID IS NOT NULL
        UPDATE etl.LoteCarga SET Estado='FALLIDO',FechaFin=SYSDATETIME(),
            Mensaje=LEFT(CONCAT(N'Error ',ERROR_NUMBER(),N': ',ERROR_MESSAGE()),1000)
        WHERE LoteID=@LoteID;
    THROW;
END CATCH;

SELECT * FROM etl.LoteCarga WHERE LoteID=@LoteID;
SELECT @Publicadas AS Publicadas,@Hallazgos AS Hallazgos;
/* Evidencia de calidad: no mostrar identificadores personales. */
SELECT EstadoValidacion,TieneObservaciones,COUNT_BIG(*) AS Filas
FROM etl.AnemiaStaging WHERE LoteID=@LoteID
GROUP BY EstadoValidacion,TieneObservaciones;
SELECT E.TipoHallazgo,E.CodigoHallazgo,E.Campo,COUNT_BIG(*) AS Cantidad
FROM etl.ErrorAnemia E JOIN etl.AnemiaStaging S ON S.StagingID=E.StagingID
WHERE S.LoteID=@LoteID GROUP BY E.TipoHallazgo,E.CodigoHallazgo,E.Campo
ORDER BY E.TipoHallazgo,E.CodigoHallazgo,E.Campo;
GO
