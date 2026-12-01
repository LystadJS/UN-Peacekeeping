# Recorded violence after MONUSCO’s withdrawal from South Kivu

This project for Marc Scott’s **Multilevel Models: Nested & Longitudinal Data** examines how recorded civilian-targeted violence changed across nine South Kivu areas around the 2024 handover. It estimates between-area variation and compares trajectories under two reporting rules. A reporting sensitivity analysis shows how large a change in detection would have to be to reverse each provincial comparison.

- [Manuscript source](manuscript/manuscript.qmd) and [technical appendix source](manuscript/appendix.qmd)
- [Public-evidence supplement](manuscript/public_evidence.md) and [documentary source register](data/raw/documentary/data_sources.csv)
- [Earlier analyses and releases](https://github.com/LystadJS/UN-Peacekeeping/tree/main/archive)

## Rebuild

Install R 4.5.3, Quarto, and Python 3 with NumPy and SciPy. Run `renv::restore()` from the project root to install the packages in `renv.lock`, including `lme4` and `sf`. The optional surge script also uses Matplotlib and Shapely.

Stage the following in `inputs/` or `data/raw/`. If `inputs/` exists, the build uses it by default. Set `SOUTH_KIVU_INPUTS` to select a different directory.

| File | Source |
| --- | --- |
| `acled.csv` | Authorized November 29, 2026 DRC export, all event types, requested January 2015–December 2025. October 2025 is the last complete month. [ACLED Data Export Tool](https://acleddata.com/conflict-data/data-export-tool) |
| `acled_receipt.csv` | Copy the [receipt template](data/raw/documentary/acled_receipt_template.csv) for the matching authorized export. |
| `ocha_adm2.geojson` | OCHA DRC COD ADM2 v01. Extract `cod_admin2.geojson` and rename it. [OCHA boundaries](https://data.humdata.org/dataset/cod-ab-cod) |
| `ged261-csv.zip` (optional) | UCDP GED 26.1. Staging this file enables the cross-source check in the manuscript. [UCDP downloads](https://ucdp.uu.se/downloads/) |
| `acled_historical.csv` (optional) | Authorized November 30, 2026 historical DRC export. Staging this file enables the coverage and overlap audit in the appendix. |

```sh
Rscript run.R
```

Both checkouts also accept `Rscript code/run.R`. The shared build verifies the input checksums, builds the panels and both source variants, runs the maximum-likelihood and regularized count models and their diagnostics, and renders **`manuscript/manuscript.html`** and **`manuscript/appendix.html`**. It writes tables to `data/clean/` and `data/intermediate/` and graphics to `figures/`. Set `QUARTO_BIN` or `SOUTH_KIVU_PYTHON` if the matching executable is outside the command search path. Set `SOUTH_KIVU_GED` to use an alternate GED archive path.

This public repository contains the analysis code, manuscript sources, and registers compiled from public documents. Licensed ACLED inputs and generated analytical tables and reports are kept local. [ACLED terms of use](https://acleddata.com/terms-use)

