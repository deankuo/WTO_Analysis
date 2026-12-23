library(fixest)
library(modelsummary)

# Industry version of "WTO litigation.R".
# Run from the repo root:  Rscript R/did/litigation_industry.R
#
# Sections 1-3  build litigation dummies by industry (annual panel)
# Section  4    sample restriction and control variable
# Section  5    litigation effect by industry                       -> Table 1
# Section  6    industry x export similarity                        -> Table 2
# Section  7    monthly event study, similarity in disputed industry -> Table 3
# Section  8    LaTeX tables (output/table/)

annual   <- read.csv("./data/did/icews_annual_regression_panel.csv")
dyads    <- read.csv("./data/final/wto_dyadic_enriched.csv")
sections <- read.csv("./data/output/case_section_expanded.csv")

# ============================================================
# 1. Cases: complainant -> respondent, without EU cases
# ============================================================
#
# ccode1 = complainant, ccode2 = respondent (COW codes, 999 = EU)

cases <- dyads[
  dyads$relationship == "complainant-respondent" &
    dyads$ccode1 != 999 &
    dyads$ccode2 != 999,
  c("case_id", "ccode1", "ccode2", "consultation_year",
    "consultations_requested", "case_type")
]

# ============================================================
# 2. Attach the HS sections of each case and group them
# ============================================================
#
# One row per case x HS section (1-21).

cs <- merge(
  cases,
  sections[, c("case_id", "hs_section")],
  by = "case_id"
)

# Two industry groups (product cases) + policy cases as their own group.
# Policy cases are about a law or regulation, not about specific goods.

cs$industry <- NA
cs$industry[cs$hs_section %in% 1:5]  <- "primary"  # animals, vegetables, fats, food, minerals and fuels
cs$industry[cs$hs_section %in% 6:21] <- "manuf"    # all manufactured goods
cs$industry[cs$case_type == "policy"] <- "policy"

# One dummy per group

cs$lit_primary_l1 <- as.integer(cs$industry == "primary")
cs$lit_manuf_l1   <- as.integer(cs$industry == "manuf")
cs$lit_policy_l1  <- as.integer(cs$industry == "policy")

# ============================================================
# 3. Collapse to dyad-year and merge into the annual panel
# ============================================================
#
# A dummy is 1 if the dyad had at least one case in that group that year.
# year + 1 makes it a one-year lag, as litigation_l1_noeu.

cs$country1 <- cs$ccode1
cs$country2 <- cs$ccode2
cs$year     <- cs$consultation_year + 1

lit <- aggregate(
  cbind(lit_primary_l1, lit_manuf_l1, lit_policy_l1) ~
    country1 + country2 + year,
  data = cs,
  FUN = max
)

annual <- merge(
  annual,
  lit,
  by = c("country1", "country2", "year"),
  all.x = TRUE
)

# Dyad-years without a case: 0

lit_vars <- c("lit_primary_l1", "lit_manuf_l1", "lit_policy_l1")

for (v in lit_vars) {
  annual[[v]][is.na(annual[[v]])] <- 0
}

# Check: number of dyad-years with litigation in each group
# (one dyad-year can be in several groups)

colSums(annual[, lit_vars])
sum(annual$litigation_l1_noeu)

# ============================================================
# 4. Sample and control variable
# ============================================================
#
# (a) Keep only dyad-years where both countries are WTO members.
#     Non-members cannot file a case, so they are not a useful comparison.
# (b) log_event_exposure_l1: how many ICEWS events the dyad had last year.
#     Dyads that are reported on more have more events of every kind.

exposure <- annual[, c("country1", "country2", "year", "log_event_exposure")]
exposure$year <- exposure$year + 1
names(exposure)[4] <- "log_event_exposure_l1"

annual <- merge(
  annual,
  exposure,
  by = c("country1", "country2", "year"),
  all.x = TRUE
)

wto <- annual[!is.na(annual$both_wto) & annual$both_wto == 1, ]

# ============================================================
# 5. Litigation effect by industry (H1 by industry)
# ============================================================
#
# H1: litigation is followed by fewer military actions -> negative coefficients.
#
# Fixed effects:
# dyad_id        = directed dyad fixed effects
# country1^year  = complainant-by-year fixed effects
# country2^year  = respondent-by-year fixed effects
# The country-by-year effects absorb everything that changes over time
# within one country (GDP, government, how much the country is in the news).

industry_force <- fepois(
  force_posture_count ~
    lit_primary_l1 + lit_manuf_l1 + lit_policy_l1 +
    similarity_l1 + log_event_exposure_l1 |
    dyad_id + country1^year + country2^year,
  data = wto,
  vcov = ~dyad_id
)

summary(industry_force)

industry_threat <- fepois(
  threat_count ~
    lit_primary_l1 + lit_manuf_l1 + lit_policy_l1 +
    similarity_l1 + log_event_exposure_l1 |
    dyad_id + country1^year + country2^year,
  data = wto,
  vcov = ~dyad_id
)

summary(industry_threat)

industry_ms <- fepois(
  military_signaling_count ~
    lit_primary_l1 + lit_manuf_l1 + lit_policy_l1 +
    similarity_l1 + log_event_exposure_l1 |
    dyad_id + country1^year + country2^year,
  data = wto,
  vcov = ~dyad_id
)

summary(industry_ms)

industry_tension <- fepois(
  tension_count ~
    lit_primary_l1 + lit_manuf_l1 + lit_policy_l1 +
    similarity_l1 + log_event_exposure_l1 |
    dyad_id + country1^year + country2^year,
  data = wto,
  vcov = ~dyad_id
)

summary(industry_tension)

# ============================================================
# 6. Industry x export similarity
# ============================================================
#
# Same as section 5, with each industry dummy interacted with similarity_l1.

interaction_force <- fepois(
  force_posture_count ~
    similarity_l1 * (lit_primary_l1 + lit_manuf_l1 + lit_policy_l1) +
    log_event_exposure_l1 |
    dyad_id + country1^year + country2^year,
  data = wto,
  vcov = ~dyad_id
)

summary(interaction_force)

interaction_threat <- fepois(
  threat_count ~
    similarity_l1 * (lit_primary_l1 + lit_manuf_l1 + lit_policy_l1) +
    log_event_exposure_l1 |
    dyad_id + country1^year + country2^year,
  data = wto,
  vcov = ~dyad_id
)

summary(interaction_threat)

interaction_ms <- fepois(
  military_signaling_count ~
    similarity_l1 * (lit_primary_l1 + lit_manuf_l1 + lit_policy_l1) +
    log_event_exposure_l1 |
    dyad_id + country1^year + country2^year,
  data = wto,
  vcov = ~dyad_id
)

summary(interaction_ms)

interaction_tension <- fepois(
  tension_count ~
    similarity_l1 * (lit_primary_l1 + lit_manuf_l1 + lit_policy_l1) +
    log_event_exposure_l1 |
    dyad_id + country1^year + country2^year,
  data = wto,
  vcov = ~dyad_id
)

summary(interaction_tension)

# ============================================================
# 7. Monthly event study: similarity in the disputed industry
# ============================================================
#
# Each stack is one WTO case: 1 treated dyad + 5 control dyads, months -24..24.
# The case tells us which HS sections are disputed. For every dyad in the stack
# (treated and controls) we take its export similarity in those sections in the
# year before filing. Controls therefore have a value too.

es <- read.csv("./data/did/stacked_matched_event_panel_dynamic_window.csv")

# ---- 7a. Which case, and which HS sections, belong to each stack ----

cases$filing_date <- as.Date(cases$consultations_requested, format = "%d-%b-%y")

# two cases are written as 1999/9/7 instead of 7-Sep-99
other_format <- is.na(cases$filing_date)
cases$filing_date[other_format] <- as.Date(
  cases$consultations_requested[other_format],
  format = "%Y/%m/%d"
)

cases$event_month <- format(cases$filing_date, "%Y-%m")

events <- unique(
  es[es$treated == 1, c("stack_id", "country1", "country2", "event_month")]
)

events <- merge(
  events,
  cases[, c("case_id", "ccode1", "ccode2", "event_month")],
  by.x = c("country1", "country2", "event_month"),
  by.y = c("ccode1", "ccode2", "event_month")
)

events <- merge(
  events,
  sections[, c("case_id", "hs_section")],
  by = "case_id"
)

stack_sections <- unique(events[, c("stack_id", "event_month", "hs_section")])

# ---- 7b. Similarity of every dyad in the stack in those sections ----

# fread() is a faster read.csv(); the file has 11 million rows.
section_sim <- as.data.frame(
  data.table::fread("./data/similarity/export_similarity_section_1995_2024.csv.gz")
)

stack_dyads <- unique(es[, c("stack_id", "original_dyad", "country1", "country2")])

stack_dyads <- merge(stack_dyads, stack_sections, by = "stack_id")

# the similarity file is undirected: ccode1 is always the smaller code
stack_dyads$ccode1 <- pmin(stack_dyads$country1, stack_dyads$country2)
stack_dyads$ccode2 <- pmax(stack_dyads$country1, stack_dyads$country2)

# year before filing
stack_dyads$year <- as.integer(substr(stack_dyads$event_month, 1, 4)) - 1

stack_dyads <- merge(
  stack_dyads,
  section_sim[, c("ccode1", "ccode2", "year", "section", "sim")],
  by.x = c("ccode1", "ccode2", "year", "hs_section"),
  by.y = c("ccode1", "ccode2", "year", "section")
)

# average over the disputed sections of the case
disputed <- aggregate(
  sim ~ stack_id + original_dyad,
  data = stack_dyads,
  FUN = mean
)

names(disputed)[3] <- "sim_disputed"

es <- merge(
  es,
  disputed,
  by = c("stack_id", "original_dyad")
)

# centre, so that treated:post is the effect at average similarity
es$sim_disputed_c <- es$sim_disputed - mean(disputed$sim_disputed)

# ---- 7c. Outcomes and period ----

es$log_force_posture      <- log1p(es$force_posture_count)
es$log_threat             <- log1p(es$threat_count)
es$log_military_signaling <- log1p(es$military_signaling_count)
es$log_tension            <- log1p(es$tension_count)

# 1 = filing month or later
es$post <- as.integer(es$event_time >= 0)

# ---- 7d. Models ----
#
# treated:post                 = effect of filing at average disputed-industry similarity
# treated:post:sim_disputed_c  = how that effect changes with disputed-industry similarity
# post:sim_disputed_c          = needed so the line above compares treated with controls

event_force <- feols(
  log_force_posture ~
    treated:post + post:sim_disputed_c + treated:post:sim_disputed_c |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

summary(event_force)

event_threat <- feols(
  log_threat ~
    treated:post + post:sim_disputed_c + treated:post:sim_disputed_c |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

summary(event_threat)

event_ms <- feols(
  log_military_signaling ~
    treated:post + post:sim_disputed_c + treated:post:sim_disputed_c |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

summary(event_ms)

event_tension <- feols(
  log_tension ~
    treated:post + post:sim_disputed_c + treated:post:sim_disputed_c |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

summary(event_tension)

# ---- 7e. Check: were treated and control dyads on the same path before filing? ----
#
# Reference period = months -12..-1. If "Months -24 to -13" is far from zero,
# treated dyads were already changing before the case was filed.

es$window <- ifelse(
  es$event_time < -12,
  "pre_24_13",
  ifelse(
    es$event_time < 0,
    "pre_12_1",
    ifelse(
      es$event_time <= 12,
      "post_0_12",
      "post_13_24"
    )
  )
)

pretrend_force <- feols(
  log_force_posture ~
    i(window, treated, ref = "pre_12_1") |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

pretrend_threat <- feols(
  log_threat ~
    i(window, treated, ref = "pre_12_1") |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

pretrend_ms <- feols(
  log_military_signaling ~
    i(window, treated, ref = "pre_12_1") |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

pretrend_tension <- feols(
  log_tension ~
    i(window, treated, ref = "pre_12_1") |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

etable(pretrend_force, pretrend_threat, pretrend_ms, pretrend_tension)

# ============================================================
# 8. LaTeX tables
# ============================================================

table_stars <- c(
  "*" = 0.10,
  "**" = 0.05,
  "***" = 0.01
)

industry_notes <- c(
  "Poisson (PPML); directed-dyad, complainant-year and respondent-year fixed effects; standard errors clustered by dyad.",
  "Sample: dyad-years in which both countries are WTO members. Litigation dummies are lagged one year.",
  "Primary goods: HS sections 1-5 (animal and vegetable products, food, minerals and fuels). Manufactures: HS sections 6-21.",
  "Policy cases challenge a law or regulation rather than specific goods.",
  "* p $<$ 0.10, ** p $<$ 0.05, *** p $<$ 0.01."
)

# ---- Table 1: litigation effect by industry ----

modelsummary(
  list(
    "Force posture" = industry_force,
    "Threats" = industry_threat,
    "Military signaling" = industry_ms,
    "Tension" = industry_tension
  ),
  coef_map = c(
    "lit_primary_l1" = "Primary goods",
    "lit_manuf_l1" = "Manufactures",
    "lit_policy_l1" = "Policy case",
    "similarity_l1" = "Export similarity",
    "log_event_exposure_l1" = "Log ICEWS events (t-1)"
  ),
  estimate = "{estimate}{stars}",
  statistic = "({std.error})",
  stars = table_stars,
  gof_omit = "AIC|BIC|Log.Lik|RMSE|F|FE|R2",
  title = "WTO Litigation by Industry and ICEWS Event Counts",
  notes = industry_notes,
  escape = FALSE,
  output = "./output/table/litigation_industry.tex"
)

# ---- Table 2: industry x export similarity ----

modelsummary(
  list(
    "Force posture" = interaction_force,
    "Threats" = interaction_threat,
    "Military signaling" = interaction_ms,
    "Tension" = interaction_tension
  ),
  coef_map = c(
    "similarity_l1" = "Export similarity",
    "similarity_l1:lit_primary_l1" = "Similarity $\\times$ Primary goods",
    "similarity_l1:lit_manuf_l1" = "Similarity $\\times$ Manufactures",
    "similarity_l1:lit_policy_l1" = "Similarity $\\times$ Policy case",
    "lit_primary_l1" = "Primary goods",
    "lit_manuf_l1" = "Manufactures",
    "lit_policy_l1" = "Policy case",
    "log_event_exposure_l1" = "Log ICEWS events (t-1)"
  ),
  estimate = "{estimate}{stars}",
  statistic = "({std.error})",
  stars = table_stars,
  gof_omit = "AIC|BIC|Log.Lik|RMSE|F|FE|R2",
  title = "WTO Litigation by Industry, Export Similarity and ICEWS Event Counts",
  notes = industry_notes,
  escape = FALSE,
  output = "./output/table/litigation_industry_similarity.tex"
)

# ---- Table 3: monthly event study with disputed-industry similarity ----

modelsummary(
  list(
    "Force posture" = event_force,
    "Threats" = event_threat,
    "Military signaling" = event_ms,
    "Tension" = event_tension
  ),
  coef_map = c(
    "treated:post" = "Filing",
    "treated:post:sim_disputed_c" = "Filing $\\times$ Similarity in disputed industry",
    "post:sim_disputed_c" = "Post $\\times$ Similarity in disputed industry"
  ),
  estimate = "{estimate}{stars}",
  statistic = "({std.error})",
  stars = table_stars,
  gof_omit = "AIC|BIC|Log.Lik|RMSE|F|FE|R2",
  title = "WTO Consultation, Disputed-Industry Similarity and ICEWS Event Counts",
  notes = c(
    "OLS on log(1 + monthly count); stack-dyad and stack-month fixed effects; standard errors clustered by dyad.",
    "Each stack is one WTO case with 1 treated and 5 matched control dyads, months -24 to 24.",
    "Similarity in disputed industry: export similarity in the HS sections of the case, year before filing, centred.",
    "* p $<$ 0.10, ** p $<$ 0.05, *** p $<$ 0.01."
  ),
  escape = FALSE,
  output = "./output/table/litigation_industry_event.tex"
)
