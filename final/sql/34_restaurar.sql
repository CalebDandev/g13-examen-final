-- FX v1.0 · 34_restaurar.sql · Restauracion controlada de la salida analitica
-- Vuelve el puntero de {{TAREA}} a la ultima corrida valida anterior (o a {{RUN_RESTAURAR}} si se indica).
-- Solo cambia pred_vigente del examen; los cortes descriptivos de la PC4 (pc4_control.corte_vigente) no se tocan.

DECLARE v_actual STRING DEFAULT (SELECT run_id FROM `{{P}}.{{CTL}}.pred_vigente` WHERE tarea = '{{TAREA}}');
DECLARE v_destino STRING;

SET v_destino = IF('{{RUN_RESTAURAR}}' <> '', '{{RUN_RESTAURAR}}', (
  SELECT p.run_id FROM `{{P}}.{{CTL}}.pred_publicacion` p
  JOIN `{{P}}.{{CTL}}.pred_corrida` c ON c.run_id = p.run_id AND c.tarea = p.tarea
  WHERE p.tarea = '{{TAREA}}' AND p.run_id <> IFNULL(v_actual, '') AND c.estado IN ('REEMPLAZADA', 'PUBLICADA', 'RESTAURADA')
  ORDER BY p.seq DESC LIMIT 1));

IF v_destino IS NULL THEN
  RAISE USING MESSAGE = 'No hay una corrida valida anterior para restaurar';
END IF;

BEGIN TRANSACTION;
UPDATE `{{P}}.{{CTL}}.pred_vigente`
SET run_id = v_destino, seq = seq + 1, publicado_en = CURRENT_TIMESTAMP(),
    version_modelo = (SELECT ANY_VALUE(version_modelo) FROM `{{P}}.{{CTL}}.pred_corrida` WHERE run_id = v_destino AND tarea = '{{TAREA}}'),
    corte_entrada = (SELECT ANY_VALUE(corte_entrada) FROM `{{P}}.{{CTL}}.pred_corrida` WHERE run_id = v_destino AND tarea = '{{TAREA}}')
WHERE tarea = '{{TAREA}}' AND IFNULL(run_id, '') = IFNULL(v_actual, '');
INSERT INTO `{{P}}.{{CTL}}.pred_publicacion`
SELECT '{{TAREA}}', seq, run_id, v_actual, 'RESTAURAR', '{{MOTIVO}}', @@script.job_id, publicado_en
FROM `{{P}}.{{CTL}}.pred_vigente` WHERE tarea = '{{TAREA}}';
UPDATE `{{P}}.{{CTL}}.pred_corrida` SET estado = 'RETIRADA', causa = CONCAT(IFNULL(causa, ''), ' | retirada: {{MOTIVO}}'), actualizado_en = CURRENT_TIMESTAMP()
WHERE tarea = '{{TAREA}}' AND run_id = v_actual;
UPDATE `{{P}}.{{CTL}}.pred_corrida` SET estado = 'RESTAURADA', actualizado_en = CURRENT_TIMESTAMP()
WHERE tarea = '{{TAREA}}' AND run_id = v_destino;
COMMIT TRANSACTION;

SELECT tarea, run_id AS visible, seq, publicado_en FROM `{{P}}.{{CTL}}.pred_vigente` WHERE tarea = '{{TAREA}}';
