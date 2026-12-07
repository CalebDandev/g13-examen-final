#!/usr/bin/env bash
# FX v1.0 · Configuracion unica del examen final en Cloud Shell (proyecto de la PC3/PC4).
# Crea: APIs, datasets fx_* y fxt_*, permisos, canal de correo y politica de alertas basada en logs.
set -euo pipefail
cd "$(dirname "$0")/.."
PROYECTO=$(python3 -c "import json;print(json.load(open('config_final.json'))['proyecto'])")
LOG=$(python3 -c "import json;print(json.load(open('config_final.json'))['monitoreo']['nombre_log_alertas'])")
gcloud config set project "$PROYECTO" >/dev/null
gcloud services enable bigquery.googleapis.com logging.googleapis.com monitoring.googleapis.com storage.googleapis.com

python3 fx/run_final.py --etapas esquema --run-id FX-CONFIG
python3 fx/run_final.py --etapas esquema --run-id FX-CONFIG --entorno prueba
python3 fx/configurar_permisos_fx.py
python3 fx/configurar_permisos_fx.py --entorno prueba

# Canal de notificacion (correo leido de config_cuentas.json, no del repositorio)
CORREO=$(python3 -c "import json;print(json.load(open('config_cuentas.json')).get('correo_alertas',''))" 2>/dev/null || true)
if [ -n "$CORREO" ]; then
  CANAL=$(gcloud beta monitoring channels list --filter='displayName="G13 FX correo"' --format='value(name)' | head -1)
  if [ -z "$CANAL" ]; then
    CANAL=$(gcloud beta monitoring channels create --display-name="G13 FX correo" --type=email \
            --channel-labels=email_address="$CORREO" --format='value(name)')
  fi
  sed -e "s|__PROYECTO__|$PROYECTO|g" -e "s|__LOG__|$LOG|g" -e "s|__CANAL__|$CANAL|g" infra/politica_alerta.json > /tmp/politica_fx.json
  if ! gcloud alpha monitoring policies list --filter='displayName="G13 FX alerta de modelo"' --format='value(name)' | grep -q .; then
    gcloud alpha monitoring policies create --policy-from-file=/tmp/politica_fx.json
  fi
else
  echo "AVISO: sin correo_alertas en config_cuentas.json; la alerta quedara en Cloud Logging y en fx_control.alerta"
fi
echo "Configuracion lista."
