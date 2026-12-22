#!/usr/bin/env python3
"""
Build the country-year panel  data/final/country_meta_1995_2024.csv  (196 countries x 30 years).

Each step is a function so that notebooks/01_country_panel.ipynb can run and inspect
them one by one. Steps (every merge is a left join onto the 5,880-row skeleton and is
asserted not to change the row count):

  1. skeleton            country universe + EU/euro membership  <- reference/wto_panel_1995_2024.csv
                         (static columns only: names, codes, eu_member, euro_*)
  2. WTO membership      wto_member, wto_accession_year         <- reference/wto_mem_list.csv        key: iso3c
  3. WTO participation   complainant/respondent/third_party flags, wto_participant,
                         cum_* (cumulative number of distinct cases)
                                                                <- interim/wto_dyadic_v2.csv       key: iso3c, year
  4. UN ideal points                                            <- raw/UN Voting/IdealPoint.dta       key: ccode, year
  5. V-Dem v15           democracy indices + election dummies   <- raw/V-Dem/...           key: ccode=COWcode, year
  6. WDI / WGI           economy, governance, geography         <- raw/WorldBank/wdi.csv       key: iso3c, year
  7. COW NMC 6.0         cinc, milex, ...                       <- raw/COW/NMC-60-abridged.csv key: ccode, year
  8. EUN imputation      EU-as-one-actor rows aggregated from member states
                                                                <- reference/eu_membership_1995_2024.csv

Run order of the whole data pipeline: see src/build_all_data.py.

Usage:
    python src/build_country_panel.py            # dry run: build, compare with file on disk
    python src/build_country_panel.py --write    # overwrite data/final/country_meta_1995_2024.csv
"""

import argparse
import os
import sys

import numpy as np
import pandas as pd

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from impute_eun_meta import impute_eun  # noqa: E402

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DATA = os.path.join(BASE, "data")
OUT_PATH = os.path.join(DATA, "final/country_meta_1995_2024.csv")

YEARS = range(1995, 2025)

# Non-state WTO members get project-specific codes (no ISO3 / COW code of their own).
SPECIAL_CODES = {
    "EU":           {"iso3c": "EUN", "ccode": 999},
    "Hong Kong":    {"iso3c": "HKG", "ccode": 998},
    "Macao, China": {"iso3c": "MAC", "ccode": 997},
}

SKELETON_COLS = ["country", "iso3c", "ccode", "stateabb", "un_country_name", "year",
                 "eu_member", "euro_join_year", "euro_member"]

VDEM_COLS = ["year", "COWcode", "v2x_polyarchy", "v2x_libdem", "v2x_regime",
             "v2eltype_0", "v2eltype_1", "v2eltype_6", "v2eltype_7"]

NMC_COLS = ["ccode", "year", "cinc", "milex", "milper", "pec", "tpop", "upop"]

# Final column order (kept identical to the file the R scripts already read).
COLUMN_ORDER = [
    "country", "iso3c", "ccode", "stateabb", "un_country_name", "year",
    "wto_member", "wto_accession_year", "complainant", "respondent", "third_party",
    "wto_participant", "eu_member", "euro_join_year", "euro_member",
    "idealpointfp", "idealpointall", "idealpointlegacy", "nvotesfp", "qofp", "q5fp",
    "q10fp", "q50fp", "q90fp", "q95fp", "q100fp", "nvotesall", "qoall", "q5all", "q10all",
    "q50all", "q90all", "q95all", "q100all", "nvotesLegacy",
    "COWcode", "v2x_polyarchy", "v2x_libdem", "v2x_regime", "v2eltype_0", "v2eltype_1",
    "v2eltype_6", "v2eltype_7", "is_leg_elec", "is_pres_elec", "election_binary",
    "gdp", "gdppc", "pop", "gdp_growth_rate", "trade", "fdi", "fdi_inflow_usd",
    "exp_share", "imp_share", "unemployment_rate", "voice", "stability", "efficiency",
    "reg_quality", "law", "corruption", "region", "longitude", "latitude", "income",
    "log_gdppc", "log_pop", "cinc", "milex", "milper", "pec", "tpop", "upop",
    "cum_complainant", "cum_respondent", "cum_third_party",
]


def p(*parts):
    return os.path.join(DATA, *parts)


def _left_merge(panel, other, **kw):
    """Left merge that must not add or drop panel rows (guards against duplicate keys)."""
    n = len(panel)
    out = panel.merge(other, how="left", **kw)
    assert len(out) == n, f"merge changed row count {n} -> {len(out)} (duplicate keys?)"
    return out


# ── Step 1 ────────────────────────────────────────────────────────────────────
def load_skeleton() -> pd.DataFrame:
    """Country-year skeleton: 196 countries x 1995-2024 with names, codes, EU/euro status."""
    sk = pd.read_csv(p("reference/wto_panel_1995_2024.csv"))[SKELETON_COLS].copy()
    for country, codes in SPECIAL_CODES.items():
        mask = sk["country"] == country
        sk.loc[mask, "iso3c"] = codes["iso3c"]
        sk.loc[mask, "ccode"] = codes["ccode"]
    sk["ccode"] = sk["ccode"].fillna(-1).astype(int)
    assert not sk.duplicated(["country", "year"]).any()
    assert not sk.duplicated(["iso3c", "year"]).any()
    assert sk["iso3c"].notna().all()
    return sk


# ── Step 2 ────────────────────────────────────────────────────────────────────
def add_wto_membership(panel: pd.DataFrame) -> pd.DataFrame:
    """wto_accession_year from reference/wto_mem_list.csv; wto_member = 1 from the accession year on."""
    mem = pd.read_csv(p("reference/wto_mem_list.csv"))[["iso3c", "year"]]
    mem = mem.rename(columns={"year": "wto_accession_year"})
    assert not mem["iso3c"].duplicated().any()
    out = _left_merge(panel, mem, on="iso3c")
    out["wto_member"] = (out["year"] >= out["wto_accession_year"]).astype(int)  # NaN -> 0
    return out


# ── Step 3 ────────────────────────────────────────────────────────────────────
def annual_participation(dyadic: pd.DataFrame) -> pd.DataFrame:
    """Number of distinct cases per (iso3c, year) in each role, from the case-dyad file.

    Year = year consultations were requested. Roles:
      complainant  = country1 of complainant-respondent rows
      respondent   = country2 of complainant-respondent rows
      third party  = country1 of third_party-respondent rows
    """
    d = dyadic.copy()
    d["year"] = pd.to_datetime(d["consultations_requested"], format="mixed", errors="coerce").dt.year
    d = d.dropna(subset=["year"])
    d["year"] = d["year"].astype(int)
    cr = d[d["relationship"] == "complainant-respondent"]
    tp = d[d["relationship"] == "third_party-respondent"]

    def count(df, col, name):
        return (df.groupby([col, "year"])["case"].nunique().reset_index()
                  .rename(columns={col: "iso3c", "case": name}))

    out = (count(cr, "iso3_1", "n_complainant")
           .merge(count(cr, "iso3_2", "n_respondent"), on=["iso3c", "year"], how="outer")
           .merge(count(tp, "iso3_1", "n_third_party"), on=["iso3c", "year"], how="outer"))
    return out.fillna(0).astype({"n_complainant": int, "n_respondent": int, "n_third_party": int})


def add_wto_participation(panel: pd.DataFrame, dyadic: pd.DataFrame = None) -> pd.DataFrame:
    """Yearly role flags, ever-participated flag and cumulative distinct-case counts."""
    if dyadic is None:
        dyadic = pd.read_csv(p("interim/wto_dyadic_v2.csv"))
    ann = annual_participation(dyadic)
    unknown = set(ann["iso3c"]) - set(panel["iso3c"])
    assert not unknown, f"dispute participants missing from the panel: {unknown}"

    out = _left_merge(panel, ann, on=["iso3c", "year"])
    n_cols = ["n_complainant", "n_respondent", "n_third_party"]
    out[n_cols] = out[n_cols].fillna(0).astype(int)
    out = out.sort_values(["iso3c", "year"])

    out["complainant"] = (out["n_complainant"] > 0).astype(int)
    out["respondent"] = (out["n_respondent"] > 0).astype(int)
    out["third_party"] = (out["n_third_party"] > 0).astype(int)
    for role in ["complainant", "respondent", "third_party"]:
        out[f"cum_{role}"] = out.groupby("iso3c")[f"n_{role}"].cumsum()
    any_role = out[["complainant", "respondent", "third_party"]].max(axis=1)
    # 1 from the first year the country takes part in any dispute, in any role
    out["wto_participant"] = any_role.groupby(out["iso3c"]).cummax()
    return out.drop(columns=n_cols).sort_index()


# ── Step 4 ────────────────────────────────────────────────────────────────────
def add_ideal_points(panel: pd.DataFrame) -> pd.DataFrame:
    """UN General Assembly ideal points (Bailey, Strezhnev & Voeten). Key: COW ccode + year."""
    un = pd.read_stata(p("raw", "UN Voting", "IdealPoint.dta")).drop(columns=["countryname", "iso3c"])
    un = un[un["year"].isin(YEARS)]
    assert not un.duplicated(["ccode", "year"]).any()
    return _left_merge(panel, un, on=["ccode", "year"])


# ── Step 5 ────────────────────────────────────────────────────────────────────
def add_vdem(panel: pd.DataFrame) -> pd.DataFrame:
    """V-Dem v15 indices and national election dummies. Key: ccode = COWcode, year."""
    vdem = pd.read_csv(p("raw", "V-Dem", "V-Dem-Core-v15.csv"), usecols=VDEM_COLS, low_memory=False)
    vdem = vdem[vdem["year"].isin(YEARS) & vdem["COWcode"].notna()].copy()
    # lower-house legislative election (rounds 1/2), presidential election (rounds 1/2)
    vdem["is_leg_elec"] = vdem[["v2eltype_0", "v2eltype_1"]].max(axis=1).fillna(0).astype(int)
    vdem["is_pres_elec"] = vdem[["v2eltype_6", "v2eltype_7"]].max(axis=1).fillna(0).astype(int)
    vdem["election_binary"] = vdem[["is_leg_elec", "is_pres_elec"]].max(axis=1).astype(int)
    assert not vdem.duplicated(["COWcode", "year"]).any()
    return _left_merge(panel, vdem, left_on=["ccode", "year"], right_on=["COWcode", "year"])


# ── Step 6 ────────────────────────────────────────────────────────────────────
def add_wdi(panel: pd.DataFrame) -> pd.DataFrame:
    """World Bank WDI + WGI (built by R/data_processing/data.Rmd). Key: iso3c + year."""
    wdi = pd.read_csv(p("raw", "WorldBank", "wdi.csv")).drop(columns=["country"])
    assert not wdi.duplicated(["iso3c", "year"]).any()
    # data.Rmd entered Taiwan's coordinates the wrong way round (latitude 120.96).
    swapped = wdi["latitude"].abs() > 90
    wdi.loc[swapped, ["longitude", "latitude"]] = wdi.loc[swapped, ["latitude", "longitude"]].values
    return _left_merge(panel, wdi, on=["iso3c", "year"])


# ── Step 7 ────────────────────────────────────────────────────────────────────
def add_nmc(panel: pd.DataFrame) -> pd.DataFrame:
    """COW National Material Capabilities 6.0 (ends 2016). Key: ccode + year."""
    nmc = pd.read_csv(p("raw", "COW", "NMC-60-abridged.csv"))[NMC_COLS]
    nmc = nmc[nmc["year"] >= 1995]
    assert not nmc.duplicated(["ccode", "year"]).any()
    return _left_merge(panel, nmc, on=["ccode", "year"])


# ── Step 8 ────────────────────────────────────────────────────────────────────
def add_eun(panel: pd.DataFrame) -> pd.DataFrame:
    """Fill the EUN rows from member states (see impute_eun_meta.py for the rules)."""
    eu_mem = pd.read_csv(p("reference/eu_membership_1995_2024.csv"))
    return impute_eun(panel, eu_mem)


# ── Pipeline ──────────────────────────────────────────────────────────────────
def build(verbose: bool = True) -> pd.DataFrame:
    steps = [("WTO membership", add_wto_membership), ("WTO participation", add_wto_participation),
             ("UN ideal points", add_ideal_points), ("V-Dem", add_vdem),
             ("WDI/WGI", add_wdi), ("COW NMC", add_nmc)]
    panel = load_skeleton()
    if verbose:
        print(f"skeleton: {panel.shape[0]:,} rows, {panel['iso3c'].nunique()} countries")
    for name, fn in steps:
        panel = fn(panel)
        if verbose:
            print(f"+ {name:<18} -> {panel.shape[1]} columns")
    if verbose:
        print("+ EUN imputation")
        panel = add_eun(panel)
    else:
        import contextlib, io
        with contextlib.redirect_stdout(io.StringIO()):
            panel = add_eun(panel)
    assert set(panel.columns) == set(COLUMN_ORDER), set(panel.columns) ^ set(COLUMN_ORDER)
    return panel[COLUMN_ORDER].sort_values(["country", "year"]).reset_index(drop=True)


def compare(new: pd.DataFrame, old: pd.DataFrame) -> pd.DataFrame:
    """Per-column count of cells that differ between two panels (aligned on iso3c, year)."""
    a = new.set_index(["iso3c", "year"]).sort_index()
    b = old.set_index(["iso3c", "year"]).sort_index()
    assert a.index.equals(b.index), "country-year keys differ"
    rows = []
    for c in COLUMN_ORDER:
        if c in ("iso3c", "year"):
            continue
        x, y = a[c], b[c]
        if pd.api.types.is_numeric_dtype(x) and pd.api.types.is_numeric_dtype(y):
            same = np.isclose(x.astype(float), y.astype(float), rtol=1e-6, atol=1e-9, equal_nan=True)
        else:
            same = (x.astype(object) == y.astype(object)) | (x.isna() & y.isna())
        diff = ~pd.Series(np.asarray(same), index=a.index)
        if diff.any():
            rows.append({"column": c, "n_diff": int(diff.sum()),
                         "countries": ", ".join(sorted(set(diff[diff].index.get_level_values(0))))[:80]})
    return pd.DataFrame(rows, columns=["column", "n_diff", "countries"])


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--write", action="store_true", help=f"overwrite {OUT_PATH}")
    args = ap.parse_args()

    panel = build()
    print(f"\nBuilt panel: {panel.shape[0]:,} rows x {panel.shape[1]} columns")
    if os.path.exists(OUT_PATH):
        diff = compare(panel, pd.read_csv(OUT_PATH))
        print("\nDifferences from the file on disk:")
        print(diff.to_string(index=False) if len(diff) else "  none")
    if args.write:
        panel.to_csv(OUT_PATH, index=False)
        print(f"\nSaved -> {OUT_PATH}")
    else:
        print("\nDry run. Pass --write to save.")


if __name__ == "__main__":
    main()
