/*==============================================================
  07_ConfigurarSeguridad.sql
  Separar responsabilidades con tres roles y permisos explícitos.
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
/* Tres roles, sin contraseñas ni logins reales.
   Administrador: instalación/carga/mantenimiento.
   Analista: lectura de salud, sin DML ni acceso a staging/auditoría.
   Auditor: lectura de resultados, trazabilidad y definición, sin DML.
   Son roles académicos para datos publicados; esto NO equivale a anonimización
   ni a cumplimiento legal certificado. No distribuir CSV ni JSON de personas.
   Las pruebas con usuarios WITHOUT LOGIN están en 99 y son reversibles.
*/
/* 1. Crear los roles solamente si no existen */
IF DATABASE_PRINCIPAL_ID(N'rol_admin_datos') IS NULL
BEGIN
    CREATE ROLE rol_admin_datos AUTHORIZATION dbo;
END;

IF DATABASE_PRINCIPAL_ID(N'rol_analista_datos') IS NULL
BEGIN
    CREATE ROLE rol_analista_datos AUTHORIZATION dbo;
END;

IF DATABASE_PRINCIPAL_ID(N'rol_auditor_datos') IS NULL
BEGIN
    CREATE ROLE rol_auditor_datos AUTHORIZATION dbo;
END;
GO

/* 2. Administrador: control integral de la base */
GRANT CONTROL
ON DATABASE::DataSaludPeru
TO rol_admin_datos;
GO

/* 3. Analista: consulta de datos depurados */
GRANT SELECT
ON SCHEMA::salud
TO rol_analista_datos;

/* Permiso solo para la función; no ejecutar cualquier objeto presente o futuro. */
GRANT EXECUTE ON OBJECT::salud.fn_ClasificarEtapaVida TO rol_analista_datos;

DENY INSERT, UPDATE, DELETE
ON SCHEMA::salud
TO rol_analista_datos;

DENY SELECT
ON SCHEMA::aud
TO rol_analista_datos;

DENY SELECT
ON SCHEMA::etl
TO rol_analista_datos;
GO

/* 4. Auditor: lectura y revisión, sin modificación */
GRANT SELECT
ON SCHEMA::salud
TO rol_auditor_datos;

GRANT SELECT
ON SCHEMA::aud
TO rol_auditor_datos;

GRANT SELECT
ON OBJECT::etl.LoteCarga
TO rol_auditor_datos;

GRANT SELECT
ON OBJECT::etl.ErrorAnemia
TO rol_auditor_datos;

GRANT SELECT
ON OBJECT::etl.ErrorIpress
TO rol_auditor_datos;

GRANT VIEW DEFINITION
ON DATABASE::DataSaludPeru
TO rol_auditor_datos;

DENY INSERT, UPDATE, DELETE
ON SCHEMA::salud
TO rol_auditor_datos;

DENY INSERT, UPDATE, DELETE
ON SCHEMA::etl
TO rol_auditor_datos;

DENY INSERT, UPDATE, DELETE
ON SCHEMA::aud
TO rol_auditor_datos;
GO

/* 5. Verificar la creación */
SELECT
    P.name AS Rol,
    P.type_desc AS Tipo,
    P.create_date AS FechaCreacion
FROM sys.database_principals AS P
WHERE P.name IN
(
    N'rol_admin_datos',
    N'rol_analista_datos',
    N'rol_auditor_datos'
)
ORDER BY P.name;

/* 6. Mostrar los permisos asignados */
SELECT
    R.name AS Rol,
    DP.state_desc AS EstadoPermiso,
    DP.permission_name AS Permiso,
    DP.class_desc AS Alcance,
    CASE
        WHEN DP.class_desc = 'DATABASE'
            THEN DB_NAME()
        WHEN DP.class_desc = 'SCHEMA'
            THEN SCHEMA_NAME(DP.major_id)
        WHEN DP.class_desc = 'OBJECT_OR_COLUMN'
            THEN
                CONCAT
                (
                    OBJECT_SCHEMA_NAME(DP.major_id),
                    N'.',
                    OBJECT_NAME(DP.major_id)
                )
    END AS Objeto
FROM sys.database_permissions AS DP
INNER JOIN sys.database_principals AS R
    ON R.principal_id = DP.grantee_principal_id
WHERE R.name IN
(
    N'rol_admin_datos',
    N'rol_analista_datos',
    N'rol_auditor_datos'
)
ORDER BY
    R.name,
    DP.state_desc,
    DP.permission_name;
GO
