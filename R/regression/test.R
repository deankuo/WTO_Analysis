# Export similarity x WTO membership -> WTO dispute initiation
# Unit: directed dyad-year (country1 = potential complainant, country2 = potential respondent)
#   Sections 1-6: 1995-2020, existing export_similarity file (aggregate + raw/man)
#   Section 7   : 1996-2024, HS-section similarity built from BACI (src/build_section_similarity.R)
# Controls follow tergm_analysis.R (Model 4 specification); see section 4b.
library(haven)
library(tidyverse)
library(lubridate)
library(data.table)
library(fixest)
library(modelsummary)

EXPAND_EU <- TRUE   # TRUE: EU-filed disputes assigned to every EU member state that year

# ---------------------------------------------------------------------------
# 1. Export similarity (COW codes; (A,B) and (B,A) carry the same values)
# ---------------------------------------------------------------------------
df <- read.csv("./data/similarity/export_similarity_1962_2020.csv")

sim <- df %>%
  filter(year >= 1994, year <= 2020) %>%          # keep 1994 so 1995 has a t-1 lag
  select(ccode1 = country1, ccode2 = country2, year,
         sim_exports = exports, sim_trade = trade,
         sim_man = manexports, sim_raw = rawexports) %>%
  arrange(ccode1, ccode2, year) %>%
  group_by(ccode1, ccode2) %>%
  mutate(across(starts_with("sim_"),
                ~ if_else(lag(year) == year - 1, lag(.x), NA_real_),
                .names = "{.col}_l1")) %>%
  ungroup() %>%
  filter(year >= 1995)

# ---------------------------------------------------------------------------
# 2. WTO membership (country-year)
# ---------------------------------------------------------------------------
wto <- read.csv("./data/reference/wto_panel_1995_2024.csv") %>%
  filter(ccode > 0) %>%                           # drop EU aggregate (ccode = -1)
  select(ccode, year, wto_member) %>%
  distinct()

# ---------------------------------------------------------------------------
# 3. Dispute initiation: complainant -> respondent, by consultation-request year
# ---------------------------------------------------------------------------
eu <- read.csv("./data/reference/eu_membership_1995_2024.csv") %>%
  filter(eu_member == 1) %>%
  select(eu_ccode = ccode, year)

cr <- read.csv("./data/interim/wto_dyadic_v2.csv", check.names = FALSE) %>%
  filter(relationship == "complainant-respondent") %>%
  mutate(year = year(dmy(consultations_requested))) %>%
  select(case, ccode1, ccode2, year)

if (EXPAND_EU) {
  expand_side <- function(d, side) {
    col <- sym(side)
    eu_rows <- d %>%
      filter(!!col == 999) %>%
      inner_join(eu, by = "year", relationship = "many-to-many") %>%
      mutate(!!col := eu_ccode) %>%
      select(-eu_ccode)
    bind_rows(filter(d, !!col != 999), eu_rows)
  }
  cr <- cr %>% expand_side("ccode1") %>% expand_side("ccode2")
}

disputes <- cr %>%
  filter(ccode1 != 999, ccode2 != 999, ccode1 != ccode2) %>%
  group_by(ccode1, ccode2, year) %>%
  summarise(n_disputes = n_distinct(case), .groups = "drop") %>%
  mutate(dispute = 1L)

# ---------------------------------------------------------------------------
# 4. Merge -> analysis dataset
# ---------------------------------------------------------------------------
dat <- sim %>%
  left_join(rename(wto, ccode1 = ccode, wto1 = wto_member), by = c("ccode1", "year")) %>%
  left_join(rename(wto, ccode2 = ccode, wto2 = wto_member), by = c("ccode2", "year")) %>%
  left_join(disputes, by = c("ccode1", "ccode2", "year")) %>%
  mutate(
    across(c(wto1, wto2), ~ replace_na(.x, 0L)),
    both_wto   = as.integer(wto1 == 1 & wto2 == 1),
    dispute    = replace_na(dispute, 0L),
    n_disputes = replace_na(n_disputes, 0L),
    dyad_id    = paste(ccode1, ccode2, sep = "_")
  ) %>%
  filter(!is.na(sim_exports_l1))

# Disputes lost in the merge (country not in similarity data, e.g. Hong Kong, Taiwan, or missing lag)
cat("Dispute dyad-years in source:", nrow(disputes),
    "| matched in analysis data:", sum(dat$dispute), "\n")
print(count(dat, both_wto, dispute))

# ---------------------------------------------------------------------------
# 4b. Controls (following tergm_analysis.R, Model 4)
# ---------------------------------------------------------------------------
# TERGM term                         -> regression control
#   nodeocov/nodeicov log_gdppc, log_pop -> log_gdppc_1/_2, log_pop_1/_2
#   absdiff log_gdppc, log_pop           -> gdppc_gap, pop_gap
#   nodeocov log_cum_complainant         -> log_cum_comp_1  (lagged t-1, see below)
#   nodeicov log_cum_respondent          -> log_cum_resp_2  (lagged t-1)
#   nodeocov/nodeicov v2x_polyarchy      -> polyarchy_1/_2
#   nodeocov election_binary             -> election_1
#   edgecov ideal_dist                   -> ideal_dist
#   edgecov trade (log(trade + 1))       -> log_trade
#   edgecov ally / pta                   -> atopally, pta_exists          (members only)
#   edgecov hhi / export_conc / import_dep -> trade_hhi, max_export_conc,
#                                            max_reverse_dep              (members only)
#   memory(stability) / delrecip         -> lag_dispute_ij / lag_dispute_ji
# Deviation from the TERGM: cum_* counts include year-t cases, which would mechanically
# include the DV here, so they enter at t-1.
# ATOP / DESTA / section concentration come from final/ergm_dyad_year_eun.csv, whose universe is
# member dyads only -> those controls are used only in members-only models.

meta <- read.csv("./data/final/country_meta_1995_2024.csv") %>%
  filter(ccode > 0, ccode < 900) %>%
  select(ccode, year, log_gdppc, log_pop, v2x_polyarchy, election_binary,
         idealpointfp, cum_complainant, cum_respondent) %>%
  group_by(ccode) %>%
  arrange(year, .by_group = TRUE) %>%
  fill(log_gdppc, log_pop, .direction = "downup") %>%
  mutate(
    election_binary = replace_na(election_binary, 0L),
    log_cum_comp_l1 = lag(log1p(cum_complainant), default = 0),
    log_cum_resp_l1 = lag(log1p(cum_respondent), default = 0)
  ) %>%
  ungroup()

meta1 <- meta %>% select(ccode1 = ccode, year, log_gdppc_1 = log_gdppc, log_pop_1 = log_pop,
                         polyarchy_1 = v2x_polyarchy, election_1 = election_binary,
                         ip_1 = idealpointfp, log_cum_comp_1 = log_cum_comp_l1)
meta2 <- meta %>% select(ccode2 = ccode, year, log_gdppc_2 = log_gdppc, log_pop_2 = log_pop,
                         polyarchy_2 = v2x_polyarchy, ip_2 = idealpointfp,
                         log_cum_resp_2 = log_cum_resp_l1)

# Directed trade i -> j for all dyads (not WTO-filtered); no recorded flow = 0
trade_all <- fread("./data/interim/bilateral_trade_aggregate.csv",
                   select = c("year", "exporter_ccode", "importer_ccode", "total_trade_ij"))
trade_all <- trade_all[!is.na(exporter_ccode) & !is.na(importer_ccode),
                       .(log_trade = log1p(sum(total_trade_ij, na.rm = TRUE))),
                       by = .(ccode1 = as.integer(exporter_ccode),
                              ccode2 = as.integer(importer_ccode), year)]

# Member-dyad controls from the ERGM panel (NA rules as in tergm_analysis.R section 2)
dyad_ctrl <- fread("./data/final/ergm_dyad_year_eun.csv",
                   select = c("year", "exporter_ccode", "importer_ccode", "atopally", "label",
                              "trade_hhi", "max_export_conc", "max_reverse_dep"))
dyad_ctrl <- unique(dyad_ctrl[!is.na(exporter_ccode) & !is.na(importer_ccode)],
                    by = c("year", "exporter_ccode", "importer_ccode"))
dyad_ctrl <- dyad_ctrl[, .(ccode1 = as.integer(exporter_ccode), ccode2 = as.integer(importer_ccode),
                           year,
                           atopally        = fcoalesce(as.numeric(atopally), 0),
                           pta_exists      = fcoalesce(as.numeric(label), 0),
                           trade_hhi       = fcoalesce(trade_hhi, 0),
                           max_export_conc = fcoalesce(max_export_conc, 0),
                           max_reverse_dep = fcoalesce(max_reverse_dep, 0))]

lag_disp <- disputes %>% transmute(ccode1, ccode2, year = year + 1L, lag_dispute_ij = 1L)
lag_disp_rev <- disputes %>%
  transmute(c1 = ccode2, c2 = ccode1, year = year + 1L, lag_dispute_ji = 1L) %>%
  rename(ccode1 = c1, ccode2 = c2)

add_controls <- function(d) {
  d %>%
    left_join(meta1, by = c("ccode1", "year")) %>%
    left_join(meta2, by = c("ccode2", "year")) %>%
    left_join(as_tibble(trade_all), by = c("ccode1", "ccode2", "year")) %>%
    left_join(as_tibble(dyad_ctrl), by = c("ccode1", "ccode2", "year")) %>%
    left_join(lag_disp, by = c("ccode1", "ccode2", "year")) %>%
    left_join(lag_disp_rev, by = c("ccode1", "ccode2", "year")) %>%
    mutate(
      gdppc_gap  = abs(log_gdppc_1 - log_gdppc_2),
      pop_gap    = abs(log_pop_1 - log_pop_2),
      ideal_dist = abs(ip_1 - ip_2),
      log_trade  = replace_na(log_trade, 0),
      across(c(lag_dispute_ij, lag_dispute_ji), ~ replace_na(.x, 0L))
    ) %>%
    select(-ip_1, -ip_2)
}

dat <- add_controls(dat)

setFixest_fml(
  ..ctrl     = ~ log_trade + log_gdppc_1 + log_gdppc_2 + log_pop_1 + log_pop_2 +
                 gdppc_gap + pop_gap + log_cum_comp_1 + log_cum_resp_2 +
                 polyarchy_1 + polyarchy_2 + election_1 + ideal_dist +
                 lag_dispute_ij + lag_dispute_ji,
  ..ctrl_mem = ~ atopally + pta_exists + trade_hhi + max_export_conc + max_reverse_dep
)

ctrl_labels <- c(
  log_trade = "log Trade i->j", log_gdppc_1 = "log GDPpc (complainant)",
  log_gdppc_2 = "log GDPpc (respondent)", log_pop_1 = "log Pop (complainant)",
  log_pop_2 = "log Pop (respondent)", gdppc_gap = "|GDPpc gap|", pop_gap = "|Pop gap|",
  log_cum_comp_1 = "log cum. complainant (t-1)", log_cum_resp_2 = "log cum. respondent (t-1)",
  polyarchy_1 = "Polyarchy (complainant)", polyarchy_2 = "Polyarchy (respondent)",
  election_1 = "Election year (complainant)", ideal_dist = "UN ideal point distance",
  lag_dispute_ij = "Dispute i->j (t-1)", lag_dispute_ji = "Dispute j->i (t-1)",
  atopally = "ATOP alliance", pta_exists = "PTA", trade_hhi = "Trade HHI",
  max_export_conc = "Max export conc.", max_reverse_dep = "Max reverse dep."
)

# ---------------------------------------------------------------------------
# 5. Regressions: dispute_t ~ similarity_{t-1} x both_WTO_t + controls
#    SEs clustered by directed dyad
# ---------------------------------------------------------------------------
# NOTE: disputes can only be filed between WTO members, so dispute = 1 never occurs when
# both_wto = 0. The interaction therefore compares the similarity slope among member pairs
# against a structurally-zero baseline. In logit the both_wto main effect is quasi-separated;
# LPM is the main spec, and m4/m5 (members-only) give the substantive similarity effect.

m1 <- feols(dispute ~ sim_exports_l1 * both_wto + ..ctrl | year,
            data = dat, cluster = ~dyad_id)

m2 <- feols(dispute ~ sim_exports_l1 * both_wto + ..ctrl | year + ccode1 + ccode2,
            data = dat, cluster = ~dyad_id)

m3 <- feglm(dispute ~ sim_exports_l1 * both_wto + ..ctrl | year,
            data = dat, family = binomial("logit"), cluster = ~dyad_id)

dat_mem <- filter(dat, both_wto == 1)

m4_sub <- feols(dispute ~ sim_exports_l1 + ..ctrl + ..ctrl_mem | year + ccode1 + ccode2,
                data = dat_mem[obs(m5), ], cluster = ~dyad_id)

m4 <- feols(dispute ~ sim_exports_l1 + ..ctrl + ..ctrl_mem | year + ccode1 + ccode2,
            data = dat_mem, cluster = ~dyad_id)

# dat_mem$dispute <- ifelse(dat_mem$dispute == 0, dat_mem$dispute + 0.0000001, 1)
m5 <- feglm(dispute ~ sim_exports_l1 + ..ctrl + ..ctrl_mem | year + ccode1 + ccode2,
            data = dat_mem, family = binomial("logit"), cluster = ~dyad_id)

modelsummary(
  list("LPM: year FE" = m1, "LPM: year + country FE" = m2, "Logit: year FE" = m3,
       "LPM: members only" = m4_sub, "Logit: members only" = m5, "LPM: original" = m4),
  coef_rename = c(sim_exports_l1 = "Export similarity (t-1)",
                  both_wto = "Both WTO members",
                  "sim_exports_l1:both_wto" = "Similarity x Both WTO", ctrl_labels),
  stars = TRUE, fmt = fmt_significant(2), gof_omit = "AIC|BIC|RMSE|Std.Errors"
)

# Marginal effect of similarity by membership status (from m1)
b <- coef(m1); V <- vcov(m1)
me_nonmem <- b["sim_exports_l1"]
me_mem    <- b["sim_exports_l1"] + b["sim_exports_l1:both_wto"]
se_mem    <- sqrt(V["sim_exports_l1", "sim_exports_l1"] +
                  V["sim_exports_l1:both_wto", "sim_exports_l1:both_wto"] +
                  2 * V["sim_exports_l1", "sim_exports_l1:both_wto"])
cat(sprintf("dP(dispute)/dSimilarity | non-members: %.5f\n", me_nonmem))
cat(sprintf("dP(dispute)/dSimilarity | both members: %.5f (SE %.5f)\n", me_mem, se_mem))

# ===========================================================================
# 6. INDUSTRY LEVEL (coarse): directed dyad x product group x year, 1995-2020
# ===========================================================================
# The existing similarity file only varies by coarse product group (raw / man / oil / strat).
# Section 7 replaces this with HS-section similarity built from BACI.
#
# ASSUMPTION (no codebook for the similarity file): HS sections -> product group
#   raw = HS sections 1-5   (animals, vegetables, fats, food/bev/tobacco, mineral products)
#   man = HS sections 6-21  (chemicals ... works of art)
# oil (HS ch. 27 sits inside section 5) and strat (undefined) are left out.
# Case -> HS sections come from the RAG classification (DS1-DS626).

case_sections <- read.csv("./data/output/case_section_expanded.csv") %>%
  select(case_id, section = hs_section, case_type)

cr_sec <- cr %>%
  filter(ccode1 != 999, ccode2 != 999, ccode1 != ccode2) %>%
  mutate(case_id = as.integer(sub("DS", "", case))) %>%
  inner_join(case_sections, by = "case_id", relationship = "many-to-many")

disputes_group <- cr_sec %>%
  mutate(group = if_else(section <= 5, "raw", "man")) %>%
  group_by(ccode1, ccode2, year, group) %>%
  summarise(
    dispute_prod = as.integer(any(case_type == "product")),  # main: product cases only
    dispute_all  = 1L,                                       # robustness: incl. policy cases
    .groups = "drop"
  )

ctrl_vars <- c(names(ctrl_labels))

dat_g <- dat %>%
  select(ccode1, ccode2, year, dyad_id, both_wto, all_of(ctrl_vars),
         rawexports_l1 = sim_raw_l1, manexports_l1 = sim_man_l1) %>%
  pivot_longer(c(rawexports_l1, manexports_l1),
               names_to = "group", values_to = "sim_l1") %>%
  mutate(group = sub("exports_l1", "", group)) %>%
  filter(!is.na(sim_l1)) %>%
  left_join(disputes_group, by = c("ccode1", "ccode2", "year", "group")) %>%
  mutate(
    across(c(dispute_prod, dispute_all), ~ replace_na(.x, 0L)),
    man       = as.integer(group == "man"),
    dyad_year = paste(dyad_id, year, sep = "_")
  )

# ---- Feasibility checks ----------------------------------------------------
cat("\n=== Product-group feasibility ===\n")
print(dat_g %>% group_by(group) %>%
        summarise(obs = n(), disputes_prod = sum(dispute_prod),
                  disputes_all = sum(dispute_all), mean_sim = mean(sim_l1)))

ident <- dat_g %>% filter(both_wto == 1) %>%
  group_by(dyad_year) %>%
  summarise(n_disp = sum(dispute_prod), .groups = "drop")
cat("Member dyad-years with >=1 product dispute:", sum(ident$n_disp > 0),
    "| within-dyad-year variation (exactly one group):", sum(ident$n_disp == 1), "\n")

# ---- Regressions -----------------------------------------------------------
# Dyad-year FE absorbs every dyad-year control, so (b)/(c2)/logit carry none.
dat_g_mem <- filter(dat_g, both_wto == 1)

# (a) Sector-level replication of the aggregate model
g1 <- feols(dispute_prod ~ sim_l1 * both_wto + ..ctrl | year + group,
            data = dat_g, cluster = ~dyad_id)
g2 <- feols(dispute_prod ~ sim_l1 * both_wto + ..ctrl | year + group + ccode1 + ccode2,
            data = dat_g, cluster = ~dyad_id)

# (b) Members only, dyad-year FE: within the same dyad-year, does the dispute land in the
#     group where the two countries' exports are more similar?
g3 <- feols(dispute_prod ~ sim_l1 | dyad_year + group,
            data = dat_g_mem, cluster = ~dyad_id)

# (c) Product-category interaction: is the similarity effect different for man vs raw?
g4 <- feols(dispute_prod ~ sim_l1 * man + ..ctrl + ..ctrl_mem | year + ccode1 + ccode2,
            data = dat_g_mem, cluster = ~dyad_id)
g5 <- feols(dispute_prod ~ sim_l1 + sim_l1:man | dyad_year + group,
            data = dat_g_mem, cluster = ~dyad_id)

# Robustness: include policy cases; conditional logit version of (b)
g6 <- feols(dispute_all ~ sim_l1 * both_wto + ..ctrl | year + group,
            data = dat_g, cluster = ~dyad_id)
g7 <- feglm(dispute_prod ~ sim_l1 | dyad_year + group,
            data = dat_g_mem, family = binomial("logit"), cluster = ~dyad_id)

modelsummary(
  list("(a) LPM yr FE" = g1, "(a) + country FE" = g2, "(b) dyad-yr FE" = g3,
       "(c) x man" = g4, "(c) x man, dyad-yr FE" = g5,
       "Incl. policy" = g6, "(b) Logit" = g7),
  coef_rename = c(sim_l1 = "Sector similarity (t-1)",
                  both_wto = "Both WTO members",
                  "sim_l1:both_wto" = "Similarity x Both WTO",
                  man = "Manufactures",
                  "sim_l1:man" = "Similarity x Manufactures", ctrl_labels),
  stars = TRUE, fmt = fmt_significant(2), gof_omit = "AIC|BIC|RMSE|Std.Errors|R2 Within Adj."
)

rm(df, sim, dat_g, dat_g_mem, ident); gc()

# ===========================================================================
# 7. INDUSTRY LEVEL (HS section): directed member dyad x HS section x year, 1996-2024
# ===========================================================================
# sim_s = Pearson correlation of i's and j's HS6 export vectors within section s
# (data/similarity/export_similarity_section_1995_2024.csv.gz, from src/build_section_similarity.R).
# Sample = WTO member dyads only (dyadic controls exist only for members; both_wto
# interaction is not estimable here). Extra section-level controls: log bilateral
# trade in section s, both directions, at t-1.

sec_sim <- fread("./data/similarity/export_similarity_section_1995_2024.csv.gz",
                 select = c("ccode1", "ccode2", "year", "section", "sim"))
sec_sim <- sec_sim[!is.na(sim), .(ccode1, ccode2, section, year = year + 1L, sim_s_l1 = sim)]
sec_sim <- rbind(sec_sim, sec_sim[, .(ccode1 = ccode2, ccode2 = ccode1, section, year, sim_s_l1)])
sec_sim <- sec_sim[year <= 2024]

mem <- as.data.table(wto)[wto_member == 1, .(ccode, year)]
sec_sim <- sec_sim[mem, on = .(ccode1 = ccode, year), nomatch = NULL]
sec_sim <- sec_sim[mem, on = .(ccode2 = ccode, year), nomatch = NULL]

sec_trade <- fread("./data/final/bilateral_trade_section_wto.csv",
                   select = c("year", "exporter_ccode", "importer_ccode", "section_num",
                              "trade_value_ij_s"))
sec_trade <- sec_trade[!is.na(exporter_ccode) & !is.na(importer_ccode),
                       .(v = sum(trade_value_ij_s, na.rm = TRUE)),
                       by = .(ccode1 = as.integer(exporter_ccode),
                              ccode2 = as.integer(importer_ccode),
                              section = section_num, year = year + 1L)]   # t-1
sec_sim[sec_trade, log_sec_trade_ij := log1p(i.v), on = .(ccode1, ccode2, section, year)]
sec_sim[sec_trade, log_sec_trade_ji := log1p(i.v),
        on = .(ccode1 = ccode2, ccode2 = ccode1, section, year)]
sec_sim[is.na(log_sec_trade_ij), log_sec_trade_ij := 0]
sec_sim[is.na(log_sec_trade_ji), log_sec_trade_ji := 0]
rm(sec_trade); gc()

disp_sec <- as.data.table(cr_sec)[, .(dispute_prod = as.integer(any(case_type == "product")),
                                      dispute_all = 1L),
                                  by = .(ccode1, ccode2, year, section)]
sec_sim[disp_sec, `:=`(dispute_prod = i.dispute_prod, dispute_all = i.dispute_all),
        on = .(ccode1, ccode2, year, section)]
sec_sim[is.na(dispute_prod), `:=`(dispute_prod = 0L, dispute_all = 0L)]
sec_sim[, `:=`(raw = as.integer(section <= 5),
               dyad_id = paste(ccode1, ccode2, sep = "_"))]
sec_sim[, dyad_year := paste(dyad_id, year, sep = "_")]

# ---- Feasibility checks ----------------------------------------------------
cat("\n=== HS-section feasibility ===\n")
cat("Rows:", nrow(sec_sim), "| member dyad-years:", uniqueN(sec_sim$dyad_year), "\n")
cat("Dispute dyad-years (1996-2024) with section info:",
    uniqueN(disp_sec[year >= 1996 & year <= 2024], by = c("ccode1", "ccode2", "year")),
    "| matched in panel:",
    uniqueN(sec_sim[dispute_all == 1], by = c("ccode1", "ccode2", "year")), "\n")
print(sec_sim[, .(disputes_prod = sum(dispute_prod), disputes_all = sum(dispute_all),
                  mean_sim = round(mean(sim_s_l1), 3)), by = section][order(section)])
id_sec <- sec_sim[, .(n = sum(dispute_prod)), by = dyad_year][n > 0]
cat("Dyad-years with >=1 product dispute:", nrow(id_sec),
    "| of which dispute spans <21 sections (identifying):", sum(id_sec$n < 21), "\n")

# ---- Regressions -----------------------------------------------------------
# (s1) country + year + section FE, full TERGM controls (joined on dyad-year keys)
sec_dyadyr <- unique(sec_sim[, .(ccode1, ccode2, year)])
sec_dyadyr <- as.data.table(add_controls(as_tibble(sec_dyadyr)))
sec_sim[sec_dyadyr, (ctrl_vars) := mget(paste0("i.", ctrl_vars)), on = .(ccode1, ccode2, year)]
rm(sec_dyadyr); gc()

s1 <- feols(dispute_prod ~ sim_s_l1 + log_sec_trade_ij + log_sec_trade_ji + ..ctrl + ..ctrl_mem |
              year + section + ccode1 + ccode2,
            data = sec_sim, cluster = ~dyad_id, lean = TRUE)
sec_sim[, (ctrl_vars) := NULL]; gc()

# (s2) dyad-year FE: within the same dyad-year, are disputes in sections where i and j
#      are more similar exporters?
s2 <- feols(dispute_prod ~ sim_s_l1 + log_sec_trade_ij + log_sec_trade_ji | dyad_year + section,
            data = sec_sim, cluster = ~dyad_id, lean = TRUE)

# (s3) product-category interaction: raw (HS 1-5) vs manufactures (HS 6-21)
s3 <- feols(dispute_prod ~ sim_s_l1 + sim_s_l1:raw + log_sec_trade_ij + log_sec_trade_ji |
              dyad_year + section,
            data = sec_sim, cluster = ~dyad_id, lean = TRUE)

# (s4) robustness: incl. policy cases
s4 <- feols(dispute_all ~ sim_s_l1 + log_sec_trade_ij + log_sec_trade_ji | dyad_year + section,
            data = sec_sim, cluster = ~dyad_id, lean = TRUE)

# (s5) conditional logit version of (s2)
s5 <- feglm(dispute_prod ~ sim_s_l1 + log_sec_trade_ij + log_sec_trade_ji | dyad_year + section,
            data = sec_sim, family = binomial("logit"), cluster = ~dyad_id, lean = TRUE)

modelsummary(
  list("(s1) country FE + controls" = s1, "(s2) dyad-yr FE" = s2, "(s3) x raw" = s3,
       "(s4) incl. policy" = s4, "(s5) Logit dyad-yr FE" = s5),
  coef_rename = c(sim_s_l1 = "Section similarity (t-1)",
                  "sim_s_l1:raw" = "Similarity x Raw (HS 1-5)",
                  log_sec_trade_ij = "log Section trade i->j (t-1)",
                  log_sec_trade_ji = "log Section trade j->i (t-1)", ctrl_labels),
  stars = TRUE, fmt = fmt_significant(2), gof_omit = "AIC|BIC|RMSE|Std.Errors|R2 Within Adj."
)

# (s6) section-specific similarity slopes (21 interactions), dyad-year FE
s6 <- feols(dispute_prod ~ i(section, sim_s_l1) + log_sec_trade_ij + log_sec_trade_ji |
              dyad_year + section,
            data = sec_sim, cluster = ~dyad_id, lean = TRUE)
hs_names <- fread("./data/raw/BACI_HS92/hs_section_mapping_v2.csv")[, .(section = section_num,
                                                                    section_en)] |> unique()
slopes <- as.data.table(coeftable(s6), keep.rownames = "term")[grepl("^section::", term)]
slopes[, section := as.integer(sub("section::(\\d+):.*", "\\1", term))]
slopes <- merge(hs_names, slopes[, .(section, est = Estimate, se = `Std. Error`,
                                     p = `Pr(>|t|)`)], by = "section")
cat("\n=== Section-specific similarity slopes (s6) ===\n")
print(slopes[, .(section, section_en = substr(section_en, 1, 40),
                 est = signif(est, 2), se = signif(se, 2), p = signif(p, 2))])
