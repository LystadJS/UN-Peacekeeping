# Source definitions follow the original monthly study. Geography is assigned
# against the same three-province OCHA layer before restricting to South Kivu.
study_months <- seq(as.Date("2021-01-01"), as.Date("2025-12-01"), by = "month")

key_text <- function(value) {
  value <- stringi::stri_trans_general(as.character(value), "Latin-ASCII")
  trimws(gsub("[^a-z0-9]+", " ", tolower(value)))
}

province_name <- function(value) {
  case_when(
    key_text(value) == "ituri" ~ "Ituri",
    key_text(value) %in% c("nord kivu", "north kivu") ~ "North Kivu",
    key_text(value) %in% c("sud kivu", "south kivu") ~ "South Kivu"
  )
}

require_columns <- function(data, columns, label) {
  missing <- setdiff(columns, names(data))
  if (length(missing)) stop(label, " is missing ", paste(missing, collapse = ", "))
}

unique_key <- function(data, keys, label) {
  if (anyNA(data[keys]) || anyDuplicated(data[keys])) stop("Invalid key in ", label)
}

as_number <- function(value) suppressWarnings(as.numeric(as.character(value)))

read_territories <- function(path) {
  layer <- sf::st_read(path, quiet = TRUE)
  layer <- sf::st_transform(sf::st_make_valid(layer), 4326)
  require_columns(layer, c("adm2_name", "adm2_pcode", "adm1_name"), "OCHA boundaries")
  territories <- layer |>
    transmute(territory_id = adm2_pcode, territory_name = adm2_name,
              province = province_name(adm1_name)) |>
    filter(!is.na(province))
  unique_key(sf::st_drop_geometry(territories), "territory_id", "OCHA territories")
  territories
}

coordinate_match <- function(data, territories) {
  destination <- rep(NA_character_, nrow(data))
  matches <- integer(nrow(data))
  valid <- which(is.finite(data$longitude) & is.finite(data$latitude) &
                   abs(data$longitude) <= 180 & abs(data$latitude) <= 90)
  if (length(valid)) {
    points <- sf::st_as_sf(data[valid, ], coords = c("longitude", "latitude"), crs = 4326)
    candidates <- sf::st_intersects(points, territories, model = "closed")
    matches[valid] <- lengths(candidates)
    single <- lengths(candidates) == 1L
    destination[valid[single]] <- territories$territory_id[unlist(candidates[single])]
  }
  mutate(data, territory_id = destination, coordinate_matches = matches)
}

read_acled <- function(path, territories) {
  source <- read_csv(path, col_types = cols(.default = col_character()), show_col_types = FALSE)
  require_columns(source, c("event_id_cnty", "event_date", "country", "admin1", "admin2",
    "civilian_targeting", "fatalities", "longitude", "latitude", "geo_precision",
    "time_precision", "source"), "ACLED")
  events <- source |>
    filter(key_text(country) %in% c("democratic republic of congo", "democratic republic of the congo", "drc")) |>
    transmute(event_id = event_id_cnty,
              date = as.Date(parse_date_time(event_date, c("ymd", "dmy"), quiet = TRUE)),
              reported_province = province_name(admin1), reported_territory = admin2,
              longitude = as_number(longitude), latitude = as_number(latitude),
              geo_precision = as_number(geo_precision), time_precision = as_number(time_precision),
              targeted = key_text(civilian_targeting) %in% "civilian targeting",
              fatalities = as_number(fatalities), source)
  unique_key(events, "event_id", "ACLED")
  if (!nrow(events) || anyNA(events$date)) stop("ACLED contains invalid event dates.")
  labels <- sf::st_drop_geometry(territories) |>
    transmute(territory_id, assigned_province = province, assigned_territory = territory_name)
  normalize_territory <- function(value) trimws(sub(" (city|ville)$", "", key_text(value)))
  coordinate_match(events, territories) |>
    left_join(labels, by = "territory_id", relationship = "many-to-one") |>
    mutate(month = floor_date(date, "month"),
           geographic_conflict = (!is.na(reported_province) & assigned_province != reported_province) |
             (!is.na(reported_territory) & normalize_territory(reported_territory) != normalize_territory(assigned_territory)),
           decision = case_when(
             !month %in% study_months ~ "outside_study_period",
             coordinate_matches > 1L ~ "multiple_polygon_matches",
             is.na(territory_id) ~ "outside_study_or_unresolved",
             assigned_province != "South Kivu" ~ "outside_south_kivu",
             geographic_conflict %in% TRUE ~ "admin_coordinate_conflict",
             !geo_precision %in% c(1, 2) ~ "location_precision",
             !time_precision %in% 1 ~ "date_precision",
             !targeted ~ "outside_civilian_targeting",
             TRUE ~ "included"))
}

read_ucdp <- function(path, territories) {
  extract_dir <- tempfile("south_kivu_ged_")
  dir.create(extract_dir)
  on.exit(unlink(extract_dir, recursive = TRUE))
  entries <- unzip(path, list = TRUE)$Name
  csv <- entries[grepl("^[^/\\\\]+\\.csv$", entries, ignore.case = TRUE)]
  if (length(csv) != 1L) stop("Expected one GED CSV.")
  events <- read_csv(unzip(path, files = csv, exdir = extract_dir), show_col_types = FALSE,
                     col_select = all_of(c("id", "country", "type_of_violence", "date_start", "date_end",
                                         "where_prec", "latitude", "longitude", "deaths_civilians", "source_office"))) |>
    filter(country == "DR Congo (Zaire)", type_of_violence == 3L) |>
    mutate(date_start = as.Date(date_start), date_end = as.Date(date_end),
           month = floor_date(date_start, "month"))
  unique_key(events, "id", "GED")
  if (!nrow(events)) stop("No DRC one-sided violence in GED.")
  south_ids <- territories$territory_id[territories$province == "South Kivu"]
  coordinate_match(events, territories) |>
    mutate(decision = case_when(
      !month %in% study_months ~ "outside_study_period",
      is.na(territory_id) ~ "outside_study_or_unresolved",
      !territory_id %in% south_ids ~ "outside_south_kivu",
      !where_prec %in% c(1, 2) ~ "location_precision",
      is.na(date_end) | date_end < date_start | month != floor_date(date_end, "month") ~ "cross_month_or_invalid_date",
      TRUE ~ "included"))
}

prepare_sources <- function(input_dir, result_dir) {
  manifest <- read_csv("evidence/data_sources.csv", show_col_types = FALSE) |>
    mutate(path = file.path(input_dir, file_name))
  if (any(!file.exists(manifest$path))) {
    stop("Stage the required inputs: ", paste(manifest$path[!file.exists(manifest$path)], collapse = ", "))
  }
  manifest <- mutate(manifest, bytes = file.size(path), sha256 = vapply(path, function(file) {
    digest::digest(readBin(file, "raw", n = file.size(file)), algo = "sha256", serialize = FALSE)
  }, character(1)))
  if (any(!is.na(manifest$expected_sha256) & manifest$sha256 != manifest$expected_sha256)) {
    stop("Source checksum mismatch. Use the pinned inputs documented in the README.")
  }
  write_csv(select(manifest, -path), file.path(result_dir, "source_manifest.csv"))
  path <- setNames(manifest$path, manifest$source_id)
  territories <- read_territories(path[["ocha"]])
  acled <- read_acled(path[["acled"]], territories)
  ucdp <- read_ucdp(path[["ucdp"]], territories)

  receipt <- read_csv(path[["acled_receipt"]], col_types = cols(.default = col_character()))
  fields <- c("exported_at", "country", "start_date", "end_date", "event_types")
  require_columns(receipt, fields, "ACLED export receipt")
  if (nrow(receipt) != 1L || anyNA(receipt[fields]) || !identical(receipt$exported_at, "2026-11-29") ||
      !key_text(receipt$country) %in% c("democratic republic of congo", "democratic republic of the congo", "drc") ||
      !identical(receipt$start_date, "2015-01-01") || !identical(receipt$end_date, "2025-12-31") ||
      key_text(receipt$event_types) != "all") stop("Use the receipt for the pinned November 29 ACLED export.")
  last_event <- max(acled$date)
  # This particular licensed snapshot ends on November 29, 2025. The
  # requested export end date is December 31. Only full observed months enter.
  available_through <- if ("available_through" %in% names(receipt) &&
      !is.na(receipt$available_through)) as.Date(receipt$available_through) else last_event
  if (!identical(available_through, as.Date("2025-11-29")) || available_through < last_event) {
    stop("ACLED receipt disagrees with the pinned snapshot coverage.")
  }
  last_complete_month <- floor_date(available_through + 1, "month") %m-% months(1)
  acled <- mutate(acled, decision = if_else(decision == "included" & month > last_complete_month,
                                          "outside_complete_acled_months", decision))
  write_csv(tibble(exported_at = as.Date(receipt$exported_at), requested_end = as.Date(receipt$end_date),
                   last_event, available_through, last_complete_month, export_rows = nrow(acled)),
            file.path(result_dir, "acled_snapshot_coverage.csv"))
  write_csv(bind_rows(count(acled, decision, name = "events") |> mutate(system = "ACLED", .before = 1),
                     count(ucdp, decision, name = "events") |> mutate(system = "UCDP", .before = 1)),
            file.path(result_dir, "event_flow.csv"))
  capture.output(sessionInfo(), file = file.path(result_dir, "session_info.txt"))
  list(territories = filter(sf::st_drop_geometry(territories), province == "South Kivu"),
       acled = filter(acled, decision == "included"), ucdp = filter(ucdp, decision == "included"),
       acled_last_month = last_complete_month)
}
