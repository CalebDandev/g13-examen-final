"""Calculo independiente de KPI-01 y KPI-02 (F1).

Lee los REGISTROS (no agregados) de un corte y un mes desde BigQuery y calcula en Python, sin reutilizar el
SQL de la capa analitica:
  KPI-01 = ventas registradas (id_venta distintos) / contactos efectivos x 100
  KPI-02 = lineas de cohorte madura activadas / lineas de cohorte madura x 100
Los totales se calculan como razon de sumas (no promedio de razones)."""
from __future__ import annotations

from collections import defaultdict


def kpi_independiente(cx, corte: str, mes: str) -> dict:
    ventas = cx.consulta(f"""SELECT socio_id, id_venta, flag_cohorte_madura, flag_activada
                             FROM `{{{{P}}}}.{{{{ML}}}}.src_venta_linea`
                             WHERE corte = '{corte}' AND FORMAT_DATE('%Y-%m', fecha_registro) = '{mes}'""")
    llamadas = cx.consulta(f"""SELECT socio_id, flag_contacto_efectivo
                               FROM `{{{{P}}}}.{{{{ML}}}}.src_llamada`
                               WHERE corte = '{corte}' AND FORMAT_DATE('%Y-%m', fecha) = '{mes}'""")
    id_ventas: dict[str, set] = defaultdict(set)
    maduras: dict[str, int] = defaultdict(int)
    activadas: dict[str, int] = defaultdict(int)
    contactos: dict[str, int] = defaultdict(int)
    for r in ventas:
        for s in (r["socio_id"], "TOTAL"):
            id_ventas[s].add(r["id_venta"])
            if r["flag_cohorte_madura"] == 1:
                maduras[s] += 1
                activadas[s] += 1 if r["flag_activada"] == 1 else 0
    for r in llamadas:
        for s in (r["socio_id"], "TOTAL"):
            contactos[s] += int(r["flag_contacto_efectivo"] or 0)
    out = {}
    for s in sorted(set(id_ventas) | set(contactos)):
        v, c, m, a = len(id_ventas[s]), contactos[s], maduras[s], activadas[s]
        out[s] = {"ventas": v, "contactos_efectivos": c, "lineas_maduras": m, "activadas": a,
                  "k1": round(100 * v / c, 2) if c else float("nan"),
                  "k2": round(100 * a / m, 2) if m else float("nan")}
    return out
