// =============================================================================
// DataSalud Perú — Paso 4: Integración SQL-NoSQL (v2, corregido)
// Script ejecutable para mongosh (o la pestaña "mongosh" dentro de Compass)
//
// Fuente oficial:  salud.AnemiaAtencion   (tabla publicada en SQL Server)
// Clave única de sincronización: sql_atencion_id = salud.AnemiaAtencion.AtencionID
// codigo_eess_fuente conserva la referencia al establecimiento, pero NO es
// única por atención (varios registros pueden compartir establecimiento).
// =============================================================================

use("DataSaludPeru_NoSQL");

// -----------------------------------------------------------------------------
// 0) REINICIO CONTROLADO (permite volver a correr el script sin fallar)
// -----------------------------------------------------------------------------
// Reinicio controlado de la colección académica de demostración.
// No utilizar esta eliminación automática en producción.
if (db.getCollectionNames().includes("atenciones_anemia")) {
  db.atenciones_anemia.drop();
}

// -----------------------------------------------------------------------------
// 1) CREACIÓN DE COLECCIÓN CON VALIDADOR ($jsonSchema)
// -----------------------------------------------------------------------------
db.createCollection("atenciones_anemia", {
  validator: {
    $jsonSchema: {
      bsonType: "object",
      required: [
        "sql_atencion_id",
        "codigo_eess_fuente",
        "edad",
        "tipo_edad",
        "sexo",
        "fecha_atencion",
        "etapa",
        "diagnostico",
        "tipo_dx"
      ],
      properties: {
        sql_atencion_id: {
          bsonType: "long",
          description: "Clave ÚNICA de sincronización. Corresponde a salud.AnemiaAtencion.AtencionID."
        },
        codigo_eess_fuente: {
          bsonType: "string",
          pattern: "^[0-9]{8}$",
          description: "Referencia al establecimiento (salud.AnemiaAtencion.CodigoEessFuente). NO es clave única: varias atenciones comparten el mismo establecimiento."
        },
        id_ubigeo: {
          bsonType: ["string", "null"],
          description: "Código de ubigeo cuando la fuente proporciona un valor válido. Existen registros con ubigeo nulo en el dataset original."
        },
        id_persona: {
          bsonType: "string",
          description: "Identificador FICTICIO usado solo para demostrar el CRUD. No se exporta IdPersona real desde SQL Server."
        },
        edad: { bsonType: "int" },
        tipo_edad: {
          bsonType: "string",
          enum: ["A", "M", "D"],
          description: "Código original del CSV: A=Años, M=Meses, D=Días"
        },
        sexo: { bsonType: "string", enum: ["M", "F"] },
        fecha_atencion: {
          bsonType: "date",
          description: "Debe insertarse como ISODate, nunca como string"
        },
        etapa: {
          bsonType: "string",
          description: "Código real de etapa de vida tal como viene en la fuente, p. ej. '00a-11a'"
        },
        diagnostico: {
          bsonType: "string",
          description: "Código real del diagnóstico (CIE-10 u homólogo), no la descripción expandida"
        },
        tipo_dx: {
          bsonType: "string",
          enum: ["D", "P", "R"],
          description: "Código original: D=Definitivo, P=Presuntivo, R=Repetido"
        },
        establecimiento: {
          bsonType: "object",
          description: "Subdocumento OPCIONAL — solo si hay coincidencia confirmada con salud.Establecimiento",
          properties: {
            codigo_unico: { bsonType: "string" },
            nombre: { bsonType: "string" },
            categoria: { bsonType: "string" }
          }
        },
        hallazgos_calidad: {
          bsonType: "array",
          description: "OPCIONAL — presente solo si el registro tuvo observaciones no bloqueantes en el ETL",
          items: { bsonType: "string" }
        },
        detalle_clinico_sintetico: {
          bsonType: "object",
          description: "OPCIONAL y EXPLÍCITAMENTE SINTÉTICO. El dataset original NO contiene hemoglobina, tratamiento ni seguimiento clínico. Este subdocumento representa una ampliación futura hipotética; sus valores no provienen del MINSA ni se usan para conclusiones sanitarias.",
          properties: {
            es_sintetico: { bsonType: "bool" },
            hemoglobina_g_dl: { bsonType: ["double", "null"] },
            plan_tratamiento: { bsonType: ["string", "null"] },
            nota: { bsonType: "string" }
          }
        }
      }
    }
  },
  validationLevel: "strict",
  validationAction: "error"
});

print("Colección 'atenciones_anemia' creada en DataSaludPeru_NoSQL con validador.\n");

// -----------------------------------------------------------------------------
// 2) ÍNDICES
// -----------------------------------------------------------------------------

db.atenciones_anemia.createIndex(
  { sql_atencion_id: 1 },
  { unique: true, name: "ux_sql_atencion_id" }
);

db.atenciones_anemia.createIndex({ codigo_eess_fuente: 1 }, { name: "ix_codigo_eess" });
db.atenciones_anemia.createIndex({ fecha_atencion: 1 }, { name: "ix_fecha_atencion" });
db.atenciones_anemia.createIndex({ etapa: 1, tipo_dx: 1 }, { name: "ix_etapa_tipodx" });

print("Índices creados: ux_sql_atencion_id (único), ix_codigo_eess, ix_fecha_atencion, ix_etapa_tipodx.\n");

// =============================================================================
// 3) OPERACIONES CRUD DOCUMENTADAS
// =============================================================================

// ---- CREATE ------------------------------------------------------------------
// El identificador empleado en esta prueba es completamente ficticio.
// No se exporta IdPersona desde SQL Server. Una transferencia real requeriría
// implementar previamente un mecanismo verificable de seudonimización.

const resultadoInsert = db.atenciones_anemia.insertOne({
  sql_atencion_id: NumberLong("900001"),      // usar el AtencionID real al exportar de verdad
  codigo_eess_fuente: "00006206",
  id_ubigeo: "130101",
  id_persona: "SEUDO-0000001",                 // FICTICIO, no proviene de SQL Server
  edad: 4,
  tipo_edad: "A",
  sexo: "F",
  fecha_atencion: ISODate("2023-05-14"),
  etapa: "00a-11a",
  diagnostico: "D50",
  tipo_dx: "D",
  establecimiento: {
    codigo_unico: "00006206",
    nombre: "C.S. La Esperanza",
    categoria: "I-3"
  },
  hallazgos_calidad: ["OBSERVACION_NO_BLOQUEANTE"],
  detalle_clinico_sintetico: {
    es_sintetico: true,
    hemoglobina_g_dl: null,
    plan_tratamiento: null,
    nota: "Campo de ejemplo para pruebas del prototipo; no proviene del CSV del MINSA."
  }
});

print("=== CREATE ===");
print("insertedId: " + resultadoInsert.insertedId);
print("acknowledged: " + resultadoInsert.acknowledged);
print("");

// ---- READ ----------------------------------------------------------------

const documentoLeido = db.atenciones_anemia.findOne({ sql_atencion_id: NumberLong("900001") });

print("=== READ ===");
print("Documento consultado:");
printjson(documentoLeido);
print("");

// ---- UPDATE ----------------------------------------------------------------

const resultadoUpdate = db.atenciones_anemia.updateOne(
  { sql_atencion_id: NumberLong("900001") },
  {
    $set: {
      "detalle_clinico_sintetico.hemoglobina_g_dl": 10.2,
      "detalle_clinico_sintetico.plan_tratamiento": "Suplementación con hierro (dato sintético de prueba)"
    }
  }
);

print("=== UPDATE ===");
print("matchedCount: " + resultadoUpdate.matchedCount);
print("modifiedCount: " + resultadoUpdate.modifiedCount);
print("");

// ---- DELETE ----------------------------------------------------------------

const resultadoDelete = db.atenciones_anemia.deleteOne(
  { sql_atencion_id: NumberLong("900001") }
);

print("=== DELETE ===");
print("deletedCount: " + resultadoDelete.deletedCount);

// Confirmación explícita de que el documento ya no existe
const confirmacion = db.atenciones_anemia.findOne({ sql_atencion_id: NumberLong("900001") });
print("Confirmación post-eliminación (debe ser null): " + confirmacion);
print("");

// ---- DOCUMENTO DE REFERENCIA FINAL ----------------------------------------
// La colección no debe quedar vacía al terminar la demostración.

db.atenciones_anemia.insertOne({
  sql_atencion_id: NumberLong("900002"),
  codigo_eess_fuente: "00006206",
  id_ubigeo: "130101",
  id_persona: "SEUDO-0000002",                 // FICTICIO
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
    nota: "Documento de referencia final, no proviene del CSV del MINSA."
  }
});

print(
  "Documentos finales en la colección: " +
  db.atenciones_anemia.countDocuments({})
);
