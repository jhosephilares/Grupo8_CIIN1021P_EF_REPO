# DataSalud Perú | Grupo 3

Proyecto académico de Base de Datos Avanzada y Big Data (CIIN1021P), Universidad Privada del Norte, ciclo 2026-2, sede Lima - Los Olivos.

## Objetivo

Integrar los datos de atenciones de anemia y establecimientos IPRESS del MINSA, controlar su calidad, automatizar la publicación y analizar las atenciones registradas en La Libertad. El prototipo combina SQL Server, MongoDB, Data Warehouse, Power BI y Apache Spark.

## Integrantes

- Tommy Jared Leiva Perez
- Jhosep Rony Hilares Ccasa
- Juan David Ayala de la Cruz
- Jhonny Davis Rivas Verde
- Rosario Panduro Diego Fabiano

## Estructura

| Carpeta | Contenido |
|---|---|
| `automatizacion/` | SQL 00–06 y 99: base operacional, staging, función, triggers, procedimientos, carga y pruebas |
| `seguridad/` | SQL 07–11: roles, respaldos, restauración y rendimiento |
| `NoSQL/` | CRUD de MongoDB con registros sintéticos y prueba adicional |
| `bi/etl/` | Data Warehouse, ETL, conciliación y consultas OLAP |
| `bi/` | Guía de reconstrucción del dashboard Power BI |
| `bigdata/` | Consulta SQL de comparación, exportación mínima y notebook PySpark de reconstrucción |
| `documentacion/` | Trazabilidad y notas originales del paquete |

## Requisitos y fuentes

- SQL Server 2017 o posterior (usar una versión compatible con los scripts y los permisos de respaldo), SSMS con modo SQLCMD para los scripts que lo indican.
- MongoDB local con mongosh o MongoDB Compass; solo para una base académica de prueba.
- Power BI Desktop para reconstruir el tablero; Python, Java y PySpark compatible (o Google Colab) para el notebook.
- Git para el control de versiones.
- Descargar los archivos `TB_DIGTEL_ANEMIA_ATENDIDOS.csv` e `IPRESS.csv` desde [Anemia](https://www.datosabiertos.gob.pe/dataset/anemia) y [MINSA-IPRESS](https://www.datosabiertos.gob.pe/dataset/minsa-ipress). Guardarlos fuera del repositorio. La versión de referencia del informe fue descargada el 19/10/2026; versiones posteriores pueden producir otros resultados.

## Orden de ejecución

1. En una instancia de prueba de SQL Server, abrir `automatizacion/00_CrearBaseDatos.sql` y seguir con 01, 02, 03 y 04 en orden. Activar **Consulta > Modo SQLCMD** en SSMS; ejecutar un archivo a la vez y detenerse ante errores. El script 00 se detiene si existe DataSaludPeru: no borrar una base existente.
2. Editar la variable `@Ruta` en `05_CargarAnemia.sql` y `06_CargarIpress.sql` para indicar las rutas reales de los CSV, accesibles por la cuenta del servicio SQL Server. Ejecutar 05 y 06, verificar lotes y vinculación.
3. Ejecutar `seguridad/07_ConfigurarSeguridad.sql`, luego `automatizacion/99_PruebasControladas.sql` (pruebas reversibles), después 08, 09, 10 y 11 de `seguridad/`. Revisar permisos de respaldo y restaurar únicamente en el entorno de prueba. Para medir el índice, respetar la secuencia antes–creación–después.
4. En mongosh interactivo, ejecutar el contenido de `NoSQL/paso4_mongo.js` y posteriormente `paso4_mongo_registro_adicional.js` en la misma sesión. **Atención:** el primero elimina la colección académica `atenciones_anemia` si ya existe. No usar en una base con datos que se quieran conservar. Los registros son sintéticos; no hay sincronización automática con SQL Server.
5. Ejecutar los seis SQL de `bi/etl/` en orden 00–05. La base operacional debe estar publicada antes de crear/cargar `DataSaludPeru_DW`. Repetir la carga solo según las instrucciones de prueba de idempotencia.
6. Reconstruir el modelo semántico y tablero siguiendo [la guía de Power BI](bi/Guia_PowerBI.md). El archivo PBIX original no fue incluido en BD.zip; se debe recuperar del equipo para disponer del tablero original. No publicar un PBIX con datos importados sin revisión.
7. Ejecutar [Exportar_Spark.sql](bigdata/Exportar_Spark.sql) y exportar su único resultado como CSV UTF-8 con encabezados, fuera del repositorio. Abrir [Analisis_Spark.ipynb](bigdata/Analisis_Spark.ipynb), ajustar la ruta y ejecutar las celdas. Usar `bigdata/Comparacion_SQL_Spark.sql` para una consulta equivalente: calentamiento y tres mediciones. El notebook es una reconstrucción basada en la sección 1.7, no el notebook original ni una nueva prueba ejecutada.

## Resultados de referencia del informe

| Indicador | Valor reportado |
|---|---:|
| Atenciones publicadas | 405,273 |
| IPRESS publicadas | 20,791 |
| Atenciones vinculadas | 385,042 |
| Atenciones sin coincidencia | 20,231 |
| Atenciones de La Libertad | 15,402 |
| Establecimientos con atenciones en La Libertad | 220 |
| Atenciones de 0 a 11 años en La Libertad | 11,043 (71.70 %) |
| Grupos de la agregación nacional Spark SQL | 30 |

Estos valores proceden del informe del equipo, no de una ejecución nueva de este paquete. La unidad es la atención registrada; no equivale a pacientes únicos, incidencia o prevalencia. La fuente contiene enero–julio de 2019, 2021 y 2023.

## Privacidad y alcance

No se incluyen CSV originales, identificadores personales reales, respaldos, credenciales ni exportaciones de datos. El `.gitignore` reduce el riesgo de incorporarlos por error, pero no sustituye revisar `git status` y los archivos antes de publicar. La implementación es académica; no acredita certificación ni aptitud clínica nacional.

## Control de versiones

El repositorio se publicó a partir del paquete de scripts entregado por el equipo. Sus commits corresponden a la preparación de esta entrega; no reconstruyen el historial anterior. Repositorio público: [Grupo3_CIIN1021P_EF_REPO](https://github.com/jhosephilares/Grupo3_CIIN1021P_EF_REPO). Para descargar el código, utilizar **Code > Download ZIP** o ejecutar:

```bash
git clone https://github.com/jhosephilares/Grupo3_CIIN1021P_EF_REPO.git
```

La publicación contiene los 29 archivos del paquete preparado. El README fue actualizado con el enlace remoto; los demás archivos se verificaron contra sus huellas Git originales.
