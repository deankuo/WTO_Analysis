"""Hybrid retrieval pipeline for WTO dispute documents.

Exposes a single function `retrieve()` that both tasks call.
Internally: routing (doc-type tiers) → small-pool shortcut, else
multi-query/HyDE → hybrid search → RRF → rerank → parent lookup.

Stores are loaded lazily on first call and kept in module-level singletons.
"""

import json
import logging
import pickle
import threading
import time
from typing import Dict, List, Literal, Optional

import cohere
from langchain_chroma import Chroma
from langchain_core.documents import Document
from langchain_core.prompts import ChatPromptTemplate
from langchain_classic.storage import LocalFileStore
from langchain_openai import ChatOpenAI, OpenAIEmbeddings

from rag.config import (
    BM25_INDEX_PATH,
    BM25_PER_CASE_PATH,
    CHROMA_COLLECTION_NAME,
    CHROMA_DB_DIR,
    COHERE_API_KEY,
    COHERE_SLEEP_SECONDS,
    DIRECT_FETCH_PROBE,
    EMBEDDING_MODEL,
    EXTRACTION_MODEL,
    INDUSTRY_BM25_WEIGHT,
    INDUSTRY_DOC_TYPE_TIERS,
    INDUSTRY_PRE_RERANK_K,
    INDUSTRY_SEMANTIC_WEIGHT,
    INDUSTRY_USE_HYDE,
    INDUSTRY_USE_MULTI_QUERY,
    NUM_QUERY_VARIANTS,
    PARENT_STORE_DIR,
    RERANK_MODEL,
    RRF_K,
    SEVERITY_AUTHORING_ENTITY_FILTER,
    SEVERITY_BM25_WEIGHT,
    SEVERITY_DOC_TYPE_FILTER,
    SEVERITY_PRE_RERANK_K,
    SEVERITY_SEMANTIC_WEIGHT,
    SEVERITY_USE_HYDE,
    SEVERITY_USE_MULTI_QUERY,
    THIRD_PARTY_AUTHORING_ENTITY_FILTER,
    THIRD_PARTY_BM25_WEIGHT,
    THIRD_PARTY_DOC_TYPE_FILTER,
    THIRD_PARTY_PRE_RERANK_K,
    THIRD_PARTY_SEMANTIC_WEIGHT,
    THIRD_PARTY_USE_HYDE,
    THIRD_PARTY_USE_MULTI_QUERY,
    TOP_K_FINAL,
)
from rag.schemas import QueryVariants

logger = logging.getLogger(__name__)

# ── Module-level singletons (lazy-loaded, thread-safe) ────────

_init_lock = threading.Lock()
_cohere_lock = threading.Lock()  # Serialize Cohere calls to avoid concurrent 429s
_vectorstore: Optional[Chroma] = None
_bm25_retriever = None
_bm25_per_case: Optional[Dict] = None
_parent_store: Optional[LocalFileStore] = None
_cohere_client: Optional[cohere.Client] = None
_query_llm = None


def _get_vectorstore() -> Chroma:
    global _vectorstore
    if _vectorstore is None:
        with _init_lock:
            if _vectorstore is None:  # Double-check after acquiring lock
                logger.info("Loading ChromaDB from %s ...", CHROMA_DB_DIR)
                embeddings = OpenAIEmbeddings(model=EMBEDDING_MODEL)
                _vectorstore = Chroma(
                    collection_name=CHROMA_COLLECTION_NAME,
                    persist_directory=CHROMA_DB_DIR,
                    embedding_function=embeddings,
                )
                logger.info("ChromaDB loaded.")
    return _vectorstore


def _get_bm25():
    global _bm25_retriever
    if _bm25_retriever is None:
        with _init_lock:
            if _bm25_retriever is None:
                logger.info("Loading BM25 index from %s ...", BM25_INDEX_PATH)
                with open(BM25_INDEX_PATH, "rb") as f:
                    _bm25_retriever = pickle.load(f)
                _bm25_retriever.k = 15  # Limit results per query
                logger.info("BM25 index loaded.")
    return _bm25_retriever


def _get_bm25_per_case() -> Dict:
    global _bm25_per_case
    if _bm25_per_case is None:
        with _init_lock:
            if _bm25_per_case is None:
                logger.info("Loading per-case BM25 from %s ...", BM25_PER_CASE_PATH)
                with open(BM25_PER_CASE_PATH, "rb") as f:
                    _bm25_per_case = pickle.load(f)
                logger.info("Per-case BM25 loaded (%d cases).", len(_bm25_per_case))
    return _bm25_per_case


def _get_parent_store() -> LocalFileStore:
    global _parent_store
    if _parent_store is None:
        with _init_lock:
            if _parent_store is None:
                logger.info("Loading LocalFileStore from %s ...", PARENT_STORE_DIR)
                _parent_store = LocalFileStore(root_path=PARENT_STORE_DIR)
                logger.info("LocalFileStore loaded.")
    return _parent_store


def _get_cohere() -> cohere.Client:
    global _cohere_client
    if _cohere_client is None:
        with _init_lock:
            if _cohere_client is None:
                _cohere_client = cohere.Client(api_key=COHERE_API_KEY)
    return _cohere_client


def _get_query_llm():
    global _query_llm
    if _query_llm is None:
        from rag.config import LLM_TIMEOUT
        _query_llm = ChatOpenAI(model=EXTRACTION_MODEL, temperature=0.7, request_timeout=LLM_TIMEOUT)
    return _query_llm


# ── Stage 1: Task-Based Routing ───────────────────────────────

def _get_routing_params(task: str) -> Dict:
    """Return task-specific retrieval parameters."""
    if task == "industry_extraction":
        return {
            "doc_type_tiers": INDUSTRY_DOC_TYPE_TIERS,
            "authoring_entity_filter": None,
            "bm25_weight": INDUSTRY_BM25_WEIGHT,
            "semantic_weight": INDUSTRY_SEMANTIC_WEIGHT,
            "use_hyde": INDUSTRY_USE_HYDE,
            "use_multi_query": INDUSTRY_USE_MULTI_QUERY,
            "pre_rerank_k": INDUSTRY_PRE_RERANK_K,
        }
    elif task == "severity_scoring":
        return {
            "doc_type_tiers": [SEVERITY_DOC_TYPE_FILTER],
            "authoring_entity_filter": SEVERITY_AUTHORING_ENTITY_FILTER,
            "bm25_weight": SEVERITY_BM25_WEIGHT,
            "semantic_weight": SEVERITY_SEMANTIC_WEIGHT,
            "use_hyde": SEVERITY_USE_HYDE,
            "use_multi_query": SEVERITY_USE_MULTI_QUERY,
            "pre_rerank_k": SEVERITY_PRE_RERANK_K,
        }
    elif task == "third_party_scoring":
        return {
            "doc_type_tiers": [THIRD_PARTY_DOC_TYPE_FILTER],
            "authoring_entity_filter": THIRD_PARTY_AUTHORING_ENTITY_FILTER,
            "bm25_weight": THIRD_PARTY_BM25_WEIGHT,
            "semantic_weight": THIRD_PARTY_SEMANTIC_WEIGHT,
            "use_hyde": THIRD_PARTY_USE_HYDE,
            "use_multi_query": THIRD_PARTY_USE_MULTI_QUERY,
            "pre_rerank_k": THIRD_PARTY_PRE_RERANK_K,
        }
    else:
        raise ValueError(f"Unknown task: {task!r}")


# ── Stage 2: Query Translation ────────────────────────────────

_MULTI_QUERY_PROMPT = ChatPromptTemplate.from_messages([
    ("system",
     "You are an expert in WTO trade disputes. Given the following search query, "
     "generate 3 different versions of this query that would help find relevant "
     "information in WTO dispute documents. Each version should approach the "
     "information need from a different angle."),
    ("human",
     "Original query: {query}\n\n"
     "Return exactly 3 alternative queries."),
])

_HYDE_PROMPT = ChatPromptTemplate.from_messages([
    ("system",
     "You are an expert in WTO trade disputes. Write a short paragraph (100-150 words) "
     "that would appear in a WTO consultation request with strong political framing. "
     "The paragraph should describe a trade dispute involving the following query context. "
     "Write as if you are the complainant country drafting the consultation request. "
     "Use formal WTO legal language."),
    ("human", "{query}"),
])


def _generate_query_variants(query: str) -> List[str]:
    """Generate multi-query variants + optional HyDE paragraph."""
    llm = _get_query_llm()
    structured = llm.with_structured_output(QueryVariants)
    try:
        result = structured.invoke(
            _MULTI_QUERY_PROMPT.format_messages(query=query)
        )
        variants = result.queries[:NUM_QUERY_VARIANTS]
    except Exception as e:
        logger.warning("Multi-query generation failed: %s — using original only", e)
        variants = []
    return variants


def _generate_hyde(query: str) -> Optional[str]:
    """Generate a hypothetical document for HyDE retrieval."""
    llm = _get_query_llm()
    try:
        result = llm.invoke(_HYDE_PROMPT.format_messages(query=query))
        return result.content.strip()
    except Exception as e:
        logger.warning("HyDE generation failed: %s", e)
        return None


# ── Stage 3: Hybrid Search ────────────────────────────────────

def _build_chroma_filter(
    case_id: str,
    doc_type_filter: Optional[List[str]],
    authoring_entity_filter: Optional[List[str]],
) -> Dict:
    """Build a ChromaDB $and filter dict."""
    conditions = [{"case_id": case_id}]
    if doc_type_filter:
        conditions.append({"doc_type": {"$in": doc_type_filter}})
    if authoring_entity_filter:
        conditions.append({"authoring_entity": {"$in": authoring_entity_filter}})

    if len(conditions) == 1:
        return conditions[0]
    return {"$and": conditions}


def _semantic_search(
    query: str,
    chroma_filter: Dict,
    k: int,
) -> List[Document]:
    """Run similarity search on ChromaDB with metadata filter."""
    vs = _get_vectorstore()
    try:
        return vs.similarity_search(query, k=k, filter=chroma_filter)
    except Exception as e:
        logger.warning("Semantic search failed: %s", e)
        return []


def _bm25_search(
    query: str,
    case_id: str,
    doc_type_filter: Optional[List[str]],
    authoring_entity_filter: Optional[List[str]],
    k: int,
) -> List[Document]:
    """Run BM25 search using per-case index (fast) or global fallback."""
    # Per-case index. Score only the chunks that pass the metadata filter: taking the
    # top-k over the whole case first and filtering afterwards drops the short request
    # documents, because panel-report chunks dominate the unfiltered ranking.
    def _passes(meta: Dict) -> bool:
        if doc_type_filter and meta.get("doc_type") not in doc_type_filter:
            return False
        if authoring_entity_filter and meta.get("authoring_entity") not in authoring_entity_filter:
            return False
        return True

    try:
        bm25_dict = _get_bm25_per_case()
        retriever = bm25_dict.get(case_id)
        if retriever is None:
            logger.warning("No BM25 index for case %s", case_id)
            return []
        allowed = [i for i, d in enumerate(retriever.docs) if _passes(d.metadata)]
        if not allowed:
            return []
        scores = retriever.vectorizer.get_scores(retriever.preprocess_func(query))
        allowed.sort(key=lambda i: scores[i], reverse=True)
        return [retriever.docs[i] for i in allowed[:k]]
    except FileNotFoundError:
        # Fallback to global BM25 if per-case not built yet
        logger.warning("Per-case BM25 not found, falling back to global index")
        try:
            raw_results = _get_bm25().invoke(query)
        except Exception as e:
            logger.warning("BM25 search failed: %s", e)
            return []
        return [d for d in raw_results
                if d.metadata.get("case_id") == case_id and _passes(d.metadata)][:k]
    except Exception as e:
        logger.warning("BM25 search failed: %s", e)
        return []


# ── Stage 4: RRF Fusion ──────────────────────────────────────

def _reciprocal_rank_fusion(
    result_lists: List[List[Document]],
    weights: List[float],
    k: int = RRF_K,
) -> List[Document]:
    """Fuse multiple ranked lists using weighted Reciprocal Rank Fusion.

    RRF_score(doc) = Σ weight_i / (k + rank_i)
    """
    fused_scores: Dict[str, float] = {}
    doc_map: Dict[str, Document] = {}

    for list_idx, docs in enumerate(result_lists):
        w = weights[list_idx]
        for rank, doc in enumerate(docs):
            doc_key = doc.metadata.get("parent_id", str(id(doc)))
            if doc_key not in fused_scores:
                fused_scores[doc_key] = 0.0
                doc_map[doc_key] = doc
            fused_scores[doc_key] += w / (k + rank)

    sorted_keys = sorted(fused_scores, key=fused_scores.get, reverse=True)
    return [doc_map[k] for k in sorted_keys]


# ── Stage 5: Cohere Rerank ────────────────────────────────────

def _rerank(
    query: str,
    documents: List[Document],
    top_n: int,
) -> List[Document]:
    """Rerank child chunks using Cohere. Thread-safe with serialized access."""
    if not documents:
        return []
    if len(documents) <= top_n:
        # Nothing to cut: reranking would only reorder what the LLM sees anyway.
        return documents

    co = _get_cohere()
    texts = [doc.page_content for doc in documents]

    for attempt in range(5):
        try:
            # Serialize Cohere calls to avoid concurrent 429s from multiple workers
            with _cohere_lock:
                response = co.rerank(
                    model=RERANK_MODEL,
                    query=query,
                    documents=texts,
                    top_n=min(top_n, len(texts)),
                )
            return [documents[r.index] for r in response.results]
        except Exception as e:
            if "429" in str(e) or "rate" in str(e).lower():
                wait = COHERE_SLEEP_SECONDS * (attempt + 1)
                logger.warning("Cohere rate limited (attempt %d/5), waiting %ds", attempt + 1, wait)
                time.sleep(wait)
            else:
                logger.warning("Cohere rerank failed: %s — returning unranked", e)
                return documents[:top_n]

    logger.warning("Cohere rerank exhausted retries — returning unranked")
    return documents[:top_n]


# ── Stage 6: Parent Lookup ────────────────────────────────────

def _lookup_parents(documents: List[Document]) -> List[str]:
    """Resolve child chunks to unique parent texts via LocalFileStore."""
    store = _get_parent_store()

    # Preserve order, deduplicate by parent_id
    parent_ids = list(dict.fromkeys(
        doc.metadata["parent_id"] for doc in documents
    ))

    parent_texts = []
    seen_texts = set()   # the same document can be filed in several case folders
    for pid in parent_ids:
        raw = store.mget([pid])[0]
        if raw:
            try:
                parent_data = json.loads(raw.decode("utf-8"))
                text = parent_data["text"]
                if text in seen_texts:
                    continue
                seen_texts.add(text)
                parent_texts.append(text)
            except (json.JSONDecodeError, KeyError) as e:
                logger.warning("Failed to parse parent %s: %s", pid, e)
        else:
            logger.warning("Parent %s not found in store", pid)

    return parent_texts


# ── Candidate pool probe (metadata only, no embedding) ───────

def _probe_candidates(chroma_filter: Dict, limit: int = DIRECT_FETCH_PROBE) -> List[Document]:
    """Fetch up to `limit` child chunks matching a metadata filter, without vector search."""
    vs = _get_vectorstore()
    try:
        got = vs.get(where=chroma_filter, include=["metadatas"], limit=limit)
    except Exception as e:
        logger.warning("Candidate probe failed: %s", e)
        return []
    return [Document(page_content="", metadata=m) for m in (got.get("metadatas") or []) if m]


# ── Public API ────────────────────────────────────────────────

def retrieve_with_info(
    query: str,
    case_id: str,
    task: Literal["industry_extraction", "severity_scoring", "third_party_scoring"],
    top_k_final: int = TOP_K_FINAL,
) -> tuple:
    """Like `retrieve`, but also returns how the context was obtained.

    Returns:
        (parent_texts, info) where info = {"doc_types": tier used (list or "any" or None),
        "mode": "direct" | "hybrid" | "none"}.
    """
    # ── Stage 1: Routing ──
    params = _get_routing_params(task)
    authoring_entity_filter = params["authoring_entity_filter"]
    bm25_weight = params["bm25_weight"]
    semantic_weight = params["semantic_weight"]
    pre_rerank_k = params["pre_rerank_k"]

    # ── Stage 1b: pick the first doc-type tier that has documents for this case ──
    doc_type_filter = None
    chroma_filter = None
    probe: List[Document] = []
    for tier in params["doc_type_tiers"]:
        chroma_filter = _build_chroma_filter(case_id, tier, authoring_entity_filter)
        probe = _probe_candidates(chroma_filter)
        if probe:
            doc_type_filter = tier
            break
    if not probe:
        logger.warning("No documents for case %s, task %s", case_id, task)
        return [], {"doc_types": None, "mode": "none"}

    info = {"doc_types": doc_type_filter if doc_type_filter else "any"}

    # ── Shortcut: small pool → return every parent, in document order ──
    n_parents = len({d.metadata.get("parent_id") for d in probe})
    if len(probe) < DIRECT_FETCH_PROBE and n_parents <= top_k_final:
        probe.sort(key=lambda d: str(d.metadata.get("parent_id")))
        info["mode"] = "direct"
        return _lookup_parents(probe), info

    # ── Stage 2: Query translation ──
    all_queries = [query]

    if params["use_multi_query"]:
        all_queries.extend(_generate_query_variants(query))

    if params["use_hyde"]:
        hyde_text = _generate_hyde(query)
        if hyde_text:
            all_queries.append(hyde_text)

    # ── Stage 3: Hybrid search (per query) ──
    result_lists: List[List[Document]] = []
    weights: List[float] = []

    for q in all_queries:
        result_lists.append(_semantic_search(q, chroma_filter, k=pre_rerank_k))
        weights.append(semantic_weight)

        result_lists.append(
            _bm25_search(q, case_id, doc_type_filter, authoring_entity_filter, k=pre_rerank_k))
        weights.append(bm25_weight)

    # ── Stage 4: RRF fusion ──
    top_children = _reciprocal_rank_fusion(result_lists, weights)[:pre_rerank_k]

    if not top_children:
        logger.warning("No results for case %s, task %s", case_id, task)
        return [], {"doc_types": info["doc_types"], "mode": "none"}

    # ── Stage 5: Cohere rerank ──
    reranked = _rerank(query, top_children, top_n=top_k_final)

    # ── Stage 6: Parent lookup ──
    info["mode"] = "hybrid"
    return _lookup_parents(reranked), info


def retrieve(
    query: str,
    case_id: str,
    task: Literal["industry_extraction", "severity_scoring", "third_party_scoring"],
    top_k_final: int = TOP_K_FINAL,
) -> List[str]:
    """Retrieve parent chunk texts relevant to a query for a given case.

    Returns:
        List of parent chunk texts (at most `top_k_final`).
    """
    return retrieve_with_info(query, case_id, task, top_k_final)[0]
