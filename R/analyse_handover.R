# The facility cases use territories as their outcome units. A transfer date
# anchors the descriptive calendar window; the calendar month itself is omitted.
case_ids <- c("kamanyola", "bunyakiri", "kavumu", "sange")
acled_outcomes <- c("incidents", "event_fatalities")
ucdp_outcomes <- c("ucdp_incidents", "ucdp_civilian_deaths")
outcomes <- c(acled_outcomes, ucdp_outcomes)

complete_sum <- function(values) if (anyNA(values)) NA_real_ else sum(values)

build_panel <- function(prepared) {
  acled_counts <- summarise(prepared$acled, incidents = n(), event_fatalities = complete_sum(fatalities),
                            .by = c(territory_id, month))
  ucdp_counts <- summarise(prepared$ucdp, ucdp_incidents = n(),
                          ucdp_civilian_deaths = complete_sum(deaths_civilians),
                          .by = c(territory_id, month))
  panel <- crossing(territory_id = prepared$territories$territory_id, month = study_months) |>
    left_join(prepared$territories, by = "territory_id", relationship = "many-to-one") |>
    left_join(acled_counts, by = c("territory_id", "month"), relationship = "one-to-one") |>
    left_join(ucdp_counts, by = c("territory_id", "month"), relationship = "one-to-one") |>
    mutate(acled_available = month <= prepared$acled_last_month,
           event_fatalities = case_when(!acled_available ~ NA_real_,
                                        is.na(incidents) ~ 0, TRUE ~ event_fatalities),
           incidents = if_else(acled_available, coalesce(incidents, 0L), NA_integer_),
           ucdp_civilian_deaths = if_else(is.na(ucdp_incidents), 0, ucdp_civilian_deaths),
           ucdp_incidents = coalesce(ucdp_incidents, 0L))
  unique_key(panel, c("territory_id", "month"), "South Kivu panel")
  stopifnot(sum(panel$incidents, na.rm = TRUE) == nrow(prepared$acled),
            sum(panel$ucdp_incidents) == nrow(prepared$ucdp))
  panel
}

seasonal_comparison <- function(province_months, columns, require_acled) {
  bind_rows(lapply(c(2024L, 2025L), function(post_year) {
    # Match the calendar seasons, with 2024 restricted to the first six full
    # months after withdrawal completion. Use the ACLED cutoff where required.
    eligible <- filter(province_months, year(month) == post_year,
                       post_year == 2025L | lubridate::month(month) >= 7L,
                       !require_acled | !is.na(incidents))
    province_months |>
      filter(lubridate::month(month) %in% lubridate::month(eligible$month),
             year(month) %in% c(2021:2023, post_year)) |>
      mutate(comparison_year = post_year,
             period = if_else(year(month) == post_year, "post", "season_matched_reference")) |>
      summarise(months = n(),
                across(all_of(columns), ~ complete_sum(.x) / n()),
                .by = c(comparison_year, period))
  })) |>
    arrange(comparison_year, period)
}

source_mentions <- function(events, field, label) {
  events |>
    transmute(system = label, month, source_record = coalesce(as.character(.data[[field]]), "missing_source")) |>
    separate_longer_delim(source_record, delim = ";") |>
    mutate(source_record = trimws(source_record),
           source_record = if_else(source_record == "", "missing_source", source_record)) |>
    count(system, month, source_record, name = "event_source_mentions")
}

analyse_handover <- function(prepared, result_dir) {
  save_table <- function(data, name) write_csv(data, file.path(result_dir, paste0(name, ".csv")))
  panel <- build_panel(prepared)
  save_table(panel, "south_kivu_territory_month")
  province_months <- panel |>
    summarise(across(all_of(outcomes), complete_sum), .by = month) |>
    arrange(month)
  save_table(province_months, "south_kivu_monthly")
  save_table(seasonal_comparison(province_months, acled_outcomes, TRUE), "south_kivu_acled_period_comparison")
  save_table(seasonal_comparison(province_months, ucdp_outcomes, FALSE), "south_kivu_period_comparison")
  save_table(seasonal_comparison(province_months, outcomes, TRUE), "south_kivu_aligned_period_comparison")
  save_table(bind_rows(source_mentions(prepared$acled, "source", "ACLED"),
                       source_mentions(prepared$ucdp, "source_office", "UCDP")), "south_kivu_source_mentions")

  inventory <- read_csv("evidence/milestones.csv", show_col_types = FALSE,
                        col_types = cols(date = col_date(), date_verified = col_logical()))
  unique_key(inventory, "case_id", "milestone register")
  territory_labels <- prepared$territories |>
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
  case_months <- inner_join(panel, select(cases, case_id, territory_id, date),
                            by = "territory_id", relationship = "many-to-many") |>
    mutate(relative_month = 12L * (year(month) - year(date)) + lubridate::month(month) - lubridate::month(date),
           period = if_else(relative_month < 0L, "before", "after")) |>
    filter(abs(relative_month) %in% 1:6) |>
    select(case_id, territory_id, date, month, relative_month, period, all_of(outcomes)) |>
    arrange(case_id, month)
  unique_key(case_months, c("case_id", "month"), "case-month outcomes")
  save_table(case_months, "south_kivu_case_months")
  case_summary <- case_months |>
    add_count(territory_id, month, name = "shared_month") |>
    summarise(months = n(), any_shared_territory_month = any(shared_month > 1L),
              across(all_of(outcomes), complete_sum),
              .by = c(case_id, territory_id, date, period))
  save_table(case_summary, "south_kivu_case_windows")
}
