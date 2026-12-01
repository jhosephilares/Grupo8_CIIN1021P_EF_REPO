# DataSalud Perú | Grupo 3

Proyecto académico de Base de Datos Avanzada y Big Data (CIIN1021P), Universidad Privada del Norte, ciclo 2026-2, sede Lima - Los Olivos.

## Objetivo

Integrar datos de atenciones de anemia y establecimientos IPRESS del MINSA, controlar su calidad, automatizar la publicación y analizar las atenciones registradas en La Libertad. El prototipo combina SQL Server, MongoDB, Data Warehouse, Power BI y Apache Spark.

## Estructura prevista

| Carpeta | Contenido |
|---|---|
| `automatizacion/` | Base operacional, staging, función, triggers, procedimientos, carga y pruebas |
| `seguridad/` | Roles, respaldos, restauración y rendimiento |
| `NoSQL/` | CRUD de MongoDB con registros sintéticos |
| `bi/etl/` | Data Warehouse, ETL, conciliación y consultas OLAP |
| `bi/` | Guía de reconstrucción de Power BI |
| `bigdata/` | Comparación SQL/Spark, exportación y notebook PySpark |
| `documentacion/` | Trazabilidad y notas del paquete |

## Fuentes

- [Anemia - MINSA](https://www.datosabiertos.gob.pe/dataset/anemia)
- [MINSA-IPRESS](https://www.datosabiertos.gob.pe/dataset/minsa-ipress)

## Privacidad

No se deben publicar archivos CSV originales, respaldos, credenciales ni registros clínicos identificables. El prototipo es académico.

## Estado de publicación

Repositorio inicializado. Los scripts del paquete preparado están pendientes de carga. El PBIX original no se incluyó en el paquete y el notebook de Spark fue reconstruido a partir del informe.
