# Assess whether South Kivu alone supplies a stable pre-withdrawal forecast.
# Benchmarks predict recorded ACLED outcomes. They do not assign a causal effect.
audit_handover_effect <- function(raw_dir, clean_dir, intermediate_dir, last_complete_month) {
  audit_months <- seq(as.Date("2018-01-01"), last_complete_month, by = "month")
  boundaries <- read_territories(file.path(raw_dir, "ocha_adm2.geojson"))
  events <- read_acled(file.path(raw_dir, "acled.csv"), boundaries, included_months = audit_months) |>
    filter(decision == "included", assigned_province == "South Kivu") |>
    mutate(tracker_only = is_tracker_only(source))
  monthly <- events |>
    summarise(incidents = n(), event_fatalities = complete_sum(fatalities),
              tracker_only_incidents = sum(tracker_only),
              tracker_only_fatalities = complete_sum(fatalities[tracker_only]), .by = month) |>
    complete(month = audit_months, fill = list(incidents = 0L, event_fatalities = 0,
                                              tracker_only_incidents = 0L, tracker_only_fatalities = 0),
             explicit = FALSE) |>
    arrange(month)
  # Confirm that extending the window uses the same counts and complete
  # months as the active case study.
  pinned_summary <- read_csv(file.path(clean_dir, "south_kivu_monthly.csv"), show_col_types = FALSE) |>
    filter(month %in% audit_months)
  shared <- semi_join(monthly, pinned_summary, by = "month")
  stopifnot(identical(shared$month, pinned_summary$month),
            all(shared$incidents == pinned_summary$incidents),
            all(shared$event_fatalities == pinned_summary$event_fatalities),
            all(shared$tracker_only_incidents == pinned_summary$tracker_only_incidents))

  # Drop events with the Tracker as their sole source for the sensitivity,
  # along with the fatalities reported for those events.
  series <- bind_rows(
    transmute(monthly, month, source_series = "All eligible records", incidents, event_fatalities),
    transmute(monthly, month, source_series = "Exclude Tracker-only",
              incidents = incidents - tracker_only_incidents,
              event_fatalities = event_fatalities - tracker_only_fatalities)
  ) |>
    pivot_longer(c(incidents, event_fatalities), names_to = "outcome", values_to = "observed") |>
    mutate(calendar_month = factor(lubridate::month(month), levels = 1:12),
           time_index = 12L * (year(month) - 2018L) + lubridate::month(month))

  milestones <- read_csv(file.path(clean_dir, "handover_register.csv"), show_col_types = FALSE)
  cutoff_month <- milestones |>
    filter(case_id == "withdrawal_mandate", date_verified) |>
    pull(date) |>
    floor_date("month")
  first_after_cessation <- milestones |>
    filter(case_id == "province_cessation", date_verified) |>
    pull(date) |>
    ceiling_date("month")
  first_after_withdrawal <- milestones |>
    filter(case_id == "province_completion", date_verified) |>
    pull(date) |>
    ceiling_date("month")
  first_transition <- milestones |>
    filter(case_id == "province_transition") |>
    pull(date) |>
    floor_date("month")
  stopifnot(length(cutoff_month) == 1L, length(first_transition) == 1L,
            length(first_after_cessation) == 1L, length(first_after_withdrawal) == 1L,
            cutoff_month < first_transition, first_transition < first_after_cessation,
            first_after_cessation < first_after_withdrawal)

  # The withdrawal mandate month coincides with ACLED's Tracker coverage
  # break. Freeze the primary fit in November 2023. For the three rolling
  # validation years, freeze at November of the previous year too. Validate
  # July-November in each year so every test month predates the mandate.
  schedules <- crossing(target_year = 2021:2024,
                        training_window = c("Longer pre-period", "Recent pre-period")) |>
    mutate(training_start = make_date(if_else(training_window == "Longer pre-period",
                                              2018L, target_year - 3L), 1L, 1L),
           training_end = make_date(target_year - 1L, 11L, 1L),
           first_target = if_else(target_year == 2024L, cutoff_month, make_date(target_year, 7L, 1L)),
           last_target = if_else(target_year == 2024L, last_complete_month, make_date(target_year, 11L, 1L)),
           exercise = if_else(target_year == 2024L, "Withdrawal diagnostics", "Out-of-sample validation"))
  # The joint drawdown plan was signed on November 21, 2023. Check whether
  # excluding November from the recent fit changes the 2024 comparison.
  schedules <- bind_rows(schedules, tibble(
    target_year = 2024L, training_window = "Recent fit ending October",
    training_start = as.Date("2021-01-01"), training_end = as.Date("2023-10-01"),
    first_target = cutoff_month, last_target = last_complete_month, exercise = "Withdrawal diagnostics"
  ))

  month_predictions <- lapply(seq_len(nrow(schedules)), function(index) {
    schedule <- schedules[index, ]
    series |>
      group_by(outcome, source_series) |>
      group_modify(function(values, group_key) {
        training <- filter(values, between(month, schedule$training_start, schedule$training_end))
        held_out <- filter(values, between(month, schedule$first_target, schedule$last_target))
        stopifnot(max(training$month) < min(held_out$month))
        seasonal <- summarise(training, forecast = mean(observed), .by = calendar_month)
        fit <- glm(observed ~ calendar_month + time_index, family = poisson(), data = training)
        if (!fit$converged) stop("Pre-period count forecast did not converge.")
        bind_rows(
          left_join(held_out, seasonal, by = "calendar_month", relationship = "many-to-one") |>
            mutate(benchmark = "Calendar-month mean"),
          mutate(held_out, forecast = predict(fit, newdata = held_out, type = "response"),
                 benchmark = "Seasonal count trend")
        ) |>
          select(month, observed, forecast, benchmark)
      }) |>
      ungroup() |>
      mutate(training_window = schedule$training_window, training_start = schedule$training_start,
             training_end = schedule$training_end, target_year = schedule$target_year,
             exercise = schedule$exercise)
  })
  predictions <- bind_rows(month_predictions) |>
    mutate(phase = case_when(
      exercise == "Out-of-sample validation" ~ "July-November validation",
      month < first_transition ~ "December 2023 mandate and source break",
      month < first_after_cessation ~ "January-April 2024 wind-down",
      month < first_after_withdrawal ~ "May-June 2024 after cessation",
      year(month) == 2024L ~ "July-December 2024 after withdrawal",
      TRUE ~ "January-October 2025"
    ))
  stopifnot(!anyNA(predictions$forecast), all(is.finite(predictions$forecast)))
  write_csv(predictions, file.path(intermediate_dir, "south_kivu_handover_benchmark_months.csv"))

  # Compare window totals and absolute monthly forecast errors. Keep the
  # two timing definitions for the 2024 full-month comparison inspectable.
  may_to_december <- predictions |>
    filter(exercise == "Withdrawal diagnostics", between(month, first_after_cessation, as.Date("2024-12-01"))) |>
    mutate(phase = "May-December 2024 after cessation")
  matched_validation_months <- predictions |>
    filter(phase == "July-December 2024 after withdrawal", month < as.Date("2024-12-01")) |>
    mutate(phase = "July-November 2024 after withdrawal")
  windows <- bind_rows(predictions, may_to_december, matched_validation_months) |>
    summarise(months = n(), first_month = min(month), last_month = max(month),
              observed_total = sum(observed), predicted_total = sum(forecast),
              observed_minus_prediction = sum(observed - forecast),
              mean_absolute_monthly_error = mean(abs(observed - forecast)),
              .by = c(exercise, target_year, phase, outcome, source_series, training_window,
                      training_start, training_end, benchmark)) |>
    arrange(exercise, target_year, first_month, outcome, source_series, training_window, benchmark)
  write_csv(windows, file.path(intermediate_dir, "south_kivu_handover_benchmark_windows.csv"))

  audit_north_kivu_benchmark(clean_dir, intermediate_dir, cutoff_month, first_transition,
                             first_after_cessation, first_after_withdrawal, last_complete_month)
}

# Put the observed North Kivu series on South Kivu's pre-period scale.
# Keep 2023 out of the main calibration to check the fit before withdrawal.
audit_north_kivu_benchmark <- function(clean_dir, intermediate_dir, cutoff_month, first_transition,
                                       first_after_cessation, first_after_withdrawal, last_complete_month) {
  first_validation <- as.Date("2023-01-01")
  first_2025 <- as.Date("2025-01-01")
  paired <- read_csv(file.path(clean_dir, "province_monthly.csv"), show_col_types = FALSE) |>
    filter(province %in% c("South Kivu", "North Kivu"), month <= last_complete_month) |>
    transmute(province, month,
              incidents_all = incidents,
              incidents_excluding_tracker_only = incidents - tracker_only_incidents,
              event_fatalities_all = event_fatalities) |>
    pivot_longer(-c(province, month), names_to = "series", values_to = "observed") |>
    pivot_wider(names_from = province, values_from = observed) |>
    rename(south_kivu = `South Kivu`, north_kivu = `North Kivu`)
  stopifnot(!anyNA(paired), nrow(paired) == 3L * length(seq(min(paired$month), last_complete_month, by = "month")))

  scales <- paired |>
    summarise(scale_2021_2022 = sum(south_kivu[month < first_validation]) /
                sum(north_kivu[month < first_validation]),
              scale_through_nov_2023 = sum(south_kivu[month < cutoff_month]) /
                sum(north_kivu[month < cutoff_month]),
              .by = series)
  stopifnot(all(is.finite(scales$scale_2021_2022)), all(is.finite(scales$scale_through_nov_2023)))
  paired <- left_join(paired, scales, by = "series", relationship = "many-to-one")

  windows <- tibble(
    phase = c("2023 pre-withdrawal validation", "January-April 2024 wind-down",
              "May-June 2024 after cessation", "January-June 2024 transition",
              "July-December 2024 after withdrawal", "May-December 2024 after cessation",
              "January-October 2025"),
    start = c(first_validation, first_transition, first_after_cessation, first_transition,
              first_after_withdrawal, first_after_cessation, first_2025),
    stop = c(cutoff_month, first_after_cessation, first_after_withdrawal, first_after_withdrawal,
             first_2025, first_2025, ceiling_date(last_complete_month, "month", change_on_boundary = TRUE))
  )
  summaries <- lapply(seq_len(nrow(windows)), function(index) {
    window <- windows[index, ]
    paired |>
      filter(month >= window$start, month < window$stop) |>
      summarise(months = n(), first_month = min(month), last_month = max(month),
                south_kivu_total = sum(south_kivu), north_kivu_total = sum(north_kivu),
                benchmark_total = sum(north_kivu * scale_2021_2022),
                gap_per_month = mean(south_kivu - north_kivu * scale_2021_2022),
                mean_absolute_monthly_error = mean(abs(south_kivu - north_kivu * scale_2021_2022)),
                refit_benchmark_total = sum(north_kivu * scale_through_nov_2023),
                .by = series) |>
      mutate(phase = window$phase, .before = 1L)
  }) |>
    bind_rows()
  stopifnot(nrow(summaries) == nrow(windows) * 3L)
  write_csv(summaries, file.path(intermediate_dir, "south_kivu_north_kivu_benchmark.csv"))
}
