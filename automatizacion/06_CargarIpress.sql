/*==============================================================
  06_CargarIpress.sql
  Importar, validar y publicar IPRESS con lote dinámico y registro de fallos.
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
DECLARE @Ruta NVARCHAR(4000)=N'C:\Program Files\Microsoft SQL Server\MSSQL17.MSSQLSERVER\MSSQL\DATA\IPRESS.csv';
DECLARE @FilasEsperadas BIGINT=20819;
DECLARE @LoteID BIGINT, @Hash VARBINARY(32), @HashFinal VARBINARY(32), @Sql NVARCHAR(MAX);
DECLARE @Cargadas INT, @Aceptadas INT, @Rechazadas INT, @Observadas INT, @Hallazgos INT, @Publicadas INT;
DECLARE @Total BIGINT;

IF @@TRANCOUNT<>0 THROW 55010, 'Ejecute la carga sin una transacción externa abierta.', 1;
IF EXISTS(SELECT 1 FROM etl.IpressFuente)
    THROW 55011, 'La tabla fuente ya contiene datos. No se volverá a cargar.', 1;
IF EXISTS(SELECT 1 FROM etl.LoteCarga WHERE Dataset='IPRESS' AND Estado<>'FALLIDO')
    THROW 55012, 'Ya existe un lote de este dataset. Revise el resultado; no duplique la carga.', 1;

BEGIN TRY
    /* Huella SHA-256 de los bytes del CSV. La ruta se escapa como literal SQL. */
    SET @Sql=N'SELECT @H=HASHBYTES(''SHA2_256'', BulkColumn)
        FROM OPENROWSET(BULK N'''+REPLACE(@Ruta,'''','''''')+N''', SINGLE_BLOB) AS F;';
    EXEC sys.sp_executesql @Sql,N'@H VARBINARY(32) OUTPUT',@H=@Hash OUTPUT;
    EXEC etl.usp_IniciarLote @Dataset='IPRESS', @NombreArchivo=N'IPRESS.csv',
        @HashArchivo=@Hash, @LoteID=@LoteID OUTPUT;

    BEGIN TRANSACTION;
    SET @Sql=N'BULK INSERT etl.vw_IpressFuenteCarga FROM '''+REPLACE(@Ruta,'''','''''')+N'''
       WITH (FORMAT=''CSV'', FIRSTROW=2, FIELDQUOTE=''"'', FIELDTERMINATOR='','',
             CODEPAGE=''1252'', ROWTERMINATOR=''0x0A'', TABLOCK, KEEPNULLS, MAXERRORS=0);';
    EXEC sys.sp_executesql @Sql;
    SELECT @Total=COUNT_BIG(*) FROM etl.IpressFuente;
    IF @Total=0 OR (@FilasEsperadas IS NOT NULL AND @Total<>@FilasEsperadas)
        THROW 55013, 'La cantidad importada está vacía o difiere de la configuración.', 1;
    /* Detecta cambios de archivo durante la carga. */
    SET @Sql=N'SELECT @H=HASHBYTES(''SHA2_256'', BulkColumn)
        FROM OPENROWSET(BULK N'''+REPLACE(@Ruta,'''','''''')+N''', SINGLE_BLOB) AS F;';
    EXEC sys.sp_executesql @Sql,N'@H VARBINARY(32) OUTPUT',@H=@HashFinal OUTPUT;
    IF @HashFinal<>@Hash THROW 55014, 'El archivo cambió durante la carga.', 1;
    EXEC etl.usp_CargarIpressFuenteEnStaging @LoteID=@LoteID, @FilasCargadas=@Cargadas OUTPUT;
    EXEC etl.usp_ValidarLoteIpress @LoteID=@LoteID,
        @FilasAceptadas=@Aceptadas OUTPUT,@FilasRechazadas=@Rechazadas OUTPUT,
        @FilasObservadas=@Observadas OUTPUT,@TotalHallazgos=@Hallazgos OUTPUT;
    EXEC etl.usp_PublicarLoteIpress @LoteID=@LoteID,@EstablecimientosPublicados=@Publicadas OUTPUT;
    /* Vincular solo relaciones nuevas. OUTPUT evita depender de @@ROWCOUNT del trigger.
       No borrar atenciones sin correspondencia: se conserva el código de la fuente. */
    DECLARE @Vinculadas TABLE(AtencionID BIGINT PRIMARY KEY);
    UPDATE A SET EstablecimientoID=E.EstablecimientoID
    OUTPUT inserted.AtencionID INTO @Vinculadas
    FROM salud.AnemiaAtencion AS A
    JOIN salud.Establecimiento AS E ON E.CodigoUnico=A.CodigoEessFuente
    WHERE A.EstablecimientoID IS NULL;
    IF EXISTS(SELECT 1 FROM salud.AnemiaAtencion A
              JOIN salud.Establecimiento E ON E.CodigoUnico=A.CodigoEessFuente
              WHERE A.EstablecimientoID IS NULL OR A.EstablecimientoID<>E.EstablecimientoID)
        THROW 55015, 'Quedaron coincidencias sin vincular correctamente.', 1;
    SELECT COUNT_BIG(*) AS NuevasVinculaciones FROM @Vinculadas;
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
SELECT COUNT_BIG(*) AS TotalAtenciones,
       SUM(CONVERT(BIGINT,CASE WHEN EstablecimientoID IS NOT NULL THEN 1 ELSE 0 END)) AS Vinculadas,
       SUM(CONVERT(BIGINT,CASE WHEN EstablecimientoID IS NULL THEN 1 ELSE 0 END)) AS SinCoincidencia
FROM salud.AnemiaAtencion;
SELECT COUNT_BIG(*) AS Establecimientos,
       COUNT_BIG(DISTINCT CodigoUnico) AS CodigosUnicos,
       SUM(CASE WHEN FechaInicioActividad IS NULL THEN 1 ELSE 0 END) AS FechasDesconocidas,
       SUM(CASE WHEN Longitud IS NULL THEN 1 ELSE 0 END) AS SinCoordenadas
FROM salud.Establecimiento;
SELECT Operacion,COUNT_BIG(*) AS Cantidad FROM aud.AuditoriaAnemia GROUP BY Operacion;
SELECT E.TipoHallazgo,E.CodigoHallazgo,E.Campo,COUNT_BIG(*) AS Cantidad
FROM etl.ErrorIpress E JOIN etl.IpressStaging S ON S.IpressStagingID=E.IPRESSStagingID
WHERE S.LoteID=@LoteID GROUP BY E.TipoHallazgo,E.CodigoHallazgo,E.Campo
ORDER BY E.TipoHallazgo,E.CodigoHallazgo,E.Campo;
SELECT COUNT_BIG(*) AS EstablecimientosLaLibertad,
       SUM(CASE WHEN Institucion=N'GOBIERNO REGIONAL'
                 AND Estado='ACTIVADO' AND Condicion=N'EN FUNCIONAMIENTO' THEN 1 ELSE 0 END)
           AS GobiernoRegionalActivoFuncionando
FROM salud.Establecimiento WHERE Departamento=N'LA LIBERTAD';
SELECT COUNT_BIG(*) AS AtencionesLaLibertad,
       COUNT_BIG(DISTINCT E.EstablecimientoID) AS EstablecimientosConAtenciones
FROM salud.AnemiaAtencion A JOIN salud.Establecimiento E ON E.EstablecimientoID=A.EstablecimientoID
WHERE E.Departamento=N'LA LIBERTAD';
GO
