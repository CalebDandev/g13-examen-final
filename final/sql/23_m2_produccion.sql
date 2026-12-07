-- FX v1.0 · 23_m2_produccion.sql · M2: ajuste de produccion para el instante C0 (2026-09-01 06:00)
-- Usa todas las etiquetas ya observables en ese instante (ENTRENAMIENTO + VALIDACION + PRUEBA, observadas
-- a mas tardar el 2026-09-01 06:00). Misma configuracion elegida en validacion; umbral de validacion.

ASSERT (
  SELECT COUNTIF(fecha_observacion_objetivo > (SELECT conocido_desde FROM `{{P}}.{{CTL}}.mapa_corte` WHERE corte = '{{M2_INST_INF}}'))
  FROM `{{P}}.{{ML}}.m2_conjunto` WHERE particion IN ('ENTRENAMIENTO', 'VALIDACION', 'PRUEBA')
) = 0 AS 'Fuga temporal: etiqueta observada despues del instante de inferencia';

CREATE OR REPLACE MODEL `{{P}}.{{ML}}.{{M2_MODELO_PROD}}`
OPTIONS ({{M2_CFG_ELEGIDA}})
AS SELECT riesgo, socio_id, turno, campana_id, plan_id, tipo_operacion, tipo_entrega,
          renta_mensual, dias_pendiente, tasa_activacion_asesor, tasa_nula, contactos_efectivos_asesor_7d
   FROM `{{P}}.{{ML}}.m2_conjunto` WHERE particion IN ('ENTRENAMIENTO', 'VALIDACION', 'PRUEBA');

CREATE OR REPLACE TABLE `{{P}}.{{ML}}.m2_artefacto_explicacion` AS
SELECT '{{M2_VERSION}}' AS version_modelo, * FROM ML.GLOBAL_EXPLAIN(MODEL `{{P}}.{{ML}}.{{M2_MODELO_PROD}}`);

CREATE OR REPLACE TABLE `{{P}}.{{ML}}.m2_artefacto_pesos` AS
SELECT '{{M2_VERSION}}' AS version_modelo, processed_input, weight, category_weights
FROM ML.WEIGHTS(MODEL `{{P}}.{{ML}}.{{M2_MODELO_PROD}}`);

