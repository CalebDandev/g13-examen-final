#!/usr/bin/env bash
# FX v1.0 · Orden de ejecucion completo del examen final (Cloud Shell). Ver README.md.
set -euo pipefail
cd "$(dirname "$0")"
python3 fx/verificar_fuentes.py                       # 0. solo lectura: nombres de columnas y candidatos de la PC4
bash infra/10_configurar_fx.sh                        # 1. datasets, permisos, canal y politica de alertas
RUN=${RUN_ID:-FX-$(TZ=America/Lima date +%Y%m%d-%H%M)}
echo "RUN_ID=$RUN"
python3 fx/run_final.py --run-id "$RUN" --etapas todo                       # 2. flujo integral en fx_*
python3 fx/pruebas_final.py --run-id "$RUN" --pruebas F1,F2,F3,F4,F6,F8,F9  # 3. pruebas en el entorno principal
python3 fx/run_final.py --run-id "$RUN-T" --entorno prueba --etapas todo    # 4. mismo flujo en fxt_* (aislado)
python3 fx/pruebas_final.py --run-id "$RUN-T" --entorno prueba --pruebas F5,F7  # 5. fallo, recuperacion y alerta
python3 fx/run_final.py --run-id "$RUN" --etapas evidencias                 # 6. huellas DESPUES y evidencias a Cloud Storage
echo "Listo. Evidencias en gs://<bucket>/final/evidencias/$RUN/ y $RUN-T/"
