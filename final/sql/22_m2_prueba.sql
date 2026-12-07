-- FX v1.0 · 22_m2_prueba.sql · M2: evaluacion en la prueba reservada
-- Modelo: la configuracion elegida en validacion ({{M2_CFG_ELEGIDA_ID}}), ajustada SOLO con ENTRENAMIENTO
-- (etiquetas conocidas el 2026-08-01). No se reentrena con VALIDACION porque sus etiquetas se observan
-- el 2026-09-01, despues del instante de prediccion de las filas de PRUEBA (2026-08-01).
-- Umbral fijo, elegido en validacion: {{M2_UMBRAL}}.

ASSERT EXISTS (
  SELECT 1 FROM `{{P}}.{{CTL}}.protocolo`
  WHERE tarea = 'M2' AND huella = '{{HUELLA_PROTOCOLO_M2}}' AND registrado_en < CURRENT_TIMESTAMP()
) AS 'Protocolo M2 no registrado o modificado: no se abre la prueba reservada';

CREATE OR REPLACE TABLE `{{P}}.{{ML}}.m2_puntaje_prueba`
OPTIONS (labels = [('proyecto', '{{ETQ}}'), ('run_id', '{{RUN_LBL}}')]) AS
WITH t AS (SELECT * FROM `{{P}}.{{ML}}.m2_conjunto` WHERE particion = 'PRUEBA'),
pm AS (SELECT 'M2' AS modelo, clave, socio_id, riesgo, dias_pendiente, tasa_activacion_asesor,
              (SELECT p.prob FROM UNNEST(predicted_riesgo_probs) p WHERE p.label = 1) AS score
       FROM ML.PREDICT(MODEL `{{P}}.{{ML}}.{{M2_MODELO_VAL_ELEGIDO}}`, (SELECT * FROM t))),
rg AS (SELECT 'REGLA' AS modelo, clave, socio_id, riesgo, dias_pendiente, tasa_activacion_asesor,
              IF(tasa_activacion_asesor IS NULL, 2.0, 1.0 - tasa_activacion_asesor) + dias_pendiente / 10000.0 AS score
       FROM t),
u AS (SELECT * FROM pm UNION ALL SELECT * FROM rg)
SELECT u.*,
       ROW_NUMBER() OVER (PARTITION BY modelo ORDER BY score DESC, clave) AS rk,
       COUNT(*) OVER (PARTITION BY modelo) AS n_total,
       CASE WHEN modelo = 'M2' THEN IF(score >= {{M2_UMBRAL}}, 1, 0)
            ELSE IF(tasa_activacion_asesor IS NULL OR tasa_activacion_asesor < 0.65, 1, 0) END AS pred_umbral
FROM u;

-- Metricas principales (capacidad), AUC, matriz de confusion al umbral y resultados por socio
INSERT INTO `{{P}}.{{CTL}}.evaluacion`
SELECT 'M2', modelo, 'PRUEBA (instante TV-C1, 2.a mitad)', 'lineas PENDIENTES', segmento, '30 dias', metrica, valor, n, umbral, '{{RUN_ID}}', CURRENT_TIMESTAMP()
FROM (
  SELECT modelo, 'TOTAL' AS segmento, 'PRECISION_CAPACIDAD' AS metrica,
         SAFE_DIVIDE(COUNTIF(rk <= CAST(CEIL({{M2_CAP}} * n_total) AS INT64) AND riesgo = 1),
                     COUNTIF(rk <= CAST(CEIL({{M2_CAP}} * n_total) AS INT64))) AS valor, COUNT(*) AS n, CAST(NULL AS FLOAT64) AS umbral
  FROM `{{P}}.{{ML}}.m2_puntaje_prueba` GROUP BY modelo
  UNION ALL
  SELECT modelo, 'TOTAL', 'RECALL_CAPACIDAD',
         SAFE_DIVIDE(COUNTIF(rk <= CAST(CEIL({{M2_CAP}} * n_total) AS INT64) AND riesgo = 1), COUNTIF(riesgo = 1)), COUNT(*), NULL
  FROM `{{P}}.{{ML}}.m2_puntaje_prueba` GROUP BY modelo
  UNION ALL
  SELECT 'PREVALENCIA', 'TOTAL', 'PREVALENCIA', AVG(riesgo), COUNT(*), NULL FROM `{{P}}.{{ML}}.m2_puntaje_prueba` WHERE modelo = 'REGLA'
  UNION ALL
  -- matriz de confusion al umbral (M2: umbral de validacion; REGLA: tasa del asesor < 0.65)
  SELECT modelo, 'TOTAL', m.metrica, m.valor, n, IF(modelo = 'M2', {{M2_UMBRAL}}, 0.65)
  FROM (
    SELECT modelo, COUNT(*) AS n,
           [STRUCT('VP' AS metrica, CAST(COUNTIF(pred_umbral = 1 AND riesgo = 1) AS FLOAT64) AS valor),
            STRUCT('FP', CAST(COUNTIF(pred_umbral = 1 AND riesgo = 0) AS FLOAT64)),
            STRUCT('FN', CAST(COUNTIF(pred_umbral = 0 AND riesgo = 1) AS FLOAT64)),
            STRUCT('VN', CAST(COUNTIF(pred_umbral = 0 AND riesgo = 0) AS FLOAT64)),
            STRUCT('PRECISION_UMBRAL', SAFE_DIVIDE(COUNTIF(pred_umbral = 1 AND riesgo = 1), COUNTIF(pred_umbral = 1))),
            STRUCT('RECALL_UMBRAL', SAFE_DIVIDE(COUNTIF(pred_umbral = 1 AND riesgo = 1), COUNTIF(riesgo = 1))),
            STRUCT('TASA_MARCADAS', SAFE_DIVIDE(COUNTIF(pred_umbral = 1), COUNT(*)))] AS ms
    FROM `{{P}}.{{ML}}.m2_puntaje_prueba` GROUP BY modelo
  ), UNNEST(ms) AS m
  UNION ALL
  -- por segmento (socio): precision y recall al umbral, prevalencia y tamano
  SELECT modelo, socio_id, m.metrica, m.valor, n, IF(modelo = 'M2', {{M2_UMBRAL}}, 0.65)
  FROM (
    SELECT modelo, socio_id, COUNT(*) AS n,
           [STRUCT('PRECISION_UMBRAL' AS metrica, SAFE_DIVIDE(COUNTIF(pred_umbral = 1 AND riesgo = 1), COUNTIF(pred_umbral = 1)) AS valor),
            STRUCT('RECALL_UMBRAL', SAFE_DIVIDE(COUNTIF(pred_umbral = 1 AND riesgo = 1), COUNTIF(riesgo = 1))),
            STRUCT('PREVALENCIA', AVG(riesgo)),
            STRUCT('TASA_MARCADAS', SAFE_DIVIDE(COUNTIF(pred_umbral = 1), COUNT(*)))] AS ms
    FROM `{{P}}.{{ML}}.m2_puntaje_prueba` GROUP BY modelo, socio_id
  ), UNNEST(ms) AS m
);

INSERT INTO `{{P}}.{{CTL}}.evaluacion`
SELECT 'M2', 'M2', 'PRUEBA (instante TV-C1, 2.a mitad)', 'lineas PENDIENTES', 'TOTAL', '30 dias', 'ROC_AUC', roc_auc, NULL, NULL, '{{RUN_ID}}', CURRENT_TIMESTAMP()
FROM ML.EVALUATE(MODEL `{{P}}.{{ML}}.{{M2_MODELO_VAL_ELEGIDO}}`, (SELECT * FROM `{{P}}.{{ML}}.m2_conjunto` WHERE particion = 'PRUEBA'));

-- Dos ejemplos de error: falso positivo con mayor riesgo estimado y falso negativo con menor riesgo estimado
CREATE OR REPLACE TABLE `{{P}}.{{ML}}.m2_ejemplos_error` AS
(SELECT 'FALSO_POSITIVO_MAX' AS ejemplo, clave, socio_id, riesgo, score, dias_pendiente, tasa_activacion_asesor
 FROM `{{P}}.{{ML}}.m2_puntaje_prueba` WHERE modelo = 'M2' AND pred_umbral = 1 AND riesgo = 0 ORDER BY score DESC, clave LIMIT 1)
UNION ALL
(SELECT 'FALSO_NEGATIVO_MIN', clave, socio_id, riesgo, score, dias_pendiente, tasa_activacion_asesor
 FROM `{{P}}.{{ML}}.m2_puntaje_prueba` WHERE modelo = 'M2' AND pred_umbral = 0 AND riesgo = 1 ORDER BY score ASC, clave LIMIT 1);
