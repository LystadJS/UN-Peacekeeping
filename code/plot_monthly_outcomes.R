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
