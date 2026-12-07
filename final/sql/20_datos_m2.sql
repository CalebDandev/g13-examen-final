-- FX v1.0 · 20_datos_m2.sql · Conjunto historico reproducible para M2 (reutiliza pc4_ml.v_dataset_pendientes)
-- Unidad: linea vendida (clave = id_venta|id_item) en estado PENDIENTE en el instante de prediccion.
-- Instantes: primera publicacion de cada fecha de corte de negocio (TV-C0, TV-C1, C0).
-- Objetivo (M2): riesgo = 1 si la linea NO figura ACTIVADA a los 30 dias (1 - objetivo_activada).
-- Particion temporal (declarada antes de medir):
--   ENTRENAMIENTO = instante TV-C0 (etiquetas observadas el 2026-08-01 06:00, antes del ajuste)
--   VALIDACION    = instante TV-C1, primera mitad por fecha_registro (eleccion de configuracion y umbral)
--   PRUEBA        = instante TV-C1, segunda mitad por fecha_registro (evaluacion final reservada)
--   INFERENCIA    = instante C0 (etiquetas censuradas: maduran el 2026-10-01; no se usan para entrenar)

CREATE OR REPLACE TABLE `{{P}}.{{ML}}.m2_conjunto`
OPTIONS (labels = [('proyecto', '{{ETQ}}'), ('run_id', '{{RUN_LBL}}')]) AS
WITH base AS (
  SELECT s.*,
         COALESCE(m1.corte, m2.corte) AS corte_inst
  FROM `{{P}}.{{ML}}.src_pendientes` s
  LEFT JOIN `{{P}}.{{CTL}}.mapa_corte` m1 ON m1.corte = s.corte_instante
  LEFT JOIN `{{P}}.{{CTL}}.mapa_corte` m2 ON m2.instante_prediccion AND DATE(m2.conocido_desde) = DATE(s.instante)
),
orden AS (
  SELECT b.*,
         PERCENT_RANK() OVER (PARTITION BY corte_inst ORDER BY fecha_registro, clave) AS pr
  FROM base b
)
SELECT
  clave, corte_inst AS corte_instante, instante, fecha_registro, fecha_observacion_objetivo,
  CASE
    WHEN corte_inst = '{{M2_INST_TRAIN}}' THEN 'ENTRENAMIENTO'
    WHEN corte_inst = '{{M2_INST_VALTEST}}' AND pr < {{M2_FRAC_VAL}} THEN 'VALIDACION'
    WHEN corte_inst = '{{M2_INST_VALTEST}}' THEN 'PRUEBA'
    WHEN corte_inst = '{{M2_INST_INF}}' THEN 'INFERENCIA'
    ELSE 'FUERA_DE_ALCANCE'
  END AS particion,
  IF(objetivo_activada IS NULL, NULL, 1 - objetivo_activada) AS riesgo,
  socio_id, supervisor_id, turno, campana_id, plan_id, tipo_operacion, tipo_entrega,
  renta_mensual, dias_pendiente, tasa_activacion_asesor,
  IF(tasa_activacion_asesor IS NULL, 1, 0) AS tasa_nula,
  contactos_efectivos_asesor_7d
FROM orden;

-- Integridad temporal (F2): ninguna etiqueta de ENTRENAMIENTO se observa despues del instante en que se ajusta
ASSERT (
  SELECT COUNTIF(fecha_observacion_objetivo > (SELECT conocido_desde FROM `{{P}}.{{CTL}}.mapa_corte` WHERE corte = '{{M2_INST_VALTEST}}'))
  FROM `{{P}}.{{ML}}.m2_conjunto` WHERE particion = 'ENTRENAMIENTO'
) = 0 AS 'Fuga temporal: hay etiquetas de entrenamiento observadas despues del corte de ajuste';

-- Integridad temporal: la inferencia no tiene etiqueta (censurada)
ASSERT (SELECT COUNTIF(riesgo IS NOT NULL) FROM `{{P}}.{{ML}}.m2_conjunto` WHERE particion = 'INFERENCIA') = 0
  AS 'La particion de inferencia no debe tener etiquetas';

-- Integridad temporal: VALIDACION termina antes de que empiece PRUEBA (orden por fecha_registro)
ASSERT (
  SELECT MAX(IF(particion = 'VALIDACION', fecha_registro, NULL)) <= MIN(IF(particion = 'PRUEBA', fecha_registro, NULL))
  FROM `{{P}}.{{ML}}.m2_conjunto`
) AS 'Validacion y prueba se mezclan en el tiempo';

INSERT INTO `{{P}}.{{CTL}}.conjunto_manifest`
SELECT 'fx_ml.m2_conjunto', '{{M2_CONJ_VER}}', 'M2', particion, ANY_VALUE(corte_instante), COUNT(*),
       MIN(fecha_registro), MAX(fecha_registro),
       TO_HEX(SHA256(STRING_AGG(CONCAT(clave, '|', CAST(instante AS STRING), '|', IFNULL(CAST(riesgo AS STRING), 'NULL')), ',' ORDER BY clave, instante))),
       'sql/20_datos_m2.sql <- pc4_ml.v_dataset_pendientes', '{{RUN_ID}}', CURRENT_TIMESTAMP()
FROM `{{P}}.{{ML}}.m2_conjunto`
GROUP BY particion;

INSERT INTO `{{P}}.{{CTL}}.calidad_datos`
SELECT 'fx_ml.m2_conjunto', particion, metrica, valor, detalle, '{{RUN_ID}}', CURRENT_TIMESTAMP()
FROM (
  SELECT particion, 'filas' AS metrica, CAST(COUNT(*) AS FLOAT64) AS valor, CAST(NULL AS STRING) AS detalle FROM `{{P}}.{{ML}}.m2_conjunto` GROUP BY 1
  UNION ALL SELECT particion, 'duplicados_clave_instante', CAST(COUNT(*) - COUNT(DISTINCT CONCAT(clave, CAST(instante AS STRING))) AS FLOAT64), NULL FROM `{{P}}.{{ML}}.m2_conjunto` GROUP BY 1
  UNION ALL SELECT particion, 'prevalencia_riesgo', AVG(riesgo), CONCAT('etiquetadas=', CAST(COUNT(riesgo) AS STRING)) FROM `{{P}}.{{ML}}.m2_conjunto` GROUP BY 1
  UNION ALL SELECT particion, 'nulos_tasa_activacion_asesor', CAST(COUNTIF(tasa_activacion_asesor IS NULL) AS FLOAT64), NULL FROM `{{P}}.{{ML}}.m2_conjunto` GROUP BY 1
  UNION ALL SELECT particion, 'socio_desconocido', CAST(COUNTIF(socio_id = 'DESCONOCIDO') AS FLOAT64), NULL FROM `{{P}}.{{ML}}.m2_conjunto` GROUP BY 1
  UNION ALL SELECT particion, 'entrega_sin_dato', CAST(COUNTIF(tipo_entrega = 'SIN_DATO') AS FLOAT64), NULL FROM `{{P}}.{{ML}}.m2_conjunto` GROUP BY 1
  UNION ALL SELECT particion, 'fecha_registro_rango', CAST(DATE_DIFF(MAX(fecha_registro), MIN(fecha_registro), DAY) + 1 AS FLOAT64),
                   CONCAT(CAST(MIN(fecha_registro) AS STRING), '..', CAST(MAX(fecha_registro) AS STRING)) FROM `{{P}}.{{ML}}.m2_conjunto` GROUP BY 1
  UNION ALL SELECT particion, CONCAT('prevalencia_', socio_id), AVG(riesgo), CONCAT('n=', CAST(COUNT(*) AS STRING)) FROM `{{P}}.{{ML}}.m2_conjunto` GROUP BY particion, socio_id
);
