-- FX v1.0 · 30_inferir_m1.sql · Inferencia M1 (salida CANDIDATA, no visible)
-- Entrada: serie del corte C2 (hasta 2026-08-31). Horizonte: 2026-09-01..2026-09-{{M1_H_PROD}} (h = 1..{{M1_H_PROD}}).
-- Clave logica: M1|version|socio|instante|h. Reglas de reenvio:
--   * misma huella de entrada ya PUBLICADA -> SIN_CAMBIOS (no se insertan filas; se registra el intento)
--   * mismo run_id y misma huella (reintento tras interrupcion) -> MERGE idempotente, intentos + 1
--   * mismo run_id con otra huella -> RECHAZADO_ID_REUTILIZADO
--   * huella nueva (cambio de datos o de modelo) -> corrida nueva con su propio run_id

DECLARE v_huella STRING;
DECLARE v_instante DATETIME DEFAULT (SELECT conocido_desde FROM `{{P}}.{{CTL}}.mapa_corte` WHERE corte = '{{M1_CORTE_PROD}}');
DECLARE v_fin DATE DEFAULT (SELECT fecha_corte_negocio FROM `{{P}}.{{CTL}}.mapa_corte` WHERE corte = '{{M1_CORTE_PROD}}');
DECLARE v_estado_previo STRING;
DECLARE v_filas INT64;

SET v_huella = (
  SELECT TO_HEX(SHA256(CONCAT(
    '{{M1_VERSION}}|{{M1_CORTE_PROD}}|{{M1_H_PROD}}|{{NOTA_HUELLA}}|',
    STRING_AGG(CONCAT(socio_id, '|', CAST(fecha AS STRING), '|', CAST(y AS STRING)), ',' ORDER BY socio_id, fecha))))
  FROM `{{P}}.{{ML}}.m1_serie` WHERE particion = 'PRODUCCION' AND tramo = 'AJUSTE');

IF EXISTS (SELECT 1 FROM `{{P}}.{{CTL}}.pred_corrida` WHERE tarea = 'M1' AND huella_entrada = v_huella AND estado = 'PUBLICADA'
           AND run_id <> '{{RUN_ID}}') THEN
  INSERT INTO `{{P}}.{{CTL}}.pred_corrida`
  VALUES ('{{RUN_ID}}', 'M1', '{{M1_VERSION}}', '{{M1_CORTE_PROD}}', '{{M1_CONJ_VER}}', v_huella, {{INTENTO}}, 'SIN_CAMBIOS',
          'Huella de entrada igual a una corrida ya publicada; no se generan filas', 0, CURRENT_TIMESTAMP(), CURRENT_TIMESTAMP());
  RETURN;
END IF;

SET v_estado_previo = (SELECT ANY_VALUE(estado) FROM `{{P}}.{{CTL}}.pred_corrida` WHERE run_id = '{{RUN_ID}}' AND tarea = 'M1');
IF v_estado_previo IS NOT NULL AND EXISTS (
     SELECT 1 FROM `{{P}}.{{CTL}}.pred_corrida` WHERE run_id = '{{RUN_ID}}' AND tarea = 'M1' AND huella_entrada <> v_huella) THEN
  RAISE USING MESSAGE = 'RECHAZADO_ID_REUTILIZADO: el run_id {{RUN_ID}} ya existe con otra huella de entrada';
END IF;

MERGE `{{P}}.{{ML}}.pred_salida` t
USING (
  SELECT
    CONCAT('M1|{{M1_VERSION}}|', socio_id, '|', CAST(v_instante AS STRING), '|', CAST(DATE_DIFF(DATE(forecast_timestamp), v_fin, DAY) AS STRING)) AS clave_logica,
    '{{RUN_ID}}' AS run_id, {{INTENTO}} AS intento, 'M1' AS tarea, '{{M1_MODELO_PROD}}' AS modelo, '{{M1_VERSION}}' AS version_modelo,
    socio_id AS entidad, socio_id, v_instante AS instante_prediccion,
    DATE_DIFF(DATE(forecast_timestamp), v_fin, DAY) AS horizonte_dias, DATE(forecast_timestamp) AS fecha_objetivo,
    '{{M1_CORTE_PROD}}' AS corte_entrada, '{{M1_CONJ_VER}}' AS conjunto_version,
    GREATEST(forecast_value, 0) AS valor_estimado,
    GREATEST(prediction_interval_lower_bound, 0) AS limite_inferior, prediction_interval_upper_bound AS limite_superior,
    CAST(NULL AS FLOAT64) AS probabilidad, CAST(NULL AS INT64) AS clase_predicha, CAST(NULL AS FLOAT64) AS umbral,
    CAST(NULL AS INT64) AS prioridad, v_huella AS huella_entrada, CURRENT_TIMESTAMP() AS generado_en
  FROM ML.FORECAST(MODEL `{{P}}.{{ML}}.{{M1_MODELO_PROD}}`, STRUCT({{M1_H_PROD}} AS horizon, 0.9 AS confidence_level))
) s
ON t.clave_logica = s.clave_logica AND t.run_id = s.run_id
WHEN MATCHED THEN UPDATE SET intento = s.intento
WHEN NOT MATCHED THEN INSERT ROW;

SET v_filas = (SELECT COUNT(*) FROM `{{P}}.{{ML}}.pred_salida` WHERE run_id = '{{RUN_ID}}' AND tarea = 'M1');

MERGE `{{P}}.{{CTL}}.pred_corrida` t
USING (SELECT '{{RUN_ID}}' AS run_id, 'M1' AS tarea) s
ON t.run_id = s.run_id AND t.tarea = s.tarea
WHEN MATCHED THEN UPDATE SET intentos = {{INTENTO}}, actualizado_en = CURRENT_TIMESTAMP(),
  filas = v_filas,
  causa = CONCAT(IFNULL(t.causa, ''), ' | reintento ', CAST({{INTENTO}} AS STRING), ' sin duplicar filas')
WHEN NOT MATCHED THEN INSERT VALUES ('{{RUN_ID}}', 'M1', '{{M1_VERSION}}', '{{M1_CORTE_PROD}}', '{{M1_CONJ_VER}}', v_huella,
  {{INTENTO}}, 'CANDIDATA', 'Salida generada; pendiente de validacion',
  v_filas, CURRENT_TIMESTAMP(), CURRENT_TIMESTAMP());
