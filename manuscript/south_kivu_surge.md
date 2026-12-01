# South Kivu conflict timeline and model checks

## Read the figures

- `figures/south_kivu_surge_timeline.png` shows monthly counts from January 2021 to October 2025. The top panel counts recorded civilian deaths in UCDP one-sided violence. The bottom panel counts qualifying UCDP state-based and non-state conflict events. These panels count different quantities and have different scales. Dots mark observed monthly counts, and shape-preserving interpolation draws the curves through them. A month without a qualifying record is plotted as zero.
- `figures/south_kivu_surge_model_checks.png` compares fitted March–October 2025 incident counts with the same calendar months in the reference period. Points are estimated medians and lines are approximate 90% model intervals.

## Documentary chronology

| Timing | Evidence | Role |
|---|---|---|
| June 30, 2024 | MONUSCO completed provincial withdrawal. [S/2024/689, paragraphs 61–66](https://digitallibrary.un.org/record/4062332/files/S_2024_689-EN.pdf) | Provincial time marker |
| August 4, 2024 | The Luanda ceasefire took effect. [S/2024/689, paragraphs 6–7](https://digitallibrary.un.org/record/4062332/files/S_2024_689-EN.pdf) | Concurrent de-escalation effort. Its local effect cannot be isolated here. |
| January 21 and February 14–16, 2025 | Rwanda-backed M23 took Minova, Kavumu Airport and Bukavu. The UN also documented clashes between retreating Congolese forces and the Wazalendo. [S/2025/202, paragraphs 3–6](https://digitallibrary.un.org/record/4080447/files/S_2025_202-EN.pdf) and [A/HRC/60/80, annex III](https://digitallibrary.un.org/record/4096918/files/A_HRC_60_80-EN.pdf) | Offensive window. The model assigns January and February separate phases. |
| June–July 2025 | UN investigators documented shelling during M23–Wazalendo clashes in Kabare in June and retaliatory M23 killings in Kabare and Walungu in June and July. [A/HRC/60/80, paragraphs 27–30](https://digitallibrary.un.org/record/4096918/files/A_HRC_60_80-EN.pdf) | Later violence had documented mechanisms after the initial offensive. |
| March 2025 assessment | IOM documented large movements linked to the offensive across North and South Kivu. [IOM DTM](https://dtm.iom.int/node/53286) | The underlying population changed. The monitoring rounds cannot supply monthly denominators for all nine areas. |
| Late 2023 into 2024 | Regular Kivu Security Tracker reporting ended in November 2023. The Protection Cluster expanded its own South Kivu monitoring in October 2024. [ACLED source update](https://acleddata.com/update-log/data-update-integration-data-kivu-security-tracker-acleds-democratic-republic-congo) and [Protection Cluster](https://globalprotectioncluster.org/sites/default/files/2024-12/points_saillants_situation_de_protection_en_rd_congo_sepoct_2024_fin.pdf) | Fit both ACLED source rules. The Cluster footprint cannot correct ACLED or UCDP reporting intensity. |

## What the model can account for

The exploratory multilevel negative-binomial model retains calendar-month effects, analysis periods, area intercepts, and area-by-period deviations. It uses the same 522 area-months and fits both ACLED source rules. The added predictors use the previous month’s locally recorded UCDP state-based and non-state conflict events and those in the remaining eight areas. Each predictor uses the natural log of the event count plus one and a zero-centered Gaussian prior with standard deviation 0.65. The UCDP events must be dated within one month, meet place-precision code 1 or 2, and fall within exactly one OCHA territory. The build checks the GED and OCHA input hashes. The reference sensitivity changes the comparison months to 2023, while the model still uses all 522 observations.

In the adjusted contrasts, predictions for an area and calendar month use the same historical previous-month conflict values for the follow-up and reference periods. Results are conditional on the specified model and reference values. Both fits reproduce the observed zero counts and maximum counts within their 90% predictive ranges, and residual lag-one correlation remains 0.06–0.10. These checks cannot establish whether the model accounts for changing conflict and reporting well enough to estimate a causal handover effect.

Capture dates establish when control of named places changed. They leave the reach and duration of control elsewhere in each area uncertain. Province-wide calendar changes overlap with withdrawal. Public monitoring and displacement measures lack comparable coverage for every area-month. Clashes and displacement could also be consequences of withdrawal, so a lagged conflict adjustment can remove part of the pathway under study. Neither fit provides a credible estimate of what would have happened if peacekeepers had stayed.

## Reproduce

From the frozen project root, after building `data/intermediate/south_kivu_territory_month.csv` and `data/clean/south_kivu_acled_ucdp_territory_month.csv`, run:

```sh
python code/check_south_kivu_surge.py
```

The supplement uses NumPy, SciPy, Matplotlib and Shapely. The original project supplies the frozen ACLED build and OCHA boundaries. The public [UCDP GED 26.1 archive](https://ucdp.uu.se/downloads/) belongs at `data/raw/ged261-csv.zip`, or set `SOUTH_KIVU_GED` to its path. The bundle contains code, derived counts, plots, diagnostics and model summaries.

