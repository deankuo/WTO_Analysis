# WTO Dispute Settlement Network Analysis & RAG System

## Project Overview

This project analyzes World Trade Organization (WTO) dispute settlement cases through:
1. **Social Network Analysis (SNA)**: Mapping relationships between countries in trade disputes
2. **Document Processing Pipeline**: Renaming, classifying, and extracting text from 9,417 PDFs across 626 cases
3. **RAG System**: Retrieval-augmented generation for LLM-based case severity comparison

**Data Source:** [WTO Dispute Settlement](https://www.wto.org/english/tratop_e/dispu_e/dispu_e.htm)

## Project Structure

```
WTO/
├── data/
│   ├── final/country_meta_1995_2024.csv      # Country-year panel (196 x 30 years, 77 cols)
│   ├── reference/wto_cases_v2.csv                # Case metadata (644 cases, 29 cols)
│   ├── wto_cases_harmonized.csv        # Harmonized case data with standardized names
│   ├── interim/wto_dyadic_v2.csv               # WTO dispute dyads (8,154 rows, 36 cols)
│   ├── final/wto_cases_enriched.csv          # Case metadata + severity + HS sections (644 rows) [ERGM]
│   ├── final/wto_dyadic_enriched.csv         # Case-dyad + severity by role + sector trade (8,154 rows) [ERGM]
│   ├── interim/bilateral_trade_wto.csv         # Dyad-year trade + ATOP + DESTA (545k rows)
│   ├── final/bilateral_trade_section_wto.csv # Dyad-year-section trade (6.4M rows)
│   ├── interim/desta_panel_1995_2025.csv       # DESTA trade agreement panel (235k rows)
│   ├── reference/wto_mem_list.csv                # WTO membership list (166 members)
│   ├── final/ergm_dyad_year_eun.csv          # ERGM base: ~545k directed dyad-years, EUN as unitary actor [ERGM]
│   ├── final/ergm_dyad_year_eu_disagg.csv    # ERGM base: EU disputes disaggregated to member states [ERGM]
│   └── output/
│       ├── industry_extraction.csv     # RAG: product descriptions, explicit HS codes (626 rows)
│       ├── case_hs_sections.csv        # RAG: HS section classification per case (626 rows)
│       ├── case_section_expanded.csv   # RAG: one row per case-section pair (3,003 rows)
│       └── severity_scores_raw.csv     # RAG: severity scoring, 4 dimensions (626 rows)
├── WTO_DSB_Cases/
│   └── [1-626]/                        # PDF documents by case number (9,417 files)
├── utils/
│   ├── filename_parser.py              # WTO filename pattern parsing (20+ patterns)
│   ├── text_cleaner.py                 # Content extraction & header cleaning
│   ├── processor.py                    # Main orchestrator, naming, output
│   └── document_stats.py               # Summary statistics over the processed JSONL
├── rag/
│   ├── config.py                       # All configuration (paths, models, tuning)
│   ├── schemas.py                      # Pydantic models for structured LLM output
│   ├── retrieval.py                    # Hybrid search (BM25 + semantic) + RRF + Cohere rerank
│   ├── task_a_industry.py              # Stage 1: RAG-based product extraction
│   ├── task_a_hs_classification.py     # Stage 2: HS section classification (no RAG)
│   ├── task_b_severity.py              # Severity scoring (3 dimensions)
│   ├── validation.py                   # Ground truth tests + quality metrics
│   └── run_all.py                      # Pipeline orchestrator
├── src/
│   ├── ingest.py                       # Authoring entity labeling + chunking + store building
│   ├── scrape_wto_cases.py             # Selenium scraper for WTO case metadata (644 cases)
│   ├── process_all.py                  # Process all 626 cases (or a subset with --cases)
│   ├── export_parentstore_sqlite.py    # Export parent store to SQLite (HF deployment)
│   ├── run_network_analysis.py         # Annual dispute-network metrics + plots (output/sna/)
│   ├── build_all_data.py               # Rebuild all analysis datasets in dependency order
│   ├── build_country_panel.py          # country_meta: WTO + ideal points + V-Dem + WDI/WGI + NMC + EUN
│   ├── build_desta_panel.py            # DESTA trade-agreement dyad-year panel
│   ├── build_dyadic_v2.py              # reference/wto_cases_v2.csv -> interim/wto_dyadic_v2.csv
│   ├── impute_eun_meta.py              # EUN aggregation rules (used by build_country_panel.py)
│   ├── build_baci_trade.py             # BACI trade aggregation (dual EU representation)
│   ├── build_dyadic_datasets.py        # Merge ATOP + DESTA + WTO filter
│   └── build_ergm_data.py              # ERGM data construction (cases + dyadic + panel datasets)
├── notebooks/                          # Step-by-step data construction with checks (call src/ functions)
│   ├── 01_country_panel.ipynb          # sources -> final/country_meta_1995_2024.csv
│   ├── 02_dyadic_trade.ipynb           # BACI + DESTA + ATOP + WTO filter -> interim/bilateral_trade_wto.csv
│   └── 03_cases_dyads_ergm.ipynb       # cases -> dyads -> ERGM datasets
├── R/                                  # Run from the repo root (open WTO.Rproj); paths are root-relative
│   ├── data_processing/                # data.Rmd, build_section_similarity.R, missing_data_log.R, visualization.R
│   ├── ergm/                           # sergm_analysis.R, tergm_analysis.R, ERGM.qmd
│   └── regression/                     # regression.R, test.R
├── output/
│   ├── graph/                          # Figures (R/data_processing/visualization.R, sergm_analysis.R)
│   ├── table/                          # LaTeX table templates
│   └── sna/                            # Network-analysis plots (src/run_network_analysis.py)
├── pyproject.toml / uv.lock            # Python dependencies (uv)
├── Data.md                             # Full data codebook
├── CLAUDE.md                           # Development guidance
└── README.md                           # This file
```

## Document Processing Pipeline

### What It Does

1. **Parses filenames** to extract structural metadata (case number, document class, variant, part)
2. **Extracts text** using PyPDFLoader, with OCR fallback (Tesseract) for scanned PDFs
3. **Reads first page** to extract date, WTO header codes, agreement indicators, document type
4. **Filters TOC pages** from long documents (>5 pages) using pattern detection
5. **Generates semantic filenames**: `DS{case}_SEQ{nn}_{DocType}[_Suffix].pdf`
6. **Outputs**: metadata CSV (no text), JSONL with clean text, rename manifest, third-party joiners, manual review list

### Preprocessing

- 63 PDFs pre-split on WTO website (2+ hyphens like `8-11-00.pdf`) were manually combined back into single files (folders 8, 99, 302, 457)
- Text cleaned via 10-step pipeline: header boilerplate removal, footnote removal, non-English line filtering, page number removal, punctuation artifact cleanup — all optimized for RAG embeddings

### Processing Statistics (March 2026)

- **Total documents**: 9,417 PDFs across 626 cases
- **Successfully classified**: 9,414 (99.97%)
- **Manual review**: 3 files (non-English cross-references)
- **Document types**: 42 types
- **Date coverage**: ~90% (multilingual + inheritance)
- **Third-party joinings**: 1,036 entries detected
- **Multi-part documents**: Automatic inheritance working

### Naming Convention

| Pattern | Example |
|---------|---------|
| Base document | `DS135_SEQ04_Note_By_Secretariat.pdf` |
| With variant | `DS626_SEQ02_Request_For_Consultations_Corr.pdf` |
| Multi-part | `DS135_SEQ13_Report_Of_Panel_00.pdf` |
| Duplicate type | `DS135_SEQ05_Communication_From_Chairman_Of_Panel_00.pdf` |

### Quick Start

```bash
# Process a sample (subset runs must write somewhere other than data/WTO)
uv run python src/process_all.py --cases 135 624 625 626 --output-dir output/sample

# Process all 626 cases (dry run)
uv run python src/process_all.py

# Execute renames
uv run python src/process_all.py --rename
```

## RAG System

Retrieval-augmented generation system for two analytical tasks:

**Task A — Industry/HS Classification** (two stages):
1. RAG-based extraction of product descriptions and explicit HS codes from dispute documents
2. Classification into HS sections (0-21) via deterministic lookup or LLM; section 0 = general/systemic/services
   - Two independent classifications: `title_hs_sections` (from `product` column, ground truth) vs `hs_sections` (from RAG)

**Note:** RAG pipeline processes DS1-DS626 only (documents collected up to DS626). Cases DS627+ have metadata but no PDFs.

**Task B — Severity Scoring**:
Scores political framing intensity on 4 dimensions (`rhetorical_aggressiveness`, `systemic_reach`, `escalation_ultimatum`, `domestic_victimhood`) using only the complainant's own documents. Raw scores in `severity_scores_raw.csv`; post-hoc z-score normalization (within-complainant + within-sector) deferred until third-party scoring is complete.

### Architecture

```
Retrieval pipeline (retrieval.py):
  Query → Multi-query expansion → Hybrid search (ChromaDB + BM25) → RRF fusion → Cohere rerank → Parent chunk lookup

Pre-built stores (data/stores/, read-only):
  chroma_db/      — Child chunk vectors (text-embedding-3-small)
  parent_store/   — Parent chunk texts (65k entries, LocalFileStore)
  bm25_index.pkl  — BM25 index (1.3 GB)
```

### Running the RAG Pipeline

```bash
# Set API keys
export OPENAI_API_KEY="..."
export COHERE_API_KEY="..."

# Run individual steps
python -m rag.run_all industry              # Task A Stage 1: extract products
python -m rag.run_all hs                    # Task A Stage 2: classify HS sections
python -m rag.run_all severity              # Task B: score severity
python -m rag.run_all validate              # Quality report

# Run everything
python -m rag.run_all all

# Options
python -m rag.run_all industry --cases 379 436 18   # Specific cases
python -m rag.run_all all --workers 8                # More parallelism
python -m rag.run_all all --fresh                    # Ignore checkpoints
```

### RAG Outputs

| File | Rows | Description |
|------|------|-------------|
| `data/output/industry_extraction.csv` | 626 | Products, explicit HS codes, systemic/services flags |
| `data/output/case_hs_sections.csv` | 626 | HS sections per case (title ground truth + RAG + case_type) |
| `data/output/case_section_expanded.csv` | 3,003 | One row per case-section pair (sections 1–21) |
| `data/output/severity_scores_raw.csv` | 626 | 4 dimensions + composite severity score (raw, un-normalized) |

## ERGM Data Construction

Builds analysis-ready datasets for Exponential Random Graph Model (ERGM) and dyadic regression.

### Output Datasets

| File | Unit | Rows | Description |
|------|------|------|-------------|
| `data/final/wto_cases_enriched.csv` | Case | 644 | `wto_cases_v2` + severity + HS sections + `consultation_year` |
| `data/final/wto_dyadic_enriched.csv` | Case-dyad | 8,154 | `wto_dyadic_v2` + severity by role + disputed sector trade (t, t-1, t-2, t-3) |
| `data/final/ergm_dyad_year_eun.csv` | Directed dyad-year | ~545k | Full universe from `bilateral_trade_wto`; EU as unitary actor (EUN) |
| `data/final/ergm_dyad_year_eu_disagg.csv` | Directed dyad-year | ~545k | EU disputes disaggregated to individual EU member state rows |

### Key Design Decisions

- **Universe**: `bilateral_trade_wto` (all WTO-member directed dyad-years, 1995–2024)
- **Outcome**: `has_dispute` = 1 when exporter filed a complaint against importer in year t
- **Severity**: `dyadic_severity` assigned by relationship role — complainant-respondent: case score; third_party-respondent: 0.5 (placeholder until TP scoring complete); complainant-third_party: 0
- **Multiple cases per dyad-year**: two versions — `_max` (most severe) and `_avg` (average)
- **Trade lags**: t-1, t-2, t-3 for trade covariates; backward imputation: 1995→NaN, 1996→t-2=t-3=t-1, 1997→t-3=t-2
- **Node attributes**: contemporaneous (year t), from `final/country_meta_1995_2024.csv` (48 columns, suffixed `_1`/`_2`)
- **EU DESTA fix**: EUN rows inherit `label=1` if any EU member state has a trade agreement with the partner country
- **EU node attributes**: gdp + pop summed from member states; other vars averaged
- **EU disaggregation rule**: 395 EUN-only cases → expand to all EU members; 37 mixed cases (EUN + individual members) → drop EUN row, keep individual members; 30 individual-EU-member-only cases → unchanged
- **Taiwan**: NaN for UN voting ideal points (`idealpointfp/all/legacy`) — not a UN member

### Running

```bash
# Step-by-step (recommended — verify each stage)
uv run python src/build_all_data.py        # rebuild every dataset in order
uv run jupyter lab notebooks/              # same steps, one by one, with checks

# Production script
python src/build_ergm_data.py
```

## Social Network Analysis

### Network Model

- **Nodes**: Countries/entities
- **Edge Types**:
  - Complainant <-> Respondent: Conflict (red)
  - Complainant <-> Third Party: Cooperation (green)
  - Respondent <-> Third Party: Complex (orange)
- **Community Detection**: Louvain algorithm with modified modularity for signed networks

### Key Metrics

- Conflict density, modularity, centrality, betweenness
- Balanced/unbalanced triangle analysis
- Community detection with internal relation typing

## Research Objectives

1. Map and analyze relationships between countries in WTO dispute cases
2. Identify patterns in trade conflicts and cooperation
3. Build LLM-as-judge system for case severity comparison:
   - Severity relative to complainant's historical cases
   - Severity compared to similar industry cases
4. Develop predictive models for dispute outcomes

## Datasets

### Panel Data

| File | Unit | Rows | Cols | Sources |
|------|------|------|------|---------|
| `data/final/country_meta_1995_2024.csv` | Country-year | 5,880 | 77 | WTO, WDI, WGI, UN Voting, V-Dem, COW NMC, EU/ATOP |
| `data/reference/wto_panel_1995_2024.csv` | Country-year | 5,880 | 18 | WTO subset of above |
| `data/reference/wto_mem_list.csv` | WTO member | 166 | 5 | WTO official records |

### Dyadic Data

| File | Unit | Rows | Description |
|------|------|------|-------------|
| `data/interim/wto_dyadic_v2.csv` | Case-dyad | 8,154 | WTO dispute country pairs with case metadata (36 cols) |
| `data/interim/bilateral_trade_wto.csv` | Directed dyad-year | 545,333 | BACI trade + ATOP alliances + DESTA agreements, WTO-filtered |
| `data/final/bilateral_trade_section_wto.csv` | Directed dyad-year-section | 6,374,486 | Sector-level trade, WTO-filtered |
| `data/interim/desta_panel_1995_2025.csv` | Undirected dyad-year | 235,011 | DESTA trade agreement panel |

### WTO Case Data

- **644 cases** (DS1–DS644) in `reference/wto_cases_v2.csv`: complainant, respondent, third parties, product, dispute_stage, current_status, key facts, summary (29 columns)
- **Country name harmonization**: European Communities → European Union, Turkey → Türkiye
- **9,417 PDFs** across 626 folders (DS1–DS626), processed into 42 document types
- RAG pipeline limited to DS1–DS626 (documents collected); cases DS627+ have metadata only
- Coverage: 1995–2024

> See [`data/Data.md`](data/Data.md) for the full variable codebook, source citations, and systematic missing data documentation.

## Environment Setup

### Python Dependencies

Dependencies are managed with [uv](https://docs.astral.sh/uv/) (`pyproject.toml` + `uv.lock`).

```bash
uv sync                                   # create .venv and install everything (incl. Jupyter)
uv run python -m rag.run_all validate     # run any script inside the environment
uv run jupyter lab                        # notebooks
```

`chromadb`, `langchain-*` and `rank-bm25` are pinned to the versions that built `data/stores/`;
bump them only together with a re-ingest. On Apple Silicon use a native (arm64) Python —
`uv venv --python cpython-3.12-macos-aarch64-none` — because recent `onnxruntime` has no Intel-mac wheels.

### System Dependencies (for OCR)

```bash
# macOS
brew install tesseract poppler

# Ubuntu/Debian
sudo apt-get install tesseract-ocr poppler-utils

# Windows
# Download from: https://github.com/UB-Mannheim/tesseract/wiki
```

### Environment Variables

Create `.env` file:
```
OPENAI_API_KEY=your_key_here
COHERE_API_KEY=your_key_here        # For reranking (free tier sufficient)
LANGCHAIN_API_KEY=your_key_here     # Optional, for LangSmith tracing
```
