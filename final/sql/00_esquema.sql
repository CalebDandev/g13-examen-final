-- FX v1.0 · 00_esquema.sql
-- Crea los datasets aislados del examen final y las tablas de control.
-- No modifica ningun objeto tv_* (PC3) ni pc4_* (PC4): solo los lee.
-- Parametros: {{P}} proyecto, {{REGION}}, {{ML}}, {{CTL}}, {{BI}}, {{ETQ}}

CREATE SCHEMA IF NOT EXISTS `{{P}}.{{ML}}`
  OPTIONS (location = '{{REGION}}', labels = [('proyecto', '{{ETQ}}'), ('zona', 'ml')],
           description = 'Examen final G13: conjuntos de modelado, modelos BigQuery ML y salidas candidatas');
CREATE SCHEMA IF NOT EXISTS `{{P}}.{{CTL}}`
  OPTIONS (location = '{{REGION}}', labels = [('proyecto', '{{ETQ}}'), ('zona', 'control')],
           description = 'Examen final G13: corridas, validaciones, publicacion, monitoreo y alertas');
CREATE SCHEMA IF NOT EXISTS `{{P}}.{{BI}}`
  OPTIONS (location = '{{REGION}}', labels = [('proyecto', '{{ETQ}}'), ('zona', 'bi')],
           description = 'Examen final G13: vistas de consumo del tablero (filtradas por SESSION_USER)');

-- Mapa corte PC4 <-> candidato y fecha de conocimiento (se carga desde config_final.json)
CREATE TABLE IF NOT EXISTS `{{P}}.{{CTL}}.mapa_corte` (
  corte STRING NOT NULL, cand_id STRING NOT NULL, conocido_desde DATETIME NOT NULL,
  fecha_corte_negocio DATE NOT NULL, instante_prediccion BOOL NOT NULL);

-- Una fila por etapa ejecutada; enlaza el run_id con cada job de BigQuery (F9)
CREATE TABLE IF NOT EXISTS `{{P}}.{{CTL}}.corrida_log` (
  run_id STRING NOT NULL, intento INT64 NOT NULL, etapa STRING NOT NULL, tarea STRING,
  archivo_sql STRING, job_id STRING, estado STRING, detalle STRING,
  bytes_facturados INT64, inicio TIMESTAMP, fin TIMESTAMP, identidad STRING, entorno STRING);

-- Protocolo declarado antes de abrir la prueba reservada
CREATE TABLE IF NOT EXISTS `{{P}}.{{CTL}}.protocolo` (
  tarea STRING NOT NULL, huella STRING NOT NULL, contenido JSON, registrado_en TIMESTAMP NOT NULL, run_id STRING);

-- Manifiesto de cada conjunto de datos (linaje y huella)
CREATE TABLE IF NOT EXISTS `{{P}}.{{CTL}}.conjunto_manifest` (
  conjunto STRING NOT NULL, version STRING NOT NULL, tarea STRING, particion STRING,
  corte_fuente STRING, filas INT64, desde DATE, hasta DATE, huella STRING,
  consulta STRING, run_id STRING, creado_en TIMESTAMP);

-- Calidad y volumen por particion
CREATE TABLE IF NOT EXISTS `{{P}}.{{CTL}}.calidad_datos` (
  conjunto STRING, particion STRING, metrica STRING, valor FLOAT64, detalle STRING, run_id STRING, medido_en TIMESTAMP);

-- Registro de modelos (artefacto versionado)
CREATE TABLE IF NOT EXISTS `{{P}}.{{CTL}}.modelo_registro` (
  tarea STRING NOT NULL, modelo STRING NOT NULL, version STRING NOT NULL, rol STRING,
  configuracion STRING, conjunto_version STRING, semilla INT64, servicio STRING,
  job_id STRING, artefacto_gcs STRING, estado_uso STRING, run_id STRING, creado_en TIMESTAMP);

-- Metricas de evaluacion (modelo y referencias)
CREATE TABLE IF NOT EXISTS `{{P}}.{{CTL}}.evaluacion` (
  tarea STRING, modelo STRING, ventana STRING, poblacion STRING, segmento STRING, horizonte STRING,
  metrica STRING, valor FLOAT64, n INT64, umbral FLOAT64, run_id STRING, evaluado_en TIMESTAMP);

-- Salidas de inferencia (candidatas y publicadas conviven; la vista lee solo la corrida vigente)
CREATE TABLE IF NOT EXISTS `{{P}}.{{ML}}.pred_salida` (
  clave_logica STRING NOT NULL,      -- tarea|version_modelo|entidad|instante|horizonte
  run_id STRING NOT NULL, intento INT64 NOT NULL,
  tarea STRING NOT NULL, modelo STRING NOT NULL, version_modelo STRING NOT NULL,
  entidad STRING NOT NULL, socio_id STRING NOT NULL,
  instante_prediccion DATETIME NOT NULL, horizonte_dias INT64, fecha_objetivo DATE,
  corte_entrada STRING NOT NULL, conjunto_version STRING NOT NULL,
  valor_estimado FLOAT64, limite_inferior FLOAT64, limite_superior FLOAT64,
  probabilidad FLOAT64, clase_predicha INT64, umbral FLOAT64, prioridad INT64,
  huella_entrada STRING NOT NULL, generado_en TIMESTAMP NOT NULL)
PARTITION BY DATE(generado_en) CLUSTER BY tarea, run_id, socio_id;

-- Estado de cada corrida de inferencia
CREATE TABLE IF NOT EXISTS `{{P}}.{{CTL}}.pred_corrida` (
  run_id STRING NOT NULL, tarea STRING NOT NULL, version_modelo STRING, corte_entrada STRING,
  conjunto_version STRING, huella_entrada STRING, intentos INT64, estado STRING,  -- CANDIDATA, LISTA, BLOQUEADA, PUBLICADA, SIN_CAMBIOS, REEMPLAZADA, RESTAURADA
  causa STRING, filas INT64, creado_en TIMESTAMP, actualizado_en TIMESTAMP);

-- Resultado de cada validacion previa a la publicacion
CREATE TABLE IF NOT EXISTS `{{P}}.{{CTL}}.pred_validacion` (
  run_id STRING, tarea STRING, control STRING, esperado STRING, observado STRING,
  bloqueante BOOL, aprobado BOOL, validado_en TIMESTAMP);

-- Puntero de publicacion: una fila por tarea (punto unico, como corte_vigente de la PC4)
CREATE TABLE IF NOT EXISTS `{{P}}.{{CTL}}.pred_vigente` (
  tarea STRING NOT NULL, run_id STRING, version_modelo STRING, corte_entrada STRING,
  seq INT64, publicado_en TIMESTAMP);

-- Registro duradero de publicaciones y restauraciones
CREATE TABLE IF NOT EXISTS `{{P}}.{{CTL}}.pred_publicacion` (
  tarea STRING, seq INT64, run_id STRING, run_id_anterior STRING, accion STRING,  -- PUBLICAR | RESTAURAR
  motivo STRING, job_id STRING, publicado_en TIMESTAMP);

-- Monitoreo y alertas
CREATE TABLE IF NOT EXISTS `{{P}}.{{CTL}}.monitoreo` (
  run_id STRING, tarea STRING, indicador STRING, valor FLOAT64, umbral FLOAT64,
  comparacion STRING, supera BOOL, detalle STRING, medido_en TIMESTAMP);
CREATE TABLE IF NOT EXISTS `{{P}}.{{CTL}}.alerta` (
  alerta_id STRING, run_id STRING, tarea STRING, indicador STRING, valor FLOAT64, umbral FLOAT64,
  severidad STRING, accion STRING, responsable STRING, estado STRING, emitida_en TIMESTAMP, cerrada_en TIMESTAMP);

-- Bitacora de pruebas F1..F9 (B5)
CREATE TABLE IF NOT EXISTS `{{P}}.{{CTL}}.bitacora_pruebas` (
  prueba STRING, caso STRING, entorno STRING, recurso STRING, entradas STRING, esperado STRING,
  observado STRING, estado STRING, intento INT64, job_id STRING, run_id STRING, registrado_en TIMESTAMP);

-- Huellas de objetos heredados antes y despues del examen (continuidad, F1)
CREATE TABLE IF NOT EXISTS `{{P}}.{{CTL}}.huella_heredada` (
  momento STRING, objeto STRING, corte STRING, filas INT64, huella STRING, run_id STRING, medido_en TIMESTAMP);

INSERT INTO `{{P}}.{{CTL}}.pred_vigente` (tarea, run_id, version_modelo, corte_entrada, seq, publicado_en)
SELECT t, NULL, NULL, NULL, 0, NULL FROM UNNEST(['M1', 'M2']) AS t
WHERE NOT EXISTS (SELECT 1 FROM `{{P}}.{{CTL}}.pred_vigente` v WHERE v.tarea = t);

-- Configuracion elegida en validacion (no se toca con la prueba)
CREATE TABLE IF NOT EXISTS `{{P}}.{{CTL}}.seleccion` (
  tarea STRING, configuracion STRING, criterio STRING, valor FLOAT64, umbral FLOAT64, run_id STRING, elegido_en TIMESTAMP);
