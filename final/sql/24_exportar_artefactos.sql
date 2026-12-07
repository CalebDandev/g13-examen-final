-- FX v1.0 · 24_exportar_artefactos.sql · Artefactos versionados en Cloud Storage
-- M2 (regresion logistica) se exporta como SavedModel. ARIMA_PLUS no admite EXPORT MODEL:
-- su artefacto es el propio modelo en BigQuery mas sus coeficientes exportados a JSON.

EXPORT MODEL `{{P}}.{{ML}}.{{M2_MODELO_PROD}}` OPTIONS (URI = 'gs://{{BUCKET}}/{{PREF}}/modelos/m2/{{M2_VERSION}}/savedmodel/');

EXPORT DATA OPTIONS (uri = 'gs://{{BUCKET}}/{{PREF}}/modelos/m1/{{M1_VERSION}}/arima_evaluate_*.json', format = 'JSON', overwrite = TRUE) AS
SELECT * FROM `{{P}}.{{ML}}.m1_artefacto_coeficientes`;

EXPORT DATA OPTIONS (uri = 'gs://{{BUCKET}}/{{PREF}}/modelos/m2/{{M2_VERSION}}/explicacion_*.json', format = 'JSON', overwrite = TRUE) AS
SELECT * FROM `{{P}}.{{ML}}.m2_artefacto_explicacion`;

EXPORT DATA OPTIONS (uri = 'gs://{{BUCKET}}/{{PREF}}/modelos/registro/evaluacion_{{RUN_LBL}}_*.csv', format = 'CSV', overwrite = TRUE, header = TRUE) AS
SELECT * FROM `{{P}}.{{CTL}}.evaluacion` WHERE run_id = '{{RUN_ID}}';
