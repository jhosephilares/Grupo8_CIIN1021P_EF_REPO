// =============================================================================
// Documento de prueba ADICIONAL — no toca 900001 ni 900002, no usa drop().
// Ejecutar en la MISMA sesión de mongosh, después de paso4_mongo.js (o en
// cualquier momento posterior, sin volver a correr el script completo).
// =============================================================================

use("DataSaludPeru_NoSQL");

const resultadoInsertAdicional = db.atenciones_anemia.insertOne({
  sql_atencion_id: NumberLong("999999"),   // ID nunca usado antes, inequívoco
  codigo_eess_fuente: "00006206",
  id_ubigeo: "130101",
  id_persona: "SEUDO-0000003",             // ficticio, distinto de los anteriores
  edad: 7,
  tipo_edad: "A",
  sexo: "M",
  fecha_atencion: ISODate("2023-06-02"),
  etapa: "00a-11a",
  diagnostico: "D50",
  tipo_dx: "P",
  establecimiento: {
    codigo_unico: "00006206",
    nombre: "C.S. La Esperanza",
    categoria: "I-3"
  },
  hallazgos_calidad: [],
  detalle_clinico_sintetico: {
    es_sintetico: true,
    hemoglobina_g_dl: null,
    plan_tratamiento: null,
    nota: "Documento de prueba adicional; no proviene del CSV del MINSA."
  },
  es_registro_prueba: true                 // marca explícita e inequívoca
});

print("=== INSERT ADICIONAL ===");
print("insertedId: " + resultadoInsertAdicional.insertedId);
print("acknowledged: " + resultadoInsertAdicional.acknowledged);
print("");

print("Documentos totales ahora en la colección: " +
  db.atenciones_anemia.countDocuments({}));
print("Documentos marcados como prueba (es_registro_prueba: true): " +
  db.atenciones_anemia.countDocuments({ es_registro_prueba: true }));
