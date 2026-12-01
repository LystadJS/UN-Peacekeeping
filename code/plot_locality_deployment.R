plot_locality_deployment <- function(documentary_dir, intermediate_dir, clean_dir, figure_dir) {
  un_blue <- "#009EDB"
  incident_black <- "#000000"
  fatality_oxblood <- "#8D1732"

  # Join each named site to its existing OCHA territory and dated handover.
  territories <- read_csv(file.path(intermediate_dir, "south_kivu_territory_month.csv"),
                          show_col_types = FALSE)
  cases <- read_csv(file.path(clean_dir, "handover_register.csv"), show_col_types = FALSE) |>
    filter(case_id %in% case_ids, date_verified, milestone == "facility_transferred") |>
    arrange(match(case_id, case_ids)) |>
    transmute(case_id, territory_id, handover_date = date,
              locality = paste0(site, "\n", territory_name, " | ", format(date, "%d %b %Y")),
              locality = factor(locality, levels = locality))
  unique_key(cases, "case_id", "locality figure cases")
  if (!setequal(cases$case_id, case_ids)) stop("Missing a dated handover for the locality figure.")

  violence <- inner_join(territories, select(cases, territory_id, locality),
                         by = "territory_id", relationship = "many-to-one")
  coverage <- count(violence, locality)
  if (nrow(coverage) != nrow(cases) || any(coverage$n != n_distinct(territories$month))) {
    stop("The locality figure requires all study months for each territory.")
  }

  snapshots <- read_csv(file.path(documentary_dir, "deployment_map_observations.csv"),
                         col_types = cols(reference_month = col_date(), map_revision = col_character(),
                                          military_estimate = col_double(), .default = col_character()))
  unique_key(snapshots, c("case_id", "reference_month"), "deployment map snapshots")
  unique_key(distinct(snapshots, reference_month, map_revision), "reference_month", "deployment maps")
  if (!setequal(snapshots$case_id, cases$case_id) ||
      anyNA(snapshots[c("map_status", "military_estimate", "source_url")]) ||
      any(!snapshots$map_status %in% c("mapped_military", "no_mapped_military")) ||
      any((snapshots$map_status == "no_mapped_military") != (snapshots$military_estimate == 0)) ||
      any(snapshots$military_estimate < 0)) {
    stop("The deployment observations need valid, sourced map-status and size values.")
  }

  dates <- sort(unique(snapshots$reference_month))
  deployment <- snapshots |>
    inner_join(select(cases, case_id, territory_id, locality),
               by = c("case_id", "territory_id"), relationship = "many-to-one",
               unmatched = c("error", "drop")) |>
    arrange(locality, reference_month) |>
    mutate(map_order = match(reference_month, dates),
           # Break the blue line at a change in status or skipped map observation.
           gap = map_order - lag(map_order, default = first(map_order)) > 1L |
             as.integer(reference_month - lag(reference_month, default = first(reference_month))) > 155L,
           segment = cumsum(gap | map_status != lag(map_status, default = first(map_status))),
           .by = locality)

  # Draw raw violence counts on the left. The blue right axis reverses the
  # same linear conversion for every site.
  personnel_per_count_unit <- 20
  violence_labels <- c("Civilian-targeted incidents", "Reported event fatalities")
  deployment_label <- "MONUSCO deployment"
  series_order <- c(violence_labels, deployment_label)
  outcome_labels <- setNames(violence_labels, acled_outcomes)
  outcome_series <- violence |>
    select(month, locality, all_of(acled_outcomes)) |>
    pivot_longer(all_of(acled_outcomes), names_to = "outcome", values_to = "count") |>
    mutate(series = factor(outcome_labels[outcome], levels = series_order))
  deployment_series <- deployment |>
    mutate(plot_size = military_estimate / personnel_per_count_unit)


  study_dates <- range(violence$month)
  comparison_plot <- ggplot2::ggplot() +
    ggplot2::geom_vline(data = cases, ggplot2::aes(xintercept = handover_date),
                        colour = "#818181", linetype = "dotted", linewidth = .55) +
    ggplot2::geom_line(data = deployment_series,
                       ggplot2::aes(reference_month, plot_size, group = segment,
                                    colour = deployment_label, linetype = deployment_label),
                       linewidth = .75) +
    ggplot2::geom_line(data = outcome_series,
                       ggplot2::aes(month, count, colour = series, linetype = series),
                       linewidth = .65, na.rm = TRUE) +
    ggplot2::geom_point(data = deployment_series,
                        ggplot2::aes(reference_month, plot_size, shape = map_status),
                        colour = un_blue, fill = "white", size = 1.6, stroke = .65) +
    ggplot2::scale_colour_manual(
      name = NULL, breaks = series_order,
      values = setNames(c(incident_black, fatality_oxblood, un_blue), series_order)
    ) +
    ggplot2::scale_linetype_manual(
      name = NULL, breaks = series_order,
      values = setNames(c("solid", "longdash", "solid"), series_order)
    ) +
    ggplot2::scale_shape_manual(values = c(mapped_military = 16, no_mapped_military = 21),
                                guide = "none") +
    ggplot2::facet_wrap(ggplot2::vars(locality), ncol = 2) +
    ggplot2::scale_x_date(
      limits = study_dates, breaks = seq.Date(study_dates[1], study_dates[2], by = "year"),
      date_labels = "%Y", expand = ggplot2::expansion(mult = c(.02, .02))
    ) +
    ggplot2::scale_y_continuous(
      name = "Monthly recorded count", limits = c(0, NA),
      expand = ggplot2::expansion(mult = c(.06, .08)),
      sec.axis = ggplot2::sec_axis(~ . * personnel_per_count_unit, name = "Map-coded personnel")
    ) +
    ggplot2::labs(
      title = "ACLED recorded violence and MONUSCO deployments in South Kivu",
      subtitle = "Monthly violence in each territory and military deployment at its named facility",
      x = NULL,
      caption = paste(
        "Gray vertical lines mark handovers. Blue dots are reviewed maps. Open dots indicate no formed military post shown.",
        "October 2025 is the last complete ACLED month in the frozen export.",
        sep = "\n"
      )
    ) +
    ggplot2::theme_minimal(base_size = 11) +
    ggplot2::theme(
      panel.grid.minor = ggplot2::element_blank(),
      panel.spacing = grid::unit(1, "lines"),
      strip.placement = "outside",
      strip.text.x = ggplot2::element_text(face = "bold", lineheight = 1.12),
      plot.title = ggplot2::element_text(face = "bold"),
      plot.title.position = "plot",
      plot.caption.position = "plot",
      plot.caption = ggplot2::element_text(hjust = 0, lineheight = 1.12),
      legend.position = "top",
      legend.justification = "left",
      legend.key.width = grid::unit(1.8, "lines")
    )

  figure_path <- file.path(figure_dir, "south_kivu_locality_deployment_overlay.png")
  ggplot2::ggsave(figure_path,
                  plot = comparison_plot, width = 13, height = 7, dpi = 300, bg = "white")
  figure_path
}
