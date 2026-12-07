#!/usr/bin/env python3
"""Paso 0 (solo lectura): verifica que los objetos y columnas de la PC4 que usa el examen existen con los
nombres de config_final.json > mapeo_columnas, y que los candidatos de cada corte estan en los hechos.
Si algo no coincide, se corrige SOLO en config_final.json. No crea ni modifica nada."""
from __future__ import annotations

import sys

from comun import Contexto, cargar_config

USO = {
    ("curated", "fact_venta_linea"): ["VL_CAND", "VL_ID_VENTA", "VL_ID_ITEM", "VL_FECHA_REG", "VL_ASESOR", "VL_ACTIVADA", "VL_MADURA"],
    ("curated", "fact_llamada"): ["LL_CAND", "LL_ID", "LL_FECHA", "LL_ASESOR", "LL_EFECTIVO"],
    ("curated", "dim_asesor"): ["DA_CAND", "DA_ASESOR", "DA_SOCIO", "DA_DESDE", "DA_HASTA"],
    ("ml", "@vista_dataset"): ["DS_CLAVE", "DS_INSTANTE", "DS_CORTE_INSTANTE", "DS_FECHA_REG", "DS_OBJETIVO", "DS_FECHA_OBS",
                               "DS_SOCIO", "DS_SUPERVISOR", "DS_TURNO", "DS_CAMPANA", "DS_PLAN", "DS_TIPO_OP", "DS_RENTA",
                               "DS_ENTREGA", "DS_DIAS_PEND", "DS_TASA_ASESOR", "DS_CONTACTOS_7D"],
}


def main() -> int:
    cfg = cargar_config()
    cx = Contexto(cfg, "FX-VERIFICACION")
    f4, mapa = cfg["fuentes_pc4"], cfg["mapeo_columnas"]
    errores = 0
    for (zona, tabla), claves in USO.items():
        ds = f4[zona]
        tabla = f4["vista_dataset"] if tabla == "@vista_dataset" else tabla
        cols = cx.consulta(f"SELECT column_name, data_type FROM `{cfg['proyecto']}.{ds}.INFORMATION_SCHEMA.COLUMNS` "
                           f"WHERE table_name = '{tabla}' ORDER BY ordinal_position")
        presentes = {c["column_name"]: c["data_type"] for c in cols}
        print(f"\n{ds}.{tabla}: {len(presentes)} columnas")
        if not presentes:
            print("   ERROR: el objeto no existe o no es visible para esta cuenta"); errores += 1; continue
        for k in claves:
            ok = mapa[k] in presentes
            errores += 0 if ok else 1
            print(f"   {'OK ' if ok else 'ERR'} {k:<20} -> {mapa[k]:<32} {presentes.get(mapa[k], '(no existe)')}")
        if any(mapa[k] not in presentes for k in claves):
            print("   columnas disponibles:", ", ".join(presentes))
    for t in ("corte_vigente", f4["tabla_acceso"]):
        cols = cx.consulta(f"SELECT column_name FROM `{cfg['proyecto']}.{f4['control']}.INFORMATION_SCHEMA.COLUMNS` WHERE table_name = '{t}'")
        print(f"\n{f4['control']}.{t}: {[c['column_name'] for c in cols]}")
    cands = [c["cand_id"] for c in cfg["cortes"]]
    filas = cx.consulta(f"SELECT {mapa['VL_CAND']} AS cand, COUNT(*) AS n FROM `{cfg['proyecto']}.{f4['curated']}.fact_venta_linea` "
                        f"GROUP BY 1 ORDER BY 1")
    print("\nCandidatos en fact_venta_linea:", {r['cand']: r['n'] for r in filas})
    faltan = [c for c in cands if c not in {r["cand"] for r in filas}]
    if faltan:
        print("   ERROR: candidatos del config sin filas:", faltan); errores += 1
    try:
        inst = cx.consulta(f"SELECT CAST({mapa['DS_CORTE_INSTANTE']} AS STRING) AS c, COUNT(*) AS n, COUNT({mapa['DS_OBJETIVO']}) AS etiquetadas "
                           f"FROM `{cfg['proyecto']}.{f4['ml']}.{f4['vista_dataset']}` GROUP BY 1 ORDER BY 1")
        print("Instantes del conjunto PC4:", inst, "(esperado: TV-C0 295/295, TV-C1 374/374, C0 365/0)")
    except Exception as e:
        print("   ERROR al leer el conjunto predictivo:", str(e)[:200]); errores += 1
    print("\nRESULTADO:", "LISTO PARA EJECUTAR" if errores == 0 else f"{errores} diferencia(s): corregir config_final.json")
    return 1 if errores else 0


if __name__ == "__main__":
    sys.exit(main())
