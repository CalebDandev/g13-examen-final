-- FX v1.0 · 13_m1_produccion.sql · M1: ajuste de produccion
-- Misma configuracion elegida en validacion, ajustada con la serie del corte visible C2 (hasta 2026-08-31).
-- Este modelo es el que genera la inferencia publicada (septiembre 2026, horizonte {{M1_H_PROD}} dias).

CREATE OR REPLACE MODEL `{{P}}.{{ML}}.{{M1_MODELO_PROD}}`
OPTIONS ({{M1_CFG_ELEGIDA}}, horizon = {{M1_H_PROD}})
AS SELECT socio_id, fecha, y FROM `{{P}}.{{ML}}.m1_serie` WHERE particion = 'PRODUCCION' AND tramo = 'AJUSTE';

-- Artefactos de configuracion del modelo (coeficientes ARIMA y diagnostico por serie)
CREATE OR REPLACE TABLE `{{P}}.{{ML}}.m1_artefacto_coeficientes` AS
SELECT '{{M1_VERSION}}' AS version_modelo, * FROM ML.ARIMA_EVALUATE(MODEL `{{P}}.{{ML}}.{{M1_MODELO_PROD}}`);
