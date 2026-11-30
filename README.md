# The 2024 MONUSCO handover in South Kivu

This study documents the protection arrangements reported during MONUSCO’s withdrawal from South Kivu and compares recorded violence around the transition. It covers the province and four facility cases in Walungu, Kalehe, Kabare, and Uvira.

## Rebuild

Use R 4.5.3 and Quarto. Run `renv::restore()` from this directory to install the locked R dependencies. Stage these four files in `inputs/`.

| File | Source |
|---|---|
| `acled.csv` | Authorized November 29, 2026 DRC export with all event types and requested dates January 2015–December 2025. The frozen export ends on November 29, 2025. [ACLED Data Export Tool](https://acleddata.com/conflict-data/data-export-tool) |
| `acled_receipt.csv` | Copy [the receipt template](evidence/acled_receipt_template.csv) for the matching authorized export. |
| `ged261-csv.zip` | UCDP Georeferenced Event Dataset 26.1 CSV ZIP. [UCDP downloads](https://ucdp.uu.se/downloads/) |
| `ocha_adm2.geojson` | OCHA DRC COD ADM2 v01. Extract `cod_admin2.geojson` from the COD GeoJSON archive and save it under this name. [OCHA boundaries](https://data.humdata.org/dataset/cod-ab-cod) |

The [source manifest](evidence/data_sources.csv) pins the data checksums. With inputs staged, run:

```sh
Rscript run.R
```

The command prepares the sources, builds and checks the comparisons, and renders **`results/manuscript.html`** and **`results/appendix.html`**. It also saves the tables and source manifest used by the reports. Set `SOUTH_KIVU_INPUTS` or `SOUTH_KIVU_RESULTS` for other local directories, or `QUARTO_BIN` when Quarto is outside the command search path. Raw data and generated results stay in ignored directories. Check source terms before sharing derived tables or reports.

## Materials

- [Manuscript source](manuscript.qmd)
- [Technical appendix source](appendix.qmd)
- [Milestone register](evidence/milestones.csv) and [public evidence register](evidence/public_records.csv)
- [Historical analyses and releases](archive/README.md)
