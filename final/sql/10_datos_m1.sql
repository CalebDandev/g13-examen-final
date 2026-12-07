-- FX v1.0 · 10_datos_m1.sql · Conjunto historico reproducible para M1
-- Unidad: socio_id x dia (fecha_registro, America/Lima). Magnitud: lineas vendidas registradas.
-- Cada serie se arma SOLO con el corte publicado en el instante de prediccion:
--   validacion: instante TV-C0 (2026-07-01 06:00) -> datos hasta 2026-06-30; real = julio en TV-C1
--   prueba    : instante TV-C1 (2026-08-01 06:00) -> datos hasta 2026-07-31; real = agosto en C0
--   produccion: corte C2 (2026-09-08 06:00)       -> datos hasta 2026-08-31; horizonte septiembre
-- Regla de madurez del valor real (declarada antes de medir): el real de un dia es el conteo en el
-- PRIMER corte publicado cuya fecha de corte de negocio cubre ese dia.

CREATE OR REPLACE TABLE `{{P}}.{{ML}}.m1_serie`
OPTIONS (labels = [('proyecto', '{{ETQ}}'), ('run_id', '{{RUN_LBL}}')]) AS
WITH params AS (
  SELECT 'VALIDACION' AS particion, '{{M1_CORTE_VAL}}' AS corte_ajuste, '{{M1_CORTE_REAL_VAL}}' AS corte_real UNION ALL
  SELECT 'PRUEBA', '{{M1_CORTE_PRUEBA}}', '{{M1_CORTE_REAL_PRUEBA}}' UNION ALL
  SELECT 'PRODUCCION', '{{M1_CORTE_PROD}}', CAST(NULL AS STRING)
),
limites AS (
  SELECT p.particion, p.corte_ajuste, p.corte_real, m.fecha_corte_negocio AS fin_ajuste, m.conocido_desde AS instante,
         mr.fecha_corte_negocio AS fin_real
  FROM params p
  JOIN `{{P}}.{{CTL}}.mapa_corte` m ON m.corte = p.corte_ajuste
  LEFT JOIN `{{P}}.{{CTL}}.mapa_corte` mr ON mr.corte = p.corte_real
),
socios AS (SELECT socio FROM UNNEST({{SOCIOS_ARRAY}}) AS socio),
conteo AS (
  SELECT corte, socio_id, fecha_registro AS fecha, COUNT(*) AS y
  FROM `{{P}}.{{ML}}.src_venta_linea`
  WHERE socio_id <> 'DESCONOCIDO'
  GROUP BY 1, 2, 3
),
ajuste AS (   -- tramo observado en el instante (entrenamiento)
  SELECT l.particion, 'AJUSTE' AS tramo, l.corte_ajuste AS corte_fuente, l.instante, s.socio AS socio_id, d AS fecha,
         CAST(COALESCE(c.y, 0) AS FLOAT64) AS y
  FROM limites l
  CROSS JOIN socios s
  CROSS JOIN UNNEST(GENERATE_DATE_ARRAY(DATE '{{M1_INICIO}}', l.fin_ajuste)) AS d
  LEFT JOIN conteo c ON c.corte = l.corte_ajuste AND c.socio_id = s.socio AND c.fecha = d
),
real AS (     -- tramo a pronosticar, con el valor maduro del corte real
  SELECT l.particion, 'REAL' AS tramo, l.corte_real AS corte_fuente, l.instante, s.socio AS socio_id, d AS fecha,
         CAST(COALESCE(c.y, 0) AS FLOAT64) AS y
  FROM limites l
  CROSS JOIN socios s
  CROSS JOIN UNNEST(GENERATE_DATE_ARRAY(DATE_ADD(l.fin_ajuste, INTERVAL 1 DAY), l.fin_real)) AS d
  LEFT JOIN conteo c ON c.corte = l.corte_real AND c.socio_id = s.socio AND c.fecha = d
  WHERE l.corte_real IS NOT NULL
)
SELECT *, DATE_DIFF(fecha, (SELECT fin_ajuste FROM limites x WHERE x.particion = u.particion), DAY) AS h
FROM (SELECT * FROM ajuste UNION ALL SELECT * FROM real) u;

-- Manifiesto (linaje + huella) por particion y tramo
INSERT INTO `{{P}}.{{CTL}}.conjunto_manifest`
SELECT 'fx_ml.m1_serie', '{{M1_CONJ_VER}}', 'M1', CONCAT(particion, ':', tramo), ANY_VALUE(corte_fuente),
       COUNT(*), MIN(fecha), MAX(fecha),
       TO_HEX(SHA256(STRING_AGG(CONCAT(socio_id, '|', CAST(fecha AS STRING), '|', CAST(y AS STRING)), ',' ORDER BY socio_id, fecha))),
       'sql/10_datos_m1.sql', '{{RUN_ID}}', CURRENT_TIMESTAMP()
FROM `{{P}}.{{ML}}.m1_serie`
GROUP BY particion, tramo;

-- Calidad y volumen: filas, nulos, duplicados, cobertura de dias, ceros y media por socio
INSERT INTO `{{P}}.{{CTL}}.calidad_datos`
SELECT 'fx_ml.m1_serie', CONCAT(particion, ':', tramo), metrica, valor, detalle, '{{RUN_ID}}', CURRENT_TIMESTAMP()
FROM (
  SELECT particion, tramo, 'filas' AS metrica, CAST(COUNT(*) AS FLOAT64) AS valor, CAST(NULL AS STRING) AS detalle
  FROM `{{P}}.{{ML}}.m1_serie` GROUP BY 1, 2
  UNION ALL
  SELECT particion, tramo, 'nulos_y', CAST(COUNTIF(y IS NULL) AS FLOAT64), NULL FROM `{{P}}.{{ML}}.m1_serie` GROUP BY 1, 2
  UNION ALL
  SELECT particion, tramo, 'duplicados_socio_fecha', CAST(COUNT(*) - COUNT(DISTINCT CONCAT(socio_id, CAST(fecha AS STRING))) AS FLOAT64), NULL
  FROM `{{P}}.{{ML}}.m1_serie` GROUP BY 1, 2
  UNION ALL
  SELECT particion, tramo, 'dias_cubiertos', CAST(COUNT(DISTINCT fecha) AS FLOAT64),
         CONCAT(CAST(MIN(fecha) AS STRING), '..', CAST(MAX(fecha) AS STRING))
  FROM `{{P}}.{{ML}}.m1_serie` GROUP BY 1, 2
  UNION ALL
  SELECT particion, tramo, CONCAT('media_y_', socio_id), AVG(y), CONCAT('ceros=', CAST(COUNTIF(y = 0) AS STRING))
  FROM `{{P}}.{{ML}}.m1_serie` GROUP BY 1, 2, socio_id
);
