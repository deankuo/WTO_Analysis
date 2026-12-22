# Build HS-section-level export similarity from BACI HS92 (1995-2024)
#
# sim_{ij,s,t} = Pearson correlation between country i's and country j's export
#                vectors over the HS6 products in section s (exports to the world).
# Same formula reproduces the existing aggregate export_similarity file closely
# (e.g. 2010 USA-FRA 0.646 vs 0.612, CHN-JPN 0.251 vs 0.246); sim_all is the
# all-products version for comparison.
#
# Output: data/similarity/export_similarity_section_1995_2024.csv.gz
#   undirected (ccode1 < ccode2), one row per pair x section x year
library(data.table)

BACI_DIR <- "./data/raw/BACI_HS92"
OUT      <- "./data/similarity/export_similarity_section_1995_2024.csv.gz"

codes <- fread("./data/reference/baci_to_iso3_mapping.csv")[!is.na(ccode), .(i = baci_code, ccode = as.integer(ccode))]
hs    <- fread(file.path(BACI_DIR, "hs_section_mapping_v2.csv"),
               colClasses = list(character = "hs2"))[, .(hs2, section = section_num)]

pair_cor <- function(m) {
  # m: countries x products; returns upper-triangle long table of row correlations
  m <- m[rowSums(m) > 0, , drop = FALSE]
  if (nrow(m) < 2 || ncol(m) < 2) return(NULL)
  r <- suppressWarnings(cor(t(m)))
  idx <- which(upper.tri(r), arr.ind = TRUE)
  data.table(ccode1 = as.integer(rownames(r)[idx[, 1]]),
             ccode2 = as.integer(colnames(r)[idx[, 2]]),
             sim    = r[idx])
}

to_matrix <- function(d) {
  w <- dcast(d, ccode ~ k, value.var = "v", fun.aggregate = sum, fill = 0)
  m <- as.matrix(w[, -1]); rownames(m) <- w$ccode
  m
}

files <- sort(list.files(BACI_DIR, pattern = "^BACI_HS92_Y\\d{4}_V\\d+\\.csv$", full.names = TRUE))
out <- vector("list", length(files))

for (f in seq_along(files)) {
  yr <- as.integer(sub(".*_Y(\\d{4})_.*", "\\1", files[f]))
  cat("Year", yr, "\n")
  b <- fread(files[f], select = c("i", "k", "v"), colClasses = list(character = "k"))
  b <- b[, .(v = sum(v)), by = .(i, k)]
  b <- merge(b, codes, by = "i")                      # drop BACI codes without a COW code
  b <- b[, .(v = sum(v)), by = .(ccode, k)]           # several BACI codes can share a ccode
  b[, hs2 := substr(formatC(as.integer(k), width = 6, flag = "0"), 1, 2)]
  b <- merge(b, hs, by = "hs2")

  res <- rbindlist(lapply(sort(unique(b$section)), function(s) {
    p <- pair_cor(to_matrix(b[section == s]))
    if (!is.null(p)) p[, section := s]
    p
  }))
  agg <- pair_cor(to_matrix(b))[, .(ccode1, ccode2, sim_all = sim)]
  res <- merge(res, agg, by = c("ccode1", "ccode2"), all.x = TRUE)
  res[, year := yr]
  # canonical order ccode1 < ccode2
  res[ccode1 > ccode2, c("ccode1", "ccode2") := .(ccode2, ccode1)]
  out[[f]] <- res
}

sim <- rbindlist(out)
setcolorder(sim, c("ccode1", "ccode2", "year", "section", "sim", "sim_all"))
fwrite(sim, OUT)
cat("Wrote", nrow(sim), "rows to", OUT, "\n")
