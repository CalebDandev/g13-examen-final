-- FX v1.0 · 70_olap_descenso.sql · Exploracion multidimensional (vista multidimensional equivalente a un cubo)
-- Dimensiones conformadas: fecha (mes) x socio x supervisor x asesor; medidas aditivas: ventas, lineas maduras,
-- activadas. Consulta agregada (ROLLUP) y descenso a mayor detalle en el socio critico. Corte: {{CORTE_OLAP}}.

-- (a) Consulta agregada: total del canal y por socio, julio de 2026
SELECT IFNULL(socio_id, 'TOTAL CANAL') AS socio_id,
       COUNT(DISTINCT id_venta) AS ventas_registradas,
       COUNTIF(flag_cohorte_madura = 1) AS lineas_maduras,
       COUNTIF(flag_cohorte_madura = 1 AND flag_activada = 1) AS activadas,
       ROUND(100 * SAFE_DIVIDE(COUNTIF(flag_cohorte_madura = 1 AND flag_activada = 1), COUNTIF(flag_cohorte_madura = 1)), 2) AS kpi02_activacion_pct
FROM `{{P}}.{{ML}}.src_venta_linea`
WHERE corte = '{{CORTE_OLAP}}' AND FORMAT_DATE('%Y-%m', fecha_registro) = '2026-07'
GROUP BY ROLLUP (socio_id)
ORDER BY socio_id IS NULL DESC, socio_id;

-- (b) Descenso: SOC04 -> asesor (el supervisor se obtiene del catalogo del mismo corte en la vista bitemporal de la PC4)
SELECT asesor_id,
       COUNT(DISTINCT id_venta) AS ventas_registradas,
       COUNTIF(flag_cohorte_madura = 1) AS lineas_maduras,
       ROUND(100 * SAFE_DIVIDE(COUNTIF(flag_cohorte_madura = 1 AND flag_activada = 1), COUNTIF(flag_cohorte_madura = 1)), 2) AS kpi02_activacion_pct
FROM `{{P}}.{{ML}}.src_venta_linea`
WHERE corte = '{{CORTE_OLAP}}' AND FORMAT_DATE('%Y-%m', fecha_registro) = '2026-07' AND socio_id = '{{SOCIO_OLAP}}'
GROUP BY ROLLUP (asesor_id)
ORDER BY asesor_id IS NULL DESC, kpi02_activacion_pct;
