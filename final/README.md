# G13 · Examen final SI807-U · BI y analítica predictiva en la nube (Claro televentas)

Continuación directa de la PC3 (`tv_*`) y la PC4 (`pc4_*`) en el mismo proyecto de Google Cloud. El examen
agrega dos modelos (M1 pronóstico, M2 clasificación), su publicación controlada en el tablero, monitoreo y
pruebas F1–F9. **No modifica ningún objeto de la PC3 ni de la PC4**: solo los lee (la prueba F1 lo verifica
con huellas antes/después).

## Servicios

| Servicio | Recurso | Uso |
|---|---|---|
| BigQuery (southamerica-west1) | `fx_ml`, `fx_control`, `fx_bi` | Conjuntos, modelos BigQuery ML, salidas, control, vistas del tablero |
| BigQuery (entorno aislado) | `fxt_ml`, `fxt_control`, `fxt_bi` | Mismo flujo para pruebas con fallos (F5, F7) |
| BigQuery ML | `m1_arima_v1` (ARIMA_PLUS), `m2_logreg_v1` (LOGISTIC_REG) | Entrenamiento, evaluación e inferencia en la nube |
| Cloud Storage | `gs://<bucket>/final/modelos/`, `final/evidencias/<run_id>/` | Artefactos versionados y evidencias |
| Cloud Logging + Cloud Monitoring | log `g13-fx-alertas`, política "G13 FX alerta de modelo" | Alerta verificable con notificación por correo |
| Looker Studio | tablero de la PC4 + página **Predicciones** | Consumo con credenciales del lector |
| Cloud Shell | `fx/run_final.py`, `fx/pruebas_final.py` | Orquestación parametrizada (cada job lleva la etiqueta `run_id`) |

## Permisos (compatibles con la PC4)

- Cuenta ejecutora: la misma de la PC4 (BigQuery Admin del proyecto, derecho `'*'` en `pc4_control.acceso_segmento`).
- Cuentas BI: `bigquery.jobUser` en el proyecto (ya otorgado en la PC4) y `READER` **solo** en `fx_bi`.
- `fx_bi` es dataset autorizado sobre `fx_ml`, `fx_control` y `pc4_control`; `fx_ml` sobre `pc4_curated`, `pc4_ml` y `fx_control`.
- Todas las vistas de `fx_bi` filtran con `SESSION_USER()` contra `pc4_control.acceso_segmento` (misma regla de la PC4).
- `config_cuentas.json` (correos) está excluido del repositorio. Usar `config_cuentas.ejemplo.json` como plantilla.

## Dependencias

Cloud Shell trae `python3`, `bq`, `gcloud` y `google-cloud-bigquery`. Si faltara: `pip install --user google-cloud-bigquery`.

## Parámetros (`config_final.json`)

- `proyecto`, `region`, `bucket`, `entornos`: recursos.
- `cortes`: mapa corte ↔ candidato ↔ fecha de conocimiento (TV-C0..TV-C2 de la PC3; C0..C2 de la PC4).
- `mapeo_columnas`: **único punto** que depende de los nombres de columnas de la PC4 (verificar con el paso 0).
- `m1`, `m2`: unidad, horizonte, particiones temporales, configuraciones candidatas.
- `protocolo`: métrica principal, criterio de aceptación, segmento crítico y decisión (se registra con huella **antes** de abrir la prueba).
- `monitoreo`: umbrales de frescura, cobertura y PSI; responsable.

## Orden de ejecución

```bash
cd ~/g13/final
cp config_cuentas.ejemplo.json config_cuentas.json   # completar correos (no se versiona)
python3 fx/verificar_fuentes.py                      # 0. solo lectura: debe terminar en "LISTO PARA EJECUTAR"
bash ejecutar_final.sh                               # 1-6: configuración, flujo, pruebas, entorno aislado, evidencias
```

`ejecutar_final.sh` ejecuta, en orden:

1. `infra/10_configurar_fx.sh`: datasets, permisos, canal de correo y política de alertas.
2. `fx/run_final.py --etapas todo`: esquema → fuentes → KPI → datos → protocolo → validación → prueba → producción → artefactos → inferir → validar → publicar → vistas → monitoreo → evidencias.
3. `fx/pruebas_final.py --pruebas F1,F2,F3,F4,F6,F8,F9` (entorno principal).
4. `fx/run_final.py --entorno prueba --etapas todo` (mismo flujo en `fxt_*`).
5. `fx/pruebas_final.py --entorno prueba --pruebas F5,F7` (salida inválida, deriva controlada, alerta y restauración).
6. `fx/run_final.py --etapas evidencias` (huellas DESPUÉS y CSV a Cloud Storage).

Reintento de una etapa con el mismo identificador: `python3 fx/run_final.py --run-id <RUN> --etapas inferir,validar,publicar --intento 2`.
Restauración controlada: `sql/34_restaurar.sql` (la ejecuta F5 en `fxt_*`; en producción se lanza con `TAREA`, `MOTIVO` y opcionalmente `RUN_RESTAURAR`).

## Estructura

```
config_final.json            parámetros, protocolo y umbrales
sql/00..70_*.sql             consultas versionadas (cabecera "FX v1.0"), en orden de ejecución
fx/comun.py                  plantillas, ejecución con etiquetas, bitácora, evidencias, Cloud Logging
fx/run_final.py              flujo integral parametrizado (run_id, intento, entorno)
fx/pruebas_final.py          F1..F9 con entradas, esperado, observado, job y bitácora
fx/calculo_independiente_final.py   KPI-01/KPI-02 desde registros (F1)
fx/verificar_fuentes.py      paso 0, solo lectura
fx/configurar_permisos_fx.py datasets autorizados y lectores BI
infra/                       configuración, política de alerta, prueba de accesos y limpieza
contratos/                   contratos de entrada y salida (JSON)
docs/                        matrices B1–B7, guía del tablero, plantilla del revisor y guion de defensa
resultados/<run_id>/         CSV generados por la corrida (también en gs://<bucket>/final/evidencias/)
```

## Datos

Datos sintéticos de la PC3/PC4 (semilla 2026); ninguna cifra describe la operación real de Claro Perú. Las
pruebas controladas (salida defectuosa, deriva) se generan en BigQuery dentro de `fxt_*`.

## Limpieza

`bash infra/99_limpiar_fx.sh` elimina `fx_*`, `fxt_*`, `gs://<bucket>/final/`, la política y el canal. No toca `tv_*` ni `pc4_*`.
Costo esperado: consultas y modelos sobre menos de 100 MB en total (dentro de la capa gratuita de BigQuery y BigQuery ML).
