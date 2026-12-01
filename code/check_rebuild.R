# Validate the frozen November 29 ACLED build against independently reconciled outputs.
# Each expected total comes from the selected events in the prior event crosswalks.
outcomes <- c("incidents", "event_fatalities")

read_result <- function(filename, required_columns, directory = clean_dir) {
  path <- file.path(directory, filename)
  if (!file.exists(path)) stop("Missing rebuild output: ", path, call. = FALSE)
  result <- read.csv(path, na.strings = c("", "NA"), stringsAsFactors = FALSE)
  missing_columns <- setdiff(required_columns, names(result))
  if (length(missing_columns)) {
    stop(filename, " is missing: ", paste(missing_columns, collapse = ", "), call. = FALSE)
  }
  result
}

assert_equal <- function(actual, expected, check) {
  difference <- all.equal(actual, expected, tolerance = 1e-10)
  if (!isTRUE(difference)) stop(check, " — ", paste(difference, collapse = "; "), call. = FALSE)
}

assert_counts <- function(data, columns, expected, check) {
  assert_equal(unname(colSums(data[columns])), expected, check)
}

monthly <- read_result("south_kivu_monthly.csv", c("month", outcomes))
expected_months <- seq(as.Date("2021-01-01"), as.Date("2025-12-01"), by = "month")
assert_equal(sort(as.Date(monthly$month)), expected_months, "Province month grid")
unavailable_acled <- monthly$month > "2025-10-01"
assert_equal(colSums(is.na(monthly[outcomes])), setNames(c(2, 2), outcomes),
             "ACLED availability count")
assert_equal(all(is.na(monthly[unavailable_acled, outcomes])), TRUE,
             "November and December 2025 must remain unavailable in ACLED")

snapshot <- read_result("acled_snapshot_coverage.csv", c("exported_at", "last_complete_month", "export_rows"), intermediate_dir)
assert_equal(nrow(snapshot), 1L, "ACLED snapshot row count")
assert_equal(snapshot$exported_at, "2026-11-29", "Frozen ACLED export")
assert_equal(snapshot$last_complete_month, "2025-10-01", "Last complete ACLED month")
assert_equal(snapshot$export_rows, 35174, "Frozen ACLED row count")

# Six full territory months before and after each facility milestone.
# The expected dates and outcomes are deliberately independent of the analysis output.
expected_cases <- read.csv(text = paste(
  "case_id,territory_id,date,period,first_month,last_month,incidents,event_fatalities",
  "kamanyola,CD6207,2024-02-28,before,2023-08-01,2024-01-01,4,2",
  "kamanyola,CD6207,2024-02-28,after,2024-03-01,2024-08-01,0,0",
  "bunyakiri,CD6205,2024-04-19,before,2023-10-01,2024-03-01,6,5",
  "bunyakiri,CD6205,2024-04-19,after,2024-05-01,2024-10-01,19,38",
  "kavumu,CD6202,2024-04-25,before,2023-10-01,2024-03-01,2,2",
  "kavumu,CD6202,2024-04-25,after,2024-05-01,2024-10-01,3,3",
  "sange,CD6208,2024-05-25,before,2023-11-01,2024-04-01,12,9",
  "sange,CD6208,2024-05-25,after,2024-06-01,2024-11-01,5,4",
  sep = "\n"
))
case_keys <- c("case_id", "territory_id", "date", "period")
case_windows <- read_result("south_kivu_case_windows.csv", c(case_keys, "months", outcomes))
case_months <- read_result("south_kivu_case_months.csv", c(case_keys, "month", "relative_month", outcomes), intermediate_dir)
assert_equal(nrow(case_windows), 8L, "Facility case-period count")
assert_equal(nrow(case_months), 48L, "Facility case-month count")

for (row in seq_len(nrow(expected_cases))) {
  expected <- expected_cases[row, ]
  check <- paste(expected$case_id, expected$period)
  pick_case <- function(data) {
    data[data$case_id == expected$case_id & data$period == expected$period, ]
  }
  window <- pick_case(case_windows)
  detail <- pick_case(case_months)
  assert_equal(nrow(window), 1L, paste(check, "one case-period row"))
  assert_equal(nrow(detail), 6L, paste(check, "six case-month rows"))
  assert_equal(window$months, 6L, paste(check, "reported period length"))
  for (key in c("territory_id", "date")) {
    assert_equal(unique(window[[key]]), expected[[key]], paste(check, "window", key))
    assert_equal(unique(detail[[key]]), expected[[key]], paste(check, "detail", key))
  }
  dates <- seq(as.Date(expected$first_month), as.Date(expected$last_month), by = "month")
  offsets <- if (expected$period == "before") -6:-1 else 1:6
  assert_equal(sort(as.Date(detail$month)), dates, paste(check, "exact months"))
  assert_equal(sort(detail$relative_month), offsets, paste(check, "milestone exclusion"))
  assert_counts(window, outcomes, unlist(expected[outcomes], use.names = FALSE), paste(check, "published totals"))
  assert_counts(detail, outcomes, unlist(expected[outcomes], use.names = FALSE), paste(check, "monthly totals"))
}

# Check independently reconciled period totals against the monthly rows and
# against the reported per-month summaries. The three reference years repeat
# only the calendar months observed in the corresponding post period.
check_periods <- function(filename, columns, comparison_year, calendar_months, post_totals, reference_totals) {
  table <- read_result(filename, c("comparison_year", "period", "months", columns))
  rows <- table[table$comparison_year == comparison_year, ]
  assert_equal(nrow(table), 4L, paste(filename, "total rows"))
  assert_equal(nrow(rows), 2L, paste(filename, comparison_year, "comparison rows"))
  year_text <- substr(monthly$month, 1, 4)
  same_season <- as.integer(substr(monthly$month, 6, 7)) %in% calendar_months
  for (period_name in c("post", "season_matched_reference")) {
    is_post <- period_name == "post"
    years <- if (is_post) as.character(comparison_year) else as.character(2021:2023)
    count <- length(calendar_months) * length(years)
    totals <- if (is_post) post_totals else reference_totals
    summary <- rows[rows$period == period_name, ]
    check <- paste(filename, comparison_year, period_name)
    assert_equal(nrow(summary), 1L, paste(check, "unique period"))
    assert_equal(summary$months, count, paste(check, "month count"))
    assert_counts(monthly[same_season & year_text %in% years, ], columns, totals,
                  paste(check, "independent totals"))
    assert_equal(unlist(summary[columns], use.names = FALSE), totals / count,
                 paste(check, "reported monthly means"))
  }
}

check_periods("south_kivu_acled_period_comparison.csv", outcomes, 2024, 7:12, c(38, 45), c(416, 258))
check_periods("south_kivu_acled_period_comparison.csv", outcomes, 2025, 1:10, c(211, 416), c(784, 558))
# The matched 2024 reference contained 180 Tracker-only incidents.
sensitivity <- read_result("south_kivu_acled_period_comparison.csv",
                           c("comparison_year", "period", "total_incidents", "tracker_only_incidents",
                             "incidents_excluding_tracker_only"))
reference <- subset(sensitivity, comparison_year == 2024 & period == "season_matched_reference")
post <- subset(sensitivity, comparison_year == 2024 & period == "post")
assert_equal(reference$tracker_only_incidents, 180, "Tracker-only 2021–2023 seasonal baseline")
assert_equal(post$tracker_only_incidents, 0, "Tracker-only 2024 observations")
assert_equal(reference$incidents_excluding_tracker_only, 236 / 18, "Tracker-only sensitivity mean")

# Reconcile every provincial summary against its own monthly rows.
province_months <- read_result("province_monthly.csv", c("province", "month", outcomes, "tracker_only_incidents"))
province_periods <- read_result(
  "province_acled_period_comparison.csv",
  c("province", "comparison_year", "period", "months", outcomes, "total_incidents",
    "tracker_only_incidents", "incidents_excluding_tracker_only")
)
assert_equal(nrow(province_months), 180L, "Three full province month grids")
assert_equal(nrow(province_periods), 12L, "Three province comparison tables")
expected_incidents <- c("South Kivu" = 1209, "North Kivu" = 2928, "Ituri" = 2167)
event_flow <- read_result("event_flow.csv", c("decision", "events"), intermediate_dir)
assert_equal(event_flow$events[event_flow$decision == "included_provincial_only"], 1135,
             "North Kivu province-only Beni records")
north_2024 <- subset(province_periods, province == "North Kivu" &
                       comparison_year == 2024L & period == "post")
assert_equal(north_2024$total_incidents, 190, "North Kivu July-December 2024 incidents")

for (selected_province in study_provinces) {
  province <- province_months[province_months$province == selected_province, ]
  summaries <- province_periods[province_periods$province == selected_province, ]
  assert_equal(sort(as.Date(province$month)), expected_months, paste(selected_province, "month grid"))
  assert_equal(sum(province$incidents, na.rm = TRUE), unname(expected_incidents[selected_province]),
               paste(selected_province, "frozen incident count"))
  fields <- c(outcomes, "tracker_only_incidents")
  assert_equal(colSums(is.na(province[fields])), setNames(rep(2, length(fields)), fields),
               paste(selected_province, "incomplete-month count"))
  assert_equal(all(is.na(province[province$month > "2025-10-01", fields])), TRUE,
               paste(selected_province, "incomplete months are unavailable"))
  assert_equal(nrow(summaries), 4L, paste(selected_province, "comparison windows"))

  for (row in seq_len(nrow(summaries))) {
    window <- summaries[row, ]
    calendar_months <- if (window$comparison_year == 2024L) 7:12 else 1:10
    years <- if (window$period == "post") window$comparison_year else 2021:2023
    matching <- as.integer(substr(province$month, 1, 4)) %in% years &
      as.integer(substr(province$month, 6, 7)) %in% calendar_months
    comparison_rows <- province[matching, ]
    incidents <- sum(comparison_rows$incidents)
    tracker_only <- sum(comparison_rows$tracker_only_incidents)
    check <- paste(selected_province, window$comparison_year, window$period)
    assert_equal(window$months, nrow(comparison_rows), paste(check, "calendar window"))
    assert_equal(window$total_incidents, incidents, paste(check, "incident total"))
    assert_equal(window$tracker_only_incidents, tracker_only, paste(check, "Tracker-only records"))
    assert_equal(window$incidents, mean(comparison_rows$incidents), paste(check, "incident mean"))
    assert_equal(window$event_fatalities, mean(comparison_rows$event_fatalities),
                 paste(check, "fatality mean"))
    assert_equal(window$incidents_excluding_tracker_only,
                 (incidents - tracker_only) / nrow(comparison_rows), paste(check, "sensitivity mean"))
  }
}

cat("Validated 180 province-months, 12 seasonal summary rows, and 4 South Kivu facility cases.\n")
