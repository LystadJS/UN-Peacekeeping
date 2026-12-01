plot_monthly_outcomes <- function(clean_dir, figure_dir) {
  series_labels <- c(incidents = "ACLED civilian-targeted incidents",
                     event_fatalities = "ACLED reported event fatalities")

  monthly <- read_csv(file.path(clean_dir, "south_kivu_monthly.csv"), show_col_types = FALSE)

  # Mark the 2024 transition and retain separate scales for incidents and fatalities.
  outcome_plot <- monthly |>
    pivot_longer(all_of(names(series_labels)), names_to = "series", values_to = "records") |>
    mutate(series = factor(series_labels[series], levels = unname(series_labels))) |>
    filter(!is.na(records)) |>
    ggplot2::ggplot(ggplot2::aes(month, records)) +
    ggplot2::annotate("rect", xmin = as.Date("2024-01-01"), xmax = as.Date("2024-07-01"),
                      ymin = -Inf, ymax = Inf, alpha = .14, fill = "#af7928") +
    ggplot2::geom_vline(xintercept = as.Date("2024-05-01"), linetype = "dotted", colour = "#785128") +
    ggplot2::geom_vline(xintercept = as.Date("2024-07-01"), linetype = "dashed", colour = "#785128") +
    ggplot2::geom_line(ggplot2::aes(colour = series), linewidth = .65) +
    ggplot2::scale_colour_manual(values = setNames(c("#000000", "#8D1732"), unname(series_labels)),
                                 guide = "none") +
    ggplot2::facet_wrap(ggplot2::vars(series), ncol = 2, scales = "free_y") +
    ggplot2::scale_x_date(limits = range(monthly$month), date_breaks = "1 year", date_labels = "%Y") +
    ggplot2::labs(x = NULL, y = "Recorded count") +
    ggplot2::theme_minimal(base_size = 11) +
    ggplot2::theme(panel.grid.minor = ggplot2::element_blank(),
                   strip.text = ggplot2::element_text(face = "bold"))

  # Embed the same file in the manuscript and keep a standalone copy.
  figure_path <- file.path(figure_dir, "south_kivu_monthly_outcomes.png")
  ggplot2::ggsave(figure_path, plot = outcome_plot, width = 9, height = 5, dpi = 300, bg = "white")
  figure_path
}

plot_province_comparison <- function(clean_dir, figure_dir) {
  series_labels <- c(incidents = "Civilian-targeted incidents",
                     event_fatalities = "Reported event fatalities")
  monthly <- read_csv(file.path(clean_dir, "province_monthly.csv"), show_col_types = FALSE)

  # Give each outcome a common count scale across the three provinces.
  outcome_plot <- monthly |>
    pivot_longer(all_of(names(series_labels)), names_to = "series", values_to = "records") |>
    mutate(series = factor(series_labels[series], levels = unname(series_labels)),
           province = factor(province, levels = study_provinces)) |>
    ggplot2::ggplot(ggplot2::aes(month, records, colour = series)) +
    ggplot2::geom_vline(xintercept = as.Date("2023-12-01"), linetype = "dotted", colour = "#787878") +
    ggplot2::geom_vline(xintercept = as.Date("2024-07-01"), linetype = "dashed", colour = "#787878") +
    ggplot2::geom_line(linewidth = .65, na.rm = TRUE) +
    ggplot2::scale_colour_manual(values = setNames(c("#000000", "#8D1732"), unname(series_labels)),
                                 guide = "none") +
    ggplot2::facet_grid(ggplot2::vars(series), ggplot2::vars(province), scales = "free_y") +
    ggplot2::scale_x_date(limits = range(monthly$month), date_breaks = "1 year", date_labels = "%Y") +
    ggplot2::labs(
      title = "Recorded civilian-targeted violence across the three study provinces",
      x = NULL, y = "Monthly recorded count",
      caption = paste("Dotted lines mark the end of routine Kivu Security Tracker coverage.",
                      "Dashed lines mark the first full month after the South Kivu withdrawal.",
                      "The last complete ACLED month is October 2025.", sep = "\n")
    ) +
    ggplot2::theme_minimal(base_size = 11) +
    ggplot2::theme(panel.grid.minor = ggplot2::element_blank(),
                   strip.text = ggplot2::element_text(face = "bold"),
                   panel.spacing.x = grid::unit(1, "lines"),
                   plot.title.position = "plot",
                   plot.caption.position = "plot",
                   plot.caption = ggplot2::element_text(hjust = 0))

  figure_path <- file.path(figure_dir, "province_monthly_comparison.png")
  ggplot2::ggsave(figure_path, plot = outcome_plot, width = 12, height = 6.5, dpi = 300, bg = "white")
  figure_path
}
plot_multilevel_changes <- function(intermediate_dir, figure_dir) {
  area_order <- c("Uvira", "Fizi", "Bukavu", "Kabare", "Kalehe",
                  "Walungu", "Shabunda", "Mwenga", "Idjwi")
  source_order <- c("All eligible incidents", "Exclude Tracker-only")
  period_order <- c("July-December 2024", "January-October 2025")
  background <- "#FCFAF7"
  data <- read_csv(file.path(intermediate_dir, "south_kivu_multilevel_changes.csv"),
                   show_col_types = FALSE) |>
    filter(area_phase_prior_sd == 0.8, area %in% area_order, period %in% period_order) |>
    mutate(source_series = factor(source_series, levels = source_order),
           period = factor(period, levels = period_order),
           position = match(area, rev(area_order)))
  stopifnot(nrow(data) == 36L, !anyNA(data[c("source_series", "period", "position")]),
            !anyDuplicated(data[c("source_series", "period", "area")]))

  figure <- ggplot2::ggplot(data) +
    ggplot2::geom_vline(xintercept = 0, colour = "#73676A", linewidth = .4) +
    ggplot2::geom_segment(ggplot2::aes(x = interval_low_90, xend = interval_high_90,
                                       y = position + .13, yend = position + .13,
                                       colour = source_series), linewidth = .75) +
    ggplot2::geom_point(ggplot2::aes(median_change_per_month, position + .13,
                                    colour = source_series), size = 2) +
    ggplot2::geom_point(ggplot2::aes(observed_change_per_month, position - .15),
                        shape = 21, fill = background, colour = "#4A4043", size = 2) +
    ggplot2::facet_grid(ggplot2::vars(source_series), ggplot2::vars(period)) +
    ggplot2::scale_y_continuous(breaks = seq_along(area_order), labels = rev(area_order),
                                expand = ggplot2::expansion(add = .5)) +
    ggplot2::scale_colour_manual(values = setNames(c("#722E39", "#17686A"), source_order),
                                 guide = "none") +
    ggplot2::labs(x = "Change in incidents per month", y = NULL,
                  caption = paste("Open circles show recorded changes.",
                                  "Filled circles and bars show fitted medians and 90% model intervals.")) +
    ggplot2::theme_minimal(base_size = 12) +
    ggplot2::theme(panel.grid.minor = ggplot2::element_blank(),
                   panel.grid.major.y = ggplot2::element_blank(),
                   panel.grid.major.x = ggplot2::element_line(colour = "#E2DAD9"),
                   panel.spacing = grid::unit(1, "lines"),
                   plot.background = ggplot2::element_rect(fill = background, colour = NA),
                   strip.text = ggplot2::element_text(face = "bold"),
                   plot.caption.position = "plot",
                   plot.caption = ggplot2::element_text(hjust = 0))

  path <- file.path(figure_dir, "south_kivu_multilevel_changes.png")
  ggplot2::ggsave(path, figure, width = 11.6, height = 7.7, dpi = 200, bg = background)
  path
}

