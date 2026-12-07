-- FX v1.0 · 61_f2_disponibilidad.sql · Evidencia de integridad temporal (F2)
-- (1) M1: las lineas tardias de ASE014 del 29-30/06 (lote L2, conocidas desde TV-C2 = 2026-08-03) no forman
--     parte de la serie del instante TV-C1 (2026-08-01). Dos instantaneas: TV-C1 vs TV-C2.
SELECT corte, socio_id, fecha_registro, COUNT(*) AS lineas,
       (SELECT conocido_desde FROM `{{P}}.{{CTL}}.mapa_corte` m WHERE m.corte = s.corte) AS conocido_desde
FROM `{{P}}.{{ML}}.src_venta_linea` s
WHERE corte IN ('TV-C1', 'TV-C2') AND asesor_id = 'ASE014' AND fecha_registro BETWEEN DATE '2026-06-29' AND DATE '2026-06-30'
GROUP BY corte, socio_id, fecha_registro
ORDER BY fecha_registro, corte;

-- (2) La serie de prueba de M1 usa el valor de TV-C1 (sin las lineas tardias) en esas fechas
SELECT particion, tramo, corte_fuente, socio_id, fecha, y
FROM `{{P}}.{{ML}}.m1_serie`
WHERE particion = 'PRUEBA' AND tramo = 'AJUSTE' AND fecha BETWEEN DATE '2026-06-29' AND DATE '2026-06-30'
ORDER BY socio_id, fecha;

-- (3) M2: predictor oportuno incluido (V0010465|1) y correccion posterior excluida (V0007561|1, ASE014)
SELECT clave, particion, corte_instante, instante, fecha_registro, socio_id, dias_pendiente, riesgo
FROM `{{P}}.{{ML}}.m2_conjunto`
WHERE clave IN ('V0010465|1', 'V0007561|1');

-- (4) Dos instantaneas del catalogo para ASE014: version conocida en TV-C1 vs en C2 (vista bitemporal de la PC4)
SELECT * FROM `{{P}}.{{PC4_BI}}.v_asesor_bitemporal` WHERE asesor_id = 'ASE014' ORDER BY 1, 2;

-- (5) Particiones temporales del conjunto M2 y fecha maxima de observacion de etiqueta
SELECT particion, COUNT(*) AS filas, MIN(fecha_registro) AS desde, MAX(fecha_registro) AS hasta,
       MIN(instante) AS instante, MAX(fecha_observacion_objetivo) AS max_obs_etiqueta, AVG(riesgo) AS prevalencia
FROM `{{P}}.{{ML}}.m2_conjunto` GROUP BY particion ORDER BY MIN(instante), particion;
