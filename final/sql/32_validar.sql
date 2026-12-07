-- FX v1.0 · 32_validar.sql · Validacion de la salida candidata antes de exponerla al tablero
-- Parametros: {{TAREA}} (M1 o M2), {{RUN_ID}}. Todos los controles son bloqueantes.
-- Resultado: pred_corrida.estado = LISTA (puede publicarse) o BLOQUEADA (se conserva la publicada vigente).

DECLARE v_esperadas INT64;
DECLARE v_fallas INT64;
DECLARE v_estado STRING DEFAULT (SELECT ANY_VALUE(estado) FROM `{{P}}.{{CTL}}.pred_corrida` WHERE run_id = '{{RUN_ID}}' AND tarea = '{{TAREA}}');

IF v_estado IS NULL OR v_estado IN ('SIN_CAMBIOS', 'PUBLICADA') THEN
  SELECT CONCAT('Nada que validar: estado ', IFNULL(v_estado, 'SIN CORRIDA')) AS aviso;
  RETURN;
END IF;

SET v_esperadas = IF('{{TAREA}}' = 'M1',
  ARRAY_LENGTH({{SOCIOS_ARRAY}}) * {{M1_H_PROD}},
  (SELECT COUNT(*) FROM `{{P}}.{{ML}}.m2_conjunto` WHERE particion = 'INFERENCIA'));

DELETE FROM `{{P}}.{{CTL}}.pred_validacion` WHERE run_id = '{{RUN_ID}}' AND tarea = '{{TAREA}}';

INSERT INTO `{{P}}.{{CTL}}.pred_validacion`
WITH s AS (SELECT * FROM `{{P}}.{{ML}}.pred_salida` WHERE run_id = '{{RUN_ID}}' AND tarea = '{{TAREA}}'),
socios_ok AS (SELECT COUNT(DISTINCT socio_id) AS n FROM s WHERE socio_id IN UNNEST({{SOCIOS_ARRAY}}))
SELECT '{{RUN_ID}}', '{{TAREA}}', control, esperado, observado, TRUE, aprobado, CURRENT_TIMESTAMP()
FROM (
  SELECT 'ESQUEMA_NO_NULOS' AS control, '0 nulos en campos obligatorios' AS esperado,
         CAST(COUNTIF(entidad IS NULL OR socio_id IS NULL OR instante_prediccion IS NULL OR corte_entrada IS NULL
                      OR (tarea = 'M1' AND (valor_estimado IS NULL OR horizonte_dias IS NULL))
                      OR (tarea = 'M2' AND (probabilidad IS NULL OR clase_predicha IS NULL))) AS STRING) AS observado,
         COUNTIF(entidad IS NULL OR socio_id IS NULL OR instante_prediccion IS NULL OR corte_entrada IS NULL
                 OR (tarea = 'M1' AND (valor_estimado IS NULL OR horizonte_dias IS NULL))
                 OR (tarea = 'M2' AND (probabilidad IS NULL OR clase_predicha IS NULL))) = 0 AS aprobado
  FROM s
  UNION ALL
  SELECT 'ESQUEMA_DOMINIO', 'valor >= 0; probabilidad en [0,1]',
         CAST(COUNTIF(valor_estimado < 0 OR probabilidad < 0 OR probabilidad > 1) AS STRING),
         COUNTIF(valor_estimado < 0 OR probabilidad < 0 OR probabilidad > 1) = 0
  FROM s
  UNION ALL
  SELECT 'UNICIDAD_CLAVE_LOGICA', '0 duplicados', CAST(COUNT(*) - COUNT(DISTINCT clave_logica) AS STRING),
         COUNT(*) = COUNT(DISTINCT clave_logica)
  FROM s
  UNION ALL
  SELECT 'COBERTURA', CONCAT('>= ', CAST(IF('{{TAREA}}' = 'M1', {{COB_M1}}, {{COB_M2}}) AS STRING), ' de ', CAST(v_esperadas AS STRING)),
         CONCAT(CAST(COUNT(DISTINCT clave_logica) AS STRING), ' (', CAST(ROUND(SAFE_DIVIDE(COUNT(DISTINCT clave_logica), v_esperadas), 4) AS STRING), ')'),
         SAFE_DIVIDE(COUNT(DISTINCT clave_logica), v_esperadas) >= IF('{{TAREA}}' = 'M1', {{COB_M1}}, {{COB_M2}})
  FROM s
  UNION ALL
  SELECT 'COBERTURA_SEGMENTOS', CONCAT(CAST(ARRAY_LENGTH({{SOCIOS_ARRAY}}) AS STRING), ' socios'), CAST(n AS STRING),
         n = ARRAY_LENGTH({{SOCIOS_ARRAY}})
  FROM socios_ok
  UNION ALL
  SELECT 'CORRESPONDENCIA_CORTE', 'corte de entrada publicado y conocido antes del instante',
         CAST(COUNTIF(m.corte IS NULL OR m.conocido_desde > s.instante_prediccion) AS STRING),
         COUNTIF(m.corte IS NULL OR m.conocido_desde > s.instante_prediccion) = 0
  FROM s LEFT JOIN `{{P}}.{{CTL}}.mapa_corte` m ON m.corte = s.corte_entrada
  UNION ALL
  SELECT 'VERSION_UNICA', '1 version de modelo y 1 corte por corrida',
         CONCAT(CAST(COUNT(DISTINCT version_modelo) AS STRING), ' / ', CAST(COUNT(DISTINCT corte_entrada) AS STRING)),
         COUNT(DISTINCT version_modelo) = 1 AND COUNT(DISTINCT corte_entrada) = 1
  FROM s
);

SET v_fallas = (SELECT COUNTIF(NOT aprobado) FROM `{{P}}.{{CTL}}.pred_validacion` WHERE run_id = '{{RUN_ID}}' AND tarea = '{{TAREA}}');

UPDATE `{{P}}.{{CTL}}.pred_corrida`
SET estado = IF(v_fallas = 0, 'LISTA', 'BLOQUEADA'),
    causa = IF(v_fallas = 0, 'Validaciones aprobadas',
               (SELECT CONCAT('Controles fallidos: ', STRING_AGG(CONCAT(control, '=', observado), '; '))
                FROM `{{P}}.{{CTL}}.pred_validacion` WHERE run_id = '{{RUN_ID}}' AND tarea = '{{TAREA}}' AND NOT aprobado)),
    actualizado_en = CURRENT_TIMESTAMP()
WHERE run_id = '{{RUN_ID}}' AND tarea = '{{TAREA}}';

SELECT run_id, tarea, estado, causa FROM `{{P}}.{{CTL}}.pred_corrida` WHERE run_id = '{{RUN_ID}}' AND tarea = '{{TAREA}}';
