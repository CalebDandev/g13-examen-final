-- FX v1.0 · 12_m1_prueba.sql · M1: evaluacion en la prueba reservada (agosto 2026)
-- Instante: TV-C1 (2026-08-01 06:00). Ajuste con la serie de TV-C1 (hasta 2026-07-31).
-- Configuracion: la elegida en validacion ({{M1_CFG_ELEGIDA_ID}}); no se cambia con la prueba.
-- Real maduro: agosto en C0 (primer corte que cubre agosto).

ASSERT EXISTS (
  SELECT 1 FROM `{{P}}.{{CTL}}.protocolo`
  WHERE tarea = 'M1' AND huella = '{{HUELLA_PROTOCOLO_M1}}' AND registrado_en < CURRENT_TIMESTAMP()
) AS 'Protocolo M1 no registrado o modificado: no se abre la prueba reservada';

CREATE OR REPLACE MODEL `{{P}}.{{ML}}.m1_arima_prueba`
OPTIONS ({{M1_CFG_ELEGIDA}}, horizon = {{M1_H}})
AS SELECT socio_id, fecha, y FROM `{{P}}.{{ML}}.m1_serie` WHERE particion = 'PRUEBA' AND tramo = 'AJUSTE';

CREATE OR REPLACE TABLE `{{P}}.{{ML}}.m1_pred_prueba`
OPTIONS (labels = [('proyecto', '{{ETQ}}'), ('run_id', '{{RUN_LBL}}')]) AS
WITH real AS (
  SELECT socio_id, fecha, h, y FROM `{{P}}.{{ML}}.m1_serie` WHERE particion = 'PRUEBA' AND tramo = 'REAL'
),
aj AS (
  SELECT socio_id, fecha, y FROM `{{P}}.{{ML}}.m1_serie` WHERE particion = 'PRUEBA' AND tramo = 'AJUSTE'
),
fin AS (SELECT MAX(fecha) AS fin FROM aj),
fm AS (SELECT 'M1' AS modelo, socio_id, DATE(forecast_timestamp) AS fecha, forecast_value AS yhat,
              prediction_interval_lower_bound AS lo, prediction_interval_upper_bound AS hi
       FROM ML.FORECAST(MODEL `{{P}}.{{ML}}.m1_arima_prueba`, STRUCT({{M1_H}} AS horizon, 0.9 AS confidence_level))),
r1 AS (
  SELECT 'R1_ESTACIONAL' AS modelo, r.socio_id, r.fecha, a.y AS yhat, CAST(NULL AS FLOAT64) AS lo, CAST(NULL AS FLOAT64) AS hi
  FROM real r JOIN aj a ON a.socio_id = r.socio_id
   AND a.fecha = DATE_SUB(r.fecha, INTERVAL 7 * CAST(CEIL(r.h / 7) AS INT64) DAY)
),
r2 AS (
  SELECT 'R2_PERSISTENCIA' AS modelo, r.socio_id, r.fecha, p.yhat, CAST(NULL AS FLOAT64), CAST(NULL AS FLOAT64)
  FROM real r
  JOIN (SELECT socio_id, AVG(y) AS yhat FROM aj, fin WHERE fecha > DATE_SUB(fin.fin, INTERVAL 7 DAY) GROUP BY socio_id) p
    ON p.socio_id = r.socio_id
)
SELECT p.modelo, p.socio_id, p.fecha, r.h,
       CASE WHEN r.h <= 7 THEN '01-07' WHEN r.h <= 14 THEN '08-14' WHEN r.h <= 21 THEN '15-21' ELSE '22-31' END AS balde_h,
       r.y, p.yhat, p.lo, p.hi
FROM (SELECT * FROM fm UNION ALL SELECT * FROM r1 UNION ALL SELECT * FROM r2) p
JOIN real r ON r.socio_id = p.socio_id AND r.fecha = p.fecha;

-- Metricas: total, por socio, por balde de horizonte y por socio x balde; cobertura del intervalo de M1
INSERT INTO `{{P}}.{{CTL}}.evaluacion`
SELECT 'M1', modelo, 'PRUEBA 2026-08-01..2026-08-31 (ajuste TV-C1, real C0)', 'SOC01-SOC04',
       COALESCE(socio_id, 'TOTAL'), COALESCE(balde_h, '1-31'), metrica, valor, n, NULL, '{{RUN_ID}}', CURRENT_TIMESTAMP()
FROM (
  SELECT modelo, socio_id, balde_h, 'MAE' AS metrica, AVG(ABS(y - yhat)) AS valor, COUNT(*) AS n
  FROM `{{P}}.{{ML}}.m1_pred_prueba`
  GROUP BY GROUPING SETS ((modelo), (modelo, socio_id), (modelo, balde_h), (modelo, socio_id, balde_h))
  UNION ALL
  SELECT modelo, socio_id, balde_h, 'RMSE', SQRT(AVG(POW(y - yhat, 2))), COUNT(*)
  FROM `{{P}}.{{ML}}.m1_pred_prueba`
  GROUP BY GROUPING SETS ((modelo), (modelo, socio_id), (modelo, balde_h))
  UNION ALL
  SELECT modelo, socio_id, CAST(NULL AS STRING), 'MEDIA_REAL', AVG(y), COUNT(*)
  FROM `{{P}}.{{ML}}.m1_pred_prueba` WHERE modelo = 'M1'
  GROUP BY GROUPING SETS ((modelo), (modelo, socio_id))
  UNION ALL
  SELECT modelo, socio_id, CAST(NULL AS STRING), 'COBERTURA_IC90', AVG(IF(y BETWEEN lo AND hi, 1, 0)), COUNT(*)
  FROM `{{P}}.{{ML}}.m1_pred_prueba` WHERE modelo = 'M1'
  GROUP BY GROUPING SETS ((modelo), (modelo, socio_id))
);

-- Dos ejemplos de error: el mayor error absoluto de M1 y el de mayor desventaja frente a R1
CREATE OR REPLACE TABLE `{{P}}.{{ML}}.m1_ejemplos_error` AS
WITH m AS (SELECT * FROM `{{P}}.{{ML}}.m1_pred_prueba` WHERE modelo = 'M1'),
     r AS (SELECT socio_id, fecha, yhat AS yhat_r1 FROM `{{P}}.{{ML}}.m1_pred_prueba` WHERE modelo = 'R1_ESTACIONAL')
(SELECT 'MAYOR_ERROR_M1' AS ejemplo, m.socio_id, m.fecha, m.h, m.y, m.yhat, r.yhat_r1, ABS(m.y - m.yhat) AS err_m1, ABS(m.y - r.yhat_r1) AS err_r1
 FROM m JOIN r USING (socio_id, fecha) ORDER BY ABS(m.y - m.yhat) DESC LIMIT 1)
UNION ALL
(SELECT 'PEOR_QUE_R1', m.socio_id, m.fecha, m.h, m.y, m.yhat, r.yhat_r1, ABS(m.y - m.yhat), ABS(m.y - r.yhat_r1)
 FROM m JOIN r USING (socio_id, fecha) ORDER BY ABS(m.y - m.yhat) - ABS(m.y - r.yhat_r1) DESC LIMIT 1);
