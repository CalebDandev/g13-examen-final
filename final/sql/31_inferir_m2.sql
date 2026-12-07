-- FX v1.0 · 31_inferir_m2.sql · Inferencia M2 (salida CANDIDATA, no visible)
-- Entrada: particion INFERENCIA del conjunto (lineas PENDIENTES en el instante C0, 2026-09-01 06:00).
-- Salida: probabilidad de no activacion a 30 dias, clase al umbral de validacion y prioridad de seguimiento.
-- El parametro NOTA_HUELLA (vacio por defecto) solo se usa en la prueba F5 para simular un lote nuevo.
-- Clave logica: M2|version|clave_linea|instante|30. Mismas reglas de reenvio que 30_inferir_m1.sql.

DECLARE v_huella STRING;
DECLARE v_estado_previo STRING;
DECLARE v_filas INT64;

SET v_huella = (
  SELECT TO_HEX(SHA256(CONCAT(
    '{{M2_VERSION}}|{{M2_INST_INF}}|{{M2_UMBRAL}}|{{NOTA_HUELLA}}|',
    STRING_AGG(TO_JSON_STRING(c), ',' ORDER BY clave, instante))))
  FROM `{{P}}.{{ML}}.m2_conjunto` c WHERE particion = 'INFERENCIA');

IF EXISTS (SELECT 1 FROM `{{P}}.{{CTL}}.pred_corrida` WHERE tarea = 'M2' AND huella_entrada = v_huella AND estado = 'PUBLICADA'
           AND run_id <> '{{RUN_ID}}') THEN
  INSERT INTO `{{P}}.{{CTL}}.pred_corrida`
  VALUES ('{{RUN_ID}}', 'M2', '{{M2_VERSION}}', '{{M2_INST_INF}}', '{{M2_CONJ_VER}}', v_huella, {{INTENTO}}, 'SIN_CAMBIOS',
          'Huella de entrada igual a una corrida ya publicada; no se generan filas', 0, CURRENT_TIMESTAMP(), CURRENT_TIMESTAMP());
  RETURN;
END IF;

SET v_estado_previo = (SELECT ANY_VALUE(estado) FROM `{{P}}.{{CTL}}.pred_corrida` WHERE run_id = '{{RUN_ID}}' AND tarea = 'M2');
IF v_estado_previo IS NOT NULL AND EXISTS (
     SELECT 1 FROM `{{P}}.{{CTL}}.pred_corrida` WHERE run_id = '{{RUN_ID}}' AND tarea = 'M2' AND huella_entrada <> v_huella) THEN
  RAISE USING MESSAGE = 'RECHAZADO_ID_REUTILIZADO: el run_id {{RUN_ID}} ya existe con otra huella de entrada';
END IF;

MERGE `{{P}}.{{ML}}.pred_salida` t
USING (
  WITH p AS (
    SELECT clave, socio_id, instante,
           (SELECT x.prob FROM UNNEST(predicted_riesgo_probs) x WHERE x.label = 1) AS prob
    FROM ML.PREDICT(MODEL `{{P}}.{{ML}}.{{M2_MODELO_PROD}}`,
                    (SELECT * FROM `{{P}}.{{ML}}.m2_conjunto` WHERE particion = 'INFERENCIA'))
  )
  SELECT
    CONCAT('M2|{{M2_VERSION}}|', clave, '|', CAST(instante AS STRING), '|30') AS clave_logica,
    '{{RUN_ID}}' AS run_id, {{INTENTO}} AS intento, 'M2' AS tarea, '{{M2_MODELO_PROD}}' AS modelo, '{{M2_VERSION}}' AS version_modelo,
    clave AS entidad, socio_id, instante AS instante_prediccion, 30 AS horizonte_dias,
    DATE_ADD(DATE(instante), INTERVAL 30 DAY) AS fecha_objetivo,
    '{{M2_INST_INF}}' AS corte_entrada, '{{M2_CONJ_VER}}' AS conjunto_version,
    CAST(NULL AS FLOAT64) AS valor_estimado, CAST(NULL AS FLOAT64) AS limite_inferior, CAST(NULL AS FLOAT64) AS limite_superior,
    prob AS probabilidad, IF(prob >= {{M2_UMBRAL}}, 1, 0) AS clase_predicha, {{M2_UMBRAL}} AS umbral,
    ROW_NUMBER() OVER (ORDER BY prob DESC, clave) AS prioridad,
    v_huella AS huella_entrada, CURRENT_TIMESTAMP() AS generado_en
  FROM p
) s
ON t.clave_logica = s.clave_logica AND t.run_id = s.run_id
WHEN MATCHED THEN UPDATE SET intento = s.intento
WHEN NOT MATCHED THEN INSERT ROW;

SET v_filas = (SELECT COUNT(*) FROM `{{P}}.{{ML}}.pred_salida` WHERE run_id = '{{RUN_ID}}' AND tarea = 'M2');

MERGE `{{P}}.{{CTL}}.pred_corrida` t
USING (SELECT '{{RUN_ID}}' AS run_id, 'M2' AS tarea) s
ON t.run_id = s.run_id AND t.tarea = s.tarea
WHEN MATCHED THEN UPDATE SET intentos = {{INTENTO}}, actualizado_en = CURRENT_TIMESTAMP(), filas = v_filas,
  causa = CONCAT(IFNULL(t.causa, ''), ' | reintento ', CAST({{INTENTO}} AS STRING), ' sin duplicar filas')
WHEN NOT MATCHED THEN INSERT VALUES ('{{RUN_ID}}', 'M2', '{{M2_VERSION}}', '{{M2_INST_INF}}', '{{M2_CONJ_VER}}', v_huella,
  {{INTENTO}}, 'CANDIDATA', 'Salida generada; pendiente de validacion', v_filas, CURRENT_TIMESTAMP(), CURRENT_TIMESTAMP());
