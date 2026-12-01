# Run Rscript code/run.R from the extracted package root.
if (length(commandArgs(trailingOnly = TRUE)) || !file.exists("code/prepare_sources.R")) {
  stop("Run Rscript code/run.R from the package root.")
}

# Use the restored project library or an existing local library of pinned packages.
package_path <- Sys.getenv("SOUTH_KIVU_R_LIBRARY")
if (nzchar(package_path)) {
  .libPaths(c(strsplit(package_path, .Platform$path.sep, fixed = TRUE)[[1]], .libPaths()))
}
if (requireNamespace("renv", quietly = TRUE)) {
  .libPaths(c(renv::paths$library(project = getwd()), .libPaths()))
}

suppressPackageStartupMessages({
  library(dplyr)
  library(readr)
  library(tidyr)
  library(lubridate)
})

# Prefer the existing GitHub staging directory when it is in use.
default_inputs <- if (dir.exists("inputs")) "inputs" else "data/raw"
raw_dir <- Sys.getenv("SOUTH_KIVU_INPUTS", default_inputs)
Sys.setenv(SOUTH_KIVU_INPUTS = normalizePath(raw_dir, winslash = "/", mustWork = FALSE))
documentary_dir <- file.path("data", "raw", "documentary")
intermediate_dir <- file.path("data", "intermediate")
clean_dir <- file.path("data", "clean")
figure_dir <- "figures"
manuscript_dir <- "manuscript"
for (directory in c(intermediate_dir, clean_dir, figure_dir, manuscript_dir)) {
  dir.create(directory, recursive = TRUE, showWarnings = FALSE)
}

message("1/3 Prepare and verify sources")
source("code/prepare_sources.R")
prepared <- prepare_sources(raw_dir, documentary_dir, intermediate_dir)

message("2/3 Build province comparisons and South Kivu case summaries")
source("code/analyse_handover.R")
analyse_handover(prepared, documentary_dir, intermediate_dir, clean_dir)
source("code/check_rebuild.R", local = TRUE)
source("code/audit_handover_effect.R")
audit_handover_effect(raw_dir, clean_dir, intermediate_dir, prepared$acled_last_month)

# The separate historical export supports a baseline feasibility audit.
# The November 29 snapshot continues to supply the handover outcomes.
historical_available <- file.exists(file.path(raw_dir, "acled_historical.csv"))
if (historical_available) {
  message("Audit historical ACLED coverage and the 2015 overlap")
  source("code/audit_historical_baseline.R")
  audit_historical_baseline(raw_dir, intermediate_dir)
}
Sys.setenv(SOUTH_KIVU_HISTORICAL_AUDIT = if (historical_available) "true" else "false")
source("code/audit_permanent_bases.R")
audit_permanent_bases(raw_dir, intermediate_dir, prepared$acled_last_month, historical_available)

message("3/3 Fit the models, run reporting checks, and render both reports")
source("code/fit_course_models.R")
fit_course_models(intermediate_dir)
ged_path <- Sys.getenv("SOUTH_KIVU_GED", file.path(raw_dir, "ged261-csv.zip"))
ged_available <- file.exists(ged_path)
if (ged_available) source("code/compare_south_kivu_ucdp.R", local = new.env())
Sys.setenv(SOUTH_KIVU_GED_AUDIT = if (ged_available) "true" else "false")
source("code/check_acled_fatal_incidents.R", local = new.env())
python <- Sys.getenv("SOUTH_KIVU_PYTHON", unset = Sys.which("python"))
if (!nzchar(python)) python <- Sys.which("python3")
if (!nzchar(python)) stop("Install Python or set SOUTH_KIVU_PYTHON to its executable.")
model_commands <- list(
  "code/fit_south_kivu_multilevel.py",
  c("code/fit_south_kivu_multilevel.py", "--february-phase"),
  "code/check_south_kivu_high_months.py",
  c("code/fit_south_kivu_multilevel.py", "--collapse-bukavu-march")
)
for (command in model_commands) {
  if (system2(python, shQuote(command)) != 0L) {
    stop("South Kivu multilevel analysis failed: ", paste(command, collapse = " "))
  }
}
source("code/plot_monthly_outcomes.R")
figure_path <- plot_monthly_outcomes(clean_dir, figure_dir)
comparison_figure_path <- plot_province_comparison(clean_dir, figure_dir)
multilevel_figure_path <- plot_multilevel_changes(intermediate_dir, figure_dir)
source("code/plot_locality_deployment.R")
locality_figure_path <- plot_locality_deployment(documentary_dir, intermediate_dir, clean_dir, figure_dir)
source("code/render_reports.R")
render_reports(manuscript_dir, figure_path, locality_figure_path, comparison_figure_path,
               documentary_dir, intermediate_dir, clean_dir,
               multilevel_figure_path = multilevel_figure_path)
message("Both reports are available in ", normalizePath(manuscript_dir))

