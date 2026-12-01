# Fit the course model on the same frozen panel and under both source rules.
fit_course_models <- function(intermediate_dir) {
  panel <- readr::read_csv(file.path(intermediate_dir, "south_kivu_territory_month.csv"),
                          show_col_types = FALSE) |>
    dplyr::filter(acled_available) |>
    dplyr::arrange(territory_id, month) |>
    dplyr::mutate(
      area = factor(territory_name),
      season = factor(lubridate::month(month)),
      phase = factor(dplyr::case_when(
        month < as.Date("2022-01-01") ~ "2021",
        month < as.Date("2023-01-01") ~ "2022",
        month < as.Date("2023-12-01") ~ "Jan-Nov 2023",
        month < as.Date("2024-01-01") ~ "Dec 2023",
        month < as.Date("2024-07-01") ~ "Jan-Jun 2024",
        month < as.Date("2025-01-01") ~ "Jul-Dec 2024",
        TRUE ~ "Jan-Oct 2025"
      ), levels = c("2021", "2022", "Jan-Nov 2023", "Dec 2023", "Jan-Jun 2024",
                    "Jul-Dec 2024", "Jan-Oct 2025")),
      late_2024 = as.integer(phase == "Jul-Dec 2024"),
      followup = as.integer(phase == "Jan-Oct 2025")
    )
  stopifnot(nrow(panel) == 522L, all(table(panel$area) == 58L),
            identical(sort(unique(panel$month)),
                      seq(as.Date("2021-01-01"), as.Date("2025-10-01"), by = "month")),
            !anyDuplicated(panel[c("area", "month")]),
            all(panel$incidents >= panel$tracker_only_incidents & panel$tracker_only_incidents >= 0))

  specs <- list(
    "Unconditional means" = y ~ 1 + (1 | area),
    "Random intercept" = y ~ season + phase + (1 | area),
    "Independent phase slopes" = y ~ season + phase + (1 | area) +
      (0 + late_2024 | area) + (0 + followup | area)
  )
  check_fit <- function(model) {
    messages <- model@optinfo$conv$lme4$messages
    converged <- isTRUE(model@optinfo$conv$opt == 0) &&
      !any(!startsWith(as.character(messages), "boundary (singular)"))
    c(converged = converged, singular = lme4::isSingular(model))
  }
  count_icc <- function(model) {
    variance_intercept <- as.numeric(lme4::VarCorr(model)$area[1, 1])
    mean_count <- exp(unname(lme4::fixef(model)[1]) + variance_intercept / 2)
    mean_squared_count <- mean_count^2 * exp(variance_intercept)
    between <- mean_count^2 * expm1(variance_intercept)
    within <- mean_count + mean_squared_count / lme4::getME(model, "glmer.nb.theta")
    between / (between + within)
  }
  get_sd <- function(model, term) {
    components <- as.data.frame(lme4::VarCorr(model))
    sd <- components$sdcor[components$var1 == term]
    if (length(sd)) sd else NA_real_
  }
  rules <- list("All eligible incidents" = panel$incidents,
                "Exclude Tracker-only" = panel$incidents - panel$tracker_only_incidents)
  summaries <- list()
  effects <- list()
  checks <- list()
  set.seed(2717)
  for (rule in names(rules)) {
    panel$y <- rules[[rule]]
    # Laplace-approximated ML. The random slopes use a diagonal covariance.
    models <- lapply(specs, function(formula) {
      lme4::glmer.nb(formula, data = panel,
        control = lme4::glmerControl(optimizer = "bobyqa", optCtrl = list(maxfun = 100000)))
    })
    status <- lapply(models, check_fit)
    summaries[[rule]] <- dplyr::bind_rows(lapply(names(models), function(name) {
      model <- models[[name]]
      data.frame(source_series = rule, model = name, aic = AIC(model),
                 log_likelihood = as.numeric(logLik(model)),
                 nb_size = lme4::getME(model, "glmer.nb.theta"),
                 intercept_sd = get_sd(model, "(Intercept)"),
                 count_icc = if (name == "Unconditional means") count_icc(model) else NA_real_,
                 late_2024_sd = get_sd(model, "late_2024"),
                 followup_sd = get_sd(model, "followup"),
                 converged = unname(status[[name]]["converged"]),
                 singular = unname(status[[name]]["singular"]))
    }))
    for (name in c("Random intercept", "Independent phase slopes")) {
      model <- models[[name]]
      area_modes <- lme4::ranef(model, condVar = FALSE)$area
      effects[[length(effects) + 1L]] <- data.frame(source_series = rule, model = name,
        area = rownames(area_modes), intercept = area_modes[["(Intercept)"]],
        late_2024 = if (name == "Independent phase slopes") area_modes$late_2024 else NA_real_,
        followup = if (name == "Independent phase slopes") area_modes$followup else NA_real_)

      fitted_mean <- fitted(model)
      size <- lme4::getME(model, "glmer.nb.theta")
      variance <- fitted_mean + fitted_mean^2 / size
      pearson <- (panel$y - fitted_mean) / sqrt(variance)
      lag_one <- function(r, area) {
        same_area <- head(area, -1L) == tail(area, -1L)
        cor(head(r, -1L)[same_area], tail(r, -1L)[same_area])
      }
      # Conditional replications hold parameter estimates and the fitted area effects fixed.
      simulated <- replicate(1000L, rnbinom(nrow(panel), size = size, mu = fitted_mean))
      replicated_lag <- apply(simulated, 2L, function(y) {
        lag_one((y - fitted_mean) / sqrt(variance), panel$area)
      })
      observed <- c(lag_one(pearson, panel$area), sum(panel$y == 0), max(panel$y))
      intervals <- vapply(list(replicated_lag, colSums(simulated == 0), apply(simulated, 2L, max)),
                          quantile, numeric(2), probs = c(.05, .95))
      checks[[length(checks) + 1L]] <- data.frame(source_series = rule, model = name,
        diagnostic = c("Within-area Pearson residual lag 1", "Zero-count area-months", "Peak count"),
        observed = observed, replicated_low_90 = intervals[1, ], replicated_high_90 = intervals[2, ])
    }
  }
  outputs <- list(models = summaries, area_modes = effects, diagnostics = checks)
  for (table in names(outputs)) {
    readr::write_csv(dplyr::bind_rows(outputs[[table]]),
                     file.path(intermediate_dir, paste0("south_kivu_course_", table, ".csv")))
  }
}


