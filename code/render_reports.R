render_reports <- function(manuscript_dir, figure_path, locality_figure_path, comparison_figure_path,
                           documentary_dir, intermediate_dir, clean_dir, multilevel_figure_path) {
  quarto <- Sys.getenv("QUARTO_BIN", Sys.which("quarto"))
  if (!nzchar(quarto)) stop("Install Quarto or set QUARTO_BIN to its executable.")
  output <- normalizePath(manuscript_dir, winslash = "/", mustWork = TRUE)
  project_dir <- getwd()
  reports <- c("manuscript.qmd", "appendix.qmd")

  # Isolate Quarto's temporary files and give the staged reports absolute input paths.
  render_dir <- tempfile("south-kivu-render-", tmpdir = tempdir())
  dir.create(render_dir)
  on.exit({
    setwd(project_dir)
    unlink(render_dir, recursive = TRUE)
  }, add = TRUE)
  staged_files <- c(file.path(manuscript_dir, reports), figure_path, locality_figure_path,
                   comparison_figure_path, multilevel_figure_path)
  if (!all(file.copy(staged_files, render_dir))) {
    stop("Could not stage the report sources and figures for Quarto.")
  }

  Sys.setenv(SOUTH_KIVU_CLEAN = normalizePath(clean_dir, winslash = "/", mustWork = TRUE),
             SOUTH_KIVU_INTERMEDIATE = normalizePath(intermediate_dir, winslash = "/", mustWork = TRUE),
             SOUTH_KIVU_DOCUMENTARY = normalizePath(documentary_dir, winslash = "/", mustWork = TRUE),
             SOUTH_KIVU_FIGURE = basename(figure_path),
             SOUTH_KIVU_LOCALITY_FIGURE = basename(locality_figure_path),
             ACLED_COMPARISON_FIGURE = basename(comparison_figure_path),
             SOUTH_KIVU_MULTILEVEL_FIGURE = basename(multilevel_figure_path),
             R_LIBS = paste(.libPaths(), collapse = .Platform$path.sep))
  setwd(render_dir)
  for (document in reports) {
    status <- system2(quarto, c("render", document), stdout = "", stderr = "")
    if (status != 0L) stop("Quarto failed to render ", document)
  }

  # Save only after both renders succeed so the reports describe the same rebuild.
  expected <- c("manuscript.html", "appendix.html")
  if (!all(file.exists(expected)) || !all(file.copy(expected, output, overwrite = TRUE))) {
    stop("Could not save both rendered reports.")
  }
}
