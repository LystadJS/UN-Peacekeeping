"""Refit the split-2025 model after removing selected months across South Kivu."""

import csv
from calendar import month_abbr

import numpy as np

from fit_south_kivu_multilevel import (
    PHASES, ROOT, SOURCES, SPLIT_2025_PHASES, design, fit, read_panel, summarize,
)


AREAS = ("Bukavu", "Kabare")
PERIOD = SPLIT_2025_PHASES[-1]
PHASE_SD = 0.8
OUTPUT = ROOT / "data/intermediate/south_kivu_high_month_sensitivity.csv"


def omission_scenarios(areas, months, target, observed):
    target_months = sorted(set(months[target]))
    yield "All months", "", ()
    for month in target_months:
        yield "Omit one month", "", (month,)
    for area in AREAS:
        cells = target & (areas == area)
        ranked = sorted(zip(observed[cells], months[cells]), key=lambda pair: (-pair[0], pair[1]))
        for count in (2, 3):
            omitted = tuple(sorted(month for _, month in ranked[:count]))
            yield f"Omit {count} highest-count months", area, omitted


def main():
    areas, months, years, phases, counts = read_panel(split_february=True)
    target = phases == PERIOD
    assert np.array_equal(counts[0][target], counts[1][target])
    phase_levels = PHASES[:-1] + SPLIT_2025_PHASES
    rows = []

    for scenario, peak_area, omitted in omission_scenarios(areas, months, target, counts[0]):
        keep = ~(target & np.isin(months, omitted))
        a, m, y, p = (column[keep] for column in (areas, months, years, phases))
        post = p == PERIOD
        assert post.sum() == (8 - len(omitted)) * 9
        x, prior_mean, prior_sd = design(a, m, p, phase_levels, PHASE_SD)
        for source_index, (source, full_observed) in enumerate(zip(SOURCES, counts)):
            observed = full_observed[keep]
            mode, covariance = fit(x, observed, prior_mean, prior_sd)
            fitted = np.exp(x @ mode[:-1])
            rng = np.random.default_rng([2717, source_index])
            draws = rng.multivariate_normal(mode, covariance, size=6000)
            means = np.exp(draws[:, :-1] @ x.T)
            summary = summarize(a, m, y, [(PERIOD, post)], observed, fitted, means, source, PHASE_SD)
            for row in summary:
                area = row["area"]
                if area not in AREAS:
                    continue
                member = a == area
                retained_months = sorted(set(m[post]))
                above = sum(
                    observed[member & post & (m == month)].mean() >
                    observed[member & (y <= 2023) & (m == month)].mean()
                    for month in retained_months
                )
                assert row["reference_area_months"] == 3 * len(retained_months)
                rows.append({
                    "scenario": scenario,
                    "area_used_to_select_peak_months": peak_area,
                    "omitted_months_2025": ", ".join(month_abbr[month] for month in omitted),
                    "months_above_calendar_reference": int(above),
                    **row,
                })
    assert len(rows) == 52
    with OUTPUT.open("w", encoding="utf-8", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(rows[0]), lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)


if __name__ == "__main__":
    main()
