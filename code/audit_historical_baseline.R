# Use the project event rules with historical months. Treat months with no
# records as an audit signal rather than confirmed observation of zero violence.
audit_historical_baseline <- function(raw_dir, intermediate_dir) {
  historical_path <- file.path(raw_dir, "acled_historical.csv")
  pinned_path <- file.path(raw_dir, "acled.csv")
  historical_months <- seq(as.Date("1997-01-01"), as.Date("2015-12-01"), by = "month")
  expected_sha256 <- "abd1d71995f2d5f13bc94f2895430eb836447d8c8ccd371d21a20f066bb7fb1f"
  historical_sha256 <- digest::digest(
    readBin(historical_path, "raw", n = file.size(historical_path)),
    algo = "sha256", serialize = FALSE
  )
  if (!identical(historical_sha256, expected_sha256)) stop("Use the pinned November 30 historical export.")
  snapshot <- read_csv(historical_path, col_types = cols(.default = col_character()))
  pinned <- read_csv(pinned_path, col_types = cols(.default = col_character()))
  stop_for_problems(snapshot)
  stop_for_problems(pinned)
  require_columns(snapshot, c("event_id_cnty", "country", "year", "location"), "Historical ACLED")
  if (!setequal(names(snapshot), names(pinned))) stop("Historical and frozen CSV schemas differ.")
  unique_key(snapshot, "event_id_cnty", "Historical ACLED")
  dates <- as.Date(parse_date_time(snapshot$event_date, c("ymd", "dmy"), quiet = TRUE))
  if (anyNA(dates) || !all(year(dates) == as_number(snapshot$year)) ||
      !all(snapshot$country %in% "Democratic Republic of Congo") ||
      !setequal(year(dates), 1997:2015)) stop("Historical export disagrees with its country or year range.")

  # Shared IDs can carry revised coding. Compare policy-relevant fields before
  # using the older rows. Preserve the frozen file wherever the dates overlap.
  key <- "event_id_cnty"
  overlap_fields <- setdiff(names(snapshot), key)
  old_overlap <- filter(pinned, year == "2015")
  new_overlap <- filter(snapshot, year == "2015")
  unique_key(old_overlap, key, "Frozen 2015 ACLED")
  shared <- inner_join(old_overlap, new_overlap, by = key, relationship = "one-to-one",
                       suffix = c("_frozen", "_historical"))
  differences <- lapply(overlap_fields, function(field) {
    old_values <- shared[[paste0(field, "_frozen")]]
    new_values <- shared[[paste0(field, "_historical")]]
    !coalesce(old_values == new_values, is.na(old_values) & is.na(new_values))
  })
  overlap <- tibble(
    historical_rows = nrow(snapshot), earliest_event = min(dates), latest_event = max(dates),
    country = first(snapshot$country), historical_years = n_distinct(year(dates)),
    events_before_2015 = sum(year(dates) < 2015L),
    frozen_2015 = nrow(old_overlap), historical_2015 = nrow(new_overlap),
    shared_2015 = nrow(shared), frozen_only_2015 = nrow(old_overlap) - nrow(shared),
    historical_only_2015 = nrow(new_overlap) - nrow(shared),
    shared_with_differences = sum(Reduce(`|`, differences)),
    source_sha256 = historical_sha256
  )
  write_csv(overlap, file.path(intermediate_dir, "historical_acled_overlap.csv"))
  write_csv(tibble(field = overlap_fields, shared_rows_changed = vapply(differences, sum, integer(1))),
            file.path(intermediate_dir, "historical_acled_overlap_fields.csv"))

  territories <- read_territories(file.path(raw_dir, "ocha_adm2.geojson"))
  events <- read_acled(historical_path, territories, included_months = historical_months) |>
    left_join(select(snapshot, event_id = event_id_cnty, location),
              by = "event_id", relationship = "one-to-one") |>
    mutate(eligible = decision == "included",
           exact_location = eligible & geo_precision %in% 1,
           assignable = coordinate_matches == 1L & !(geographic_conflict %in% TRUE),
           event_source = !is.na(source) & nzchar(trimws(source)))
  if (anyNA(events$fatalities) || any(events$fatalities < 0) ||
      !all(events$geo_precision %in% 1:3) || !all(events$time_precision %in% 1:3)) {
    stop("Historical ACLED contains invalid fatalities or precision codes.")
  }

  # November 1999 contains the formal mission establishment. Assign the
  # completed earlier months to one descriptive coverage check.
  pre_mission <- events |>
    filter(reported_province == "South Kivu", month < as.Date("1999-11-01")) |>
    summarise(months = sum(historical_months < as.Date("1999-11-01")),
              raw_events = n(), months_with_any_record = n_distinct(month),
              eligible_incidents = sum(eligible), months_with_incidents = n_distinct(month[eligible]))
  write_csv(pre_mission, file.path(intermediate_dir, "historical_acled_pre_mission.csv"))

  # Report province trends using the provider's province for raw counts and
  # the harmonized geographies and eligibility rules for retained counts.
  reported <- events |>
    filter(!is.na(reported_province)) |>
    group_by(province = reported_province, year = year(date)) |>
    summarise(records = n(), civilian_targeted = sum(targeted),
              unresolved_geography = sum(!assignable), no_named_source = sum(!event_source),
              .groups = "drop")
  eligible <- events |>
    filter(eligible) |>
    group_by(province = assigned_province, year = year(date)) |>
    summarise(eligible_incidents = n(), eligible_event_fatalities = sum(fatalities),
              exact_location_incidents = sum(exact_location),
              months_with_incidents = n_distinct(month), .groups = "drop")
  annual <- full_join(reported, eligible, by = c("province", "year")) |>
    complete(province = study_provinces, year = 1997:2015) |>
    mutate(across(where(is.numeric), ~ replace_na(.x, 0))) |>
    arrange(province, year)
  write_csv(annual, file.path(intermediate_dir, "historical_acled_province_year.csv"))

  # Each comparison uses 24 full months on each side, retaining whole years
  # of seasonal composition and leaving the uncertain intervention interval out.
  # Sange is aligned to documented operations in 2005 as a coverage screen.
  windows <- tibble(
    site = c("Kamanyola", "Bunyakiri", "Kavumu Airport", "Sange"),
    territory_id = c("CD6207", "CD6205", "CD6202", "CD6208"),
    locality = c("kamanyola", "bunyakiri", "kavumu", "sange"),
    first_omitted = as.Date(c("2005-03-01", "2004-01-01", "2002-10-01", "2005-01-01")),
    last_omitted = as.Date(c("2005-03-01", "2004-12-01", "2003-02-01", "2005-12-01"))
  ) |>
    crossing(period = c("Before", "After")) |>
    mutate(first_month = if_else(period == "Before", first_omitted %m-% months(24),
                                 last_omitted %m+% months(1)),
           last_month = first_month %m+% months(23))
  local_events <- windows |>
    inner_join(filter(events, assignable),
               join_by(territory_id, first_month <= month, last_month >= month),
               relationship = "one-to-many") |>
    mutate(named_exact = exact_location & coalesce(key_text(location) == locality, FALSE))
  counts <- local_events |>
    group_by(site, period) |>
    summarise(all_acled_records = n(), months_with_any_record = n_distinct(month),
              eligible_incidents = sum(eligible),
              months_with_incidents = n_distinct(month[eligible]),
              event_fatalities = sum(fatalities[eligible]),
              exact_place_incidents = sum(named_exact),
              secondary_date_precision_incidents = sum(targeted & geo_precision %in% c(1, 2) &
                                                        time_precision %in% 2),
              .groups = "drop")
  local_sources <- local_events |>
    filter(eligible, event_source) |>
    distinct(site, period, event_id, source) |>
    separate_longer_delim(source, delim = ";") |>
    mutate(source = trimws(source), source_key = key_text(source)) |>
    filter(nzchar(source_key)) |>
    distinct(site, period, event_id, source_key, .keep_all = TRUE)
  source_summary <- local_sources |>
    group_by(site, period, source_key) |>
    summarise(source = first(source), incidents_with_source = n(), .groups = "drop") |>
    group_by(site, period) |>
    arrange(desc(incidents_with_source), source_key, .by_group = TRUE) |>
    summarise(distinct_sources = n(), top_source = first(source),
              top_source_incidents = first(incidents_with_source), .groups = "drop")
  window_audit <- windows |>
    left_join(counts, by = c("site", "period"), relationship = "one-to-one") |>
    left_join(source_summary, by = c("site", "period"), relationship = "one-to-one") |>
    mutate(across(where(is.numeric), ~ replace_na(.x, 0))) |>
    select(-locality, -first_omitted, -last_omitted) |>
    arrange(site, first_month)
  write_csv(window_audit, file.path(intermediate_dir, "historical_acled_site_windows.csv"))
}
