# The facility cases use territories as their outcome units. A transfer date
# anchors the descriptive calendar window; the calendar month itself is omitted.
case_ids <- c("kamanyola", "bunyakiri", "kavumu", "sange")
acled_outcomes <- c("incidents", "event_fatalities")

complete_sum <- function(values) if (anyNA(values)) NA_real_ else sum(values)

# Mark records for which the Tracker is the complete list of named sources.
is_tracker_only <- function(source) {
  listed_sources <- strsplit(coalesce(source, ""), ";", fixed = TRUE)
  vapply(listed_sources, function(names) {
    identical(unique(trimws(names)), "Kivu Security Tracker")
  }, logical(1))
}

build_panel <- function(prepared) {
  tracker_only <- is_tracker_only(prepared$acled$source)
  acled_counts <- prepared$acled |>
    mutate(tracker_only = tracker_only) |>
    summarise(incidents = n(), event_fatalities = complete_sum(fatalities),
              tracker_only_incidents = sum(tracker_only), .by = c(territory_id, month))

  panel <- crossing(territory_id = prepared$territories$territory_id, month = study_months) |>
    left_join(prepared$territories, by = "territory_id", relationship = "many-to-one") |>
    left_join(acled_counts, by = c("territory_id", "month"), relationship = "one-to-one") |>
    mutate(acled_available = month <= prepared$acled_last_month,
           event_fatalities = case_when(!acled_available ~ NA_real_,
                                        is.na(incidents) ~ 0, TRUE ~ event_fatalities),
           incidents = if_else(acled_available, coalesce(incidents, 0L), NA_integer_),
           tracker_only_incidents = if_else(acled_available, coalesce(tracker_only_incidents, 0L),
                                             NA_integer_))
  unique_key(panel, c("territory_id", "month"), "territory panel")
  stopifnot(sum(panel$incidents, na.rm = TRUE) == nrow(prepared$acled),
            sum(panel$tracker_only_incidents, na.rm = TRUE) == sum(tracker_only))
  panel
}

seasonal_comparison <- function(province_months) {
  bind_rows(lapply(c(2024L, 2025L), function(post_year) {
    # Match full calendar months, starting July in the withdrawal year.
    eligible <- filter(province_months, year(month) == post_year,
                       post_year == 2025L | lubridate::month(month) >= 7L,
                       !is.na(incidents))
    province_months |>
      filter(lubridate::month(month) %in% lubridate::month(eligible$month),
             year(month) %in% c(2021:2023, post_year)) |>
      mutate(comparison_year = post_year,
             period = if_else(year(month) == post_year, "post", "season_matched_reference")) |>
      summarise(months = n(),
                total_incidents = complete_sum(incidents),
                tracker_only_incidents = complete_sum(tracker_only_incidents),
                incidents = total_incidents / months,
                event_fatalities = complete_sum(event_fatalities) / months,
                incidents_excluding_tracker_only = (total_incidents - tracker_only_incidents) / months,
                .by = c(province, comparison_year, period))
  })) |>
    arrange(match(province, study_provinces), comparison_year, period)
}


analyse_handover <- function(prepared, documentary_dir, intermediate_dir, clean_dir) {
  # Write report-ready summaries to clean data and retain supporting tables separately.
  save_table <- function(data, name, directory = clean_dir) {
    write_csv(data, file.path(directory, paste0(name, ".csv")))
  }
  panel <- build_panel(prepared)
  provincial_only <- prepared$acled_provincial_only |>
    transmute(province = assigned_province, month, incidents = 1L,
              event_fatalities = fatalities,
              tracker_only_incidents = as.integer(is_tracker_only(source)))
  province_months <- bind_rows(
    select(panel, province, month, all_of(c(acled_outcomes, "tracker_only_incidents"))),
    provincial_only
  ) |>
    summarise(across(all_of(c(acled_outcomes, "tracker_only_incidents")), complete_sum),
              .by = c(province, month)) |>
    arrange(match(province, study_provinces), month)
  province_periods <- seasonal_comparison(province_months)
  save_table(province_months, "province_monthly")
  save_table(province_periods, "province_acled_period_comparison")

  # Keep the established South Kivu outputs and the four facility case windows.
  south_kivu_panel <- filter(panel, province == "South Kivu")
  save_table(south_kivu_panel, "south_kivu_territory_month", intermediate_dir)
  save_table(filter(province_months, province == "South Kivu") |> select(-province), "south_kivu_monthly")
  save_table(filter(province_periods, province == "South Kivu") |> select(-province),
             "south_kivu_acled_period_comparison")


  inventory <- read_csv(file.path(documentary_dir, "milestones.csv"), show_col_types = FALSE,
                        col_types = cols(date = col_date(), date_verified = col_logical()))
  unique_key(inventory, "case_id", "milestone register")
  territory_labels <- prepared$territories |>
    filter(province == "South Kivu") |>
    mutate(join_name = trimws(sub(" (city|ville)$", "", key_text(territory_name)))) |>
    add_count(join_name) |>
    filter(n == 1L) |>
    select(join_name, territory_id)
  inventory <- inventory |>
    mutate(join_name = key_text(territory_name)) |>
    left_join(territory_labels, by = "join_name", na_matches = "never", relationship = "many-to-one") |>
    select(-join_name)
  save_table(inventory, "handover_register")

  cases <- filter(inventory, case_id %in% case_ids, date_verified,
                  !is.na(date), !is.na(territory_id), milestone == "facility_transferred")
  if (!setequal(case_ids, cases$case_id)) stop("The four required facility dates and territories must be documented.")
  case_months <- inner_join(south_kivu_panel, select(cases, case_id, territory_id, date),
                            by = "territory_id", relationship = "many-to-many") |>
    mutate(relative_month = 12L * (year(month) - year(date)) + lubridate::month(month) - lubridate::month(date),
           period = if_else(relative_month < 0L, "before", "after")) |>
    filter(abs(relative_month) %in% 1:6) |>
    select(case_id, territory_id, date, month, relative_month, period, all_of(acled_outcomes)) |>
    arrange(case_id, month)
  unique_key(case_months, c("case_id", "month"), "case-month outcomes")
  save_table(case_months, "south_kivu_case_months", intermediate_dir)
  case_summary <- case_months |>
    add_count(territory_id, month, name = "shared_month") |>
    summarise(months = n(), any_shared_territory_month = any(shared_month > 1L),
              across(all_of(acled_outcomes), complete_sum),
              .by = c(case_id, territory_id, date, period))
  save_table(case_summary, "south_kivu_case_windows")
}
