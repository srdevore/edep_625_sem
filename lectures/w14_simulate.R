# Simulated data for the Week 14 lecture (SEM extensions).
# Run from lectures/ :  Rscript w14_simulate.R
# Writes two CSVs to ../data/. The true population values are listed below so the
# lecture can show that each model recovers them.
#
# ---- Data set 1: three-wave assessment study (RI-CLPM) ------------------------
#   2500 students (a district-wide benchmarking study), measured fall / winter / spring.
#   Two constructs, three indicators each, at every wave:
#     se1-se3 = Assessment self-efficacy ("I can show what I know on a test", 1-7 Likert-ish)
#     ms1-ms3 = Content mastery (three formative-quiz subscale scores, 0-100)
#   Truth:
#     stable between-person (random intercept) variances  .50 (se), .50 (ms); RI correlation .40
#     within-person stability (autoregressive)            .40 (se), .40 (ms)
#     within-person cross-lags  se[t-1] -> ms[t]          .05  (essentially none)
#                               ms[t-1] -> se[t]          .30   (mastery builds efficacy more
#                                                                than efficacy builds mastery)
#     within-wave residual correlation of the within-person parts .20
#     same-item residual covariance across waves           .15 (repeated indicators)
#     measurement: loadings equal over time (metric holds); intercepts equal over time EXCEPT
#       se2 at wave 3 drifts up by .5 (partial scalar invariance)
set.seed(625)
n <- 2500; W <- 3

mvn <- function(n, S) MASS::mvrnorm(n, rep(0, nrow(S)), S)

# Random intercepts (stable between-person differences)
RI <- mvn(n, matrix(c(.50, .40*.50, .40*.50, .50), 2))
colnames(RI) <- c("se", "ms")

# Within-person parts (var ~ .5 at wave 1; residual var chosen to keep it roughly stationary)
b_se_se <- .40; b_ms_ms <- .40; b_ms_se <- .05; b_se_ms <- .30   # b_<to>_<from>
w1sd <- sqrt(.50)
within <- array(0, c(n, W, 2), dimnames = list(NULL, NULL, c("se", "ms")))
within[, 1, ] <- mvn(n, w1sd^2 * matrix(c(1, .2, .2, 1), 2))
for (t in 2:W) {
  e <- mvn(n, .40 * matrix(c(1, .2, .2, 1), 2))
  within[, t, "se"] <- b_se_se * within[, t-1, "se"] + b_se_ms * within[, t-1, "ms"] + e[, 1]
  within[, t, "ms"] <- b_ms_ms * within[, t-1, "ms"] + b_ms_se * within[, t-1, "se"] + e[, 2]
}
eta <- lapply(c(se = "se", ms = "ms"), function(k) RI[, k] + within[, , k])  # n x W latent scores

# Measurement model (same for every wave, except the se2/wave-3 intercept drift)
lam <- list(se = c(.80, .75, .85), ms = c(.80, .85, .70))
nu  <- list(se = c(4.0, 3.8, 4.2), ms = c(60, 55, 65))
sc  <- list(se = 1,   ms = 10)            # puts latent units on each scale's metric
th  <- list(se = c(.30, .35, .25), ms = c(.30, .25, .45))   # residual variances (latent var ~1 before scaling)

dat <- data.frame(id = 1:n)
for (k in c("se", "ms")) {
  # repeated-indicator residuals: same item correlated across waves (cov .15 * residual var scale)
  for (j in 1:3) {
    R <- matrix(.15, W, W); diag(R) <- 1
    E <- mvn(n, R * th[[k]][j])
    for (t in 1:W) {
      nu_jt <- nu[[k]][j] + if (k == "se" && j == 2 && t == 3) .5 else 0
      dat[[sprintf("%s%d_t%d", k, j, t)]] <-
        nu_jt + sc[[k]] * (lam[[k]][j] * eta[[k]][, t] + E[, t])
    }
  }
}
# Round to realistic measurement scales
for (v in grep("^se", names(dat), value = TRUE)) dat[[v]] <- pmin(7, pmax(1, round(dat[[v]], 1)))
for (v in grep("^ms", names(dat), value = TRUE)) dat[[v]] <- pmin(100, pmax(0, round(dat[[v]])))
write.csv(dat, "../data/w14_data_assessment_longitudinal.csv", row.names = FALSE)

# ---- Data set 2: nonrecursive loop with instruments ----------------------------
#   1000 students, one time point.
#     se    = assessment self-efficacy  (z-ish)
#     score = quiz score                 (z-ish)
#   Randomly assigned offers (instruments):
#     coach = randomly assigned feedback-coaching offer (0/1)  -> affects se only
#     tutor = randomly assigned tutoring offer          (0/1)  -> affects score only
#   Truth:  score -> se = .30 ;  se -> score = .40 ;  coach -> se = .70 ;  tutor -> score = .70
#           disturbance correlation .40 (shared unmeasured causes, e.g. ability) -> OLS is biased
set.seed(6250)
N <- 1000
coach <- rbinom(N, 1, .5); tutor <- rbinom(N, 1, .5)
B   <- matrix(c(0, .30,      # se    = .30*score + ...
                .40, 0),     # score = .40*se    + ...
              2, byrow = TRUE)
G   <- matrix(c(.70, 0,      # coach -> se
                0, .70),     # tutor -> score
              2, byrow = TRUE)
Psi <- matrix(c(.75, .40*.75, .40*.75, .75), 2)
Eps <- mvn(N, Psi)
Z   <- cbind(coach, tutor)
Y   <- t(solve(diag(2) - B) %*% (G %*% t(Z) + t(Eps)))
iv  <- data.frame(id = 1:N, se = Y[, 1], score = Y[, 2], coach = coach, tutor = tutor)
write.csv(iv, "../data/w14_data_assessment_iv.csv", row.names = FALSE)

cat("wrote longitudinal (", nrow(dat), "x", ncol(dat), ") and iv (", nrow(iv), "x", ncol(iv), ")\n")
