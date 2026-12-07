-- FX v1.0 · 33_publicar.sql · Punto unico de publicacion (mismo patron que corte_vigente de la PC4)
-- UPDATE condicional del puntero pred_vigente: solo publica si el puntero sigue en la base esperada
-- ({{BASE_ESPERADA}}, leida antes de validar) y la corrida esta LISTA. Registro duradero en la misma transaccion.
-- Nunca toca pc4_control.corte_vigente: los cortes descriptivos de BI no cambian.

BEGIN TRANSACTION;

UPDATE `{{P}}.{{CTL}}.pred_vigente`
SET run_id = '{{RUN_ID}}', version_modelo = (SELECT ANY_VALUE(version_modelo) FROM `{{P}}.{{CTL}}.pred_corrida` WHERE run_id = '{{RUN_ID}}' AND tarea = '{{TAREA}}'),
    corte_entrada = (SELECT ANY_VALUE(corte_entrada) FROM `{{P}}.{{CTL}}.pred_corrida` WHERE run_id = '{{RUN_ID}}' AND tarea = '{{TAREA}}'),
    seq = seq + 1, publicado_en = CURRENT_TIMESTAMP()
WHERE tarea = '{{TAREA}}'
  AND IFNULL(run_id, '') = '{{BASE_ESPERADA}}'
  AND EXISTS (SELECT 1 FROM `{{P}}.{{CTL}}.pred_corrida` WHERE run_id = '{{RUN_ID}}' AND tarea = '{{TAREA}}' AND estado = 'LISTA');

IF @@row_count = 1 THEN
  INSERT INTO `{{P}}.{{CTL}}.pred_publicacion`
  SELECT '{{TAREA}}', seq, run_id, NULLIF('{{BASE_ESPERADA}}', ''), 'PUBLICAR', 'Validaciones aprobadas; base esperada vigente',
         @@script.job_id, publicado_en
  FROM `{{P}}.{{CTL}}.pred_vigente` WHERE tarea = '{{TAREA}}';
  UPDATE `{{P}}.{{CTL}}.pred_corrida` SET estado = 'REEMPLAZADA', actualizado_en = CURRENT_TIMESTAMP()
  WHERE tarea = '{{TAREA}}' AND run_id = '{{BASE_ESPERADA}}' AND estado IN ('PUBLICADA', 'RESTAURADA');
  UPDATE `{{P}}.{{CTL}}.pred_corrida` SET estado = 'PUBLICADA', causa = CONCAT(IFNULL(causa, ''), ' | publicada'), actualizado_en = CURRENT_TIMESTAMP()
  WHERE run_id = '{{RUN_ID}}' AND tarea = '{{TAREA}}';
  COMMIT TRANSACTION;
ELSE
  ROLLBACK TRANSACTION;
  UPDATE `{{P}}.{{CTL}}.pred_corrida`
  SET causa = CONCAT(IFNULL(causa, ''), ' | publicacion rechazada: base obsoleta o corrida no LISTA (0 filas)'), actualizado_en = CURRENT_TIMESTAMP()
  WHERE run_id = '{{RUN_ID}}' AND tarea = '{{TAREA}}';
END IF;

SELECT v.tarea, v.run_id AS visible, v.seq, c.estado AS estado_corrida_solicitada, c.causa
FROM `{{P}}.{{CTL}}.pred_vigente` v
LEFT JOIN `{{P}}.{{CTL}}.pred_corrida` c ON c.run_id = '{{RUN_ID}}' AND c.tarea = v.tarea
WHERE v.tarea = '{{TAREA}}';
