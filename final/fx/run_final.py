#!/usr/bin/env python3
"""FX v1.0 - flujo parametrizado del examen final (preparacion, entrenamiento, inferencia, validacion,
publicacion, monitoreo). Un unico run_id enlaza todos los jobs remotos (etiqueta run_id en BigQuery).

Uso (Cloud Shell):
  python3 fx/run_final.py --etapas todo                       # corrida completa en el entorno principal
  python3 fx/run_final.py --etapas inferir,validar,publicar --run-id FX-20261214-1030 --intento 2   # reintento
  python3 fx/run_final.py --entorno prueba --etapas todo      # mismo flujo en fxt_* (entorno aislado de fallos)

Etapas: esquema, fuentes, kpi, datos, protocolo, validacion, prueba, produccion, artefactos,
        inferir, validar, publicar, vistas, monitoreo, evidencias   (todo = todas en ese orden)
"""
from __future__ import annotations

import argparse
import json

from comun import Contexto, cargar_config, huella_json, nuevo_run_id

ORDEN = ["esquema", "fuentes", "kpi", "datos", "protocolo", "validacion", "prueba", "produccion",
         "artefactos", "inferir", "validar", "publicar", "vistas", "monitoreo", "evidencias"]


def cargar_mapa_corte(cx: Contexto) -> None:
    filas = ",\n".join(
        f"('{c['corte']}', '{c['cand_id']}', DATETIME '{c['conocido_desde']}', DATE '{c['fecha_corte_negocio']}', "
        f"{str(c['instante_prediccion']).upper()})" for c in cx.cfg["cortes"])
    cx.ejecutar(f"""
        DELETE FROM `{{{{P}}}}.{{{{CTL}}}}.mapa_corte` WHERE TRUE;
        INSERT INTO `{{{{P}}}}.{{{{CTL}}}}.mapa_corte` VALUES {filas};""", "esquema", archivo="config_final.json:cortes")


def huellas_heredadas(cx: Contexto, momento: str) -> None:
    """Huella de los objetos heredados de la PC4 (F1: conservar la salida historica de referencia)."""
    cx.ejecutar("""
      INSERT INTO `{{P}}.{{CTL}}.huella_heredada`
      SELECT '""" + momento + """', 'pc4_bi.{{PC4_VISTA_KPI}}', 'TODOS', COUNT(*),
             TO_HEX(SHA256(STRING_AGG(TO_JSON_STRING(k), '|' ORDER BY TO_JSON_STRING(k)))), '{{RUN_ID}}', CURRENT_TIMESTAMP()
      FROM `{{P}}.{{PC4_BI}}.{{PC4_VISTA_KPI}}` k
      UNION ALL
      SELECT '""" + momento + """', 'pc4_control.corte_vigente', ANY_VALUE(CAST(corte AS STRING)), COUNT(*),
             TO_HEX(SHA256(STRING_AGG(TO_JSON_STRING(c), '|'))), '{{RUN_ID}}', CURRENT_TIMESTAMP()
      FROM `{{P}}.{{PC4_CTL}}.corte_vigente` c
      UNION ALL
      SELECT '""" + momento + """', CONCAT('pc4_curated.fact_venta_linea@', {{VL_CAND}}), {{VL_CAND}}, COUNT(*),
             TO_HEX(SHA256(STRING_AGG(CONCAT(CAST({{VL_ID_VENTA}} AS STRING), '|', CAST({{VL_ID_ITEM}} AS STRING)), ',' ORDER BY CAST({{VL_ID_VENTA}} AS STRING), CAST({{VL_ID_ITEM}} AS STRING)))),
             '{{RUN_ID}}', CURRENT_TIMESTAMP()
      FROM `{{P}}.{{PC4_CUR}}.fact_venta_linea` GROUP BY {{VL_CAND}};""", "continuidad", archivo=f"huella_heredada:{momento}")


def seleccion(cx: Contexto, tarea: str) -> dict:
    filas = cx.consulta("""SELECT configuracion, valor, umbral FROM `{{P}}.{{CTL}}.seleccion`
                           WHERE tarea = '""" + tarea + """' ORDER BY elegido_en DESC LIMIT 1""")
    if not filas:
        raise RuntimeError(f"No hay configuracion elegida para {tarea}: ejecute antes la etapa 'validacion'")
    return filas[0]


def variables_eleccion(cx: Contexto) -> dict:
    s1, s2 = seleccion(cx, "M1"), seleccion(cx, "M2")
    return {
        "M1_CFG_ELEGIDA_ID": s1["configuracion"], "M1_CFG_ELEGIDA": cx.cfg["m1"]["configuraciones"][s1["configuracion"]],
        "M2_CFG_ELEGIDA_ID": s2["configuracion"], "M2_CFG_ELEGIDA": cx.cfg["m2"]["configuraciones"][s2["configuracion"]],
        "M2_MODELO_VAL_ELEGIDO": f"m2_logreg_val_{s2['configuracion']}", "M2_UMBRAL": f"{s2['umbral']:.6f}",
    }


def registrar_protocolo(cx: Contexto) -> None:
    for t in ("M1", "M2"):
        cont = cx.cfg["protocolo"][t]
        h = huella_json(cont)
        texto = json.dumps(json.dumps(cont, ensure_ascii=False))  # literal de cadena valido en GoogleSQL
        sql = (f"INSERT INTO `{{{{P}}}}.{{{{CTL}}}}.protocolo`\n"
               f"SELECT '{t}', '{h}', PARSE_JSON({texto}), CURRENT_TIMESTAMP(), '{{{{RUN_ID}}}}'\n"
               f"FROM UNNEST([1]) WHERE NOT EXISTS (SELECT 1 FROM `{{{{P}}}}.{{{{CTL}}}}.protocolo` WHERE tarea = '{t}' AND huella = '{h}')")
        cx.ejecutar(sql, "protocolo", t, "config_final.json:protocolo")


def decidir_uso(cx: Contexto) -> dict:
    """Aplica los criterios de aceptacion declarados en el protocolo a las metricas de la prueba reservada."""
    ev = cx.consulta("""SELECT tarea, modelo, segmento, horizonte, metrica, valor FROM `{{P}}.{{CTL}}.evaluacion`
                        WHERE run_id = '{{RUN_ID}}' AND ventana LIKE 'PRUEBA%'""")
    g = {(r["tarea"], r["modelo"], r["segmento"], r["horizonte"], r["metrica"]): r["valor"] for r in ev}
    crit = cx.cfg["m1"]["segmento_critico"]
    m1, r1 = g.get(("M1", "M1", "TOTAL", "1-31", "MAE")), g.get(("M1", "R1_ESTACIONAL", "TOTAL", "1-31", "MAE"))
    m1c, r1c = g.get(("M1", "M1", crit, "1-31", "MAE")), g.get(("M1", "R1_ESTACIONAL", crit, "1-31", "MAE"))
    ok1 = None not in (m1, r1, m1c, r1c) and m1 <= 0.95 * r1 and m1c <= 1.05 * r1c
    p2 = g.get(("M2", "M2", "TOTAL", "30 dias", "PRECISION_CAPACIDAD"))
    pr = g.get(("M2", "REGLA", "TOTAL", "30 dias", "PRECISION_CAPACIDAD"))
    prev = g.get(("M2", "PREVALENCIA", "TOTAL", "30 dias", "PREVALENCIA"))
    ok2 = None not in (p2, pr, prev) and p2 >= pr + 0.05 and p2 >= prev + 0.10
    res = {"M1": {"MAE_M1": m1, "MAE_R1": r1, f"MAE_M1_{crit}": m1c, f"MAE_R1_{crit}": r1c, "acepta": ok1},
           "M2": {"PREC_M2": p2, "PREC_REGLA": pr, "PREVALENCIA": prev, "acepta": ok2}}
    print(json.dumps(res, indent=2, default=str))
    cx.guardar_csv("decision_uso_modelos.csv", [{"tarea": t, **{k: v for k, v in d.items()}} for t, d in res.items()])
    return {"M1": "ACEPTADO" if ok1 else "EXPERIMENTAL", "M2": "ACEPTADO" if ok2 else "EXPERIMENTAL"}


def registrar_modelos(cx: Contexto, uso: dict, jobs: dict) -> None:
    ev = variables_eleccion(cx)
    filas = [
        ("M1", "m1_arima_val_A", "m1-val-A", "VALIDACION", cx.cfg["m1"]["configuraciones"]["A"], "m1_serie_v1:VALIDACION", "NO_APLICA"),
        ("M1", "m1_arima_val_B", "m1-val-B", "VALIDACION", cx.cfg["m1"]["configuraciones"]["B"], "m1_serie_v1:VALIDACION", "NO_APLICA"),
        ("M1", "m1_arima_prueba", "m1-prueba", "PRUEBA", ev["M1_CFG_ELEGIDA"], "m1_serie_v1:PRUEBA", "NO_APLICA"),
        ("M1", "m1_arima_v1", "m1-arima-v1", "PRODUCCION", ev["M1_CFG_ELEGIDA"], "m1_serie_v1:PRODUCCION", uso["M1"]),
        ("M2", "m2_logreg_val_A", "m2-val-A", "VALIDACION", cx.cfg["m2"]["configuraciones"]["A"], "m2_conjunto_v1:ENTRENAMIENTO", "NO_APLICA"),
        ("M2", "m2_logreg_val_B", "m2-val-B", "VALIDACION", cx.cfg["m2"]["configuraciones"]["B"], "m2_conjunto_v1:ENTRENAMIENTO", "NO_APLICA"),
        ("M2", "m2_logreg_v1", "m2-logreg-v1", "PRODUCCION", ev["M2_CFG_ELEGIDA"], "m2_conjunto_v1:ENT+VAL+PRUEBA", uso["M2"]),
    ]
    gcs = f"gs://{cx.cfg['bucket']}/{cx.cfg['prefijo_gcs']}/modelos/"
    valores = ",\n".join(
        f"('{t}', '{m}', '{v}', '{rol}', {json.dumps(c)}, '{cv}', NULL, 'BigQuery ML ({cx.cfg['region']})', "
        f"'{jobs.get(t + rol, '')}', '{gcs}{t.lower()}/{v}/', '{u}', '{{{{RUN_ID}}}}', CURRENT_TIMESTAMP())"
        for t, m, v, rol, c, cv, u in filas)
    cx.ejecutar("DELETE FROM `{{P}}.{{CTL}}.modelo_registro` WHERE run_id = '{{RUN_ID}}';\n"
                f"INSERT INTO `{{{{P}}}}.{{{{CTL}}}}.modelo_registro` VALUES {valores};", "registro_modelos")


def publicar(cx: Contexto, tarea: str) -> None:
    base = cx.consulta(f"SELECT IFNULL(run_id, '') AS r FROM `{{{{P}}}}.{{{{CTL}}}}.pred_vigente` WHERE tarea = '{tarea}'")[0]["r"]
    ev = variables_eleccion(cx)
    _, val = cx.ejecutar_archivo("32_validar.sql", "validar", tarea, TAREA=tarea, **ev)
    print("   validacion:", val)
    _, pub = cx.ejecutar_archivo("33_publicar.sql", "publicar", tarea, TAREA=tarea, BASE_ESPERADA=base, **ev)
    print("   publicacion:", pub)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--etapas", default="todo")
    ap.add_argument("--run-id", default=None)
    ap.add_argument("--intento", type=int, default=1)
    ap.add_argument("--entorno", default="principal", choices=["principal", "prueba"])
    a = ap.parse_args()
    etapas = ORDEN if a.etapas == "todo" else [e.strip() for e in a.etapas.split(",")]
    cfg = cargar_config()
    cx = Contexto(cfg, a.run_id or nuevo_run_id(), a.entorno, a.intento)
    print(f"run_id={cx.run_id} entorno={a.entorno} intento={a.intento} etapas={etapas}")
    jobs: dict[str, str] = {}

    if "esquema" in etapas:
        cx.ejecutar_archivo("00_esquema.sql", "esquema")
        cargar_mapa_corte(cx)
        huellas_heredadas(cx, "ANTES")
    if "fuentes" in etapas:
        cx.ejecutar_archivo("01_fuentes_adaptadas.sql", "fuentes")
    if "kpi" in etapas:
        cx.ejecutar_archivo("15_kpi_reproduccion.sql", "kpi")
    if "datos" in etapas:
        cx.ejecutar_archivo("10_datos_m1.sql", "datos", "M1")
        cx.ejecutar_archivo("20_datos_m2.sql", "datos", "M2")
    if "protocolo" in etapas:
        registrar_protocolo(cx)
    if "validacion" in etapas:
        j, _ = cx.ejecutar_archivo("11_m1_validacion.sql", "entrenar_validacion", "M1"); jobs["M1VALIDACION"] = j.job_id
        j, _ = cx.ejecutar_archivo("21_m2_validacion.sql", "entrenar_validacion", "M2"); jobs["M2VALIDACION"] = j.job_id
    if "prueba" in etapas:
        ev = variables_eleccion(cx)
        j, _ = cx.ejecutar_archivo("12_m1_prueba.sql", "evaluar_prueba", "M1", **ev); jobs["M1PRUEBA"] = j.job_id
        j, _ = cx.ejecutar_archivo("22_m2_prueba.sql", "evaluar_prueba", "M2", **ev); jobs["M2PRUEBA"] = j.job_id
    if "produccion" in etapas:
        ev = variables_eleccion(cx)
        j, _ = cx.ejecutar_archivo("13_m1_produccion.sql", "entrenar_produccion", "M1", **ev); jobs["M1PRODUCCION"] = j.job_id
        j, _ = cx.ejecutar_archivo("23_m2_produccion.sql", "entrenar_produccion", "M2", **ev); jobs["M2PRODUCCION"] = j.job_id
        registrar_modelos(cx, decidir_uso(cx), jobs)
    if "artefactos" in etapas:
        cx.ejecutar_archivo("24_exportar_artefactos.sql", "artefactos", **variables_eleccion(cx))
    if "inferir" in etapas:
        ev = variables_eleccion(cx)
        cx.ejecutar_archivo("30_inferir_m1.sql", "inferir", "M1", **ev)
        cx.ejecutar_archivo("31_inferir_m2.sql", "inferir", "M2", **ev)
    if "validar" in etapas or "publicar" in etapas:
        for t in ("M1", "M2"):
            publicar(cx, t)
    if "vistas" in etapas:
        cx.ejecutar_archivo("40_vistas_bi.sql", "vistas")
    if "monitoreo" in etapas:
        _, filas = cx.ejecutar_archivo("50_monitoreo.sql", "monitoreo")
        for r in filas:
            print("   ", r)
        for al in cx.consulta("SELECT * FROM `{{P}}.{{CTL}}.alerta` WHERE run_id = '{{RUN_ID}}'"):
            cx.alerta_cloud_logging(al)
            print("   ALERTA enviada a Cloud Logging:", al["alerta_id"])
    if "evidencias" in etapas:
        huellas_heredadas(cx, "DESPUES")
        for nombre, sql in {
            "corrida_log.csv": "SELECT * FROM `{{P}}.{{CTL}}.corrida_log` WHERE run_id = '{{RUN_ID}}' ORDER BY inicio",
            "evaluacion.csv": "SELECT * FROM `{{P}}.{{CTL}}.evaluacion` WHERE run_id = '{{RUN_ID}}' ORDER BY tarea, ventana, modelo, segmento, metrica",
            "seleccion.csv": "SELECT * FROM `{{P}}.{{CTL}}.seleccion` WHERE run_id = '{{RUN_ID}}'",
            "modelo_registro.csv": "SELECT * FROM `{{P}}.{{CTL}}.modelo_registro` WHERE run_id = '{{RUN_ID}}'",
            "conjunto_manifest.csv": "SELECT * FROM `{{P}}.{{CTL}}.conjunto_manifest` WHERE run_id = '{{RUN_ID}}'",
            "calidad_datos.csv": "SELECT * FROM `{{P}}.{{CTL}}.calidad_datos` WHERE run_id = '{{RUN_ID}}' ORDER BY conjunto, particion, metrica",
            "pred_corrida.csv": "SELECT * FROM `{{P}}.{{CTL}}.pred_corrida` ORDER BY creado_en",
            "pred_validacion.csv": "SELECT * FROM `{{P}}.{{CTL}}.pred_validacion` ORDER BY validado_en",
            "pred_publicacion.csv": "SELECT * FROM `{{P}}.{{CTL}}.pred_publicacion` ORDER BY tarea, seq",
            "pred_vigente.csv": "SELECT * FROM `{{P}}.{{CTL}}.pred_vigente`",
            "monitoreo.csv": "SELECT * FROM `{{P}}.{{CTL}}.monitoreo` ORDER BY medido_en",
            "alerta.csv": "SELECT * FROM `{{P}}.{{CTL}}.alerta` ORDER BY emitida_en",
            "huella_heredada.csv": "SELECT * FROM `{{P}}.{{CTL}}.huella_heredada` WHERE run_id = '{{RUN_ID}}' ORDER BY objeto, momento",
            "m1_ejemplos_error.csv": "SELECT * FROM `{{P}}.{{ML}}.m1_ejemplos_error`",
            "m2_ejemplos_error.csv": "SELECT * FROM `{{P}}.{{ML}}.m2_ejemplos_error`",
            "jobs_del_run.csv": """SELECT job_id, creation_time, state, statement_type, total_bytes_billed,
                       (SELECT value FROM UNNEST(labels) WHERE key = 'etapa') AS etapa,
                       (SELECT value FROM UNNEST(labels) WHERE key = 'tarea') AS tarea
                FROM `{{P}}`.`region-{{REGION}}`.INFORMATION_SCHEMA.JOBS_BY_PROJECT
                WHERE creation_time > TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 2 DAY)
                  AND EXISTS (SELECT 1 FROM UNNEST(labels) l WHERE l.key = 'run_id' AND l.value = '{{RUN_LBL}}')
                ORDER BY creation_time""",
        }.items():
            try:
                cx.guardar_csv(nombre, cx.consulta(sql))
            except Exception as e:
                print(f"   (aviso) {nombre}: {str(e)[:150]}")
        print("Evidencias en:", cx.subir_evidencias())
    print(f"FIN run_id={cx.run_id}")


if __name__ == "__main__":
    main()
