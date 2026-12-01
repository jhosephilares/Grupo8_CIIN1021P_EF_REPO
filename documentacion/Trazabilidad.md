# Matriz de trazabilidad del repositorio

Correspondencia con las secciones del informe (sin reproducir sus datos personales).

| Sección | Tema | Evidencia técnica disponible |
|---|---|---|
| 1.1 | Relevamiento y calidad | README: fuentes, alcance y cifras de referencia |
| 1.2 | Automatización | `automatizacion/00` a `06`, `99` |
| 1.3 | Seguridad y rendimiento | `seguridad/07` a `11` |
| 1.4 | SQL-NoSQL | `NoSQL/paso4_mongo.js` y registro adicional |
| 1.5 | DW y ETL | `bi/etl/00` a `05` |
| 1.6 | BI y OLAP | `bi/Guia_PowerBI.md`, `bi/etl/05_ConsultasAnaliticas.sql`; PBIX original pendiente |
| 1.7 | Spark | `bigdata/Comparacion_SQL_Spark.sql`, exportación mínima y notebook reconstruido |
| 1.8 | Ética | README: privacidad y límites; `.gitignore` |
| 1.9 | Repositorio | README, estructura, commits locales |

Los SQL y JavaScript del paquete original se conservan byte por byte. Los documentos Markdown, el notebook y la exportación mínima son complementos nuevos. Las pruebas del informe son antecedentes aportados por el equipo; este empaquetado no reejecuta SQL Server, MongoDB, Power BI ni Spark.
