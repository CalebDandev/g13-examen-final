-- FX v1.0 · 40_vistas_bi.sql · Vistas de consumo del tablero (Looker Studio, credenciales del lector)
-- Todas filtran por SESSION_USER() con la misma tabla de derechos de la PC4 (pc4_control.acceso_segmento):
-- un perfil restringido ve solo su socio, incluidos los totales (que se calculan sobre filas visibles).
-- Solo se lee la corrida apuntada por pred_vigente: las candidatas y bloqueadas nunca se exponen.

-- Serie diaria por socio: OBSERVADO (corte {{M1_CORTE_PROD}}) + ESTIMADO (corrida M1 publicada)
CREATE OR REPLACE VIEW `{{P}}.{{BI}}.v_m1_serie` AS
WITH pub AS (
  SELECT s.*, r.estado_uso
  FROM `{{P}}.{{ML}}.pred_salida` s
  JOIN `{{P}}.{{CTL}}.pred_vigente` v ON v.tarea = 'M1' AND v.run_id = s.run_id
  LEFT JOIN `{{P}}.{{CTL}}.modelo_registro` r ON r.version = s.version_modelo AND r.rol = 'PRODUCCION'
  WHERE s.tarea = 'M1'
)
SELECT socio_id, fecha, 'OBSERVADO' AS tipo_valor, y AS lineas, CAST(NULL AS FLOAT64) AS limite_inferior,
       CAST(NULL AS FLOAT64) AS limite_superior, CAST(NULL AS INT64) AS horizonte_dias,
       corte_fuente AS corte, CAST(NULL AS STRING) AS version_modelo, CAST(NULL AS STRING) AS estado_uso,
       CAST(NULL AS TIMESTAMP) AS generado_en
FROM `{{P}}.{{ML}}.m1_serie` o
WHERE particion = 'PRODUCCION' AND tramo = 'AJUSTE' AND fecha >= DATE '2026-06-01'
  AND EXISTS (SELECT 1 FROM `{{P}}.{{PC4_CTL}}.{{ACCESO}}` z WHERE z.principal = SESSION_USER() AND (z.socio_id = '*' OR z.socio_id = o.socio_id))
UNION ALL
SELECT socio_id, fecha_objetivo, IF(estado_uso = 'ACEPTADO', 'ESTIMADO', 'ESTIMADO (EXPERIMENTAL)'), valor_estimado,
       limite_inferior, limite_superior, horizonte_dias, corte_entrada, version_modelo, estado_uso, generado_en
FROM pub p
WHERE EXISTS (SELECT 1 FROM `{{P}}.{{PC4_CTL}}.{{ACCESO}}` z WHERE z.principal = SESSION_USER() AND (z.socio_id = '*' OR z.socio_id = p.socio_id));

-- Lista de seguimiento de lineas PENDIENTES (M2 publicado)
CREATE OR REPLACE VIEW `{{P}}.{{BI}}.v_m2_pendientes` AS
SELECT s.entidad AS clave_linea, s.socio_id, c.supervisor_id, c.campana_id, c.plan_id, c.dias_pendiente,
       c.tasa_activacion_asesor, s.probabilidad AS prob_no_activacion, s.clase_predicha AS marcada_riesgo, s.umbral,
       RANK() OVER (PARTITION BY s.socio_id ORDER BY s.probabilidad DESC) AS prioridad_en_socio,
       s.instante_prediccion, s.fecha_objetivo, s.corte_entrada, s.version_modelo,
       IF(r.estado_uso = 'ACEPTADO', 'ESTIMADO', 'ESTIMADO (EXPERIMENTAL)') AS tipo_valor, r.estado_uso, s.generado_en, s.run_id
FROM `{{P}}.{{ML}}.pred_salida` s
JOIN `{{P}}.{{CTL}}.pred_vigente` v ON v.tarea = 'M2' AND v.run_id = s.run_id
LEFT JOIN `{{P}}.{{ML}}.m2_conjunto` c ON c.clave = s.entidad AND c.particion = 'INFERENCIA'
LEFT JOIN `{{P}}.{{CTL}}.modelo_registro` r ON r.version = s.version_modelo AND r.rol = 'PRODUCCION'
WHERE s.tarea = 'M2'
  AND EXISTS (SELECT 1 FROM `{{P}}.{{PC4_CTL}}.{{ACCESO}}` z WHERE z.principal = SESSION_USER() AND (z.socio_id = '*' OR z.socio_id = s.socio_id));

-- Ficha de cada salida publicada: fecha de generacion, version, horizonte, cobertura, corte y antiguedad
CREATE OR REPLACE VIEW `{{P}}.{{BI}}.v_pred_estado` AS
SELECT v.tarea, v.run_id, v.version_modelo, v.corte_entrada,
       (SELECT corte FROM `{{P}}.{{PC4_CTL}}.corte_vigente` LIMIT 1) AS corte_visible_bi,
       v.publicado_en, MAX(s.generado_en) AS generado_en,
       DATE_DIFF(CURRENT_DATE('{{TZ}}'), DATE(MAX(s.generado_en), '{{TZ}}'), DAY) AS antiguedad_dias,
       MIN(s.horizonte_dias) AS horizonte_min, MAX(s.horizonte_dias) AS horizonte_max,
       MIN(s.fecha_objetivo) AS fecha_objetivo_min, MAX(s.fecha_objetivo) AS fecha_objetivo_max,
       (SELECT observado FROM `{{P}}.{{CTL}}.pred_validacion` pv WHERE pv.run_id = v.run_id AND pv.tarea = v.tarea AND pv.control = 'COBERTURA') AS cobertura,
       ANY_VALUE(r.estado_uso) AS estado_uso,
       CASE
         WHEN DATE_DIFF(CURRENT_DATE('{{TZ}}'), DATE(MAX(s.generado_en), '{{TZ}}'), DAY) > {{FRESCURA_MAX}} THEN 'DESACTUALIZADA'
         WHEN v.corte_entrada <> (SELECT corte FROM `{{P}}.{{PC4_CTL}}.corte_vigente` LIMIT 1) THEN 'VIGENTE (generada con un corte anterior al visible)'
         ELSE 'VIGENTE'
       END AS aviso_antiguedad
FROM `{{P}}.{{CTL}}.pred_vigente` v
JOIN `{{P}}.{{ML}}.pred_salida` s ON s.run_id = v.run_id AND s.tarea = v.tarea
LEFT JOIN `{{P}}.{{CTL}}.modelo_registro` r ON r.version = v.version_modelo AND r.rol = 'PRODUCCION'
WHERE EXISTS (SELECT 1 FROM `{{P}}.{{PC4_CTL}}.{{ACCESO}}` z WHERE z.principal = SESSION_USER() AND (z.socio_id = '*' OR z.socio_id = s.socio_id))
GROUP BY v.tarea, v.run_id, v.version_modelo, v.corte_entrada, v.publicado_en;

-- Disponibilidad por corte seleccionado: la prediccion solo aplica a cortes de su misma fecha de corte de negocio
CREATE OR REPLACE VIEW `{{P}}.{{BI}}.v_pred_disponibilidad` AS
SELECT m.corte AS corte_seleccionado, m.fecha_corte_negocio, v.tarea, v.run_id,
       IF(me.fecha_corte_negocio = m.fecha_corte_negocio AND m.conocido_desde >= me.conocido_desde,
          'DISPONIBLE', 'NO DISPONIBLE: se muestra solo la parte descriptiva') AS disponibilidad_prediccion
FROM `{{P}}.{{CTL}}.mapa_corte` m
CROSS JOIN `{{P}}.{{CTL}}.pred_vigente` v
LEFT JOIN `{{P}}.{{CTL}}.mapa_corte` me ON me.corte = v.corte_entrada;

-- Vista de decision por socio: KPI observado del corte visible + salidas de los modelos, mismo filtro de acceso
CREATE OR REPLACE VIEW `{{P}}.{{BI}}.v_decision_socio` AS
WITH kpi AS (
  SELECT k.corte, k.mes, k.socio_id, k.ventas_registradas, k.contactos_efectivos, k.kpi01_conversion_pct,
         k.lineas_maduras, k.lineas_maduras_activadas, k.kpi02_activacion_pct
  FROM `{{P}}.{{ML}}.kpi_socio_mes` k
  WHERE EXISTS (SELECT 1 FROM `{{P}}.{{PC4_CTL}}.{{ACCESO}}` z WHERE z.principal = SESSION_USER() AND (z.socio_id = '*' OR z.socio_id = k.socio_id))
),
m1 AS (SELECT socio_id, SUM(lineas) AS lineas_estimadas_mes_sig, ANY_VALUE(estado_uso) AS estado_m1
       FROM `{{P}}.{{BI}}.v_m1_serie` WHERE tipo_valor LIKE 'ESTIMADO%' GROUP BY socio_id),
m2 AS (SELECT socio_id, COUNT(*) AS pendientes_puntuadas, SUM(marcada_riesgo) AS pendientes_en_riesgo,
              AVG(prob_no_activacion) AS prob_media_no_activacion, ANY_VALUE(estado_uso) AS estado_m2
       FROM `{{P}}.{{BI}}.v_m2_pendientes` GROUP BY socio_id)
SELECT kpi.*, m1.lineas_estimadas_mes_sig, m1.estado_m1, m2.pendientes_puntuadas, m2.pendientes_en_riesgo,
       m2.prob_media_no_activacion, m2.estado_m2
FROM kpi LEFT JOIN m1 USING (socio_id) LEFT JOIN m2 USING (socio_id);

-- Monitoreo y alertas: solo perfiles con derecho total ('*')
CREATE OR REPLACE VIEW `{{P}}.{{BI}}.v_monitoreo` AS
SELECT m.* FROM `{{P}}.{{CTL}}.monitoreo` m
WHERE EXISTS (SELECT 1 FROM `{{P}}.{{PC4_CTL}}.{{ACCESO}}` z WHERE z.principal = SESSION_USER() AND z.socio_id = '*');

CREATE OR REPLACE VIEW `{{P}}.{{BI}}.v_alertas` AS
SELECT a.* FROM `{{P}}.{{CTL}}.alerta` a
WHERE EXISTS (SELECT 1 FROM `{{P}}.{{PC4_CTL}}.{{ACCESO}}` z WHERE z.principal = SESSION_USER() AND z.socio_id = '*');

-- Evaluacion de modelos y referencias (lectura para la pagina "Modelos")
CREATE OR REPLACE VIEW `{{P}}.{{BI}}.v_evaluacion` AS
SELECT e.* FROM `{{P}}.{{CTL}}.evaluacion` e
WHERE e.run_id = (SELECT MAX(run_id) FROM `{{P}}.{{CTL}}.evaluacion` WHERE ventana LIKE 'PRUEBA%')
  AND EXISTS (SELECT 1 FROM `{{P}}.{{PC4_CTL}}.{{ACCESO}}` z WHERE z.principal = SESSION_USER()
              AND (z.socio_id = '*' OR z.socio_id = e.segmento));
