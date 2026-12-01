/*==============================================================
  02_CrearFuncion.sql
  Clasificar etapas de vida; entradas inválidas devuelven NULL.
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
CREATE OR ALTER FUNCTION salud.fn_ClasificarEtapaVida
(
    @Edad      SMALLINT,
    @TipoEdad  CHAR(1)
)
RETURNS VARCHAR(10)
WITH SCHEMABINDING
AS
BEGIN
    DECLARE @EtapaVida VARCHAR(10);
    DECLARE @TipoNormalizado CHAR(1);

    SET @TipoNormalizado = UPPER(@TipoEdad);

    IF @Edad IS NULL
       OR @Edad < 0
       OR @Edad > 130
       OR @TipoNormalizado IS NULL
       OR @TipoNormalizado NOT IN ('A', 'M', 'D')
    BEGIN
        RETURN NULL;
    END;

    /*
      Una edad expresada en meses o días pertenece al primer
      grupo etario utilizado en el archivo de anemia.
    */
    IF @TipoNormalizado IN ('M', 'D')
    BEGIN
        SET @EtapaVida = '00a-11a';
    END;
    ELSE IF @Edad <= 11
    BEGIN
        SET @EtapaVida = '00a-11a';
    END;
    ELSE IF @Edad <= 17
    BEGIN
        SET @EtapaVida = '12a-17a';
    END;
    ELSE IF @Edad <= 29
    BEGIN
        SET @EtapaVida = '18a-29a';
    END;
    ELSE IF @Edad <= 59
    BEGIN
        SET @EtapaVida = '30a-59a';
    END;
    ELSE
    BEGIN
        SET @EtapaVida = '60a+';
    END;

    RETURN @EtapaVida;
END;
GO
