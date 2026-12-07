#!/usr/bin/env bash
# FX v1.0 · Prueba de accesos con una cuenta REAL (ejecutar autenticado como la cuenta a probar).
# Perfil supervisor -> 4 socios; perfil restringido SOC01 -> solo SOC01; sin derecho -> 0 filas.
set -euo pipefail
cd "$(dirname "$0")/.."
P=$(python3 -c "import json;print(json.load(open('config_final.json'))['proyecto'])")
q() { bq query --use_legacy_sql=false --format=pretty --label=proyecto:g13-final --label=etapa:prueba-accesos "$1"; }
echo "Cuenta activa: (oculta en la evidencia)"; gcloud auth list --filter=status:ACTIVE --format='value(account)' | sed 's/^.*@/***@/'
q "SELECT socio_id, COUNT(*) AS lineas_m2, SUM(marcada_riesgo) AS en_riesgo FROM \`$P.fx_bi.v_m2_pendientes\` GROUP BY socio_id ORDER BY socio_id"
q "SELECT COUNT(*) AS filas_total_m2 FROM \`$P.fx_bi.v_m2_pendientes\`"
q "SELECT socio_id, ROUND(SUM(lineas),1) AS lineas_estimadas FROM \`$P.fx_bi.v_m1_serie\` WHERE tipo_valor LIKE 'ESTIMADO%' GROUP BY socio_id"
q "SELECT COUNT(*) AS pide_soc03 FROM \`$P.fx_bi.v_m2_pendientes\` WHERE socio_id = 'SOC03'"
q "SELECT COUNT(*) AS alertas_visibles FROM \`$P.fx_bi.v_alertas\`"
echo "Intento de leer la tabla base (debe fallar con Access Denied):"
q "SELECT COUNT(*) FROM \`$P.fx_ml.pred_salida\`" || echo "DENEGADO (esperado)"
