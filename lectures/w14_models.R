# Data, model syntax and cached fits for the Week 14 lecture (SEM extensions).
# Source from lectures/ (the qmd does this). The data come from w14_simulate.R
# (run once: `Rscript w14_simulate.R`); fits are cached in lectures/w14_cache/<name>.rds.
# Delete a cache file to refit it.
suppressPackageStartupMessages(library(lavaan))

if (!file.exists("../data/w14_data_assessment_longitudinal.csv")) source("w14_simulate.R")
long <- read.csv("../data/w14_data_assessment_longitudinal.csv")
iv   <- read.csv("../data/w14_data_assessment_iv.csv")
hs   <- HolzingerSwineford1939

# lavaan() with the defaults that cfa()/sem() switch on, written out explicitly
lav_opts <- list(
  int.ov.free = TRUE, int.lv.free = FALSE,
  auto.fix.first = TRUE, auto.fix.single = TRUE,
  auto.var = TRUE, auto.cov.lv.x = TRUE, auto.cov.y = TRUE
)
fit_lavaan <- function(model, ...) {
  args <- modifyList(lav_opts, list(...))  # explicit arguments override
  do.call(lavaan, c(list(model = model), args))
}

dir.create("w14_cache", showWarnings = FALSE)
cached <- function(name, expr) {
  f <- file.path("w14_cache", paste0(name, ".rds"))
  if (file.exists(f)) return(readRDS(f))
  out <- force(expr); saveRDS(out, f); out
}

# =============================================================================
# Part 1: Holzinger-Swineford multigroup CFA (Pasteur vs Grant-White)
# =============================================================================
hs_model <- '
  visual  =~ x1 + x2 + x3
  textual =~ x4 + x5 + x6
  speed   =~ x7 + x8 + x9
'
hs_fit <- function(equal = NULL, partial = NULL) {
  fit_lavaan(hs_model, data = hs, group = "school",
             group.equal = equal, group.partial = partial)
}
hs_fits <- cached("hs_fits", list(
  config  = hs_fit(),
  metric  = hs_fit("loadings"),
  scalar  = hs_fit(c("loadings", "intercepts")),
  partial = hs_fit(c("loadings", "intercepts"), c("x3 ~ 1", "x7 ~ 1")),
  # structural comparisons, built on the partial-scalar model
  eqvar   = hs_fit(c("loadings", "intercepts", "lv.variances", "lv.covariances"),
                   c("x3 ~ 1", "x7 ~ 1"))
))

# =============================================================================
# Part 2: three-wave, two-construct assessment study
#   se = assessment self-efficacy (se1-se3), ms = content mastery (ms1-ms3)
# =============================================================================
items <- list(se = paste0("se", 1:3), ms = paste0("ms", 1:3))
wave_names <- c("Fall", "Winter", "Spring")

# Measurement part, one construct x three waves, at a given invariance level.
#   level: "configural" | "metric" | "scalar"; freed = intercepts released (partial scalar)
meas_syntax <- function(k, level = "configural", freed = character(0)) {
  it <- items[[k]]; out <- character(0)
  for (t in 1:3) {
    # first loading fixed to 1 at every wave (marker); others labeled equal when metric+
    ld <- sapply(2:3, function(j) if (level == "configural") "" else sprintf("l%d_%s*", j, k))
    out <- c(out, sprintf("%s_%d =~ 1*%s_t%d + %s%s_t%d + %s%s_t%d", k, t,
                          paste0(k, 1), t, ld[1], it[2], t, ld[2], it[3], t))
  }
  # same indicator correlated over time (repeated-indicator residual covariances)
  for (j in 1:3) {
    v <- sprintf("%s%d_t%d", k, j, 1:3)
    out <- c(out, sprintf("%s ~~ %s + %s", v[1], v[2], v[3]), sprintf("%s ~~ %s", v[2], v[3]))
  }
  # intercepts
  if (level == "scalar") {
    for (j in 1:3) for (t in 1:3) {
      v <- sprintf("%s%d_t%d", k, j, t)
      lab <- if (v %in% freed) "" else sprintf("i%d_%s*", j, k)   # freed => unconstrained at that wave
      out <- c(out, sprintf("%s ~ %s1", v, lab))
    }
  }
  paste(out, collapse = "\n")
}
# Latent means: wave 1 fixed to 0 in every model so that scale is set the same way;
# freed from wave 2 on once intercepts are equal (scalar), otherwise fixed to 0 too.
mean_syntax <- function(k, level) {
  if (level == "scalar") sprintf("%s_1 ~ 0*1\n%s_2 ~ 1\n%s_3 ~ 1", k, k, k)
  else sprintf("%s_1 ~ 0*1\n%s_2 ~ 0*1\n%s_3 ~ 0*1", k, k, k)
}
inv_syntax <- function(k, level, freed = character(0))
  paste(meas_syntax(k, level, freed), mean_syntax(k, level), sep = "\n")

# Cross-construct covariances among wave factors (configural/metric/scalar need these
# so the two constructs are not forced to be uncorrelated)
cross_syntax <- paste(sprintf("se_%d ~~ ms_%d", 1:3, 1:3), collapse = "\n")
cross_all <- paste(c(sprintf("se_%d ~~ ms_%d", rep(1:3, each = 3), rep(1:3, 3))), collapse = "\n")

long_inv_model <- function(k, level, freed = character(0)) inv_syntax(k, level, freed)
long_inv_fit <- function(k, level, freed = character(0)) {
  fit_lavaan(long_inv_model(k, level, freed), data = long, meanstructure = TRUE)
}
long_inv <- cached("long_inv", list(
  se = list(
    configural = long_inv_fit("se", "configural"),
    metric     = long_inv_fit("se", "metric"),
    scalar     = long_inv_fit("se", "scalar"),
    partial    = long_inv_fit("se", "scalar", "se2_t3")
  ),
  ms = list(
    configural = long_inv_fit("ms", "configural"),
    metric     = long_inv_fit("ms", "metric"),
    scalar     = long_inv_fit("ms", "scalar")
  )
))

# ---- Multiple-indicator RI-CLPM -------------------------------------------------
# Wave factors use the invariant (partial scalar) measurement model from above.
# eta_t = random intercept + within-person part (wave-factor residual variance fixed to 0).
riclpm_syntax <- function(crosslag = c("free", "equal", "none"), ri = TRUE,
                          freed = "se2_t3") {
  crosslag <- match.arg(crosslag)
  meas <- paste(meas_syntax("se", "scalar", freed), meas_syntax("ms", "scalar", freed), sep = "\n")
  lab <- function(free, a, b) if (crosslag == "equal") sprintf("%s*", a) else ""
  paste(
    meas,
    # wave factor => (optional) random intercept + within-person factor
    if (ri) '
# between-person (random intercept) factors
RI_se =~ 1*se_1 + 1*se_2 + 1*se_3
RI_ms =~ 1*ms_1 + 1*ms_2 + 1*ms_3
RI_se ~~ RI_se
RI_ms ~~ RI_ms
RI_se ~~ RI_ms',
    '
# within-person factors (carry the wave-level deviations)
w_se1 =~ 1*se_1
w_se2 =~ 1*se_2
w_se3 =~ 1*se_3
w_ms1 =~ 1*ms_1
w_ms2 =~ 1*ms_2
w_ms3 =~ 1*ms_3
se_1 ~~ 0*se_1
se_2 ~~ 0*se_2
se_3 ~~ 0*se_3
ms_1 ~~ 0*ms_1
ms_2 ~~ 0*ms_2
ms_3 ~~ 0*ms_3
# latent means of the wave factors
se_1 ~ 0*1
ms_1 ~ 0*1
se_2 ~ 1
se_3 ~ 1
ms_2 ~ 1
ms_3 ~ 1',
    if (ri) '
# random intercepts are uncorrelated with wave-1 within-person parts
RI_se ~~ 0*w_se1 + 0*w_ms1
RI_ms ~~ 0*w_se1 + 0*w_ms1',
    '
# wave-1 within-person (co)variances
w_se1 ~~ w_se1
w_ms1 ~~ w_ms1
w_se1 ~~ w_ms1
# wave 2 and 3 residual (co)variances
w_se2 ~~ w_se2
w_se3 ~~ w_se3
w_ms2 ~~ w_ms2
w_ms3 ~~ w_ms3
w_se2 ~~ w_ms2
w_se3 ~~ w_ms3',
    switch(crosslag,
      free = '
# autoregressive + cross-lagged paths
w_se2 ~ ar_se2*w_se1 + cl_ms2se*w_ms1
w_ms2 ~ ar_ms2*w_ms1 + cl_se2ms*w_se1
w_se3 ~ ar_se3*w_se2 + cl_ms3se*w_ms2
w_ms3 ~ ar_ms3*w_ms2 + cl_se3ms*w_se2',
      equal = '
w_se2 ~ ar_se*w_se1 + cl_ms2se*w_ms1
w_ms2 ~ ar_ms*w_ms1 + cl_se2ms*w_se1
w_se3 ~ ar_se*w_se2 + cl_ms2se*w_ms2
w_ms3 ~ ar_ms*w_ms2 + cl_se2ms*w_se2',
      none = '
w_se2 ~ ar_se*w_se1
w_ms2 ~ ar_ms*w_ms1
w_se3 ~ ar_se*w_se2
w_ms3 ~ ar_ms*w_ms2'),
    sep = "\n")
}
riclpm_fit <- function(...) fit_lavaan(riclpm_syntax(...), data = long, meanstructure = TRUE)

# The textbook CLPM on the same data (no random intercepts) for contrast
clpm_fit <- function() riclpm_fit(crosslag = "free", ri = FALSE)

# CLPM & RI-CLPM fits are cached separately (each takes a few seconds to a minute)
get_riclpm <- function(crosslag = "free") cached(paste0("riclpm_", crosslag),
                                                 riclpm_fit(crosslag = crosslag))
get_clpm   <- function() cached("clpm", clpm_fit())

# =============================================================================
# Part 3: nonrecursive loop identified with instruments
# =============================================================================
iv_both <- '
  se    ~ b_se_score*score + coach
  score ~ b_score_se*se    + tutor
  se ~~ score           # correlated disturbances (shared unmeasured causes)
  coach ~~ 0*tutor      # random assignment: instruments are uncorrelated
'
iv_none <- '
  se    ~ score
  score ~ se
  se ~~ score
'
iv_one <- '
  se    ~ score + coach
  score ~ se
  se ~~ score
'
iv_fits <- list(
  both = function() fit_lavaan(iv_both, data = iv, fixed.x = FALSE, meanstructure = FALSE,
                                  int.ov.free = FALSE),
  one  = function() fit_lavaan(iv_one, data = iv, fixed.x = FALSE, meanstructure = FALSE,
                                  int.ov.free = FALSE),
  none = function() fit_lavaan(iv_none, data = iv, fixed.x = FALSE, meanstructure = FALSE,
                                  int.ov.free = FALSE)
)
