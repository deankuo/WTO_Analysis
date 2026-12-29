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
#               and the co-author's stacked DiD with industry        -> Tables 4-6
#               interactions (7f) and an exposure control (7g)
# Sections 5-6 (annual panel) are robustness checks for the stacked DiD in section 7.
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

# ---- 7c. Outcomes and periods ----

es$log_force_posture      <- log1p(es$force_posture_count)
es$log_threat             <- log1p(es$threat_count)
es$log_military_signaling <- log1p(es$military_signaling_count)
es$log_tension            <- log1p(es$tension_count)

# Event periods, exactly as in "WTO litigation.R"

es$period <- ifelse(
  es$event_time < 0,
  "pre_period",
  ifelse(
    es$event_time == 0,
    "filing",
    ifelse(
      es$event_time <= 6,
      "months_1_6",
      ifelse(
        es$event_time <= 12,
        "months_7_12",
        "months_13_24"
      )
    )
  )
)

es$period <- factor(
  es$period,
  levels = c("pre_period", "filing", "months_1_6", "months_7_12", "months_13_24")
)

# treated dyad x similarity in the disputed industry (0 for control dyads)
es$treated_sim <- es$treated * es$sim_disputed_c

# ---- 7d. Models ----
#
# Same periods as "WTO litigation.R", with similarity added.
# i(period, treated)         = effect of filing at average disputed-industry similarity
# i(period, treated_sim)     = how that effect changes with disputed-industry similarity
# i(period, sim_disputed_c)  = needed so the line above compares treated with controls

event_force <- feols(
  log_force_posture ~
    i(period, treated, ref = "pre_period") +
    i(period, sim_disputed_c, ref = "pre_period") +
    i(period, treated_sim, ref = "pre_period") |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

summary(event_force)

event_threat <- feols(
  log_threat ~
    i(period, treated, ref = "pre_period") +
    i(period, sim_disputed_c, ref = "pre_period") +
    i(period, treated_sim, ref = "pre_period") |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

summary(event_threat)

event_ms <- feols(
  log_military_signaling ~
    i(period, treated, ref = "pre_period") +
    i(period, sim_disputed_c, ref = "pre_period") +
    i(period, treated_sim, ref = "pre_period") |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

summary(event_ms)

event_tension <- feols(
  log_tension ~
    i(period, treated, ref = "pre_period") +
    i(period, sim_disputed_c, ref = "pre_period") +
    i(period, treated_sim, ref = "pre_period") |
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

# ---- 7f. The stacked DiD of "WTO litigation.R" with industry interactions ----
#
# Same model as the co-author's Table 1, estimated once on all 147 stacks.
# The filing effect is allowed to differ by the industry of the WTO case.
# The industry belongs to the case, so the treated dyad and its 5 controls
# always have the same industry.

stack_industry <- merge(
  unique(events[, c("stack_id", "case_id", "hs_section")]),
  cases[, c("case_id", "case_type")],
  by = "case_id"
)

stack_industry$primary <- as.integer(
  stack_industry$case_type == "product" & stack_industry$hs_section %in% 1:5
)
stack_industry$manuf <- as.integer(
  stack_industry$case_type == "product" & stack_industry$hs_section %in% 6:21
)
stack_industry$policy <- as.integer(stack_industry$case_type == "policy")

stack_industry <- aggregate(
  cbind(primary, manuf, policy) ~ stack_id,
  data = stack_industry,
  FUN = max
)

# One industry per stack

stack_industry$industry <- NA
stack_industry$industry[stack_industry$primary == 1] <- "primary"
stack_industry$industry[stack_industry$manuf == 1]   <- "manuf"
stack_industry$industry[stack_industry$policy == 1]  <- "policy"

# Five stacks fall into two groups. They are assigned by hand to the industry
# that matters most in the case (provisional; to be checked manually).
#   stack  64  DS261  Chile -> Uruguay      tax on beverages, tobacco, fuels, cars
#   stack  66  DS270 + DS271  Philippines -> Australia  fresh fruit, vegetables, pineapple
#   stack 106  DS433  Japan -> China        rare earths, tungsten, molybdenum
#   stack 117  DS457  Guatemala -> Peru     agricultural products
#   stack 118  DS458  Cuba -> Australia     tobacco plain packaging

two_groups <- stack_industry$primary + stack_industry$manuf + stack_industry$policy > 1
stack_industry$stack_id[two_groups]

stack_industry$industry[stack_industry$stack_id %in% c(64, 66, 106, 117, 118)] <- "primary"

table(stack_industry$industry)

es <- merge(
  es,
  stack_industry[, c("stack_id", "industry")],
  by = "stack_id"
)

# treated dyad of a primary-goods case, a manufactures case, a policy case

es$treated_primary <- es$treated * as.integer(es$industry == "primary")
es$treated_manuf   <- es$treated * as.integer(es$industry == "manuf")
es$treated_policy  <- es$treated * as.integer(es$industry == "policy")

# (A) Filing effect in each industry.
#     Each coefficient: treated vs controls in that industry, relative to the
#     24 months before filing.

industry_event_force <- feols(
  log_force_posture ~
    i(period, treated_primary, ref = "pre_period") +
    i(period, treated_manuf, ref = "pre_period") +
    i(period, treated_policy, ref = "pre_period") |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

industry_event_threat <- feols(
  log_threat ~
    i(period, treated_primary, ref = "pre_period") +
    i(period, treated_manuf, ref = "pre_period") +
    i(period, treated_policy, ref = "pre_period") |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

industry_event_ms <- feols(
  log_military_signaling ~
    i(period, treated_primary, ref = "pre_period") +
    i(period, treated_manuf, ref = "pre_period") +
    i(period, treated_policy, ref = "pre_period") |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

industry_event_tension <- feols(
  log_tension ~
    i(period, treated_primary, ref = "pre_period") +
    i(period, treated_manuf, ref = "pre_period") +
    i(period, treated_policy, ref = "pre_period") |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

etable(industry_event_force, industry_event_threat, industry_event_ms, industry_event_tension)

# (B) The same model written as an interaction with manufactures as the baseline.
#     treated          = filing effect for manufactures
#     treated_primary  = primary goods minus manufactures
#     treated_policy   = policy cases minus manufactures
#     This shows whether the industries differ significantly from each other.

industry_diff_force <- feols(
  log_force_posture ~
    i(period, treated, ref = "pre_period") +
    i(period, treated_primary, ref = "pre_period") +
    i(period, treated_policy, ref = "pre_period") |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

industry_diff_threat <- feols(
  log_threat ~
    i(period, treated, ref = "pre_period") +
    i(period, treated_primary, ref = "pre_period") +
    i(period, treated_policy, ref = "pre_period") |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

industry_diff_ms <- feols(
  log_military_signaling ~
    i(period, treated, ref = "pre_period") +
    i(period, treated_primary, ref = "pre_period") +
    i(period, treated_policy, ref = "pre_period") |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

industry_diff_tension <- feols(
  log_tension ~
    i(period, treated, ref = "pre_period") +
    i(period, treated_primary, ref = "pre_period") +
    i(period, treated_policy, ref = "pre_period") |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

etable(industry_diff_force, industry_diff_threat, industry_diff_ms, industry_diff_tension)

# ---- 7g. Robustness: control for how much the dyad is in the news ----
#
# log_events_l1 = log(1 + all ICEWS events of the dyad) in the previous month.
# It is not in the main model because filing itself raises the number of events.

exposure_month <- es[, c("stack_id", "original_dyad", "mindex", "event_count")]
exposure_month$mindex <- exposure_month$mindex + 1
exposure_month$log_events_l1 <- log1p(exposure_month$event_count)

es <- merge(
  es,
  exposure_month[, c("stack_id", "original_dyad", "mindex", "log_events_l1")],
  by = c("stack_id", "original_dyad", "mindex"),
  all.x = TRUE
)

industry_robust_force <- feols(
  log_force_posture ~
    i(period, treated_primary, ref = "pre_period") +
    i(period, treated_manuf, ref = "pre_period") +
    i(period, treated_policy, ref = "pre_period") +
    log_events_l1 |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

industry_robust_threat <- feols(
  log_threat ~
    i(period, treated_primary, ref = "pre_period") +
    i(period, treated_manuf, ref = "pre_period") +
    i(period, treated_policy, ref = "pre_period") +
    log_events_l1 |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

industry_robust_ms <- feols(
  log_military_signaling ~
    i(period, treated_primary, ref = "pre_period") +
    i(period, treated_manuf, ref = "pre_period") +
    i(period, treated_policy, ref = "pre_period") +
    log_events_l1 |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

industry_robust_tension <- feols(
  log_tension ~
    i(period, treated_primary, ref = "pre_period") +
    i(period, treated_manuf, ref = "pre_period") +
    i(period, treated_policy, ref = "pre_period") +
    log_events_l1 |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

etable(industry_robust_force, industry_robust_threat, industry_robust_ms, industry_robust_tension)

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
    "period::filing:treated" = "Filing month",
    "period::months_1_6:treated" = "Months 1--6",
    "period::months_7_12:treated" = "Months 7--12",
    "period::months_13_24:treated" = "Months 13--24",
    "period::filing:treated_sim" = "Filing month $\\times$ Similarity",
    "period::months_1_6:treated_sim" = "Months 1--6 $\\times$ Similarity",
    "period::months_7_12:treated_sim" = "Months 7--12 $\\times$ Similarity",
    "period::months_13_24:treated_sim" = "Months 13--24 $\\times$ Similarity"
  ),
  estimate = "{estimate}{stars}",
  statistic = "({std.error})",
  stars = table_stars,
  gof_map = c("nobs", "r.squared"),
  add_rows = data.frame(
    "Stacks",
    as.character(length(unique(es$stack_id))),
    as.character(length(unique(es$stack_id))),
    as.character(length(unique(es$stack_id))),
    as.character(length(unique(es$stack_id)))
  ),
  title = "WTO Consultation, Disputed-Industry Similarity and ICEWS Event Counts",
  notes = c(
    "OLS on log(1 + monthly count); stack-dyad and stack-month fixed effects; standard errors clustered by dyad.",
    "Each stack is one WTO case with 1 treated and 5 matched control dyads, months -24 to 24.",
    "Reference period: the 24 months before filing.",
    "Similarity: export similarity in the HS sections of the case, year before filing, centred; its own period terms are not shown.",
    "* p $<$ 0.10, ** p $<$ 0.05, *** p $<$ 0.01."
  ),
  escape = FALSE,
  output = "./output/table/litigation_industry_event.tex"
)

# ---- Tables 4-6: stacked DiD with industry interactions ----

industry_period_names <- c(
  "period::filing:treated_primary" = "Primary goods: Filing month",
  "period::months_1_6:treated_primary" = "Primary goods: Months 1--6",
  "period::months_7_12:treated_primary" = "Primary goods: Months 7--12",
  "period::months_13_24:treated_primary" = "Primary goods: Months 13--24",
  "period::filing:treated_manuf" = "Manufactures: Filing month",
  "period::months_1_6:treated_manuf" = "Manufactures: Months 1--6",
  "period::months_7_12:treated_manuf" = "Manufactures: Months 7--12",
  "period::months_13_24:treated_manuf" = "Manufactures: Months 13--24",
  "period::filing:treated_policy" = "Policy cases: Filing month",
  "period::months_1_6:treated_policy" = "Policy cases: Months 1--6",
  "period::months_7_12:treated_policy" = "Policy cases: Months 7--12",
  "period::months_13_24:treated_policy" = "Policy cases: Months 13--24",
  "log_events_l1" = "Log ICEWS events (previous month)"
)

difference_names <- c(
  "period::filing:treated" = "Filing month",
  "period::months_1_6:treated" = "Months 1--6",
  "period::months_7_12:treated" = "Months 7--12",
  "period::months_13_24:treated" = "Months 13--24",
  "period::filing:treated_primary" = "Filing month $\\times$ Primary goods",
  "period::months_1_6:treated_primary" = "Months 1--6 $\\times$ Primary goods",
  "period::months_7_12:treated_primary" = "Months 7--12 $\\times$ Primary goods",
  "period::months_13_24:treated_primary" = "Months 13--24 $\\times$ Primary goods",
  "period::filing:treated_policy" = "Filing month $\\times$ Policy case",
  "period::months_1_6:treated_policy" = "Months 1--6 $\\times$ Policy case",
  "period::months_7_12:treated_policy" = "Months 7--12 $\\times$ Policy case",
  "period::months_13_24:treated_policy" = "Months 13--24 $\\times$ Policy case"
)

event_notes <- c(
  "OLS on log(1 + monthly count); stack-dyad and stack-month fixed effects; standard errors clustered by dyad.",
  "Industry of the WTO case: primary goods (HS sections 1-5), manufactures (HS sections 6-21), policy cases.",
  "Reference period: the 24 months before filing.",
  "* p $<$ 0.10, ** p $<$ 0.05, *** p $<$ 0.01."
)

difference_notes <- c(
  "OLS on log(1 + monthly count); stack-dyad and stack-month fixed effects; standard errors clustered by dyad.",
  "Rows 1-4: effect of filing for manufactures cases. Interaction rows: difference from manufactures.",
  "Reference period: the 24 months before filing.",
  "* p $<$ 0.10, ** p $<$ 0.05, *** p $<$ 0.01."
)

modelsummary(
  list(
    "Force posture" = industry_event_force,
    "Threats" = industry_event_threat,
    "Military signaling" = industry_event_ms,
    "Tension" = industry_event_tension
  ),
  coef_map = industry_period_names,
  estimate = "{estimate}{stars}",
  statistic = "({std.error})",
  stars = table_stars,
  gof_map = c("nobs", "r.squared"),
  add_rows = data.frame(
    "Stacks",
    as.character(length(unique(es$stack_id))),
    as.character(length(unique(es$stack_id))),
    as.character(length(unique(es$stack_id))),
    as.character(length(unique(es$stack_id)))
  ),
  title = "The Effect of WTO Litigation by Industry",
  notes = event_notes,
  escape = FALSE,
  output = "./output/table/litigation_event_industry.tex"
)

modelsummary(
  list(
    "Force posture" = industry_diff_force,
    "Threats" = industry_diff_threat,
    "Military signaling" = industry_diff_ms,
    "Tension" = industry_diff_tension
  ),
  coef_map = difference_names,
  estimate = "{estimate}{stars}",
  statistic = "({std.error})",
  stars = table_stars,
  gof_map = c("nobs", "r.squared"),
  add_rows = data.frame(
    "Stacks",
    as.character(length(unique(es$stack_id))),
    as.character(length(unique(es$stack_id))),
    as.character(length(unique(es$stack_id))),
    as.character(length(unique(es$stack_id)))
  ),
  title = "The Effect of WTO Litigation: Differences across Industries",
  notes = difference_notes,
  escape = FALSE,
  output = "./output/table/litigation_event_industry_diff.tex"
)

modelsummary(
  list(
    "Force posture" = industry_robust_force,
    "Threats" = industry_robust_threat,
    "Military signaling" = industry_robust_ms,
    "Tension" = industry_robust_tension
  ),
  coef_map = industry_period_names,
  estimate = "{estimate}{stars}",
  statistic = "({std.error})",
  stars = table_stars,
  gof_map = c("nobs", "r.squared"),
  add_rows = data.frame(
    "Stacks",
    as.character(length(unique(es$stack_id))),
    as.character(length(unique(es$stack_id))),
    as.character(length(unique(es$stack_id))),
    as.character(length(unique(es$stack_id)))
  ),
  title = "The Effect of WTO Litigation by Industry, Controlling for Event Exposure",
  notes = event_notes,
  escape = FALSE,
  output = "./output/table/litigation_event_industry_robust.tex"
)
