"""FX v1.0 - utilidades comunes del examen final G13 (SI807-U).

Todo se ejecuta en Google Cloud: este modulo solo arma el SQL versionado del repositorio y lo envia a
BigQuery desde Cloud Shell. Cada job lleva etiquetas (proyecto, run_id, etapa, tarea, entorno) para
poder enlazar las etapas remotas con un mismo identificador (prueba F9).
"""
from __future__ import annotations

import csv
import datetime as dt
import hashlib
import json
import os
import re
import subprocess
from pathlib import Path
from typing import Any

from google.cloud import bigquery

RAIZ = Path(__file__).resolve().parents[1]
SQL_DIR = RAIZ / "sql"
RES_DIR = RAIZ / "resultados"
PATRON = re.compile(r"\{\{([A-Z0-9_]+)\}\}")
TZ_LIMA = dt.timezone(dt.timedelta(hours=-5))


def cargar_config(ruta: str | Path = RAIZ / "config_final.json") -> dict:
    with open(ruta, encoding="utf-8") as f:
        cfg = json.load(f)
    extra = RAIZ / "config_cuentas.json"  # correos y canales: fuera del repositorio (.gitignore)
    cfg["cuentas"] = json.load(open(extra, encoding="utf-8")) if extra.exists() else {}
    return cfg


def huella_json(obj: Any) -> str:
    return hashlib.sha256(json.dumps(obj, sort_keys=True, ensure_ascii=False).encode()).hexdigest()


def nuevo_run_id() -> str:
    return "FX-" + dt.datetime.now(TZ_LIMA).strftime("%Y%m%d-%H%M")


def etiqueta(valor: str) -> str:
    """Valor valido para etiquetas de BigQuery: minusculas, digitos, '-' y '_' (max. 63)."""
    return re.sub(r"[^a-z0-9_-]", "-", valor.lower())[:63]


class Contexto:
    """Variables de plantilla y cliente BigQuery para un entorno (principal o prueba) y un run_id."""

    def __init__(self, cfg: dict, run_id: str, entorno: str = "principal", intento: int = 1):
        self.cfg, self.run_id, self.entorno, self.intento = cfg, run_id, entorno, intento
        self.cli = bigquery.Client(project=cfg["proyecto"], location=cfg["region"])
        ds = cfg["entornos"][entorno]
        f4 = cfg["fuentes_pc4"]
        m1, m2, mon = cfg["m1"], cfg["m2"], cfg["monitoreo"]
        socios = cfg["publicacion"]["socios_esperados"]
        self.vars: dict[str, str] = {
            "P": cfg["proyecto"], "REGION": cfg["region"], "BUCKET": cfg["bucket"], "PREF": cfg["prefijo_gcs"],
            "ETQ": cfg["etiqueta_proyecto"], "ML": ds["ml"], "CTL": ds["control"], "BI": ds["bi"],
            "PC4_CUR": f4["curated"], "PC4_CTL": f4["control"], "PC4_BI": f4["bi"], "PC4_ML": f4["ml"],
            "PC4_DATASET": f4["vista_dataset"], "PC4_VISTA_KPI": f4["vista_kpi"], "ACCESO": f4["tabla_acceso"],
            "RUN_ID": run_id, "RUN_LBL": etiqueta(run_id), "INTENTO": str(intento), "TZ": cfg["zona_horaria"],
            "SOCIOS_ARRAY": "[" + ", ".join(f"'{s}'" for s in socios) + "]",
            "M1_INICIO": m1["inicio_serie"], "M1_H": str(m1["horizonte_dias"]), "M1_H_PROD": str(m1["horizonte_produccion_dias"]),
            "M1_CORTE_VAL": m1["corte_validacion"], "M1_CORTE_REAL_VAL": m1["corte_real_validacion"],
            "M1_CORTE_PRUEBA": m1["corte_prueba"], "M1_CORTE_REAL_PRUEBA": m1["corte_real_prueba"],
            "M1_CORTE_PROD": m1["corte_produccion"],
            "M1_CFG_A": m1["configuraciones"]["A"], "M1_CFG_B": m1["configuraciones"]["B"],
            "M1_VERSION": "m1-arima-v1", "M1_VER_LBL": "m1-arima-v1", "M1_MODELO_PROD": "m1_arima_v1",
            "M1_CONJ_VER": "m1_serie_v1",
            "M2_INST_TRAIN": m2["instante_entrenamiento"], "M2_INST_VALTEST": m2["instante_validacion_prueba"],
            "M2_INST_INF": m2["instante_inferencia"], "M2_FRAC_VAL": str(m2["fraccion_validacion"]),
            "M2_CAP": str(m2["capacidad_seguimiento"]), "M2_CAP_PCT": str(round(100 * m2["capacidad_seguimiento"])),
            "M2_CFG_A": m2["configuraciones"]["A"], "M2_CFG_B": m2["configuraciones"]["B"],
            "M2_VERSION": "m2-logreg-v1", "M2_VER_LBL": "m2-logreg-v1", "M2_MODELO_PROD": "m2_logreg_v1",
            "M2_CONJ_VER": "m2_conjunto_v1",
            "COB_M1": str(cfg["publicacion"]["cobertura_minima_m1"]), "COB_M2": str(cfg["publicacion"]["cobertura_minima_m2"]),
            "FRESCURA_MAX": str(mon["frescura_max_dias"]), "COB_MIN": str(mon["cobertura_min"]),
            "PSI_MAX": str(mon["psi_max"]), "RESPONSABLE": mon["responsable"],
            "HUELLA_PROTOCOLO_M1": huella_json(cfg["protocolo"]["M1"]),
            "HUELLA_PROTOCOLO_M2": huella_json(cfg["protocolo"]["M2"]),
            "CORTE_OLAP": "C2", "SOCIO_OLAP": "SOC04",
            "TAREA": "", "NOTA_HUELLA": "", "BASE_ESPERADA": "", "RUN_RESTAURAR": "", "MOTIVO": "",
        }
        self.vars.update({k: v for k, v in cfg["mapeo_columnas"].items() if not k.startswith("_")})

    # ------------------------------------------------------------------ plantillas
    def render(self, sql: str, **extra: str) -> str:
        v = {**self.vars, **{k: str(x) for k, x in extra.items()}}
        faltan = sorted({m for m in PATRON.findall(sql) if m not in v})
        if faltan:
            raise KeyError(f"Variables sin valor en la plantilla: {faltan}")
        return PATRON.sub(lambda m: v[m.group(1)], sql)

    def tabla(self, zona: str, nombre: str) -> str:
        return f"`{self.vars['P']}.{self.vars[zona]}.{nombre}`"

    # ------------------------------------------------------------------ ejecucion
    def ejecutar(self, sql: str, etapa: str, tarea: str = "", archivo: str = "", registrar: bool = True, **extra: str):
        """Envia un script a BigQuery con etiquetas; devuelve (job, filas_del_ultimo_select)."""
        texto = self.render(sql, **extra)
        etiquetas = {"proyecto": self.cfg["etiqueta_proyecto"], "run_id": self.vars["RUN_LBL"],
                     "etapa": etiqueta(etapa), "entorno": self.entorno}
        if tarea:
            etiquetas["tarea"] = etiqueta(tarea)
        inicio = dt.datetime.now(dt.timezone.utc)
        job = self.cli.query(texto, job_config=bigquery.QueryJobConfig(labels=etiquetas))
        estado, detalle, filas = "OK", "", []
        try:
            res = job.result()
            filas = [dict(r.items()) for r in res]
        except Exception as e:  # se registra el primer fallo y se relanza
            estado, detalle = "ERROR", str(e)[:900]
        if registrar:
            self._log(etapa, tarea, archivo, job, estado, detalle, inicio)
        print(f"[{self.run_id}] {etapa:<22} {tarea:<3} {estado:<5} job={job.job_id} {archivo}")
        if estado == "ERROR":
            raise RuntimeError(f"{etapa} ({archivo}) fallo: {detalle}")
        return job, filas

    def ejecutar_archivo(self, nombre: str, etapa: str, tarea: str = "", **extra: str):
        return self.ejecutar((SQL_DIR / nombre).read_text(encoding="utf-8"), etapa, tarea, nombre, **extra)

    def consulta(self, sql: str, **extra: str) -> list[dict]:
        job = self.cli.query(self.render(sql, **extra), job_config=bigquery.QueryJobConfig(
            labels={"proyecto": self.cfg["etiqueta_proyecto"], "run_id": self.vars["RUN_LBL"], "etapa": "consulta",
                    "entorno": self.entorno}))
        return [dict(r.items()) for r in job.result()]

    def _log(self, etapa, tarea, archivo, job, estado, detalle, inicio):
        sql = f"""INSERT INTO {self.tabla('CTL', 'corrida_log')}
                  VALUES (@run, @intento, @etapa, @tarea, @archivo, @job, @estado, @detalle, @bytes,
                          @inicio, CURRENT_TIMESTAMP(), SESSION_USER(), @entorno)"""
        p = [bigquery.ScalarQueryParameter("run", "STRING", self.run_id),
             bigquery.ScalarQueryParameter("intento", "INT64", self.intento),
             bigquery.ScalarQueryParameter("etapa", "STRING", etapa),
             bigquery.ScalarQueryParameter("tarea", "STRING", tarea),
             bigquery.ScalarQueryParameter("archivo", "STRING", archivo),
             bigquery.ScalarQueryParameter("job", "STRING", job.job_id),
             bigquery.ScalarQueryParameter("estado", "STRING", estado),
             bigquery.ScalarQueryParameter("detalle", "STRING", detalle),
             bigquery.ScalarQueryParameter("bytes", "INT64", job.total_bytes_billed or 0),
             bigquery.ScalarQueryParameter("inicio", "TIMESTAMP", inicio),
             bigquery.ScalarQueryParameter("entorno", "STRING", self.entorno)]
        try:
            self.cli.query(sql, job_config=bigquery.QueryJobConfig(query_parameters=p)).result()
        except Exception as e:  # el esquema aun no existe en la primera etapa
            print(f"   (aviso) no se pudo registrar en corrida_log: {str(e)[:120]}")

    # ------------------------------------------------------------------ evidencias
    def guardar_csv(self, nombre: str, filas: list[dict]) -> Path:
        carpeta = RES_DIR / self.run_id
        carpeta.mkdir(parents=True, exist_ok=True)
        ruta = carpeta / nombre
        if filas:
            with open(ruta, "w", newline="", encoding="utf-8") as f:
                w = csv.DictWriter(f, fieldnames=list(dict.fromkeys(k for r in filas for k in r)))
                w.writeheader()
                w.writerows([{k: ("" if v is None else v) for k, v in r.items()} for r in filas])
        else:
            ruta.write_text("sin filas\n", encoding="utf-8")
        return ruta

    def subir_evidencias(self) -> str:
        destino = f"gs://{self.cfg['bucket']}/{self.cfg['prefijo_gcs']}/evidencias/{self.run_id}/"
        subprocess.run(["gcloud", "storage", "cp", "-r", str(RES_DIR / self.run_id) + "/*", destino], check=False)
        return destino

    def alerta_cloud_logging(self, alerta: dict) -> None:
        """Escribe la alerta en Cloud Logging (severidad ERROR); la politica de alertas de Cloud Monitoring
        creada por infra/10_configurar_fx.sh la convierte en incidente y notificacion."""
        payload = {"tipo": "g13_fx_alerta", "run_id": self.run_id, "entorno": self.entorno,
                   **{k: (str(v) if v is not None else None) for k, v in alerta.items()}}
        subprocess.run(["gcloud", "logging", "write", self.cfg["monitoreo"]["nombre_log_alertas"],
                        json.dumps(payload, ensure_ascii=False), "--payload-type=json", "--severity=ERROR",
                        f"--project={self.cfg['proyecto']}"], check=False)
