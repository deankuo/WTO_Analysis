# Industry version of the annual interaction model in "WTO litigation.R".
# Run from the repo root:  Rscript R/did/litigation_industry.R
#
# The ICEWS outcomes are dyad-level, so industry enters through the dispute:
#   (A) what kind of case was filed (product vs policy; raw vs manufactures)
#   (B) how similar the two countries' exports are in the disputed HS sections
#
# Inputs
#   data/did/icews_annual_regression_panel.csv        directed dyad-year, COW codes, 1996-2020
#   data/final/wto_dyadic_enriched.csv                  case dyads (ccode1 = complainant, ccode2 = respondent)
#   data/output/case_section_expanded.csv         case x HS section
#   data/similarity/export_similarity_section_1995_2024.csv.gz   undirected dyad x year x section similarity

library(data.table)
library(fixest)

annual <- fread("data/did/icews_annual_regression_panel.csv")

# ---- 1. Cases: complainant -> respondent, EU cases dropped (as in *_noeu) ----
cr <- fread("data/final/wto_dyadic_enriched.csv")[
  relationship == "complainant-respondent" & ccode1 != 999 & ccode2 != 999,
  .(case_id, country1 = ccode1, country2 = ccode2,
    year = as.integer(consultation_year), case_type)
]

# ---- 2. Case x HS section ----
sec <- fread("data/output/case_section_expanded.csv")[, .(case_id, section = hs_section)]
sec[, n_sec := .N, by = case_id]
cs <- merge(cr, sec, by = "case_id", allow.cartesian = TRUE)
cs[, horizontal := n_sec == 21]            # policy case classified into all 21 sections
cs[, raw := section <= 5]                  # HS sections 1-5 raw materials, 6-21 manufactures

# ---- 3. Section similarity, measured the year before filing ----
sim <- fread("data/similarity/export_similarity_section_1995_2024.csv.gz")
cs[, `:=`(a = pmin(country1, country2), b = pmax(country1, country2),
          sim_year = pmax(year - 1L, 1995L))]
cs <- merge(cs, sim[, .(a = ccode1, b = ccode2, sim_year = year, section, sim, sim_all)],
            by = c("a", "b", "sim_year", "section"), all.x = TRUE)

# ---- 4. Collapse to directed dyad x filing year ----
dy <- cs[, .(
  n_cases     = uniqueN(case_id),
  lit_product = as.integer(any(case_type == "product")),
  lit_policy  = as.integer(any(case_type == "policy")),
  lit_raw     = as.integer(any(case_type == "product" & raw)),
  lit_man     = as.integer(any(case_type == "product" & !raw)),
  # similarity in the disputed sections; horizontal cases carry no sector information
  sim_disputed = mean(sim[!horizontal], na.rm = TRUE),
  sim_all      = mean(sim_all, na.rm = TRUE)
), by = .(country1, country2, year)]
dy[is.nan(sim_disputed), sim_disputed := NA]

# ---- 5. Lag one year and merge ----
dy[, year := year + 1L]
setnames(dy, setdiff(names(dy), c("country1", "country2", "year")),
         paste0(setdiff(names(dy), c("country1", "country2", "year")), "_l1"))
annual <- merge(annual, dy, by = c("country1", "country2", "year"), all.x = TRUE)
for (v in c("lit_product_l1", "lit_policy_l1", "lit_raw_l1", "lit_man_l1"))
  set(annual, which(is.na(annual[[v]])), v, 0L)

cat("\nCheck against the panel's own litigation_l1_noeu:\n")
print(annual[, table(panel = litigation_l1_noeu, rebuilt = !is.na(n_cases_l1))])
cat("\nTreated dyad-years by type:\n")
print(annual[litigation_l1_noeu == 1, .(n = .N, product = sum(lit_product_l1), policy = sum(lit_policy_l1),
                                        raw = sum(lit_raw_l1), man = sum(lit_man_l1),
                                        with_sim_disputed = sum(!is.na(sim_disputed_l1)))])

# (B) disputed-sector similarity: centred among treated, 0 for everyone else,
# so the coefficient reads "litigation in a sector where the two compete more".
m <- annual[litigation_l1_noeu == 1, mean(sim_disputed_l1, na.rm = TRUE)]
annual[, sim_disp_c := fifelse(litigation_l1_noeu == 1 & !is.na(sim_disputed_l1), sim_disputed_l1 - m, 0)]

outcomes <- c("force_posture_count", "threat_count", "tension_count", "military_signaling_count")
rhs <- list(
  base     = "similarity_l1 * litigation_l1_noeu",
  type     = "similarity_l1 * (lit_product_l1 + lit_policy_l1)",
  sector   = "similarity_l1 * (lit_raw_l1 + lit_man_l1 + lit_policy_l1)",
  disputed = "similarity_l1 * litigation_l1_noeu + sim_disp_c"
)

fits <- list()
for (y in outcomes) for (r in names(rhs))
  fits[[paste(y, r, sep = ".")]] <- fepois(
    as.formula(paste(y, "~", rhs[[r]], "| dyad_id + year")),
    data = annual, vcov = ~dyad_id, notes = FALSE
  )

for (y in outcomes) {
  cat("\n=====", y, "=====\n")
  print(etable(fits[paste(y, names(rhs), sep = ".")], headers = names(rhs),
               digits = 3, fitstat = ~ n))
}
