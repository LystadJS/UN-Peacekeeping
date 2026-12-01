# Count the subset of eligible ACLED civilian-targeting incidents with any
# reported fatality, including deaths of people whose civilian status is unknown.
# Run from the project root with the same R environment as code/run.R.
package_path <- Sys.getenv("SOUTH_KIVU_R_LIBRARY")
if (nzchar(package_path)) {
  .libPaths(c(strsplit(package_path, .Platform$path.sep, fixed = TRUE)[[1]], .libPaths()))
}
if (requireNamespace("renv", quietly = TRUE)) {
  .libPaths(c(renv::paths$library(project = getwd()), .libPaths()))
}
suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
  library(readr)
  library(lubridate)
})
source("code/prepare_sources.R")
source("code/analyse_handover.R")

prepared <- prepare_sources(Sys.getenv("SOUTH_KIVU_INPUTS", "data/raw"),
                            "data/raw/documentary", tempdir())
events <- prepared$acled |> filter(assigned_province == "South Kivu")
stopifnot(!anyNA(events$fatalities))
months <- study_months[study_months <= prepared$acled_last_month]

counts <- events |>
  filter(fatalities > 0) |>
  mutate(tracker_only = is_tracker_only(source)) |>
  summarise(incidents = n(), event_fatalities = sum(fatalities),
            tracker_only_incidents = sum(tracker_only), .by = c(territory_id, month))

areas <- prepared$territories |> filter(province == "South Kivu")
area_months <- crossing(territory_id = areas$territory_id, month = months) |>
  left_join(select(areas, territory_id, territory_name), by = "territory_id") |>
  left_join(counts, by = c("territory_id", "month")) |>
  mutate(across(c(incidents, event_fatalities, tracker_only_incidents), ~ coalesce(.x, 0))) |>
  rename(area = territory_name)
province_months <- area_months |>
  summarise(across(c(incidents, event_fatalities, tracker_only_incidents), sum), .by = month) |>
  mutate(area = "South Kivu")
stopifnot(sum(province_months$incidents) == sum(events$fatalities > 0))

comparison <- bind_rows(area_months, province_months) |>
  rename(province = area) |>
  seasonal_comparison() |>
  rename(area = province, fatal_incidents_per_month = incidents,
         total_fatal_incidents = total_incidents,
         tracker_only_fatal_incidents = tracker_only_incidents,
         fatal_incidents_per_month_excluding_tracker_only = incidents_excluding_tracker_only,
         associated_deaths_per_month = event_fatalities) |>
  arrange(area, comparison_year, period)
stopifnot(nrow(comparison) == 40L)
write_csv(comparison, "data/clean/south_kivu_acled_fatal_incident_comparison.csv")
