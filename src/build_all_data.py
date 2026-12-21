#!/usr/bin/env python3
"""
Rebuild every analysis dataset in dependency order.

  0. build_baci_trade.py      raw BACI -> bilateral_trade_aggregate / _by_section,
                              eu_membership, baci_to_iso3_mapping   (slow; only with --baci)
  1. build_dyadic_v2.py       wto_cases_v2 -> wto_dyadic_v2 (case dyads)
  2. build_country_panel.py   -> country_meta_1995_2024 (needs 1 for participation counts,
                              eu_membership from 0 for the EUN rows)
  3. build_desta_panel.py     -> desta_panel_1995_2025 (needs 2 for COW codes)
  4. build_dyadic_datasets.py -> bilateral_trade_wto, bilateral_trade_section_wto
                              (needs 0, 2 for GDP, 3)
  5. build_ergm_data.py       -> wto_cases_enriched, wto_dyadic_enriched,
                              ergm_dyad_year_eun, ergm_dyad_year_eu_disagg
                              (needs 1, 2, 4 and the RAG outputs in data/output/)

Usage:
    python src/build_all_data.py            # steps 1-5
    python src/build_all_data.py --baci     # steps 0-5

The notebooks in notebooks/ walk through the same steps with checks.
"""

import argparse
import os
import subprocess
import sys

SRC = os.path.dirname(os.path.abspath(__file__))

STEPS = [
    ("build_dyadic_v2.py", []),
    ("build_country_panel.py", ["--write"]),
    ("build_desta_panel.py", ["--write"]),
    ("build_dyadic_datasets.py", []),
    ("build_ergm_data.py", []),
]


def main():
    ap = argparse.ArgumentParser(description="Rebuild all analysis datasets in order")
    ap.add_argument("--baci", action="store_true", help="also re-aggregate raw BACI (slow)")
    args = ap.parse_args()
    steps = ([("build_baci_trade.py", [])] if args.baci else []) + STEPS
    for i, (script, extra) in enumerate(steps, 1):
        print(f"\n{'=' * 70}\n[{i}/{len(steps)}] {script} {' '.join(extra)}\n{'=' * 70}", flush=True)
        subprocess.run([sys.executable, os.path.join(SRC, script), *extra], check=True)
    print("\nAll datasets rebuilt.")


if __name__ == "__main__":
    main()
