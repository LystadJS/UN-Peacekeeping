render_reports <- function(result_dir) {
  quarto <- Sys.getenv("QUARTO_BIN", Sys.which("quarto"))
  if (!nzchar(quarto)) stop("Install Quarto or set QUARTO_BIN to its executable.")
  output <- normalizePath(result_dir, winslash = "/", mustWork = TRUE)
  project_dir <- getwd()
  reports <- c("manuscript.qmd", "appendix.qmd")

  # Isolate Quarto's render directory from the generated input tables.
  render_dir <- tempfile("south-kivu-render-", tmpdir = tempdir())
  dir.create(render_dir)
  on.exit({
    setwd(project_dir)
    unlink(render_dir, recursive = TRUE)
  }, add = TRUE)
  if (!all(file.copy(c(reports, "evidence"), render_dir, recursive = TRUE))) {
    stop("Could not stage the report sources for Quarto.")
  }

  Sys.setenv(SOUTH_KIVU_RESULTS = output,
             R_LIBS = paste(.libPaths(), collapse = .Platform$path.sep))
  setwd(render_dir)
  for (document in reports) {
    status <- system2(quarto, c("render", document), stdout = "", stderr = "")
    if (status != 0L) stop("Quarto failed to render ", document)
  }

  # Publish only after both renders succeed so the outputs share the same rebuild.
  expected <- c("manuscript.html", "appendix.html")
  if (!all(file.exists(expected)) || !all(file.copy(expected, output, overwrite = TRUE))) {
    stop("Could not save both rendered reports.")
  }
}
