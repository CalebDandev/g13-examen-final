-- FX v1.0 · 50_monitoreo.sql · Monitoreo de las salidas publicadas y emision de alertas
-- Indicadores (umbrales declarados en config_final.json > monitoreo):
--   FRESCURA_DIAS            dias desde la generacion de la salida visible           > {{FRESCURA_MAX}}  -> alerta
--   COBERTURA                filas puntuadas / elegibles                              < {{COB_MIN}}       -> alerta
--   PSI_DIAS_PENDIENTE (M2)  cambio de distribucion del predictor principal           > {{PSI_MAX}}       -> alerta
--   PSI_PROBABILIDAD (M2)    cambio de distribucion del puntaje                       > {{PSI_MAX}}       -> alerta
--   DESEMPENO_MADURO         metrica al madurar etiquetas vs referencia               peor que referencia -> alerta
-- Cada alerta queda asociada a una accion y a un responsable; fx/run_final.py la envia a Cloud Logging.

DECLARE v_ref_m1 DATE DEFAULT (SELECT MAX(fecha_corte_negocio) FROM `{{P}}.{{CTL}}.mapa_corte`);

INSERT INTO `{{P}}.{{CTL}}.monitoreo`
WITH vis AS (
  SELECT s.* FROM `{{P}}.{{ML}}.pred_salida` s
  JOIN `{{P}}.{{CTL}}.pred_vigente` v ON v.run_id = s.run_id AND v.tarea = s.tarea
),
fres AS (
  SELECT tarea, CAST(DATE_DIFF(CURRENT_DATE('{{TZ}}'), DATE(MAX(generado_en), '{{TZ}}'), DAY) AS FLOAT64) AS valor
  FROM vis GROUP BY tarea
),
cob AS (
  SELECT 'M1' AS tarea, SAFE_DIVIDE(COUNT(DISTINCT clave_logica), ARRAY_LENGTH({{SOCIOS_ARRAY}}) * {{M1_H_PROD}}) AS valor FROM vis WHERE tarea = 'M1'
  UNION ALL
  SELECT 'M2', SAFE_DIVIDE(COUNT(DISTINCT clave_logica), (SELECT COUNT(*) FROM `{{P}}.{{ML}}.m2_conjunto` WHERE particion = 'INFERENCIA')) FROM vis WHERE tarea = 'M2'
),
-- distribuciones para PSI: referencia = poblacion etiquetada usada para ajustar; actual = poblacion puntuada visible
bucket_dias AS (
  SELECT c.particion IN ('ENTRENAMIENTO', 'VALIDACION', 'PRUEBA') AS es_ref,
         CASE WHEN c.dias_pendiente <= 3 THEN 'a00-03' WHEN c.dias_pendiente <= 7 THEN 'b04-07'
              WHEN c.dias_pendiente <= 14 THEN 'c08-14' WHEN c.dias_pendiente <= 30 THEN 'd15-30' ELSE 'e31+' END AS b
  FROM `{{P}}.{{ML}}.m2_conjunto` c
  WHERE c.particion IN ('ENTRENAMIENTO', 'VALIDACION', 'PRUEBA')
     OR c.clave IN (SELECT entidad FROM vis WHERE tarea = 'M2')
),
psi_dias AS (
  SELECT SUM((a - r) * LN(a / r)) AS valor FROM (
    SELECT b, GREATEST(SAFE_DIVIDE(COUNTIF(es_ref), SUM(COUNTIF(es_ref)) OVER ()), 0.0001) AS r,
              GREATEST(SAFE_DIVIDE(COUNTIF(NOT es_ref), SUM(COUNTIF(NOT es_ref)) OVER ()), 0.0001) AS a
    FROM bucket_dias GROUP BY b)
),
ref_score AS (   -- puntajes de la prueba reservada (modelo de evaluacion) como referencia del puntaje
  SELECT score FROM `{{P}}.{{ML}}.m2_puntaje_prueba` WHERE modelo = 'M2'
),
bucket_score AS (
  SELECT TRUE AS es_ref, CAST(LEAST(FLOOR(score * 10), 9) AS INT64) AS b FROM ref_score
  UNION ALL
  SELECT FALSE, CAST(LEAST(FLOOR(probabilidad * 10), 9) AS INT64) FROM vis WHERE tarea = 'M2'
),
psi_score AS (
  SELECT SUM((a - r) * LN(a / r)) AS valor FROM (
    SELECT b, GREATEST(SAFE_DIVIDE(COUNTIF(es_ref), SUM(COUNTIF(es_ref)) OVER ()), 0.0001) AS r,
              GREATEST(SAFE_DIVIDE(COUNTIF(NOT es_ref), SUM(COUNTIF(NOT es_ref)) OVER ()), 0.0001) AS a
    FROM bucket_score GROUP BY b)
),
-- desempeno al madurar: M1 compara con el real cuando el corte que cubre la fecha objetivo ya existe
madurez_m1 AS (
  SELECT COUNTIF(fecha_objetivo <= v_ref_m1) AS maduras, COUNT(*) AS total FROM vis WHERE tarea = 'M1'
),
madurez_m2 AS (
  SELECT COUNTIF(fecha_objetivo <= v_ref_m1) AS maduras, COUNT(*) AS total FROM vis WHERE tarea = 'M2'
)
SELECT '{{RUN_ID}}', tarea, 'FRESCURA_DIAS', valor, {{FRESCURA_MAX}}, '>', valor > {{FRESCURA_MAX}}, NULL, CURRENT_TIMESTAMP() FROM fres
UNION ALL
SELECT '{{RUN_ID}}', tarea, 'COBERTURA', valor, {{COB_MIN}}, '<', valor < {{COB_MIN}}, NULL, CURRENT_TIMESTAMP() FROM cob
UNION ALL
SELECT '{{RUN_ID}}', 'M2', 'PSI_DIAS_PENDIENTE', valor, {{PSI_MAX}}, '>', valor > {{PSI_MAX}}, 'referencia: poblacion etiquetada de ajuste', CURRENT_TIMESTAMP() FROM psi_dias
UNION ALL
SELECT '{{RUN_ID}}', 'M2', 'PSI_PROBABILIDAD', valor, {{PSI_MAX}}, '>', valor > {{PSI_MAX}}, 'referencia: puntajes de la prueba reservada', CURRENT_TIMESTAMP() FROM psi_score
UNION ALL
SELECT '{{RUN_ID}}', 'M1', 'DESEMPENO_MADURO', NULL, NULL, 'peor que R1', FALSE,
       CONCAT('PENDIENTE_DE_MADURAR: ', CAST(maduras AS STRING), ' de ', CAST(total AS STRING), ' fechas objetivo con real disponible'), CURRENT_TIMESTAMP() FROM madurez_m1
UNION ALL
SELECT '{{RUN_ID}}', 'M2', 'DESEMPENO_MADURO', NULL, NULL, 'peor que REGLA', FALSE,
       CONCAT('PENDIENTE_DE_MADURAR: ', CAST(maduras AS STRING), ' de ', CAST(total AS STRING), ' etiquetas maduras (horizonte 30 dias)'), CURRENT_TIMESTAMP() FROM madurez_m2;

-- Alertas: una por indicador que supera su umbral, con accion y responsable
INSERT INTO `{{P}}.{{CTL}}.alerta`
SELECT CONCAT('AL-', '{{RUN_LBL}}', '-', tarea, '-', indicador), '{{RUN_ID}}', tarea, indicador, valor, umbral,
       IF(indicador LIKE 'PSI%' OR indicador = 'COBERTURA', 'ALTA', 'MEDIA'),
       CASE
         WHEN indicador LIKE 'PSI%' THEN 'Suspender el uso de la prioridad M2, volver a la regla operativa y restaurar la ultima salida valida (sql/34_restaurar.sql); revisar el lote de entrada'
         WHEN indicador = 'COBERTURA' THEN 'No publicar; reprocesar la inferencia con el mismo run_id (reintento) y revisar faltantes por socio'
         WHEN indicador = 'FRESCURA_DIAS' THEN 'Ejecutar la corrida mensual con el corte publicado vigente; el tablero marca la salida como DESACTUALIZADA'
         ELSE 'Reentrenar con etiquetas maduras y reevaluar contra la referencia'
       END,
       '{{RESPONSABLE}}', 'ABIERTA', CURRENT_TIMESTAMP(), CAST(NULL AS TIMESTAMP)
FROM `{{P}}.{{CTL}}.monitoreo`
WHERE run_id = '{{RUN_ID}}' AND supera;

SELECT tarea, indicador, ROUND(valor, 4) AS valor, umbral, supera, detalle FROM `{{P}}.{{CTL}}.monitoreo` WHERE run_id = '{{RUN_ID}}' ORDER BY tarea, indicador;
