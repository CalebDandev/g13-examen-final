-- FX v1.0 · 21_m2_validacion.sql · M2: eleccion de configuracion y umbral con la ventana de validacion
-- Ajuste: ENTRENAMIENTO (instante TV-C0). Eleccion: VALIDACION (primera mitad del instante TV-C1).
-- Metrica principal: precision en la capacidad de seguimiento ({{M2_CAP_PCT}} % de las lineas pendientes).
-- La particion PRUEBA no se lee en este archivo.

CREATE OR REPLACE MODEL `{{P}}.{{ML}}.m2_logreg_val_A`
OPTIONS ({{M2_CFG_A}})
AS SELECT riesgo, socio_id, turno, campana_id, plan_id, tipo_operacion, tipo_entrega,
          renta_mensual, dias_pendiente, tasa_activacion_asesor, tasa_nula, contactos_efectivos_asesor_7d
   FROM `{{P}}.{{ML}}.m2_conjunto` WHERE particion = 'ENTRENAMIENTO';

CREATE OR REPLACE MODEL `{{P}}.{{ML}}.m2_logreg_val_B`
OPTIONS ({{M2_CFG_B}})
AS SELECT riesgo, socio_id, turno, campana_id, plan_id, tipo_operacion, tipo_entrega,
          renta_mensual, dias_pendiente, tasa_activacion_asesor, tasa_nula, contactos_efectivos_asesor_7d
   FROM `{{P}}.{{ML}}.m2_conjunto` WHERE particion = 'ENTRENAMIENTO';

CREATE OR REPLACE TABLE `{{P}}.{{ML}}.m2_puntaje_validacion`
OPTIONS (labels = [('proyecto', '{{ETQ}}'), ('run_id', '{{RUN_LBL}}')]) AS
WITH v AS (SELECT * FROM `{{P}}.{{ML}}.m2_conjunto` WHERE particion = 'VALIDACION'),
pa AS (SELECT 'M2_A' AS modelo, clave, socio_id, riesgo,
              (SELECT p.prob FROM UNNEST(predicted_riesgo_probs) p WHERE p.label = 1) AS score
       FROM ML.PREDICT(MODEL `{{P}}.{{ML}}.m2_logreg_val_A`, (SELECT * FROM v))),
pb AS (SELECT 'M2_B' AS modelo, clave, socio_id, riesgo,
              (SELECT p.prob FROM UNNEST(predicted_riesgo_probs) p WHERE p.label = 1) AS score
       FROM ML.PREDICT(MODEL `{{P}}.{{ML}}.m2_logreg_val_B`, (SELECT * FROM v))),
rg AS (SELECT 'REGLA' AS modelo, clave, socio_id, riesgo,
              IF(tasa_activacion_asesor IS NULL, 2.0, 1.0 - tasa_activacion_asesor) + dias_pendiente / 10000.0 AS score
       FROM v),
u AS (SELECT * FROM pa UNION ALL SELECT * FROM pb UNION ALL SELECT * FROM rg)
SELECT u.*,
       ROW_NUMBER() OVER (PARTITION BY modelo ORDER BY score DESC, clave) AS rk,
       COUNT(*) OVER (PARTITION BY modelo) AS n_total
FROM u;

INSERT INTO `{{P}}.{{CTL}}.evaluacion`
SELECT 'M2', modelo, 'VALIDACION (instante TV-C1, 1.a mitad)', 'lineas PENDIENTES', 'TOTAL', '30 dias', metrica, valor, n, NULL, '{{RUN_ID}}', CURRENT_TIMESTAMP()
FROM (
  SELECT modelo, 'PRECISION_CAPACIDAD' AS metrica,
         SAFE_DIVIDE(COUNTIF(rk <= CAST(CEIL({{M2_CAP}} * n_total) AS INT64) AND riesgo = 1),
                     COUNTIF(rk <= CAST(CEIL({{M2_CAP}} * n_total) AS INT64))) AS valor, COUNT(*) AS n
  FROM `{{P}}.{{ML}}.m2_puntaje_validacion` GROUP BY modelo
  UNION ALL
  SELECT modelo, 'RECALL_CAPACIDAD',
         SAFE_DIVIDE(COUNTIF(rk <= CAST(CEIL({{M2_CAP}} * n_total) AS INT64) AND riesgo = 1), COUNTIF(riesgo = 1)), COUNT(*)
  FROM `{{P}}.{{ML}}.m2_puntaje_validacion` GROUP BY modelo
  UNION ALL
  SELECT 'PREVALENCIA', 'PREVALENCIA', AVG(riesgo), COUNT(*) FROM `{{P}}.{{ML}}.m2_puntaje_validacion` WHERE modelo = 'REGLA'
);

INSERT INTO `{{P}}.{{CTL}}.evaluacion`
SELECT 'M2', 'M2_A', 'VALIDACION (instante TV-C1, 1.a mitad)', 'lineas PENDIENTES', 'TOTAL', '30 dias', 'ROC_AUC', roc_auc, NULL, NULL, '{{RUN_ID}}', CURRENT_TIMESTAMP()
FROM ML.EVALUATE(MODEL `{{P}}.{{ML}}.m2_logreg_val_A`, (SELECT * FROM `{{P}}.{{ML}}.m2_conjunto` WHERE particion = 'VALIDACION'))
UNION ALL
SELECT 'M2', 'M2_B', 'VALIDACION (instante TV-C1, 1.a mitad)', 'lineas PENDIENTES', 'TOTAL', '30 dias', 'ROC_AUC', roc_auc, NULL, NULL, '{{RUN_ID}}', CURRENT_TIMESTAMP()
FROM ML.EVALUATE(MODEL `{{P}}.{{ML}}.m2_logreg_val_B`, (SELECT * FROM `{{P}}.{{ML}}.m2_conjunto` WHERE particion = 'VALIDACION'));

-- Eleccion: mayor precision en la capacidad; desempate por AUC y luego A (mas simple).
-- Umbral: probabilidad minima dentro del {{M2_CAP_PCT}} % de mayor riesgo en validacion.
INSERT INTO `{{P}}.{{CTL}}.seleccion`
WITH m AS (
  SELECT modelo,
         MAX(IF(metrica = 'PRECISION_CAPACIDAD', valor, NULL)) AS prec,
         MAX(IF(metrica = 'ROC_AUC', valor, NULL)) AS auc
  FROM `{{P}}.{{CTL}}.evaluacion`
  WHERE tarea = 'M2' AND run_id = '{{RUN_ID}}' AND ventana LIKE 'VALIDACION%' AND modelo IN ('M2_A', 'M2_B')
  GROUP BY modelo
),
g AS (SELECT * FROM m ORDER BY prec DESC, auc DESC, modelo LIMIT 1)
SELECT 'M2', REPLACE(g.modelo, 'M2_', ''), 'precision@capacidad validacion (mayor); umbral = prob. minima del top', g.prec,
       (SELECT MIN(score) FROM `{{P}}.{{ML}}.m2_puntaje_validacion` s
        WHERE s.modelo = g.modelo AND s.rk <= CAST(CEIL({{M2_CAP}} * s.n_total) AS INT64)),
       '{{RUN_ID}}', CURRENT_TIMESTAMP()
FROM g;
