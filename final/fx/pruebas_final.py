#!/usr/bin/env python3
"""FX v1.0 - pruebas de aceptacion F1..F9 ejecutadas en BigQuery (Cloud Shell).

Uso:
  python3 fx/pruebas_final.py --run-id FX-20261214-1030 --pruebas F1,F2,F3,F4,F6,F9      # entorno principal
  python3 fx/pruebas_final.py --run-id FX-20261214-1030 --pruebas F5,F7 --entorno prueba  # fallos aislados en fxt_*

Cada caso declara entradas y resultado esperado, se ejecuta, registra el observado y el job en
<control>.bitacora_pruebas y en resultados/<run_id>/bitacora_pruebas.csv. Los casos que exigen el
tablero quedan como PENDIENTE_MANUAL con la instruccion de verificacion.
"""
from __future__ import annotations

import argparse
import json

from calculo_independiente_final import kpi_independiente
from comun import Contexto, cargar_config

TOL_PP = 0.01


class Bitacora:
    def __init__(self, cx: Contexto):
        self.cx, self.filas = cx, []

    def caso(self, prueba, caso, recurso, entradas, esperado, observado, ok, job_id="", intento=1, estado=None):
        est = estado or ("CONFORME" if ok else "NO_CONFORME")
        fila = dict(prueba=prueba, caso=caso, entorno=self.cx.entorno, recurso=recurso, entradas=entradas,
                    esperado=esperado, observado=str(observado)[:900], estado=est, intento=intento, job_id=job_id,
                    run_id=self.cx.run_id)
        self.filas.append(fila)
        print(f"{prueba} {est:<16} {caso}: {str(observado)[:140]}")

    def cerrar(self):
        if not self.filas:
            return
        vals = ",\n".join(
            "(" + ", ".join(json.dumps(str(f[k])) if k != "intento" else str(f[k]) for k in
                            ["prueba", "caso", "entorno", "recurso", "entradas", "esperado", "observado", "estado", "intento",
                             "job_id", "run_id"]) + ", CURRENT_TIMESTAMP())" for f in self.filas)
        self.cx.ejecutar(f"INSERT INTO `{{{{P}}}}.{{{{CTL}}}}.bitacora_pruebas` VALUES {vals}", "bitacora", registrar=False)
        self.cx.guardar_csv(f"bitacora_pruebas_{self.cx.entorno}.csv", self.filas)


# ---------------------------------------------------------------------------------------------- F1
def f1(cx: Contexto, b: Bitacora):
    """Continuidad: KPI-01 y KPI-02 concilian (independiente = SQL); corte previo C1 y corregido C2; mayo estable;
    salida historica de la PC4 sin cambios (huella antes = despues)."""
    esperados = {("C1", "2026-06", "SOC02"): 28.27, ("C2", "2026-06", "SOC02"): 28.63,
                 ("C1", "2026-06", "SOC03"): 28.09, ("C2", "2026-06", "SOC03"): 27.80}
    for corte in ("C1", "C2"):
        ind = kpi_independiente(cx, corte, "2026-06")
        sql = cx.consulta("SELECT socio_id, kpi01_conversion_pct AS k1, kpi02_activacion_pct AS k2 FROM `{{P}}.{{ML}}.kpi_socio_mes` "
                          f"WHERE corte = '{corte}' AND mes = '2026-06'")
        s = {r["socio_id"]: r for r in sql}
        for socio, v in ind.items():
            if socio == "TOTAL" or socio not in s:
                continue
            d1, d2 = abs(v["k1"] - float(s[socio]["k1"])), abs(v["k2"] - float(s[socio]["k2"]))
            b.caso("F1", f"Conciliacion KPI-01/KPI-02 {corte} 2026-06 {socio}", "fx_ml.kpi_socio_mes vs calculo independiente",
                   f"corte={corte}; mes=2026-06; socio={socio}; tolerancia {TOL_PP} p.p.",
                   "|dif| <= 0.01 p.p. en ambos KPI", f"KPI-01 ind={v['k1']:.2f} sql={s[socio]['k1']}; KPI-02 ind={v['k2']:.2f} sql={s[socio]['k2']}",
                   d1 <= TOL_PP and d2 <= TOL_PP)
        cx.guardar_csv(f"f1_kpi_independiente_{corte}.csv", [{"socio": k, **v} for k, v in ind.items()])
    reg = cx.consulta("SELECT corte, mes, socio_id, kpi01_conversion_pct AS k1 FROM `{{P}}.{{ML}}.kpi_socio_mes` "
                      "WHERE corte IN ('C1','C2') AND mes = '2026-06' AND socio_id IN ('SOC02','SOC03')")
    obs = {(r["corte"], r["mes"], r["socio_id"]): float(r["k1"]) for r in reg}
    ok = all(abs(obs.get(k, -1) - v) <= TOL_PP for k, v in esperados.items())
    b.caso("F1", "Regresion de la correccion historica PC4 (rectificacion ASE014)", "fx_ml.kpi_socio_mes",
           "KPI-01 junio por socio en C1 (previo) y C2 (corregido)", json.dumps({"|".join(k): v for k, v in esperados.items()}),
           json.dumps({"|".join(k): v for k, v in obs.items()}), ok)
    mayo = cx.consulta("SELECT socio_id, COUNT(DISTINCT TO_JSON_STRING(STRUCT(kpi01_conversion_pct, kpi02_activacion_pct))) AS versiones "
                       "FROM `{{P}}.{{ML}}.kpi_socio_mes` WHERE corte IN ('C0','C1','C2') AND mes = '2026-05' GROUP BY socio_id")
    b.caso("F1", "Periodo de control (mayo 2026) estable en C0, C1 y C2", "fx_ml.kpi_socio_mes", "mes=2026-05",
           "1 version de KPI por socio", mayo, all(r["versiones"] == 1 for r in mayo) and len(mayo) > 0)
    h = cx.consulta("SELECT objeto, COUNT(DISTINCT huella) AS huellas, COUNTIF(momento='ANTES') a, COUNTIF(momento='DESPUES') d "
                    "FROM `{{P}}.{{CTL}}.huella_heredada` GROUP BY objeto")
    ok = bool(h) and all(r["huellas"] == 1 and r["a"] > 0 and r["d"] > 0 for r in h)
    b.caso("F1", "Salida historica PC4 conservada (huella antes = despues)", "fx_control.huella_heredada",
           "v_kpi_mes_por_corte, corte_vigente, fact_venta_linea por candidato", "1 huella por objeto en ANTES y DESPUES",
           h, ok, estado=None if any(r["d"] for r in h) else "PENDIENTE")
    b.caso("F1", "Mismo KPI en el tablero (corte C2, junio, SOC02)", "Looker Studio pagina Resumen",
           "selector corte=C2; mes=2026-06; socio=SOC02", "KPI-01 = 28.63 %; KPI-02 igual al SQL", "capturar C-FX-03",
           False, estado="PENDIENTE_MANUAL")


# ---------------------------------------------------------------------------------------------- F2
def f2(cx: Contexto, b: Bitacora):
    tard = cx.consulta("""SELECT corte, COUNT(*) AS n FROM `{{P}}.{{ML}}.src_venta_linea`
                          WHERE corte IN ('TV-C1','TV-C2') AND asesor_id = 'ASE014'
                            AND fecha_registro BETWEEN DATE '2026-06-29' AND DATE '2026-06-30' GROUP BY corte""")
    t = {r["corte"]: r["n"] for r in tard}
    b.caso("F2", "M1: lineas tardias de L2 fuera de la serie del instante TV-C1", "fx_ml.src_venta_linea / m1_serie",
           "ASE014, 29-30/06/2026; instantaneas TV-C1 (01/08) y TV-C2 (03/08)", "TV-C2 - TV-C1 = 9 lineas; la serie PRUEBA usa TV-C1",
           t, t.get("TV-C2", 0) - t.get("TV-C1", 0) == 9)
    serie = cx.consulta("""SELECT COUNT(*) AS n, COUNT(DISTINCT corte_fuente) AS cortes, ANY_VALUE(corte_fuente) AS corte
                           FROM `{{P}}.{{ML}}.m1_serie` WHERE particion = 'PRUEBA' AND tramo = 'AJUSTE'""")[0]
    b.caso("F2", "M1: particion de ajuste de PRUEBA lee un solo corte (TV-C1)", "fx_ml.m1_serie", "particion=PRUEBA, tramo=AJUSTE",
           "corte_fuente unico = TV-C1", serie, serie["cortes"] == 1 and serie["corte"] == "TV-C1")
    obs = cx.consulta("""SELECT clave, particion, corte_instante, CAST(instante AS STRING) AS instante, socio_id
                         FROM `{{P}}.{{ML}}.m2_conjunto` WHERE clave IN ('V0010465|1','V0007561|1') ORDER BY clave, instante""")
    o = {(r["clave"], r["corte_instante"]): r for r in obs}
    ok = o.get(("V0007561|1", "TV-C0"), {}).get("socio_id") == "SOC02" and ("V0010465|1", "TV-C1") in o
    b.caso("F2", "M2: predictor oportuno incluido y correccion posterior excluida", "fx_ml.m2_conjunto <- pc4_ml.v_dataset_pendientes",
           "V0010465|1 (instante 01/08); V0007561|1 (instante 01/07, rectificada el 08/09)",
           "V0010465|1 presente en TV-C1; V0007561|1 con SOC02 en TV-C0", obs, ok)
    part = cx.consulta("""SELECT particion, COUNT(*) AS filas, CAST(MIN(fecha_registro) AS STRING) AS desde, CAST(MAX(fecha_registro) AS STRING) AS hasta,
                                 CAST(MAX(fecha_observacion_objetivo) AS STRING) AS max_obs, ROUND(AVG(riesgo), 4) AS prevalencia
                          FROM `{{P}}.{{ML}}.m2_conjunto` GROUP BY particion ORDER BY particion""")
    cx.guardar_csv("f2_particiones_m2.csv", part)
    p = {r["particion"]: r for r in part}
    ok = (p.get("ENTRENAMIENTO", {}).get("max_obs", "9") <= "2026-08-01 06:00:00"
          and p.get("VALIDACION", {}).get("hasta", "9") <= p.get("PRUEBA", {}).get("desde", "0")
          and p.get("INFERENCIA", {}).get("prevalencia") is None)
    b.caso("F2", "M2: particiones temporales sin mezcla", "fx_ml.m2_conjunto (ASSERT en 20_datos_m2.sql)",
           "ENTRENAMIENTO TV-C0; VALIDACION/PRUEBA TV-C1 por fecha_registro; INFERENCIA C0",
           "etiquetas de entrenamiento observadas <= 01/08 06:00; validacion antes de prueba; inferencia sin etiqueta", part, ok)


# ---------------------------------------------------------------------------------------------- F3
def f3(cx: Contexto, b: Bitacora):
    m1 = cx.consulta("""WITH r AS (SELECT socio_id, fecha, y FROM `{{P}}.{{ML}}.m1_serie` WHERE particion='PRUEBA' AND tramo='REAL'),
                        f AS (SELECT socio_id, DATE(forecast_timestamp) AS fecha, forecast_value AS yhat
                              FROM ML.FORECAST(MODEL `{{P}}.{{ML}}.m1_arima_prueba`, STRUCT({{M1_H}} AS horizon)))
                        SELECT ROUND(AVG(ABS(r.y - f.yhat)), 6) AS mae, COUNT(*) AS n FROM r JOIN f USING (socio_id, fecha)""")[0]
    reg = cx.consulta("""SELECT modelo, ROUND(valor, 6) AS mae, n FROM `{{P}}.{{CTL}}.evaluacion`
                         WHERE tarea='M1' AND ventana LIKE 'PRUEBA%' AND segmento='TOTAL' AND horizonte='1-31' AND metrica='MAE'
                         AND run_id = '{{RUN_ID}}'""")
    g = {r["modelo"]: r for r in reg}
    ok = "M1" in g and abs(float(g["M1"]["mae"]) - float(m1["mae"])) < 1e-6
    b.caso("F3", "M1: MAE de la prueba reproducido y comparado con R1/R2", "BigQuery ML m1_arima_prueba", "agosto 2026, 4 socios, h=1..31",
           "MAE recalculado = MAE registrado; se reporta frente a R1 y R2", {"recalculado": m1, "registrado": reg}, ok)
    m2 = cx.consulta("""WITH t AS (SELECT * FROM `{{P}}.{{ML}}.m2_conjunto` WHERE particion='PRUEBA'),
                        p AS (SELECT clave, riesgo, (SELECT x.prob FROM UNNEST(predicted_riesgo_probs) x WHERE x.label=1) AS s
                              FROM ML.PREDICT(MODEL `{{P}}.{{ML}}.{{M2_MODELO_VAL_ELEGIDO}}`, (SELECT * FROM t))),
                        r AS (SELECT *, ROW_NUMBER() OVER (ORDER BY s DESC, clave) AS rk, COUNT(*) OVER () AS n FROM p)
                        SELECT ROUND(SAFE_DIVIDE(COUNTIF(rk <= CAST(CEIL({{M2_CAP}}*n) AS INT64) AND riesgo=1),
                                                 COUNTIF(rk <= CAST(CEIL({{M2_CAP}}*n) AS INT64))), 6) AS prec, ANY_VALUE(n) AS n FROM r""",
                     **_eleccion(cx))[0]
    reg2 = cx.consulta("""SELECT modelo, ROUND(valor, 6) AS prec, n FROM `{{P}}.{{CTL}}.evaluacion`
                          WHERE tarea='M2' AND ventana LIKE 'PRUEBA%' AND segmento='TOTAL' AND metrica IN ('PRECISION_CAPACIDAD','PREVALENCIA')
                          AND run_id = '{{RUN_ID}}'""")
    g2 = {r["modelo"]: r for r in reg2}
    ok = "M2" in g2 and abs(float(g2["M2"]["prec"]) - float(m2["prec"])) < 1e-6
    b.caso("F3", "M2: precision en la capacidad reproducida y comparada con la regla", "BigQuery ML modelo elegido en validacion",
           "PRUEBA (instante TV-C1, 2.a mitad); capacidad 30 %", "precision recalculada = registrada; se reporta frente a REGLA y prevalencia",
           {"recalculado": m2, "registrado": reg2}, ok)


def _eleccion(cx: Contexto) -> dict:
    s = cx.consulta("SELECT configuracion, umbral FROM `{{P}}.{{CTL}}.seleccion` WHERE tarea='M2' ORDER BY elegido_en DESC LIMIT 1")[0]
    return {"M2_MODELO_VAL_ELEGIDO": f"m2_logreg_val_{s['configuracion']}", "M2_UMBRAL": f"{s['umbral']:.6f}"}


def _ev_todas(cx: Contexto) -> dict:
    from run_final import variables_eleccion
    return variables_eleccion(cx)


# ---------------------------------------------------------------------------------------------- F4
def f4(cx: Contexto, b: Bitacora):
    """Reintento con el mismo run_id (intento 2) y reenvio de la misma operacion con otro run_id."""
    ev = _ev_todas(cx)
    antes = cx.consulta("""SELECT tarea, run_id, seq FROM `{{P}}.{{CTL}}.pred_vigente` ORDER BY tarea""")
    n_antes = cx.consulta("SELECT tarea, COUNT(*) AS n, COUNT(DISTINCT clave_logica) AS u FROM `{{P}}.{{ML}}.pred_salida` GROUP BY tarea ORDER BY tarea")
    corte_antes = cx.consulta("SELECT CAST(corte AS STRING) AS corte FROM `{{P}}.{{PC4_CTL}}.corte_vigente`")
    # (a) reintento del mismo run_id: MERGE idempotente
    cx2 = Contexto(cx.cfg, cx.run_id, cx.entorno, intento=2)
    j, _ = cx2.ejecutar_archivo("31_inferir_m2.sql", "f4_reintento", "M2", **ev)
    n_desp = cx.consulta("SELECT tarea, COUNT(*) AS n, COUNT(DISTINCT clave_logica) AS u FROM `{{P}}.{{ML}}.pred_salida` GROUP BY tarea ORDER BY tarea")
    b.caso("F4", "Reintento del mismo run_id (intento 2) sin duplicar", "fx_ml.pred_salida (MERGE por clave logica)",
           f"run_id={cx.run_id}; intento=2; misma entrada", "filas y claves unicas iguales; intentos=2", {"antes": n_antes, "despues": n_desp},
           n_antes == n_desp and all(r["n"] == r["u"] for r in n_desp), j.job_id, intento=2)
    # (b) reenvio de la misma operacion con un run_id nuevo: SIN_CAMBIOS
    cx3 = Contexto(cx.cfg, cx.run_id + "-R", cx.entorno)
    j, _ = cx3.ejecutar_archivo("31_inferir_m2.sql", "f4_reenvio", "M2", **ev)
    est = cx.consulta(f"SELECT estado, filas FROM `{{{{P}}}}.{{{{CTL}}}}.pred_corrida` WHERE run_id = '{cx3.run_id}' AND tarea = 'M2'")
    despues = cx.consulta("""SELECT tarea, run_id, seq FROM `{{P}}.{{CTL}}.pred_vigente` ORDER BY tarea""")
    corte_desp = cx.consulta("SELECT CAST(corte AS STRING) AS corte FROM `{{P}}.{{PC4_CTL}}.corte_vigente`")
    b.caso("F4", "Reenvio de la misma operacion con otro run_id", "fx_control.pred_corrida / pred_vigente",
           f"run_id={cx3.run_id}; misma huella de entrada", "estado SIN_CAMBIOS; 0 filas; puntero y corte visible sin cambio",
           {"corrida": est, "vigente": despues, "corte_pc4": corte_desp},
           bool(est) and est[0]["estado"] == "SIN_CAMBIOS" and antes == despues and corte_antes == corte_desp, j.job_id)


# ---------------------------------------------------------------------------------------------- F5 + F7 (entorno de prueba)
def f5_f7(cx: Contexto, b: Bitacora):
    assert cx.entorno == "prueba", "F5 y F7 se ejecutan solo en el entorno aislado (--entorno prueba)"
    ev = _ev_todas(cx)
    vig0 = cx.consulta("SELECT run_id FROM `{{P}}.{{CTL}}.pred_vigente` WHERE tarea='M2'")[0]["run_id"]
    corte0 = cx.consulta("SELECT CAST(corte AS STRING) AS c FROM `{{P}}.{{PC4_CTL}}.corte_vigente`")
    # F5-a: salida incompleta e invalida -> BLOQUEADA y se conserva la publicada
    cf = Contexto(cx.cfg, cx.run_id + "-FALLA", cx.entorno)
    cf.ejecutar_archivo("31_inferir_m2.sql", "f5_inferir_defectuosa", "M2", NOTA_HUELLA="lote-prueba-falla", **ev)
    cf.ejecutar("""DELETE FROM `{{P}}.{{ML}}.pred_salida` WHERE run_id = '{{RUN_ID}}' AND socio_id = 'SOC03';
                   INSERT INTO `{{P}}.{{ML}}.pred_salida` SELECT * FROM `{{P}}.{{ML}}.pred_salida` WHERE run_id = '{{RUN_ID}}' AND prioridad = 1;
                   UPDATE `{{P}}.{{ML}}.pred_salida` SET probabilidad = NULL WHERE run_id = '{{RUN_ID}}' AND prioridad = 2;""",
                "f5_inyectar_defecto", "M2", archivo="pruebas_final.py:f5")
    base = cx.consulta("SELECT IFNULL(run_id,'') AS r FROM `{{P}}.{{CTL}}.pred_vigente` WHERE tarea='M2'")[0]["r"]
    j1, v = cf.ejecutar_archivo("32_validar.sql", "f5_validar", "M2", TAREA="M2", **ev)
    j2, p = cf.ejecutar_archivo("33_publicar.sql", "f5_publicar", "M2", TAREA="M2", BASE_ESPERADA=base, **ev)
    vig1 = cx.consulta("SELECT run_id FROM `{{P}}.{{CTL}}.pred_vigente` WHERE tarea='M2'")[0]["run_id"]
    b.caso("F5", "Salida incompleta/invalida bloqueada", "fxt_control.pred_validacion / pred_vigente",
           f"run_id={cf.run_id}: sin SOC03, 1 clave duplicada, 1 probabilidad nula",
           "BLOQUEADA (cobertura, unicidad, esquema); el puntero conserva la corrida valida", {"validacion": v, "publicacion": p, "vigente": vig1},
           bool(v) and v[0]["estado"] == "BLOQUEADA" and vig1 == vig0, j1.job_id)
    # F7: cambio de distribucion controlado -> corrida nueva publicada -> monitoreo supera umbral -> alerta
    cx.ejecutar("UPDATE `{{P}}.{{ML}}.m2_conjunto` SET dias_pendiente = dias_pendiente + 25 WHERE particion = 'INFERENCIA'",
                "f7_inyectar_deriva", "M2", archivo="pruebas_final.py:f7")
    cd = Contexto(cx.cfg, cx.run_id + "-DERIVA", cx.entorno)
    cd.ejecutar_archivo("31_inferir_m2.sql", "f7_inferir_deriva", "M2", **ev)
    base = cx.consulta("SELECT IFNULL(run_id,'') AS r FROM `{{P}}.{{CTL}}.pred_vigente` WHERE tarea='M2'")[0]["r"]
    cd.ejecutar_archivo("32_validar.sql", "f7_validar", "M2", TAREA="M2", **ev)
    cd.ejecutar_archivo("33_publicar.sql", "f7_publicar", "M2", TAREA="M2", BASE_ESPERADA=base, **ev)
    jm, mon = cd.ejecutar_archivo("50_monitoreo.sql", "f7_monitoreo")
    al = cx.consulta(f"SELECT * FROM `{{{{P}}}}.{{{{CTL}}}}.alerta` WHERE run_id = '{cd.run_id}'")
    for a in al:
        cd.alerta_cloud_logging(a)
    b.caso("F7", "Cambio de distribucion controlado supera el umbral y emite alerta", "fxt_control.monitoreo/alerta + Cloud Logging",
           "dias_pendiente + 25 en la poblacion de inferencia (dato sintetico generado en BigQuery)",
           f"PSI_DIAS_PENDIENTE > {cx.cfg['monitoreo']['psi_max']}; alerta ABIERTA con accion y responsable; entrada en log g13-fx-alertas",
           {"monitoreo": [m for m in mon if m.get("supera")], "alertas": [{k: a[k] for k in ("alerta_id", "indicador", "accion", "responsable")} for a in al]},
           any(a["indicador"] == "PSI_DIAS_PENDIENTE" for a in al), jm.job_id)
    b.caso("F7", "Incidente/notificacion de Cloud Monitoring", "Cloud Monitoring politica 'G13 FX alerta de modelo'",
           "entrada ERROR en log g13-fx-alertas", "incidente abierto y correo al canal configurado", "capturar C-FX-12",
           False, estado="PENDIENTE_MANUAL")
    # F5-b: accion asociada a la alerta = restauracion controlada a la ultima salida valida
    jr, r = cx.ejecutar_archivo("34_restaurar.sql", "f5_restaurar", "M2", TAREA="M2", RUN_RESTAURAR="",
                                MOTIVO="Alerta PSI_DIAS_PENDIENTE: deriva en la entrada", **ev)
    cx.ejecutar("UPDATE `{{P}}.{{ML}}.m2_conjunto` SET dias_pendiente = dias_pendiente - 25 WHERE particion = 'INFERENCIA'",
                "f7_revertir_deriva", "M2", archivo="pruebas_final.py:f7")
    vig2 = cx.consulta("SELECT run_id FROM `{{P}}.{{CTL}}.pred_vigente` WHERE tarea='M2'")[0]["run_id"]
    corte1 = cx.consulta("SELECT CAST(corte AS STRING) AS c FROM `{{P}}.{{PC4_CTL}}.corte_vigente`")
    b.caso("F5", "Restauracion controlada sin revertir cortes descriptivos", "fxt_control.pred_vigente / pred_publicacion",
           f"restaurar desde {cd.run_id}", f"visible = {vig0}; pc4 corte_vigente sin cambio",
           {"visible": vig2, "corte_pc4_antes": corte0, "corte_pc4_despues": corte1, "restauracion": r},
           vig2 == vig0 and corte0 == corte1, jr.job_id)
    cx.ejecutar_archivo("40_vistas_bi.sql", "f5_vistas")
    est = cx.consulta("SELECT tarea, run_id, aviso_antiguedad, antiguedad_dias, corte_entrada, corte_visible_bi FROM `{{P}}.{{BI}}.v_pred_estado`")
    disp = cx.consulta("SELECT corte_seleccionado, tarea, disponibilidad_prediccion FROM `{{P}}.{{BI}}.v_pred_disponibilidad` ORDER BY 1, 2")
    cx.guardar_csv("f5_disponibilidad_por_corte.csv", disp)
    b.caso("F5", "Tablero conserva el ultimo estado valido, marca antiguedad y no disponibilidad", "fxt_bi.v_pred_estado / v_pred_disponibilidad",
           "corte seleccionado TV-C1 y C2", "estado VIGENTE con antiguedad; TV-C* = NO DISPONIBLE", {"estado": est, "disp_muestra": disp[:6]},
           any("NO DISPONIBLE" in d["disponibilidad_prediccion"] for d in disp if d["corte_seleccionado"].startswith("TV-")))


# ---------------------------------------------------------------------------------------------- F6
def f6(cx: Contexto, b: Bitacora):
    """Perfil autorizado vs restringido con el mismo mecanismo de la PC4 (derecho temporal de la cuenta ejecutora)."""
    yo = cx.consulta("SELECT SESSION_USER() AS u")[0]["u"]
    acceso = "`{{P}}.{{PC4_CTL}}.{{ACCESO}}`"
    cx.ejecutar(f"CREATE OR REPLACE TABLE `{{{{P}}}}.{{{{CTL}}}}._respaldo_acceso` AS SELECT * FROM {acceso} WHERE principal = SESSION_USER()",
                "f6_respaldo_acceso", archivo="pruebas_final.py:f6")

    def medir(etq):
        r = cx.consulta("""SELECT
            (SELECT ARRAY_TO_STRING(ARRAY_AGG(DISTINCT socio_id ORDER BY socio_id), ',') FROM `{{P}}.{{BI}}.v_m2_pendientes`) AS socios_m2,
            (SELECT COUNT(*) FROM `{{P}}.{{BI}}.v_m2_pendientes`) AS filas_m2,
            (SELECT ARRAY_TO_STRING(ARRAY_AGG(DISTINCT socio_id ORDER BY socio_id), ',') FROM `{{P}}.{{BI}}.v_m1_serie` WHERE tipo_valor LIKE 'ESTIMADO%') AS socios_m1,
            (SELECT ROUND(SUM(lineas), 2) FROM `{{P}}.{{BI}}.v_m1_serie` WHERE tipo_valor LIKE 'ESTIMADO%') AS total_m1,
            (SELECT COUNT(*) FROM `{{P}}.{{BI}}.v_m2_pendientes` WHERE socio_id = 'SOC03') AS pide_soc03,
            (SELECT COUNT(*) FROM `{{P}}.{{BI}}.v_alertas`) AS alertas_visibles""")[0]
        cx.guardar_csv(f"f6_{etq}.csv", [r])
        return r
    try:
        sup = medir("supervisor")
        cx.ejecutar(f"UPDATE {acceso} SET socio_id = 'SOC01' WHERE principal = SESSION_USER()", "f6_derecho_soc01")
        res = medir("restringido_soc01")
        exp = cx.ejecutar(f"""EXPORT DATA OPTIONS (uri = 'gs://{{{{BUCKET}}}}/{{{{PREF}}}}/evidencias/{{{{RUN_ID}}}}/f6_export_restringido_*.csv',
                          format = 'CSV', overwrite = TRUE, header = TRUE) AS SELECT * FROM `{{{{P}}}}.{{{{BI}}}}.v_m2_pendientes`""", "f6_exportacion")[0]
        cx.ejecutar(f"UPDATE {acceso} SET principal = CONCAT(principal, '#sin_derecho') WHERE principal = SESSION_USER()", "f6_sin_derecho")
        nada = medir("sin_derecho")
    finally:
        cx.ejecutar(f"""DELETE FROM {acceso} WHERE principal IN (SESSION_USER(), CONCAT(SESSION_USER(), '#sin_derecho'));
                        INSERT INTO {acceso} SELECT * FROM `{{{{P}}}}.{{{{CTL}}}}._respaldo_acceso`;""", "f6_restaurar_acceso")
    tot_soc01 = cx.consulta("""SELECT COUNT(*) AS n FROM `{{P}}.{{ML}}.pred_salida` s JOIN `{{P}}.{{CTL}}.pred_vigente` v
                               ON v.run_id = s.run_id AND v.tarea = s.tarea WHERE s.tarea = 'M2' AND s.socio_id = 'SOC01'""")[0]["n"]
    b.caso("F6", "Perfil autorizado (derecho '*') ve los 4 socios", "fx_bi.v_m2_pendientes / v_m1_serie", "principal=cuenta ejecutora; socio='*'",
           "socios SOC01..SOC04 en M1 y M2; alertas visibles", sup, sup["socios_m2"] == "SOC01,SOC02,SOC03,SOC04")
    b.caso("F6", "Perfil restringido SOC01: detalle, totales y exportacion", "fx_bi + EXPORT DATA a Cloud Storage", "socio='SOC01'",
           f"solo SOC01; filas M2 = {tot_soc01}; SOC03 = 0; alertas = 0; exportacion = mismas filas",
           {**res, "export_job": exp.job_id},
           res["socios_m2"] == "SOC01" and res["filas_m2"] == tot_soc01 and res["pide_soc03"] == 0 and res["alertas_visibles"] == 0,
           exp.job_id)
    b.caso("F6", "Principal sin derecho: resultado vacio", "fx_bi", "sin fila en acceso_segmento", "0 filas", nada,
           nada["filas_m2"] == 0 and not nada["socios_m1"])
    b.caso("F6", "Cuenta restringida real en el tablero", "Looker Studio (credenciales del lector) + infra/20_probar_accesos_fx.sh",
           "usuario SOC01 de la PC4", "pagina Predicciones solo con SOC01", "capturar C-FX-10", False, estado="PENDIENTE_MANUAL")


# ---------------------------------------------------------------------------------------------- F8
def f8(cx: Contexto, b: Bitacora):
    for socio in ("SOC04", "SOC01"):
        filas = cx.consulta(f"""SELECT * FROM `{{{{P}}}}.{{{{BI}}}}.v_decision_socio` WHERE corte = 'C2' AND mes = '2026-08' AND socio_id = '{socio}'""")
        top = cx.consulta(f"""SELECT clave_linea, prob_no_activacion, prioridad_en_socio, dias_pendiente, tipo_valor
                              FROM `{{{{P}}}}.{{{{BI}}}}.v_m2_pendientes` WHERE socio_id = '{socio}' ORDER BY prioridad_en_socio LIMIT 10""")
        cx.guardar_csv(f"f8_seleccion_C2_{socio}.csv", filas)
        cx.guardar_csv(f"f8_top10_riesgo_{socio}.csv", top)
        b.caso("F8", f"Seleccion reproducible corte C2 + {socio}", "fx_bi.v_decision_socio / v_m2_pendientes",
               f"corte=C2; mes=2026-08; socio={socio}", "KPI-02 + pendientes en riesgo + estimado M1; exportacion estatica",
               {"decision": filas, "top3": top[:3]}, bool(filas))
    b.caso("F8", "Revisor explica la accion con el tablero", "Looker Studio pagina Predicciones", "las dos selecciones anteriores",
           "accion registrada en docs/revisor_final.md", "completar tras la sesion", False, estado="PENDIENTE_MANUAL")


# ---------------------------------------------------------------------------------------------- F9
def f9(cx: Contexto, b: Bitacora):
    jobs = cx.consulta("""SELECT (SELECT value FROM UNNEST(labels) WHERE key='etapa') AS etapa, COUNT(*) AS jobs,
                                 COUNTIF(error_result IS NULL) AS ok, MIN(creation_time) AS desde, MAX(end_time) AS hasta
                          FROM `{{P}}`.`region-{{REGION}}`.INFORMATION_SCHEMA.JOBS_BY_PROJECT
                          WHERE creation_time > TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 7 DAY) AND parent_job_id IS NULL
                            AND EXISTS (SELECT 1 FROM UNNEST(labels) l WHERE l.key='run_id' AND l.value='{{RUN_LBL}}')
                          GROUP BY etapa ORDER BY desde""")
    cx.guardar_csv("f9_jobs_por_etapa.csv", jobs)
    etapas = {r["etapa"] for r in jobs if r["ok"] > 0}  # cuenta la etapa si al menos un intento termino sin error
    req = {"datos", "entrenar_produccion", "inferir", "validar", "publicar", "monitoreo"}
    b.caso("F9", "Un run_id enlaza preparacion, entrenamiento, inferencia, validacion y publicacion", "INFORMATION_SCHEMA.JOBS_BY_PROJECT",
           f"etiqueta run_id={cx.vars['RUN_LBL']}", f"etapas {sorted(req)} con jobs sin error", jobs, req <= etapas)
    modelos = cx.consulta("""SELECT table_name FROM `{{P}}.{{ML}}.INFORMATION_SCHEMA.TABLES` WHERE table_type = 'MODEL' ORDER BY 1""")
    if not modelos:  # algunos proyectos no listan modelos en TABLES: se consulta cada modelo
        modelos = []
        for m in ("m1_arima_v1", "m2_logreg_v1"):
            try:
                cx.cli.get_model(f"{cx.vars['P']}.{cx.vars['ML']}.{m}"); modelos.append({"table_name": m})
            except Exception:
                pass
    import subprocess
    gcs = subprocess.run(["gcloud", "storage", "ls", "-r", f"gs://{cx.cfg['bucket']}/{cx.cfg['prefijo_gcs']}/modelos/"],
                         capture_output=True, text=True).stdout.splitlines()
    b.caso("F9", "Recursos de entrenamiento y almacenamiento", "BigQuery ML + Cloud Storage", "fx_ml y gs://.../final/modelos/",
           "m1_arima_v1 y m2_logreg_v1 existen; SavedModel de M2 y JSON de M1 en Cloud Storage",
           {"modelos": [m["table_name"] for m in modelos][:12], "objetos_gcs": len(gcs)},
           {"m1_arima_v1", "m2_logreg_v1"} <= {m["table_name"] for m in modelos} and len(gcs) > 0)
    b.caso("F9", "Tablero publicado enlazado a fx_bi", "Looker Studio", "enlace de evaluacion", "paginas Resumen..Predicciones con datos",
           "capturar C-FX-08", False, estado="PENDIENTE_MANUAL")


PRUEBAS = {"F1": f1, "F2": f2, "F3": f3, "F4": f4, "F5": f5_f7, "F7": f5_f7, "F6": f6, "F8": f8, "F9": f9}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--run-id", required=True)
    ap.add_argument("--pruebas", default="F1,F2,F3,F4,F6,F8,F9")
    ap.add_argument("--entorno", default="principal", choices=["principal", "prueba"])
    a = ap.parse_args()
    cx = Contexto(cargar_config(), a.run_id, a.entorno)
    b = Bitacora(cx)
    hechas = set()
    for p in [x.strip() for x in a.pruebas.split(",")]:
        fn = PRUEBAS[p]
        if fn in hechas:
            continue
        hechas.add(fn)
        try:
            fn(cx, b)
        except Exception as e:  # se conserva la evidencia del primer fallo
            b.caso(p, "ERROR DE EJECUCION", "-", "-", "-", str(e)[:600], False)
    b.cerrar()
    print("Subidas a:", cx.subir_evidencias())


if __name__ == "__main__":
    main()
