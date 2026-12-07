-- FX v1.0 · 01_fuentes_adaptadas.sql
-- Capa de adaptacion: unico lugar que depende de los nombres de columnas de la PC4.
-- Los nombres vienen de config_final.json > mapeo_columnas ({{VL_*}}, {{LL_*}}, {{DA_*}}, {{DS_*}}).
-- Regla heredada de la PC4: el catalogo (dim_asesor) se resuelve con el MISMO candidato que el hecho
-- y con el intervalo [vigente_desde, vigente_hasta) en la fecha de negocio; las versiones anuladas no aplican.

-- Lineas vendidas por candidato (foto completa por corte) con el socio del catalogo de ese corte
CREATE OR REPLACE VIEW `{{P}}.{{ML}}.src_venta_linea` AS
SELECT
  m.corte,
  f.{{VL_CAND}} AS cand_id,
  CONCAT(CAST(f.{{VL_ID_VENTA}} AS STRING), '|', CAST(f.{{VL_ID_ITEM}} AS STRING)) AS clave,
  CAST(f.{{VL_ID_VENTA}} AS STRING) AS id_venta,
  DATE(f.{{VL_FECHA_REG}}) AS fecha_registro,
  CAST(f.{{VL_ASESOR}} AS STRING) AS asesor_id,
  COALESCE(a.{{DA_SOCIO}}, 'DESCONOCIDO') AS socio_id,
  CAST(f.{{VL_ACTIVADA}} AS INT64) AS flag_activada,
  CAST(f.{{VL_MADURA}} AS INT64) AS flag_cohorte_madura
FROM `{{P}}.{{PC4_CUR}}.fact_venta_linea` f
JOIN `{{P}}.{{CTL}}.mapa_corte` m ON m.cand_id = f.{{VL_CAND}}
LEFT JOIN `{{P}}.{{PC4_CUR}}.dim_asesor` a
  ON a.{{DA_CAND}} = f.{{VL_CAND}}
 AND a.{{DA_ASESOR}} = f.{{VL_ASESOR}}
 AND DATE(f.{{VL_FECHA_REG}}) >= DATE(a.{{DA_DESDE}})
 AND DATE(f.{{VL_FECHA_REG}}) <  DATE(a.{{DA_HASTA}})
;

-- Llamadas por candidato con el socio del catalogo de ese corte
CREATE OR REPLACE VIEW `{{P}}.{{ML}}.src_llamada` AS
SELECT
  m.corte,
  l.{{LL_CAND}} AS cand_id,
  CAST(l.{{LL_ID}} AS STRING) AS id_llamada,
  DATE(l.{{LL_FECHA}}) AS fecha,
  CAST(l.{{LL_ASESOR}} AS STRING) AS asesor_id,
  COALESCE(a.{{DA_SOCIO}}, 'DESCONOCIDO') AS socio_id,
  CAST(l.{{LL_EFECTIVO}} AS INT64) AS flag_contacto_efectivo
FROM `{{P}}.{{PC4_CUR}}.fact_llamada` l
JOIN `{{P}}.{{CTL}}.mapa_corte` m ON m.cand_id = l.{{LL_CAND}}
LEFT JOIN `{{P}}.{{PC4_CUR}}.dim_asesor` a
  ON a.{{DA_CAND}} = l.{{LL_CAND}}
 AND a.{{DA_ASESOR}} = l.{{LL_ASESOR}}
 AND DATE(l.{{LL_FECHA}}) >= DATE(a.{{DA_DESDE}})
 AND DATE(l.{{LL_FECHA}}) <  DATE(a.{{DA_HASTA}})
;

-- Conjunto predictivo point-in-time de la PC4 (no se reconstruye: se reutiliza)
CREATE OR REPLACE VIEW `{{P}}.{{ML}}.src_pendientes` AS
SELECT
  CAST(d.{{DS_CLAVE}} AS STRING) AS clave,
  DATETIME(d.{{DS_INSTANTE}}) AS instante,
  CAST(d.{{DS_CORTE_INSTANTE}} AS STRING) AS corte_instante,
  DATE(d.{{DS_FECHA_REG}}) AS fecha_registro,
  CAST(d.{{DS_OBJETIVO}} AS INT64) AS objetivo_activada,
  DATETIME(d.{{DS_FECHA_OBS}}) AS fecha_observacion_objetivo,
  COALESCE(CAST(d.{{DS_SOCIO}} AS STRING), 'DESCONOCIDO') AS socio_id,
  COALESCE(CAST(d.{{DS_SUPERVISOR}} AS STRING), 'SIN_DATO') AS supervisor_id,
  COALESCE(CAST(d.{{DS_TURNO}} AS STRING), 'SIN_DATO') AS turno,
  CAST(d.{{DS_CAMPANA}} AS STRING) AS campana_id,
  CAST(d.{{DS_PLAN}} AS STRING) AS plan_id,
  CAST(d.{{DS_TIPO_OP}} AS STRING) AS tipo_operacion,
  CAST(d.{{DS_RENTA}} AS FLOAT64) AS renta_mensual,
  COALESCE(CAST(d.{{DS_ENTREGA}} AS STRING), 'SIN_DATO') AS tipo_entrega,
  CAST(d.{{DS_DIAS_PEND}} AS INT64) AS dias_pendiente,
  CAST(d.{{DS_TASA_ASESOR}} AS FLOAT64) AS tasa_activacion_asesor,
  CAST(d.{{DS_CONTACTOS_7D}} AS INT64) AS contactos_efectivos_asesor_7d
FROM `{{P}}.{{PC4_ML}}.{{PC4_DATASET}}` d;
