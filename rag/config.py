"""Configuration for WTO RAG system.

All paths, model names, API keys, and tuning constants live here.
Retrieval, extraction, and scoring modules import from this file.
"""

import os
from pathlib import Path

# ── Project root ──────────────────────────────────────────────
PROJECT_ROOT = Path(__file__).resolve().parent.parent

# ── API keys (from environment / .env) ────────────────────────
try:
    from dotenv import load_dotenv
    load_dotenv(PROJECT_ROOT / ".env")   # does not override variables already exported
except ImportError:
    pass
OPENAI_API_KEY = os.getenv("OPENAI_API_KEY")
ANTHROPIC_API_KEY = os.getenv("ANTHROPIC_API_KEY")
COHERE_API_KEY = os.getenv("COHERE_API_KEY")

# ── LangSmith tracing (disable if no API key) ────────────────
if not os.getenv("LANGCHAIN_API_KEY"):
    os.environ["LANGCHAIN_TRACING_V2"] = "false"

# ── Models ────────────────────────────────────────────────────
EMBEDDING_MODEL = "text-embedding-3-small"
# gpt-5-mini (used for the March 2026 runs) was retired by OpenAI and now returns 404.
# Rows produced after the switch carry the model name in the `model` column of the outputs.
EXTRACTION_MODEL = "gpt-5.4-mini"       # Task A industry extraction
CLASSIFICATION_MODEL = "gpt-5.4-mini"   # Task A HS classification
SEVERITY_MODEL = "gpt-5.4-mini"         # Task B severity scoring
LEGACY_MODEL = "gpt-5-mini"             # label for rows produced before the switch
RERANK_MODEL = "rerank-v3.5"                      # Cohere reranking

# ── Store paths (pre-built, read-only) ────────────────────────
CHROMA_DB_DIR = str(PROJECT_ROOT / "data" / "stores" / "chroma_db")
PARENT_STORE_DIR = str(PROJECT_ROOT / "data" / "stores" / "parent_store")
BM25_INDEX_PATH = str(PROJECT_ROOT / "data" / "stores" / "bm25_index.pkl")
BM25_PER_CASE_PATH = str(PROJECT_ROOT / "data" / "stores" / "bm25_per_case.pkl")
CHROMA_COLLECTION_NAME = "wto_child_chunks"

# ── Data paths ────────────────────────────────────────────────
JSONL_PATH = str(PROJECT_ROOT / "data" / "WTO" / "wto_documents_full.jsonl")
LABELED_JSONL_PATH = str(PROJECT_ROOT / "data" / "WTO" / "wto_documents_labeled.jsonl")
CASES_CSV_PATH = str(PROJECT_ROOT / "data" / "reference/wto_cases_v2.csv")
HS_MAPPING_PATH = str(PROJECT_ROOT / "data" / "reference/hs_section_mapping.json")
OUTPUT_DIR = str(PROJECT_ROOT / "data" / "output")

# ── Chunking params (must match ingest.py values) ────────────
SHORT_DOC_TOKEN_THRESHOLD = 6000
PARENT_CHUNK_SIZE = 6000
PARENT_CHUNK_OVERLAP = 800
CHILD_CHUNK_SIZE = 1200
CHILD_CHUNK_OVERLAP = 200

# ── Retrieval tuning ─────────────────────────────────────────
# Task-specific routing defaults
# Doc-type tiers for industry extraction, tried in order: the first tier that has any
# document for the case is used. Every WTO case has a consultation request (WT/DSn/1),
# but 30 cases in the collected corpus are missing that PDF, so we fall back to the
# panel request, then the reports, then any document of the case.
# (The stores use `Report_Of_Panel`; the old value `Panel_Report` matched nothing.)
INDUSTRY_DOC_TYPE_TIERS = [
    ["Request_For_Consultations"],
    ["Request_For_Establishment_Of_Panel"],
    ["Report_Of_Panel", "Report_Of_Appellate_Body", "Appellate_Body_Report_And_Panel_Report"],
    None,   # any document type
]
INDUSTRY_DOC_TYPE_FILTER = INDUSTRY_DOC_TYPE_TIERS[0]
INDUSTRY_BM25_WEIGHT = 0.5
INDUSTRY_SEMANTIC_WEIGHT = 0.5
INDUSTRY_USE_HYDE = False
INDUSTRY_USE_MULTI_QUERY = False    # Title + single query is sufficient
INDUSTRY_PRE_RERANK_K = 15

SEVERITY_DOC_TYPE_FILTER = ["Request_For_Consultations"]
SEVERITY_AUTHORING_ENTITY_FILTER = ["complainant"]
SEVERITY_BM25_WEIGHT = 0.3
SEVERITY_SEMANTIC_WEIGHT = 0.7
SEVERITY_USE_HYDE = True
SEVERITY_USE_MULTI_QUERY = False
SEVERITY_PRE_RERANK_K = 15

THIRD_PARTY_DOC_TYPE_FILTER = ["Request_To_Join_Consultations"]
THIRD_PARTY_AUTHORING_ENTITY_FILTER = ["third_party"]
THIRD_PARTY_BM25_WEIGHT = 0.5
THIRD_PARTY_SEMANTIC_WEIGHT = 0.5
THIRD_PARTY_USE_HYDE = False
THIRD_PARTY_USE_MULTI_QUERY = False
THIRD_PARTY_PRE_RERANK_K = 10

TOP_K_FINAL = 8          # Final parent chunks returned to LLM
# If the filtered candidate pool of a case has at most TOP_K_FINAL parent chunks, they are
# returned directly (no embedding / vector search / BM25 / HyDE / rerank): ranking cannot
# change which chunks the LLM sees. DIRECT_FETCH_PROBE is how many child chunks we probe.
DIRECT_FETCH_PROBE = 300
RRF_K = 60               # RRF smoothing constant
NUM_QUERY_VARIANTS = 3   # Multi-query expansion count

# ── RAG document coverage ───────────────────────────────────
MAX_CASE_NUM = 626   # Documents collected up to DS626; cases 627+ have no PDFs

# ── Batch processing ─────────────────────────────────────────
COHERE_SLEEP_SECONDS = 6   # Rate limit pause between rerank calls
LLM_BATCH_PAUSE = 0.5      # Pause between LLM calls
LLM_TIMEOUT = 120           # Seconds before an LLM call times out
CHECKPOINT_EVERY = 10      # Write intermediate results every N cases
MAX_WORKERS = 4            # Parallel threads for LLM calls
MAX_CONTEXT_CHARS = 50000  # Max chars of retrieved context passed to LLM
