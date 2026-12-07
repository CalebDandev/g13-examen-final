# Guía del tablero · página "Predicciones" (Looker Studio)

Se agrega una página al tablero de la PC4 (mismo informe; versión del tablero: **v3 = PC4 v2 + Predicciones**).
Todas las fuentes nuevas usan **credenciales del lector** (Recurso → Administrar fuentes → Credenciales → Lector).

## Fuentes nuevas (BigQuery, proyecto de la PC3/PC4)

| Fuente | Objeto | Uso |
|---|---|---|
| FX serie | `fx_bi.v_m1_serie` | Serie diaria por socio: OBSERVADO vs ESTIMADO |
| FX pendientes | `fx_bi.v_m2_pendientes` | Lista priorizada de líneas PENDIENTES |
| FX estado | `fx_bi.v_pred_estado` | Ficha: generación, versión, horizonte, cobertura, corte, antigüedad |
| FX disponibilidad | `fx_bi.v_pred_disponibilidad` | Aviso "NO DISPONIBLE" según el corte seleccionado |
| FX decisión | `fx_bi.v_decision_socio` | KPI-01/KPI-02 + salidas de M1 y M2 por socio |
| FX evaluación | `fx_bi.v_evaluacion` | Página "Modelos": métricas vs referencias |

## Controles

1. Selector de **corte** (lista fija TV-C0..C2, valor por defecto C2) aplicado a `v_decision_socio.corte` y
   `v_pred_disponibilidad.corte_seleccionado`. Si el corte no es de la fecha de negocio 2026-08-31, la tarjeta de
   disponibilidad muestra "NO DISPONIBLE: se muestra solo la parte descriptiva" y las tablas de predicción se ocultan
   (filtro `disponibilidad_prediccion = 'DISPONIBLE'`).
2. Selector de **socio** (`socio_id`) compartido por todas las fuentes. El perfil restringido solo ve su socio porque
   la vista ya filtra por `SESSION_USER()`.
3. Selector de **mes** para la parte descriptiva (`v_decision_socio.mes`).

## Componentes

- **Ficha de la salida** (tabla de `v_pred_estado`): tarea, versión, `generado_en`, horizonte (min–max), cobertura,
  `corte_entrada`, `corte_visible_bi`, `estado_uso` (ACEPTADO / EXPERIMENTAL) y `aviso_antiguedad`.
- **Serie M1** (gráfico de series temporales de `v_m1_serie`): dimensión `fecha`, desglose `tipo_valor`,
  métrica `SUM(lineas)`. Estilo: OBSERVADO línea sólida, ESTIMADO línea punteada; banda con límites del intervalo.
- **Tarjetas por socio** (`v_decision_socio`): KPI-02 del mes, líneas estimadas del mes siguiente, pendientes en riesgo.
- **Lista de seguimiento M2** (`v_m2_pendientes`): clave_linea, socio, días pendiente, probabilidad, marcada_riesgo,
  prioridad_en_socio; formato condicional rojo si `marcada_riesgo = 1`. Título con la etiqueta `tipo_valor`.
- **Leyenda fija**: "OBSERVADO = dato del corte publicado; ESTIMADO = salida del modelo; EXPERIMENTAL = no superó el
  criterio de aceptación y no debe usarse para decidir sin la regla operativa".

## Demostración de decisión (F8)

Dos selecciones reproducibles: (1) corte C2 + SOC04 + mes 2026-08; (2) corte C2 + SOC01 + mes 2026-08. Para cada una,
exportar la página a PDF (Archivo → Descargar → PDF) y guardar el CSV generado por `pruebas_final.py`
(`resultados/<run_id>/f8_seleccion_C2_<socio>.csv`), ambos del mismo corte y filtros.
