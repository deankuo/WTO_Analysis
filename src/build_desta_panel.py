#!/usr/bin/env python3
"""
Build the DESTA trade-agreement panel  data/interim/desta_panel_1995_2025.csv
(undirected dyad-year: one row per country pair and year, 1995-2025).

Sources (data/raw/DESTA/):
  desta_list_of_treaties_dyads.csv   one row per treaty x country pair, with signature year
  desta_indices.csv                  depth / flexibility / enforcement indices per treaty

Steps (functions, so notebooks/02_dyadic_trade.ipynb can show each one):
  1. load_treaty_dyads   join indices onto treaty dyads          key: number, base_treaty
  2. one_treaty_per_year sort each pair alphabetically; if a pair signs several treaties
                         in one year keep the deepest (treaties without an index only
                         when the pair has no rated treaty that year)
  3. expand_panel        pair x year grid from the first DESTA year to 2025, treaty
                         attributes forward-filled from the signature year onward
  4. add_codes           ISO numeric -> ISO3 (country_converter) -> COW ccode (country_meta)

`label` = 1 once the pair has ANY treaty in DESTA. (It used to be "has a depth index",
which coded accession and consolidated treaties - they carry no index of their own - as
"no agreement".) Accessions inherit the depth / flexibility / enforcement indices of
their base treaty; treaties DESTA never coded keep NaN indices with label = 1.

Usage:
    python src/build_desta_panel.py            # dry run, compares with the file on disk
    python src/build_desta_panel.py --write
"""

import argparse
import os

import country_converter as coco
import numpy as np
import pandas as pd

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DATA = os.path.join(BASE, "data")
OUT_PATH = os.path.join(DATA, "interim/desta_panel_1995_2025.csv")

INDEX_COLS = ["depth_index", "depth_rasch", "flexrigid", "flexescape", "enforce", "enforce01"]
TREATY_COLS = ["number", "base_treaty", "name", "entry_type", "typememb"] + INDEX_COLS
FIRST_YEAR, LAST_YEAR = 1995, 2025


def load_treaty_dyads() -> pd.DataFrame:
    """Treaty x country-pair rows with the treaty's indices attached."""
    dyads = pd.read_csv(os.path.join(DATA, "raw", "DESTA", "desta_list_of_treaties_dyads.csv"),
                        encoding="latin-1")
    idx = pd.read_csv(os.path.join(DATA, "raw", "DESTA", "desta_indices.csv"))
    idx = idx[["number", "base_treaty"] + INDEX_COLS]
    assert not idx.duplicated(["number", "base_treaty"]).any()
    out = dyads.merge(idx, on=["number", "base_treaty"], how="left")
    assert len(out) == len(dyads)

    # Accessions (and some consolidated versions) are not coded separately in the indices
    # file: a country joining an existing agreement is bound by that agreement, so those
    # rows inherit the indices of their base treaty (`inherited_depth` = 1).
    base = idx[idx["number"].astype(str) == idx["base_treaty"].astype(str)]
    base = base.dropna(subset=["depth_rasch"]).set_index("base_treaty")[INDEX_COLS]
    assert base.index.is_unique
    missing = out["depth_rasch"].isna() & out["base_treaty"].isin(base.index)
    out.loc[missing, INDEX_COLS] = base.loc[out.loc[missing, "base_treaty"]].values
    out["inherited_depth"] = missing.astype(int)
    return out


def one_treaty_per_year(df: pd.DataFrame) -> pd.DataFrame:
    """Undirected pairs (country1 < country2), one treaty per pair-year (the deepest)."""
    df = df.copy()
    swap = df["country1"] > df["country2"]
    df.loc[swap, ["country1", "country2", "iso1", "iso2"]] = \
        df.loc[swap, ["country2", "country1", "iso2", "iso1"]].values
    # NaN depth first, so that keep="last" picks the deepest *rated* treaty when there is one
    df = df.sort_values(["country1", "country2", "year", "depth_rasch"], na_position="first")
    return df.drop_duplicates(["country1", "country2", "year"], keep="last")


def expand_panel(df: pd.DataFrame) -> pd.DataFrame:
    """Pair x year grid; a treaty's attributes apply from its signature year onward."""
    pairs = df[["country1", "country2", "iso1", "iso2"]].drop_duplicates()
    assert not pairs.duplicated(["country1", "country2"]).any()
    years = np.arange(int(df["year"].min()), LAST_YEAR + 1)
    panel = pairs.iloc[np.repeat(np.arange(len(pairs)), len(years))].copy()
    panel["year"] = np.tile(years, len(pairs))
    panel = panel.merge(df[["country1", "country2", "year"] + TREATY_COLS],
                        on=["country1", "country2", "year"], how="left")
    panel = panel.sort_values(["country1", "country2", "year"])
    panel[TREATY_COLS] = panel.groupby(["country1", "country2"])[TREATY_COLS].ffill()
    panel["label"] = panel["number"].notna().astype(int)
    return panel[panel["year"] >= FIRST_YEAR]


def add_codes(panel: pd.DataFrame) -> pd.DataFrame:
    """DESTA iso1/iso2 are ISO 3166-1 numeric (not BACI codes): map to ISO3, then to COW."""
    cc = coco.CountryConverter()
    codes = set(panel["iso1"].dropna()) | set(panel["iso2"].dropna())
    to_iso3 = {}
    for code in codes:
        iso3 = cc.convert(int(code), src="ISOnumeric", to="ISO3")
        if iso3 != "not found":
            to_iso3[code] = iso3
    to_iso3[158] = "TAW"   # the panel uses TAW for Taiwan

    meta = pd.read_csv(os.path.join(DATA, "final/country_meta_1995_2024.csv"), usecols=["iso3c", "ccode"])
    to_ccode = meta.drop_duplicates().set_index("iso3c")["ccode"].to_dict()

    panel = panel.copy()
    for k in ("1", "2"):
        panel[f"iso3_{k}"] = panel[f"iso{k}"].map(to_iso3)
        panel[f"ccode{k}"] = panel[f"iso3_{k}"].map(to_ccode)
        panel[f"baci_code{k}"] = panel[f"iso{k}"]     # legacy column name; holds the ISO numeric code
    cols = ["country1", "country2", "year", "label", "iso3_1", "iso3_2",
            "baci_code1", "baci_code2", "ccode1", "ccode2"] + TREATY_COLS
    return panel[cols].reset_index(drop=True)


def build() -> pd.DataFrame:
    return add_codes(expand_panel(one_treaty_per_year(load_treaty_dyads())))


def main():
    ap = argparse.ArgumentParser(description="Build the DESTA dyad-year panel")
    ap.add_argument("--write", action="store_true")
    args = ap.parse_args()

    panel = build()
    print(f"DESTA panel: {len(panel):,} rows, {panel[['country1', 'country2']].drop_duplicates().shape[0]:,} pairs")
    print(f"  label=1: {(panel['label'] == 1).sum():,}   of which without depth index: "
          f"{((panel['label'] == 1) & panel['depth_rasch'].isna()).sum():,}")
    print(f"  unmapped ISO3: {sorted(set(panel.loc[panel['iso3_1'].isna(), 'country1']) | set(panel.loc[panel['iso3_2'].isna(), 'country2']))}")
    if os.path.exists(OUT_PATH):
        old = pd.read_csv(OUT_PATH)
        key = ["country1", "country2", "year"]
        m = panel.merge(old, on=key, how="outer", suffixes=("", "_old"), indicator=True)
        print(f"  vs file on disk: rows {len(old):,} -> {len(panel):,}; keys only-new/only-old: "
              f"{(m['_merge'] == 'left_only').sum()}/{(m['_merge'] == 'right_only').sum()}; "
              f"label changed: {(m['label'] != m['label_old']).sum():,}; "
              f"treaty changed: {((m['number'] != m['number_old']) & ~(m['number'].isna() & m['number_old'].isna())).sum():,}")
    if args.write:
        panel.to_csv(OUT_PATH, index=False)
        print(f"Saved -> {OUT_PATH}")
    else:
        print("Dry run. Pass --write to save.")


if __name__ == "__main__":
    main()
