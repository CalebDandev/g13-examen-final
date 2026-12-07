#!/usr/bin/env python3
"""Permisos del examen final, compatibles con la PC4:
  * fx_ml (vistas src_*) autorizado sobre pc4_curated y pc4_ml;
  * fx_bi autorizado sobre fx_ml, fx_control y pc4_control (lee acceso_segmento con SESSION_USER());
  * cuentas BI (config_cuentas.json > lectores_bi): READER solo en fx_bi (ya tienen bigquery.jobUser por la PC4).
Uso: python3 fx/configurar_permisos_fx.py [--entorno prueba]"""
from __future__ import annotations

import argparse

from google.cloud import bigquery

from comun import cargar_config


def autorizar(cli: bigquery.Client, proyecto: str, destino: str, origen: str) -> None:
    ds = cli.get_dataset(f"{proyecto}.{destino}")
    entrada = bigquery.AccessEntry(None, "dataset", {"dataset": {"projectId": proyecto, "datasetId": origen}, "targetTypes": ["VIEWS"]})
    if any(e.entity_type == "dataset" and e.entity_id.get("dataset", {}).get("datasetId") == origen for e in ds.access_entries):
        print(f"  ya autorizado: {origen} -> {destino}"); return
    ds.access_entries = list(ds.access_entries) + [entrada]
    cli.update_dataset(ds, ["access_entries"])
    print(f"  autorizado: vistas de {origen} pueden leer {destino}")


def lector(cli: bigquery.Client, proyecto: str, dataset: str, cuenta: str) -> None:
    ds = cli.get_dataset(f"{proyecto}.{dataset}")
    tipo = "groupByEmail" if cuenta.startswith("group:") else "userByEmail"
    correo = cuenta.split(":", 1)[-1]
    if any(e.entity_id == correo for e in ds.access_entries):
        return
    ds.access_entries = list(ds.access_entries) + [bigquery.AccessEntry("READER", tipo, correo)]
    cli.update_dataset(ds, ["access_entries"])
    print(f"  READER en {dataset}: (cuenta BI configurada)")  # no se imprime el correo


def main():
    ap = argparse.ArgumentParser(); ap.add_argument("--entorno", default="principal"); a = ap.parse_args()
    cfg = cargar_config(); p = cfg["proyecto"]; ds = cfg["entornos"][a.entorno]; f4 = cfg["fuentes_pc4"]
    cli = bigquery.Client(project=p, location=cfg["region"])
    autorizar(cli, p, f4["curated"], ds["ml"])
    autorizar(cli, p, f4["ml"], ds["ml"])
    autorizar(cli, p, ds["control"], ds["ml"])
    for destino in (ds["ml"], ds["control"], f4["control"]):
        autorizar(cli, p, destino, ds["bi"])
    for cuenta in cfg["cuentas"].get("lectores_bi", []):
        lector(cli, p, ds["bi"], cuenta)
    print("Permisos listos.")


if __name__ == "__main__":
    main()
