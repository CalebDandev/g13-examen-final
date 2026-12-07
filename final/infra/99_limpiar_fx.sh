#!/usr/bin/env bash
# FX v1.0 · Limpieza de recursos del examen final. No toca tv_* (PC3) ni pc4_* (PC4).
set -uo pipefail
cd "$(dirname "$0")/.."
P=$(python3 -c "import json;print(json.load(open('config_final.json'))['proyecto'])")
B=$(python3 -c "import json;print(json.load(open('config_final.json'))['bucket'])")
read -r -p "Se eliminaran fx_ml, fx_control, fx_bi, fxt_* y gs://$B/final/. Escriba ELIMINAR: " OK
[ "$OK" = "ELIMINAR" ] || { echo "Cancelado"; exit 1; }
for d in fx_bi fx_ml fx_control fxt_bi fxt_ml fxt_control; do bq rm -r -f -d "$P:$d"; done
gcloud storage rm -r "gs://$B/final/" || true
for n in $(gcloud alpha monitoring policies list --filter='displayName="G13 FX alerta de modelo"' --format='value(name)'); do
  gcloud alpha monitoring policies delete "$n" --quiet; done
for n in $(gcloud beta monitoring channels list --filter='displayName="G13 FX correo"' --format='value(name)'); do
  gcloud beta monitoring channels delete "$n" --quiet; done
echo "Limpieza terminada (los datasets de la PC3 y la PC4 se conservan)."
