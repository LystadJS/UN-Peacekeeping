# Screen the 2016 and 2017 base conversions and their later handovers using
# the project ACLED rules. These are descriptive comparisons across fixed windows.
audit_permanent_bases <- function(raw_dir, intermediate_dir, last_complete_month, historical_available) {
  first_month <- if (historical_available) as.Date("2014-01-01") else as.Date("2015-01-01")
  audited_months <- seq(first_month, last_complete_month, by = "month")
  boundaries <- read_territories(file.path(raw_dir, "ocha_adm2.geojson"))
  frozen_path <- file.path(raw_dir, "acled.csv")
  events <- read_acled(frozen_path, boundaries, included_months = audited_months)
  locations <- read_csv(frozen_path, col_types = cols_only(event_id_cnty = col_character(),
                                                      location = col_character())) |>
    rename(event_id = event_id_cnty)
  if (historical_available) {
    # The historical audit has checked the supplemental snapshot and its 2015
    # overlap. Take 2014 from that file and retain the frozen export from 2015.
    historical_path <- file.path(raw_dir, "acled_historical.csv")
    older_events <- read_acled(historical_path, boundaries, included_months = audited_months) |>
      filter(year(date) == 2014L)
    older_locations <- read_csv(historical_path, col_types = cols_only(year = col_character(),
                                                            event_id_cnty = col_character(),
                                                            location = col_character())) |>
      filter(year == "2014") |>
      select(event_id = event_id_cnty, location)
    events <- bind_rows(older_events, events)
    locations <- bind_rows(older_locations, locations)
  }
  events <- events |>
    filter(month %in% audited_months, assigned_province == "South Kivu",
           coordinate_matches == 1L, !(geographic_conflict %in% TRUE)) |>
    left_join(locations, by = "event_id", relationship = "one-to-one") |>
    mutate(eligible = decision == "included",
           tracker_only = is_tracker_only(source))
  old <- read_csv(file.path(intermediate_dir, "south_kivu_case_months.csv"), show_col_types = FALSE)
  case_milestones <- distinct(old, case_id, territory_id, handover = date)
  cases <- tibble(site = c("Bunyakiri", "Kamanyola"), conversion_year = c(2016L, 2017L)) |>
    mutate(case_id = key_text(site)) |>
    left_join(case_milestones, by = "case_id", relationship = "one-to-one")
  stopifnot(!anyNA(cases[c("territory_id", "handover")]))
  # Use the other South Kivu territories and cities as a descriptive benchmark.
  # Exclude both case territories from this benchmark in every period.
  benchmarks <- sf::st_drop_geometry(boundaries) |>
    filter(province == "South Kivu", !territory_id %in% cases$territory_id)
  marker <- events |>
    group_by(territory_id, month) |>
    summarise(incidents = sum(eligible), reported_event_fatalities = sum(fatalities[eligible]),
              any_acled_record = TRUE, tracker_only_incidents = sum(eligible & tracker_only),
              .groups = "drop")
  monthly <- crossing(territory_id = c(cases$territory_id, benchmarks$territory_id),
                      month = audited_months) |>
    left_join(marker, by = c("territory_id", "month"), relationship = "one-to-one") |>
    mutate(any_acled_record = coalesce(any_acled_record, FALSE),
           across(c(incidents, tracker_only_incidents, reported_event_fatalities),
                  ~ if_else(any_acled_record, .x, 0)))
  # Count exact named-site events separately to diagnose the mismatch between a
  # territory-wide outcome and an intervention at one facility.
  exact_sites <- events |>
    filter(eligible, geo_precision == 1L) |>
    inner_join(select(cases, territory_id, site), by = "territory_id", relationship = "many-to-one") |>
    filter(key_text(location) == key_text(site)) |>
    count(territory_id, month, name = "named_site_incidents")
  local <- monthly |>
    inner_join(cases, by = "territory_id", relationship = "many-to-one") |>
    left_join(exact_sites, by = c("territory_id", "month"), relationship = "one-to-one") |>
    mutate(named_site_incidents = coalesce(named_site_incidents, 0L))

  # Omit the full conversion year because each source provides only a year.
  # The annual series exposes pre-period changes and the omitted observations.
  annual <- monthly |>
    filter(year(month) <= 2019L) |>
    group_by(territory_id, year = year(month)) |>
    summarise(observed_months = n(), months_with_any_record = sum(any_acled_record),
              incident_months = sum(incidents > 0), incidents = sum(incidents),
              reported_event_fatalities = sum(reported_event_fatalities),
              tracker_only_incidents = sum(tracker_only_incidents), .groups = "drop") |>
    left_join(sf::st_drop_geometry(boundaries), by = "territory_id", relationship = "many-to-one") |>
    select(territory_id, territory_name, everything(), -province)
  write_csv(annual, file.path(intermediate_dir, "permanent_base_annual_screen.csv"))

  convert <- local |>
    mutate(year_offset = year(month) - conversion_year) |>
    filter(abs(year_offset) <= 2L, year_offset != 0L) |>
    mutate(period = if_else(year_offset < 0, "Before conversion", "After conversion"))
  comparator <- monthly |>
    filter(territory_id %in% benchmarks$territory_id) |>
    summarise(other_south_kivu_incidents = sum(incidents),
              other_south_kivu_tracker_only = sum(tracker_only_incidents), .by = month)
  conversion <- convert |>
    left_join(comparator, by = "month", relationship = "many-to-one") |>
    summarise(first_month = min(month), last_month = max(month), months = n(),
              months_with_any_record = sum(any_acled_record),
              incident_months = sum(incidents > 0),
              incidents_excluding_tracker_only = sum(incidents - tracker_only_incidents),
              other_south_kivu_excluding_tracker_only = sum(other_south_kivu_incidents - other_south_kivu_tracker_only),
              incidents = sum(incidents),
              reported_event_fatalities = sum(reported_event_fatalities),
              named_site_incidents = sum(named_site_incidents),
              other_south_kivu_incidents = sum(other_south_kivu_incidents),
              .by = c(site, conversion_year, period))
  write_csv(conversion, file.path(intermediate_dir, "permanent_base_conversion_windows.csv"))

  # Use the first six full post-transfer months and match their calendar
  # months in pre-upgrade years, while the bases were permanent, and in 2025.
  season_dates <- cases |>
    reframe(calendar_month = month(seq(floor_date(handover, "month") %m+% months(1),
                                       by = "month", length.out = 6L)), .by = site)
  seasonal <- local |>
    mutate(calendar_month = month(month), year = year(month)) |>
    inner_join(season_dates, by = c("site", "calendar_month"), relationship = "many-to-one") |>
    mutate(period = case_when(
      year %in% 2014:2016 & between(year, conversion_year - 2L, conversion_year - 1L) ~ "Before conversion",
      year %in% 2022:2023 ~ "Permanent base",
      year == 2024L ~ "First season after handover",
      year == 2025L ~ "Same season in 2025"
    )) |>
    filter(!is.na(period)) |>
    summarise(first_month = min(month), last_month = max(month), months = n(),
              months_with_any_record = sum(any_acled_record),
              named_site_incidents = sum(named_site_incidents),
              incidents_excluding_tracker_only = sum(incidents - tracker_only_incidents),
              incidents = sum(incidents), reported_event_fatalities = sum(reported_event_fatalities),
              .by = c(site, period)) |>
    mutate(incidents_per_six_months = incidents / months * 6,
           incidents_per_six_months_excluding_tracker_only = incidents_excluding_tracker_only / months * 6)
  # Reconcile the overlapping post-handover case totals to the established
  # pipeline under the same exact calendar-month and event definitions.
  expected <- old |>
    filter(case_id %in% key_text(cases$site), period == "after") |>
    summarise(expected_incidents = sum(incidents), expected_fatalities = sum(event_fatalities), .by = case_id)
  actual <- seasonal |>
    filter(period == "First season after handover") |>
    mutate(case_id = key_text(site)) |>
    left_join(expected, by = "case_id", relationship = "one-to-one")
  stopifnot(nrow(actual) == nrow(cases),
            all(actual$months == 6L), all(actual$incidents == actual$expected_incidents),
            all(actual$reported_event_fatalities == actual$expected_fatalities))
  write_csv(seasonal, file.path(intermediate_dir, "permanent_base_handover_seasons.csv"))
}
