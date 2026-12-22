"""
Dyadic Dataset Aggregation Pipeline

Merges bilateral trade data with trade dependence, ATOP alliances, DESTA trade
agreements and WTO membership into analysis-ready directed dyad-year datasets.

Steps (each a function; shown one by one in notebooks/02_dyadic_trade.ipynb):
  1. add_trade_dependence  (exports_ij + imports_i_from_j) / GDP_i     key: exporter, year
  2. merge_atop            ATOP 5.1 directed dyad-years; 2019-2024 carried forward from
                           2018; unmatched dyads with COW codes = not allied (0)
                                                                     key: exporter_ccode, importer_ccode, year
  3. merge_desta           undirected DESTA panel matched in both directions;
                           unmatched dyads = no agreement (label 0)  key: exporter, importer, year
  4. filter_wto_members    keep dyad-years where both sides are WTO members that year

Inputs:
  data/interim/bilateral_trade_aggregate.csv, data/interim/bilateral_trade_by_section.csv  (build_baci_trade.py)
  data/final/country_meta_1995_2024.csv   (build_country_panel.py)
  data/interim/desta_panel_1995_2025.csv    (build_desta_panel.py)
  data/raw/ATOP_5.1/atop5_1ddyr.csv, data/reference/wto_mem_list.csv

Outputs:
  data/interim/bilateral_trade_wto.csv          (WTO-filtered aggregate)
  data/final/bilateral_trade_section_wto.csv  (WTO-filtered section-level)
"""

import os
import numpy as np
import pandas as pd

BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DATA_DIR = os.path.join(BASE_DIR, "data")

ATOP_COLS = ["atopally", "defense", "offense", "neutral", "nonagg", "consul"]
DESTA_COLS = [
    "label", "number", "base_treaty", "name", "entry_type", "typememb",
    "depth_index", "depth_rasch", "flexrigid", "flexescape", "enforce", "enforce01",
]


# -- Step 1: Trade dependence ------------------------------------------------

def add_trade_dependence(trade: pd.DataFrame, meta: pd.DataFrame = None) -> pd.DataFrame:
    """
    trade_dependence_ij = (exports_ij + imports_i_from_j) / GDP_i.

    Computed here, from the finished country panel, instead of in build_baci_trade.py:
    the panel's EUN GDP is itself imputed from member states *after* the BACI step, so
    computing it there left EUN (and any country added to the panel later) empty.
    BACI values are in thousand USD, GDP in million USD -> divide by gdp * 1000.
    Must run before the WTO filter (imports are looked up from the reverse dyad).
    """
    if meta is None:
        meta = pd.read_csv(os.path.join(DATA_DIR, "final/country_meta_1995_2024.csv"),
                           usecols=["iso3c", "year", "gdp"])
    n = len(trade)
    rev = trade[["year", "exporter", "importer", "total_trade_ij"]].rename(
        columns={"exporter": "importer", "importer": "exporter",
                 "total_trade_ij": "_imports_i_from_j"})
    out = trade.merge(rev, on=["year", "exporter", "importer"], how="left")
    out["_imports_i_from_j"] = out["_imports_i_from_j"].fillna(0)
    out = out.merge(meta[["iso3c", "year", "gdp"]].rename(columns={"iso3c": "exporter", "gdp": "_gdp"}),
                    on=["exporter", "year"], how="left")
    assert len(out) == n
    out["trade_dependence"] = np.where(
        out["_gdp"].notna() & (out["_gdp"] > 0),
        (out["total_trade_ij"] + out["_imports_i_from_j"]) / (out["_gdp"] * 1000),
        np.nan,
    )
    print(f"  trade_dependence: {out['trade_dependence'].notna().sum():,} of {n:,} rows filled")
    return out.drop(columns=["_imports_i_from_j", "_gdp"])


# -- Step 2: Merge ATOP ------------------------------------------------------

def merge_atop(trade: pd.DataFrame) -> pd.DataFrame:
    """
    Merge ATOP 5.1 directed-dyad-year alliance data.
    stateA -> exporter_ccode, stateB -> importer_ccode.
    Forward-fills 2019-2024 from 2018 (ATOP's last year).
    """
    atop = pd.read_csv(os.path.join(DATA_DIR, "raw", "ATOP_5.1", "atop5_1ddyr.csv"))
    atop = atop[["stateA", "stateB", "year"] + ATOP_COLS].copy()

    # Forward-fill 2019-2024
    atop_last = atop[atop["year"] == 2018].copy()
    fill_chunks = []
    for y in range(2019, 2025):
        chunk = atop_last.copy()
        chunk["year"] = y
        fill_chunks.append(chunk)
    atop = pd.concat([atop, *fill_chunks], ignore_index=True)
    atop = atop[atop["year"] >= 1995]

    # Merge on ccode
    trade = trade.merge(
        atop,
        left_on=["exporter_ccode", "importer_ccode", "year"],
        right_on=["stateA", "stateB", "year"],
        how="left",
    ).drop(columns=["stateA", "stateB"])

    # ATOP only contains allied dyads — fill 0 for unmatched with valid ccodes
    has_both = trade["exporter_ccode"].notna() & trade["importer_ccode"].notna()
    no_match = trade["atopally"].isna()
    for col in ATOP_COLS:
        trade.loc[has_both & no_match, col] = 0

    n_ally = (trade["atopally"] == 1).sum()
    n_not = (trade["atopally"] == 0).sum()
    n_na = trade["atopally"].isna().sum()
    print(f"  ATOP: allied={n_ally:,}, not allied={n_not:,}, missing ccode={n_na:,}")

    return trade


# -- Step 3: Merge DESTA -----------------------------------------------------

def merge_desta(trade: pd.DataFrame, desta: pd.DataFrame) -> pd.DataFrame:
    """
    Merge DESTA trade agreement panel (undirected) to directed trade data.

    DESTA is undirected (country1 < country2 alphabetically), but trade data
    is directed (exporter -> importer). We merge both directions:
    - Try exporter=iso3_1, importer=iso3_2 first
    - Then fill remaining with exporter=iso3_2, importer=iso3_1

    This ensures CHN->AUS gets the same DESTA data as AUS->CHN.
    """
    desta_merge = desta[["iso3_1", "iso3_2", "year"] + DESTA_COLS].copy()

    # Direction 1: exporter=iso3_1, importer=iso3_2
    merged = trade.merge(
        desta_merge,
        left_on=["exporter", "importer", "year"],
        right_on=["iso3_1", "iso3_2", "year"],
        how="left",
    ).drop(columns=["iso3_1", "iso3_2"])

    # Direction 2: fill NaN from reverse direction
    unmatched = merged["label"].isna()
    desta_reverse = desta_merge.rename(columns={"iso3_1": "iso3_2", "iso3_2": "iso3_1"})
    reverse_match = trade.loc[unmatched].merge(
        desta_reverse,
        left_on=["exporter", "importer", "year"],
        right_on=["iso3_1", "iso3_2", "year"],
        how="left",
    ).drop(columns=["iso3_1", "iso3_2"])

    # Fill in the DESTA columns from reverse match
    for col in DESTA_COLS:
        merged.loc[unmatched, col] = reverse_match[col].values

    # Dyads with valid ISO3 but no DESTA match -> label=0 (no trade agreement)
    has_both_iso3 = trade["exporter"].notna() & trade["importer"].notna()
    still_na = merged["label"].isna()
    merged.loc[has_both_iso3 & still_na, "label"] = 0

    n_has = (merged["label"] == 1).sum()
    n_not = (merged["label"] == 0).sum()
    n_na = merged["label"].isna().sum()
    print(f"  DESTA: has agreement={n_has:,}, no agreement={n_not:,}, unmapped={n_na:,}")

    return merged


# -- Step 4: WTO Membership Filter -------------------------------------------

def filter_wto_members(
    trade: pd.DataFrame, exporter_col: str = "exporter", importer_col: str = "importer"
) -> pd.DataFrame:
    """
    Filter to keep only rows where both exporter and importer are WTO members
    in the given year (time-varying membership).
    """
    wto_mem = pd.read_csv(os.path.join(DATA_DIR, "reference/wto_mem_list.csv"))
    join_map = wto_mem.set_index("iso3c")["year"].to_dict()

    exp_join = trade[exporter_col].map(join_map).fillna(9999)
    imp_join = trade[importer_col].map(join_map).fillna(9999)
    mask = (trade["year"] >= exp_join) & (trade["year"] >= imp_join)

    filtered = trade[mask].copy()
    print(f"  WTO filter: {len(trade):,} -> {len(filtered):,} ({len(trade) - len(filtered):,} excluded)")

    return filtered


# -- Main ---------------------------------------------------------------------

def main():
    print("=" * 60)
    print("Dyadic Dataset Aggregation Pipeline")
    print("=" * 60)

    # Step 1: DESTA panel (built by src/build_desta_panel.py)
    print("\n[1/5] Loading DESTA panel...")
    desta = pd.read_csv(os.path.join(DATA_DIR, "interim/desta_panel_1995_2025.csv"))
    print(f"  DESTA panel: {len(desta):,} rows")

    # Step 2: Load base trade data, recompute trade dependence from the current panel
    print("\n[2/5] Loading bilateral trade data...")
    trade_agg = pd.read_csv(os.path.join(DATA_DIR, "interim/bilateral_trade_aggregate.csv"))
    trade_sec = pd.read_csv(os.path.join(DATA_DIR, "interim/bilateral_trade_by_section.csv"))
    print(f"  Aggregate: {len(trade_agg):,} rows")
    print(f"  Section:   {len(trade_sec):,} rows")
    trade_agg = add_trade_dependence(trade_agg)

    # Step 3: Merge ATOP into aggregate
    print("\n[3/5] Merging ATOP alliances...")
    trade_agg = merge_atop(trade_agg)

    # Step 4: Merge DESTA into aggregate
    print("\n[4/5] Merging DESTA trade agreements...")
    trade_agg = merge_desta(trade_agg, desta)

    # Step 5: WTO membership filter
    print("\n[5/5] Filtering by WTO membership...")
    trade_wto = filter_wto_members(trade_agg)
    trade_sec_wto = filter_wto_members(trade_sec)

    # Save outputs
    print("\nSaving outputs...")

    agg_path = os.path.join(DATA_DIR, "interim/bilateral_trade_wto.csv")
    trade_wto.to_csv(agg_path, index=False)
    print(f"  Saved: {agg_path} ({len(trade_wto):,} rows, {len(trade_wto.columns)} cols)")

    sec_path = os.path.join(DATA_DIR, "final/bilateral_trade_section_wto.csv")
    trade_sec_wto.to_csv(sec_path, index=False)
    print(f"  Saved: {sec_path} ({len(trade_sec_wto):,} rows)")

    # Verification
    print("\n--- Verification ---")
    for code in ["USA", "FRA", "IND", "CHN", "DEU"]:
        rows = trade_wto[trade_wto["exporter"] == code]
        desta_match = (rows["label"] == 1).sum()
        atop_match = (rows["atopally"] == 1).sum()
        print(f"  {code}: {len(rows):,} rows, DESTA={desta_match:,}, ATOP allied={atop_match:,}")

    # Spot-check: USA->CHN and CHN->USA should have same DESTA
    for e, i in [("USA", "CHN"), ("CHN", "USA")]:
        row = trade_wto[(trade_wto["exporter"] == e) & (trade_wto["importer"] == i) & (trade_wto["year"] == 2015)]
        if len(row):
            r = row.iloc[0]
            print(f"  {e}->{i} 2015: label={r['label']}, depth_rasch={r.get('depth_rasch', 'N/A')}")

    print("\nDone!")


if __name__ == "__main__":
    main()
