# Standalone supplement. From the project root, run Rscript code/compare_south_kivu_ucdp.R
# after the frozen ACLED build. Put UCDP GED 26.1 ged261-csv.zip in data/raw, or set
# SOUTH_KIVU_GED to its path. Public source: https://ucdp.uu.se/downloads/
package_path <- Sys.getenv("SOUTH_KIVU_R_LIBRARY")
if (nzchar(package_path)) .libPaths(c(strsplit(package_path, .Platform$path.sep, fixed = TRUE)[[1]], .libPaths()))
if (requireNamespace("renv", quietly = TRUE)) {
  .libPaths(c(renv::paths$library(project = getwd()), .libPaths()))
}
suppressPackageStartupMessages({
  library(dplyr)
  library(readr)
  library(tidyr)
  library(lubridate)
  library(ggplot2)
})
source("code/prepare_sources.R")

input_dir <- Sys.getenv("SOUTH_KIVU_INPUTS", "data/raw")
archive <- Sys.getenv("SOUTH_KIVU_GED", file.path(input_dir, "ged261-csv.zip"))
boundary_path <- file.path(input_dir, "ocha_adm2.geojson")
sha256 <- function(path) digest::digest(readBin(path, "raw", n = file.size(path)), algo = "sha256", serialize = FALSE)
stopifnot(sha256(archive) ==
            "8c941d84954e555ee2e54f40fa04d9203bf1e2f962203d0a9930966c4947c667",
          sha256(boundary_path) ==
            "a7069ec8f9a84957badb30c2b89a57a874dc5acd39d44e281b197e0a2256003c")

acled <- read_csv("data/intermediate/south_kivu_territory_month.csv", show_col_types = FALSE) |>
  filter(acled_available) |>
  transmute(territory_id, territory_name, month, acled_incidents = incidents,
            acled_excluding_tracker_only = incidents - tracker_only_incidents)
unique_key(acled, c("territory_id", "month"), "frozen ACLED panel")
months <- sort(unique(acled$month))
stopifnot(identical(months, seq(as.Date("2021-01-01"), as.Date("2025-10-01"), by = "month")),
          n_distinct(acled$territory_id) == 9L, nrow(acled) == 522L,
          !anyNA(acled), all(acled$acled_excluding_tracker_only >= 0))

# Reuse the earlier release's DRC/type-3, within-month date and place-precision rules,
# and the current project's native OCHA assignment. No fuzzy place-name matching.
load_ged <- function(path) {
  members <- unzip(path, list = TRUE)$Name
  member <- members[grepl("^[^/\\\\]+[.]csv$", members, ignore.case = TRUE)]
  if (length(member) != 1L) stop("Expected one top-level GED CSV in the frozen archive.")
  directory <- tempfile("south-kivu-ged-")
  dir.create(directory)
  on.exit(unlink(directory, recursive = TRUE))
  read_csv(unzip(path, files = member, exdir = directory), show_col_types = FALSE,
           col_select = all_of(c("id", "country", "type_of_violence", "date_start", "date_end",
                                 "where_prec", "latitude", "longitude", "deaths_civilians"))) |>
    filter(country == "DR Congo (Zaire)", type_of_violence == 3L) |>
    mutate(date_start = as.Date(date_start), date_end = as.Date(date_end),
           month = floor_date(date_start, "month")) |>
    filter(month %in% months, !is.na(date_end), date_end >= date_start,
           floor_date(date_end, "month") == month, where_prec %in% c(1L, 2L))
}

ged <- coordinate_match(load_ged(archive), read_territories(boundary_path)) |>
  filter(coordinate_matches == 1L, territory_id %in% acled$territory_id)
unique_key(ged, "id", "UCDP GED events")
stopifnot(!anyNA(ged$deaths_civilians), all(ged$deaths_civilians >= 0))
ged_months <- ged |>
  summarise(ucdp_events = n(), ucdp_civilian_deaths = sum(deaths_civilians),
            largest_event_civilian_deaths = max(deaths_civilians), .by = c(territory_id, month))
panel <- acled |>
  left_join(ged_months, by = c("territory_id", "month"), relationship = "one-to-one") |>
  mutate(across(c(ucdp_events, ucdp_civilian_deaths, largest_event_civilian_deaths),
                ~ replace_na(.x, 0))) |>
  arrange(territory_id, month)

series <- c("acled_incidents", "acled_excluding_tracker_only", "ucdp_events", "ucdp_civilian_deaths")
province <- panel |>
  summarise(across(all_of(series), sum),
            largest_event_civilian_deaths = max(largest_event_civilian_deaths), .by = month) |>
  mutate(territory_name = "South Kivu")
stopifnot(sum(panel$ucdp_events) == nrow(ged),
          sum(panel$ucdp_civilian_deaths) == sum(ged$deaths_civilians))

monthly <- bind_rows(select(panel, -territory_id), province)
compare_window <- function(first, last, omit_february = FALSE) {
  target <- seq(as.Date(first), as.Date(last), by = "month")
  if (omit_february) target <- target[month(target) != 2L]
  periods <- monthly |>
    mutate(period = case_when(month %in% target ~ "post",
                              year(month) %in% 2021:2023 & month(month) %in% month(target) ~ "reference")) |>
    filter(!is.na(period)) |>
    pivot_longer(all_of(series), names_to = "series", values_to = "value") |>
    summarise(months = n(), total = sum(value), per_month = mean(value),
              largest_death_count = max(largest_event_civilian_deaths),
              .by = c(territory_name, series, period)) |>
    pivot_wider(names_from = period, values_from = c(months, total, per_month, largest_death_count))
  stopifnot(all(periods$months_post == length(target)), all(periods$months_reference == 3L * length(target)))
  # Over all deletions of at most one GED event (either window), the smallest change
  # drops the largest post event, and the largest change drops the largest reference event.
  periods |>
    mutate(first_month = as.Date(first), last_month = as.Date(last), february_omitted = omit_february,
           change_per_month = per_month_post - per_month_reference,
           change_after_one_deletion_min = if_else(series == "ucdp_civilian_deaths",
             change_per_month - largest_death_count_post / months_post, NA_real_),
           change_after_one_deletion_max = if_else(series == "ucdp_civilian_deaths",
             change_per_month + largest_death_count_reference / months_reference, NA_real_)) |>
    select(first_month, last_month, february_omitted, territory_name, series, months_reference, total_reference,
           per_month_reference, months_post, total_post, per_month_post,
           change_per_month, change_after_one_deletion_min, change_after_one_deletion_max)
}
contrasts <- bind_rows(compare_window("2024-07-01", "2024-12-01"),
                       compare_window("2025-01-01", "2025-10-01"),
                       compare_window("2025-01-01", "2025-10-01", omit_february = TRUE)) |>
  arrange(first_month, february_omitted, desc(territory_name == "South Kivu"), territory_name, series)

plot_data <- province |>
  pivot_longer(all_of(series), names_to = "series", values_to = "value") |>
  mutate(panel = factor(case_when(startsWith(series, "acled") ~ "ACLED civilian-targeted incidents",
                                series == "ucdp_events" ~ "UCDP one-sided violence events",
                                TRUE ~ "UCDP civilian deaths in those events"),
                        levels = c("ACLED civilian-targeted incidents", "UCDP one-sided violence events",
                                   "UCDP civilian deaths in those events")),
         series = factor(series, levels = c("acled_incidents", "acled_excluding_tracker_only",
                                            "ucdp_events", "ucdp_civilian_deaths")))
colors <- c(acled_incidents = "#722E39", acled_excluding_tracker_only = "#17686A",
            ucdp_events = "#252525", ucdp_civilian_deaths = "#252525")
lines <- c(acled_incidents = "solid", acled_excluding_tracker_only = "longdash",
           ucdp_events = "solid", ucdp_civilian_deaths = "solid")
key <- c("acled_incidents", "acled_excluding_tracker_only")
labels <- c("All eligible ACLED records", "ACLED excluding Tracker-only records")
figure <- ggplot(plot_data, aes(month, value, group = series)) +
  annotate("rect", xmin = as.Date("2024-01-01"), xmax = as.Date("2024-07-01"),
           ymin = -Inf, ymax = Inf, fill = "#F2EAE1", alpha = .85) +
  geom_vline(xintercept = as.Date("2024-07-01"), linewidth = .45, colour = "#776656") +
  geom_line(aes(colour = series, linetype = series), linewidth = .8) +
  scale_colour_manual(values = colors, breaks = key, labels = labels, name = NULL) +
  scale_linetype_manual(values = lines, breaks = key, labels = labels, name = NULL) +
  scale_x_date(breaks = as.Date(c("2021-01-01", "2022-01-01", "2023-01-01", "2024-01-01",
                                 "2025-01-01", "2025-10-01")), date_labels = "%b %Y") +
  scale_y_continuous(limits = c(0, NA), expand = expansion(mult = c(.03, .10))) +
  facet_wrap(vars(panel), ncol = 1, scales = "free_y") +
  labs(title = "Recorded violence against civilians in South Kivu",
       subtitle = "Shading marks the January-June 2024 wind-down. July is the first full month after withdrawal.",
       x = NULL, y = "Count per month",
       caption = "Panels use separate count scales. ACLED and UCDP GED 26.1 events use the same OCHA boundaries.") +
  theme_minimal(base_size = 12) +
  theme(panel.grid.minor = element_blank(), panel.grid.major.x = element_blank(),
        strip.text = element_text(face = "bold", hjust = 0),
        legend.position = "top", legend.justification = "left", legend.key.width = grid::unit(1.2, "cm"),
        plot.title = element_text(face = "bold"), plot.caption = element_text(hjust = 0))

write_csv(panel, "data/clean/south_kivu_acled_ucdp_territory_month.csv")
write_csv(contrasts, "data/clean/south_kivu_acled_ucdp_seasonal_changes.csv", na = "")
ggsave("figures/south_kivu_acled_ucdp_monthly.png", figure, width = 10, height = 7.5, dpi = 300, bg = "white")
