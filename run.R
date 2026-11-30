# Run from the repository root with the dependencies restored and inputs staged.
if (length(commandArgs(trailingOnly = TRUE))) stop("Run Rscript run.R from the project root.")
if (!file.exists("R/prepare_sources.R")) stop("Set the working directory to the project root.")

# A local package directory can supplement the restored project library.
package_path <- Sys.getenv("SOUTH_KIVU_R_LIBRARY")
if (nzchar(package_path)) .libPaths(c(strsplit(package_path, .Platform$path.sep, fixed = TRUE)[[1]], .libPaths()))
if (requireNamespace("renv", quietly = TRUE)) .libPaths(c(renv::paths$library(project = getwd()), .libPaths()))

suppressPackageStartupMessages({
  library(dplyr)
  library(readr)
  library(tidyr)
  library(lubridate)
})

input_dir <- Sys.getenv("SOUTH_KIVU_INPUTS", "inputs")
result_dir <- Sys.getenv("SOUTH_KIVU_RESULTS", "results")
dir.create(result_dir, recursive = TRUE, showWarnings = FALSE)

message("1/3 Prepare and verify sources")
source("R/prepare_sources.R")
prepared <- prepare_sources(input_dir, result_dir)

message("2/3 Build South Kivu summaries and check the reference results")
source("R/analyse_handover.R")
analyse_handover(prepared, result_dir)
source("tests/check_rebuild.R", local = TRUE)

message("3/3 Render manuscript and technical appendix")
source("R/render_reports.R")
render_reports(result_dir)
message("Both reports are available in ", normalizePath(result_dir))
