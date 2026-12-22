library(data.table)
library(fixest)
library(modelsummary)

annual <- read.csv("./data/did/icews_annual_regression_panel.csv")
es <- read.csv("./data/did/stacked_matched_event_panel_dynamic_window.csv")
# ============================================================
# 2. Annual interaction model
# ============================================================
#
# Main explanatory variables:
# similarity_l1       = export similarity in the previous year
# litigation_l1_noeu = WTO litigation in the previous year
#
# Fixed effects:
# dyad_id = directed dyad fixed effects
# year    = year fixed effects

annual_force_ppml <- fepois(
  force_posture_count ~
    similarity_l1 * litigation_l1_noeu |
    dyad_id + year,
  data = annual,
  vcov = ~dyad_id
)

summary(annual_force_ppml)

annual_threat_ppml <- fepois(
  threat_count ~
    similarity_l1 * litigation_l1_noeu |
    dyad_id + year,
  data = annual,
  vcov = ~dyad_id
)

summary(annual_threat_ppml)

annual_tension_ppml <- fepois(
  tension_count ~
    similarity_l1 * litigation_l1_noeu |
    dyad_id + year,
  data = annual,
  vcov = ~dyad_id
)

summary(annual_tension_ppml)

annual_ms_ppml <- fepois(
  military_signaling_count ~
    similarity_l1 * litigation_l1_noeu |
    dyad_id + year,
  data = annual,
  vcov = ~dyad_id
)

summary(annual_ms_ppml)

# ============================================================
# 3. Prepare the monthly event-study data
# ============================================================

# ------------------------------------------------------------
# Create binary outcomes
# ------------------------------------------------------------

# 1 = at least one event in the month
# 0 = no event in the month

es$force_posture_any <-
  as.integer(es$force_posture_count > 0)

es$threat_any <-
  as.integer(es$threat_count > 0)

es$military_signaling_any <-
  as.integer(es$military_signaling_count > 0)

es$tension_any <-
  as.integer(es$tension_count > 0)


# ------------------------------------------------------------
# Create log-count outcomes
# ------------------------------------------------------------

# log1p(x) calculates log(1 + x), allowing zero counts.

es$log_force_posture <-
  log1p(es$force_posture_count)

es$log_threat <-
  log1p(es$threat_count)

es$log_military_signaling <-
  log1p(es$military_signaling_count)

es$log_tension <-
  log1p(es$tension_count)

# ------------------------------------------------------------
# Create event periods
# ------------------------------------------------------------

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


# Make the complete pre-filing period the reference category.

es$period <- factor(
  es$period,
  levels = c(
    "pre_period",
    "filing",
    "months_1_6",
    "months_7_12",
    "months_13_24"
  )
)


# ============================================================
# 4. Force-posture models
# ============================================================

# Binary force-posture outcome

force_lpm <- feols(
  force_posture_any ~
    i(period, treated, ref = "pre_period") |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

summary(force_lpm)


# Force-posture count outcome

force_count <- feols(
  log_force_posture ~
    i(period, treated, ref = "pre_period") |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

summary(force_count)


# ============================================================
# 5. Threat models
# ============================================================

# Binary threat outcome

threat_lpm <- feols(
  threat_any ~
    i(period, treated, ref = "pre_period") |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

summary(threat_lpm)


# Threat count outcome

threat_count_model <- feols(
  log_threat ~
    i(period, treated, ref = "pre_period") |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

summary(threat_count_model)


# ============================================================
# 6. Military-signaling models
# ============================================================

# Binary military-signaling outcome

military_lpm <- feols(
  military_signaling_any ~
    i(period, treated, ref = "pre_period") |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

summary(military_lpm)


# Military-signaling count outcome

military_count <- feols(
  log_military_signaling ~
    i(period, treated, ref = "pre_period") |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

summary(military_count)


# ============================================================
# 7. Tension models
# ============================================================

# Binary tension outcome

tension_lpm <- feols(
  tension_any ~
    i(period, treated, ref = "pre_period") |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

summary(tension_lpm)


# Tension count outcome

tension_count_model <- feols(
  log_tension ~
    i(period, treated, ref = "pre_period") |
    stack_dyad_fe + stack_month_fe,
  data = es,
  vcov = ~original_dyad
)

summary(tension_count_model)
# ============================================================
# 9. Compare binary-outcome models
# ============================================================

etable(
  force_lpm,
  threat_lpm,
  military_lpm,
  tension_lpm,
  headers = c(
    "Force posture",
    "Threats",
    "Military signaling",
    "Tension"
  )
)


# ============================================================
# Compare log-count models
# ============================================================

count_models <- list(
  "Force posture" = force_count,
  "Threats" = threat_count_model,
  "Military signaling" = military_count,
  "Tension" = tension_count_model
)

coefficient_names <- c(
  "period::filing:treated" =
    "Filing month",
  
  "period::months_1_6:treated" =
    "Months 1–6",
  
  "period::months_7_12:treated" =
    "Months 7–12",
  
  "period::months_13_24:treated" =
    "Months 13–24"
)

modelsummary(
  count_models,
  coef_map = coefficient_names,
  estimate = "{estimate}{stars}",
  statistic = "({std.error})",
  stars = c(
    "*" = 0.10,
    "**" = 0.05,
    "***" = 0.01
  ),
  gof_omit = "AIC|BIC|Log.Lik|RMSE|F|FE",
  title = "WTO Consultation and ICEWS Event Counts",
  output = "WTO.tex"
)

