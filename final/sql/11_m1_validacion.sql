-- FX v1.0 · 11_m1_validacion.sql · M1: eleccion de configuracion con la ventana de validacion
-- Ajuste: serie del corte TV-C0 (hasta 2026-06-30). Validacion: julio 2026 (real maduro en TV-C1).
-- Se entrenan dos configuraciones (A sin feriados, B con feriados de Peru) y se elige la de menor MAE.
-- La prueba reservada (agosto) NO se lee en este archivo.

CREATE OR REPLACE MODEL `{{P}}.{{ML}}.m1_arima_val_A`
OPTIONS ({{M1_CFG_A}}, horizon = {{M1_H}})
AS SELECT socio_id, fecha, y FROM `{{P}}.{{ML}}.m1_serie` WHERE particion = 'VALIDACION' AND tramo = 'AJUSTE';

CREATE OR REPLACE MODEL `{{P}}.{{ML}}.m1_arima_val_B`
OPTIONS ({{M1_CFG_B}}, horizon = {{M1_H}})
AS SELECT socio_id, fecha, y FROM `{{P}}.{{ML}}.m1_serie` WHERE particion = 'VALIDACION' AND tramo = 'AJUSTE';

CREATE OR REPLACE TABLE `{{P}}.{{ML}}.m1_pred_validacion`
OPTIONS (labels = [('proyecto', '{{ETQ}}'), ('run_id', '{{RUN_LBL}}')]) AS
WITH real AS (
  SELECT socio_id, fecha, h, y FROM `{{P}}.{{ML}}.m1_serie` WHERE particion = 'VALIDACION' AND tramo = 'REAL'
),
aj AS (
  SELECT socio_id, fecha, y FROM `{{P}}.{{ML}}.m1_serie` WHERE particion = 'VALIDACION' AND tramo = 'AJUSTE'
),
fin AS (SELECT MAX(fecha) AS fin FROM aj),
fa AS (SELECT 'M1_A' AS modelo, socio_id, DATE(forecast_timestamp) AS fecha, forecast_value AS yhat
       FROM ML.FORECAST(MODEL `{{P}}.{{ML}}.m1_arima_val_A`, STRUCT({{M1_H}} AS horizon, 0.9 AS confidence_level))),
fb AS (SELECT 'M1_B' AS modelo, socio_id, DATE(forecast_timestamp) AS fecha, forecast_value AS yhat
       FROM ML.FORECAST(MODEL `{{P}}.{{ML}}.m1_arima_val_B`, STRUCT({{M1_H}} AS horizon, 0.9 AS confidence_level))),
r1 AS (  -- referencia estacional semanal: mismo dia de la ultima semana observada
  SELECT 'R1_ESTACIONAL' AS modelo, r.socio_id, r.fecha, a.y AS yhat
  FROM real r JOIN aj a ON a.socio_id = r.socio_id
   AND a.fecha = DATE_SUB(r.fecha, INTERVAL 7 * CAST(CEIL(r.h / 7) AS INT64) DAY)
),
r2 AS (  -- referencia de persistencia: promedio de los ultimos 7 dias observados
  SELECT 'R2_PERSISTENCIA' AS modelo, r.socio_id, r.fecha, p.yhat
  FROM real r
  JOIN (SELECT socio_id, AVG(y) AS yhat FROM aj, fin WHERE fecha > DATE_SUB(fin.fin, INTERVAL 7 DAY) GROUP BY socio_id) p
    ON p.socio_id = r.socio_id
)
SELECT p.modelo, p.socio_id, p.fecha, r.h, r.y, p.yhat
FROM (SELECT * FROM fa UNION ALL SELECT * FROM fb UNION ALL SELECT * FROM r1 UNION ALL SELECT * FROM r2) p
JOIN real r ON r.socio_id = p.socio_id AND r.fecha = p.fecha;

INSERT INTO `{{P}}.{{CTL}}.evaluacion`
SELECT 'M1', modelo, 'VALIDACION 2026-07-01..2026-07-31 (ajuste TV-C0, real TV-C1)', 'SOC01-SOC04',
       COALESCE(socio_id, 'TOTAL'), '1-31', metrica, valor, n, NULL, '{{RUN_ID}}', CURRENT_TIMESTAMP()
FROM (
  SELECT modelo, socio_id, 'MAE' AS metrica, AVG(ABS(y - yhat)) AS valor, COUNT(*) AS n
  FROM `{{P}}.{{ML}}.m1_pred_validacion` GROUP BY GROUPING SETS ((modelo), (modelo, socio_id))
  UNION ALL
  SELECT modelo, socio_id, 'RMSE', SQRT(AVG(POW(y - yhat, 2))), COUNT(*)
  FROM `{{P}}.{{ML}}.m1_pred_validacion` GROUP BY GROUPING SETS ((modelo), (modelo, socio_id))
);

-- Eleccion: menor MAE total de validacion entre A y B (desempate: A, mas simple)
INSERT INTO `{{P}}.{{CTL}}.seleccion`
SELECT 'M1', REPLACE(modelo, 'M1_', ''), 'MAE validacion julio (menor)', valor, NULL, '{{RUN_ID}}', CURRENT_TIMESTAMP()
FROM `{{P}}.{{CTL}}.evaluacion`
WHERE tarea = 'M1' AND run_id = '{{RUN_ID}}' AND segmento = 'TOTAL' AND metrica = 'MAE'
  AND modelo IN ('M1_A', 'M1_B') AND ventana LIKE 'VALIDACION%'
ORDER BY valor, modelo
LIMIT 1;
