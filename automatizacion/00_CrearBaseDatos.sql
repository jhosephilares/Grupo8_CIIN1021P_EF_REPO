/*==============================================================
  00_CrearBaseDatos.sql
  Crear la base de entrega, sin borrar datos existentes.
  Base de entrega: DataSaludPeru. Instalación limpia; no sobrescribir una base existente.
  SSMS: activar Consulta > Modo SQLCMD. Ejecutar un archivo a la vez.
  :ON ERROR EXIT impide continuar con los siguientes GO si algo falla.
  Paquete de entrega: obtener evidencias reales al ejecutar en SQL Server.
==============================================================*/
:ON ERROR EXIT
USE master;
GO
/* No se elimina ni se reutiliza una base existente. */
IF DB_ID(N'DataSaludPeru') IS NOT NULL
    THROW 55000, 'La base de entrega ya existe. No se modificó. Revise su estado.', 1;

/* CREATE DATABASE se ejecuta fuera de una transacción explícita. */
EXEC(N'CREATE DATABASE [DataSaludPeru]');
EXEC(N'ALTER DATABASE [DataSaludPeru] SET RECOVERY FULL');
EXEC(N'ALTER DATABASE [DataSaludPeru] SET PAGE_VERIFY CHECKSUM');
/* Identifica esta instalación. Los archivos siguientes no se aplicarán a una
   base antigua del mismo nombre que no tenga esta marca. */
EXEC(N'USE [DataSaludPeru];
    EXEC sys.sp_addextendedproperty @name=N''DataSaludPaquete'',
        @value=N''Entrega-20260918'';');
SELECT name, state_desc, recovery_model_desc
FROM sys.databases WHERE name=N'DataSaludPeru';
GO
