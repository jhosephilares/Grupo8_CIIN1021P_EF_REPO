# Reconstrucción del tablero de La Libertad

Guía nueva basada en la sección 1.6 del informe; el PBIX original no estaba en el ZIP recibido.

1. Conectar Power BI Desktop a SQL Server, base `DataSaludPeru_DW`, modo Importar. Importar `dw.FactAtencionAnemia`, `dw.DimFecha`, `dw.DimEstablecimiento`, `dw.DimPerfilDemografico` y `dw.DimDiagnostico`. En el modelo, nombrar las tablas sin el prefijo `dw.` para usar el DAX siguiente.
2. Crear relaciones activas 1:* con filtro unidireccional desde cada dimensión hacia FactAtencionAnemia mediante FechaKey, EstablecimientoKey, PerfilDemograficoKey y DiagnosticoKey.
3. Aplicar a la página `DimEstablecimiento[EsLaLibertad] = True`.
4. Crear las medidas DAX (una por vez):

```dax
Atenciones registradas = SUM(FactAtencionAnemia[CantidadAtenciones])
Establecimientos con atenciones = DISTINCTCOUNT(FactAtencionAnemia[EstablecimientoKey])
Atenciones 0 a 11 = CALCULATE([Atenciones registradas], DimPerfilDemografico[EtapaVida] = "00a-11a")
Porcentaje 0 a 11 = DIVIDE([Atenciones 0 a 11], [Atenciones registradas])
```

Formatear la última como porcentaje de dos decimales. Según la configuración regional, Power BI puede requerir punto y coma en lugar de coma.

5. Agregar cuatro tarjetas, barras horizontales por provincia con jerarquía Provincia → Distrito, columnas apiladas por EtapaVida y Sexo y barras mensuales. Crear `AñoMes = FORMAT(DimFecha[Fecha], "yyyy-MM")` como columna calculada y ordenar cronológicamente.
6. Conciliar con `etl/05_ConsultasAnaliticas.sql` y comprobar 15,402 atenciones, 220 establecimientos, 11,043 atenciones de 0 a 11 y 71.70 %. Verificar Trujillo: 6,259 atenciones, 61 establecimientos y 3,982 atenciones de 0 a 11. Estos son valores de referencia del informe, no nuevas mediciones.
7. Actualizar manualmente los datos importados después de cambios en el DW. No incluir identificadores personales ni publicar el PBIX importado sin revisar su contenido.
