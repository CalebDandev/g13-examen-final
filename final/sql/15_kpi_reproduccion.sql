-- FX v1.0 · 15_kpi_reproduccion.sql · Capa analitica: KPI-01 y KPI-02 por corte, mes y socio
-- Grano comun antes de combinar (regla PC3/PC4): ventas y llamadas se agregan por separado a
-- (corte, mes, socio) y luego se unen; los grupos de un solo hecho se conservan con 0.
-- Se usa para F1 (conciliacion), para la vista de decision y para el descenso OLAP.

CREATE OR REPLACE TABLE `{{P}}.{{ML}}.kpi_socio_mes`
OPTIONS (labels = [('proyecto', '{{ETQ}}'), ('run_id', '{{RUN_LBL}}')]) AS
WITH v AS (
  SELECT corte, FORMAT_DATE('%Y-%m', fecha_registro) AS mes, socio_id,
         COUNT(DISTINCT id_venta) AS ventas_registradas,
         COUNTIF(flag_cohorte_madura = 1) AS lineas_maduras,
         COUNTIF(flag_cohorte_madura = 1 AND flag_activada = 1) AS lineas_maduras_activadas
  FROM `{{P}}.{{ML}}.src_venta_linea` GROUP BY 1, 2, 3
),
l AS (
  SELECT corte, FORMAT_DATE('%Y-%m', fecha) AS mes, socio_id,
         COUNT(*) AS llamadas, SUM(flag_contacto_efectivo) AS contactos_efectivos
  FROM `{{P}}.{{ML}}.src_llamada` GROUP BY 1, 2, 3
),
k AS (SELECT corte, mes, socio_id FROM v UNION DISTINCT SELECT corte, mes, socio_id FROM l)
SELECT k.corte, k.mes, k.socio_id,
       IFNULL(v.ventas_registradas, 0) AS ventas_registradas, IFNULL(l.contactos_efectivos, 0) AS contactos_efectivos,
       IFNULL(v.lineas_maduras, 0) AS lineas_maduras, IFNULL(v.lineas_maduras_activadas, 0) AS lineas_maduras_activadas,
       IFNULL(l.llamadas, 0) AS llamadas,
       ROUND(100 * SAFE_DIVIDE(v.ventas_registradas, l.contactos_efectivos), 2) AS kpi01_conversion_pct,
       ROUND(100 * SAFE_DIVIDE(v.lineas_maduras_activadas, v.lineas_maduras), 2) AS kpi02_activacion_pct
FROM k
LEFT JOIN v ON v.corte = k.corte AND v.mes = k.mes AND v.socio_id = k.socio_id
LEFT JOIN l ON l.corte = k.corte AND l.mes = k.mes AND l.socio_id = k.socio_id;

-- Descenso OLAP de ejemplo (consulta agregada -> socio -> supervisor -> asesor) para julio de 2026 en C2:
-- ver sql/70_olap_descenso.sql
