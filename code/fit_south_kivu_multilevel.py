"""Fit an exploratory hierarchical negative-binomial model to the frozen panel."""

import argparse
import csv
import os
import re
from datetime import date
from pathlib import Path

import matplotlib
import numpy as np
from scipy.optimize import minimize
from scipy.special import digamma, gammaln

matplotlib.use("Agg")
import matplotlib.pyplot as plt


ROOT = Path(__file__).resolve().parents[1]
PANEL = ROOT / "data/intermediate/south_kivu_territory_month.csv"
ACLED = Path(os.environ.get("SOUTH_KIVU_INPUTS", ROOT / "data/raw")) / "acled.csv"
RESULTS = ROOT / "data/intermediate/south_kivu_multilevel_changes.csv"
FEBRUARY_RESULTS = ROOT / "data/intermediate/south_kivu_multilevel_february_changes.csv"
EPISODE_RESULTS = ROOT / "data/intermediate/south_kivu_multilevel_bukavu_episode_changes.csv"
FIGURE = ROOT / "figures/south_kivu_multilevel_changes.png"
PHASES = (
    "2021", "2022", "January–November 2023", "December 2023",
    "January–June 2024", "July–December 2024", "January–October 2025",
)
WINDOWS = PHASES[4:]
SPLIT_2025_PHASES = ("January 2025", "February 2025", "March-October 2025")
SOURCES = ("All eligible incidents", "Exclude Tracker-only")
AREA_PHASE_SDS = (0.45, 0.8, 1.35)


def phase(day, split_february=False):
    if day.year <= 2022:
        return str(day.year)
    if day.year == 2023:
        return PHASES[2 if day.month < 12 else 3]
    if day.year == 2024:
        return PHASES[4 if day.month < 7 else 5]
    if split_february:
        return SPLIT_2025_PHASES[min(day.month, 3) - 1]
    return PHASES[6]


def read_panel(split_february=False):
    with PANEL.open(encoding="utf-8-sig", newline="") as handle:
        rows = [r for r in csv.DictReader(handle) if r["acled_available"] == "TRUE"]
    rows.sort(key=lambda r: (r["territory_id"], r["month"]))
    areas = np.array([r["territory_name"] for r in rows])
    dates = [date.fromisoformat(r["month"]) for r in rows]
    months = np.array([d.month for d in dates])
    years = np.array([d.year for d in dates])
    phases = np.array([phase(d, split_february) for d in dates])
    observed = np.array([int(r["incidents"]) for r in rows])
    filtered = observed - np.array([int(r["tracker_only_incidents"]) for r in rows])
    assert len(rows) == len(set(zip(areas, dates))) == 522
    assert len(set(areas)) == 9 and all(sum(areas == area) == 58 for area in set(areas))
    assert min(dates) == date(2021, 1, 1) and max(dates) == date(2025, 10, 1)
    assert np.all(filtered >= 0)
    return areas, months, years, phases, (observed, filtered)


def collapse_bukavu_episode(areas, months, years, counts):
    """Count the linked Election-Net records once in the Bukavu March sensitivity."""
    episode_days = {f"2025-03-{day}" for day in range(10, 15)}
    with ACLED.open(encoding="utf-8-sig", newline="") as handle:
        records = [
            row for row in csv.DictReader(handle)
            if row["event_date"] in episode_days and row["admin2"] == "Bukavu"
            and row["source"] == "Election-Net"
            and re.search(r"\b62\s+fatalities\b.*\b10\s+events\b", row["notes"], re.IGNORECASE)
        ]
    if len(records) != len(episode_days) or {row["event_date"] for row in records} != episode_days:
        raise ValueError("The five linked Bukavu records do not match the frozen source.")

    target = (areas == "Bukavu") & (months == 3) & (years == 2025)
    if target.sum() != 1 or any(count[target].item() != 17 for count in counts):
        raise ValueError("Expected 17 Bukavu incidents in March 2025 for both source series.")
    adjusted = tuple(count.copy() for count in counts)
    for count in adjusted:
        count[target] -= len(records) - 1
    return adjusted


def design(areas, months, phases, phase_levels, phase_sd):
    """Construct common time effects, area intercepts, and area-phase deviations."""
    columns = [np.ones(len(areas))]
    sds = [2.0]
    for p in phase_levels[1:]:
        columns.append(phases == p)
        sds.append(1.2)
    for month in range(2, 13):
        columns.append(months == month)
        sds.append(0.65)
    for area in sorted(set(areas)):
        columns.append(areas == area)
        sds.append(1.25)
    for p in phase_levels[4:]:
        for area in sorted(set(areas)):
            columns.append((areas == area) & (phases == p))
            sds.append(phase_sd)
    x = np.column_stack(columns)
    # The last parameter is log size, which sets extra-Poisson variation.
    prior_mean = np.zeros(x.shape[1] + 1)
    prior_mean[0] = np.log(1.5)
    prior_mean[-1] = np.log(2.0)
    return x, prior_mean, np.r_[sds, 1.25]


def fit(x, observed, prior_mean, prior_sd):
    """Fit the posterior mode and approximate coefficient uncertainty locally."""
    precision = 1 / prior_sd**2
    log_factorial = gammaln(observed + 1)

    def loss_and_gradient(params):
        eta = x @ params[:-1]
        log_size = params[-1]
        size = np.exp(log_size)
        log_total = np.logaddexp(log_size, eta)
        log_likelihood = (gammaln(observed + size) - gammaln(size) - log_factorial
                          + size * (log_size - log_total) + observed * (eta - log_total))
        grad_eta = observed - (observed + size) * np.exp(eta - log_total)
        grad_size = size * (digamma(observed + size) - digamma(size) + log_size + 1
                           - log_total - (observed + size) * np.exp(-log_total))
        delta = params - prior_mean
        loss = -log_likelihood.sum() + 0.5 * np.dot(delta * precision, delta)
        grad = -np.r_[x.T @ grad_eta, grad_size.sum()] + precision * delta
        return loss, grad

    result = minimize(loss_and_gradient, prior_mean, jac=True, method="L-BFGS-B",
                      bounds=[(None, None)] * x.shape[1] + [(-5, 7)],
                      options={"ftol": 1e-13, "gtol": 1e-6, "maxiter": 2500})
    mode = result.x
    grad_max = np.max(np.abs(loss_and_gradient(mode)[1]))
    if not result.success or grad_max > 0.002 or not -4.99 < mode[-1] < 6.99:
        raise RuntimeError(f"Fit did not converge cleanly: {result.message}, gradient {grad_max}")
    steps = np.eye(len(mode)) * 1e-4
    hessian = np.column_stack([
        (loss_and_gradient(mode + step)[1] - loss_and_gradient(mode - step)[1]) / 2e-4
        for step in steps
    ])
    hessian = (hessian + hessian.T) / 2
    np.linalg.cholesky(hessian)
    covariance = np.linalg.solve(hessian, np.eye(len(mode)))
    return mode, covariance


def summarize(areas, months, years, windows, observed, fitted, means, source, phase_sd):
    rows = []
    for post, time_window in windows:
        reference = (years <= 2023) & np.isin(months, months[time_window])
        for area in sorted(set(areas)) + ["South Kivu"]:
            members = areas == area if area != "South Kivu" else np.ones(len(areas), dtype=bool)
            before = members & reference
            after = members & time_window
            multiplier = len(set(areas)) if area == "South Kivu" else 1
            draws = multiplier * (means[:, after].mean(axis=1) - means[:, before].mean(axis=1))
            low, midpoint, high = np.quantile(draws, [0.05, 0.5, 0.95])
            rows.append({
                "source_series": source, "area_phase_prior_sd": phase_sd, "period": post, "area": area,
                "reference_area_months": int(before.sum()), "period_area_months": int(after.sum()),
                "observed_reference_per_month": multiplier * observed[before].mean(),
                "observed_period_per_month": multiplier * observed[after].mean(),
                "observed_change_per_month": multiplier * (observed[after].mean() - observed[before].mean()),
                "fitted_reference_per_month": multiplier * fitted[before].mean(),
                "fitted_period_per_month": multiplier * fitted[after].mean(),
                "fitted_change_per_month": multiplier * (fitted[after].mean() - fitted[before].mean()),
                "median_change_per_month": midpoint, "interval_low_90": low, "interval_high_90": high,
            })
    return rows


def diagnostics(areas, observed, mode, fitted, draws, means, rng):
    sizes = np.exp(draws[:, -1:])  # One negative-binomial size per draw.
    simulated = rng.negative_binomial(sizes, sizes / (sizes + means))
    residual = (observed - fitted) / np.sqrt(fitted + fitted**2 / np.exp(mode[-1]))
    adjacent = areas[1:] == areas[:-1]
    lag = np.corrcoef(residual[:-1][adjacent], residual[1:][adjacent])[0, 1]
    return {
        "size": round(np.exp(mode[-1]), 2),
        "residual_lag_one": round(lag, 2),
        "observed_zeros": int((observed == 0).sum()),
        "replicated_zeros_90": np.quantile((simulated == 0).sum(axis=1), [0.05, 0.95]).astype(int).tolist(),
        "observed_peak": int(observed.max()),
        "replicated_peak_90": np.quantile(simulated.max(axis=1), [0.05, 0.95]).astype(int).tolist(),
    }


def plot(rows):
    picked = [r for r in rows if r["area_phase_prior_sd"] == 0.8 and r["area"] != "South Kivu"]
    order = ["Uvira", "Fizi", "Bukavu", "Kabare", "Kalehe", "Walungu", "Shabunda", "Mwenga", "Idjwi"]
    figure, grid = plt.subplots(2, 2, figsize=(11.6, 7.7), sharex=True, sharey=True)
    figure.patch.set_facecolor("#FCFAF7")
    figure.subplots_adjust(left=0.13, right=0.96, bottom=0.14, top=0.81, wspace=0.18, hspace=0.27)
    for i, (source, color) in enumerate(zip(SOURCES, ("#722E39", "#17686A"))):
        for j, period in enumerate(WINDOWS[1:]):
            ax = grid[i, j]
            values = {r["area"]: r for r in picked if r["source_series"] == source and r["period"] == period}
            result = [values[a] for a in order]
            y = np.arange(len(order))
            low, center, high = ([r[column] for r in result] for column in
                                 ("interval_low_90", "median_change_per_month", "interval_high_90"))
            ax.set_facecolor("none")
            ax.set_axisbelow(True)
            ax.grid(axis="x", color="#E2DAD9", linewidth=0.8)
            ax.axvline(0, color="#73676A", linewidth=0.9)
            ax.hlines(y + 0.12, low, high, color=color, linewidth=2.2, zorder=2)
            ax.scatter(center, y + 0.12, s=28, color=color, zorder=3)
            ax.scatter([r["observed_change_per_month"] for r in result], y - 0.15,
                       s=27, edgecolor="#4A4043", facecolor="#FCFAF7", linewidth=0.9, zorder=3)
            ax.set_yticks(y, order)
            ax.tick_params(axis="both", length=0, labelsize=9)
            for spine in ax.spines.values():
                spine.set_visible(False)
            if i == 0:
                ax.set_title(period, fontsize=11, fontweight="bold", pad=12)
            if j == 0:
                ax.text(0, 1.03, source, transform=ax.transAxes, fontsize=9, color=color, va="bottom")
    grid[0, 0].set_ylim(len(order) - 0.45, -0.55)
    figure.text(0.055, 0.94, "Local changes in recorded civilian-targeted violence", fontsize=19,
                color="#261F23", fontweight="bold")
    figure.text(0.055, 0.893, "South Kivu areas compared with the same calendar months in 2021–2023",
                fontsize=10, color="#554E53")
    figure.text(0.55, 0.083, "Change in incidents per month", ha="center", fontsize=10)
    figure.text(0.055, 0.035, "Open circles show recorded changes. Filled circles and bars show fitted median changes and 90% model intervals.",
                fontsize=9, color="#554E53")
    figure.savefig(FIGURE, dpi=200, facecolor=figure.get_facecolor())
    plt.close(figure)


def main(split_february=False, collapse_march=False):
    split_february = split_february or collapse_march
    areas, months, years, phases, counts = read_panel(split_february)
    if collapse_march:
        counts = collapse_bukavu_episode(areas, months, years, counts)
    phase_levels = PHASES[:-1] + SPLIT_2025_PHASES if split_february else PHASES
    windows = [(name, phases == name) for name in phase_levels[4:]]
    if split_february:
        # Average the split predictions over the original ten-month window.
        windows.append((PHASES[-1], years == 2025))
    rng = np.random.default_rng(2717)
    rows = []
    for source, observed in zip(SOURCES, counts):
        for phase_sd in AREA_PHASE_SDS:
            x, mean, sd = design(areas, months, phases, phase_levels, phase_sd)
            mode, covariance = fit(x, observed, mean, sd)
            fitted = np.exp(x @ mode[:-1])
            draws = rng.multivariate_normal(mode, covariance, size=4000)
            means = np.exp(draws[:, :-1] @ x.T)
            rows.extend(summarize(areas, months, years, windows, observed, fitted, means, source, phase_sd))
            if phase_sd == 0.8:
                print(source, diagnostics(areas, observed, mode, fitted, draws, means, rng))
    expected_rows = len(SOURCES) * len(AREA_PHASE_SDS) * len(windows) * 10
    assert len(rows) == expected_rows and all(np.isfinite(r["interval_low_90"]) for r in rows)
    output = FEBRUARY_RESULTS if split_february else RESULTS
    if collapse_march:
        output = EPISODE_RESULTS
    with output.open("w", encoding="utf-8", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=list(rows[0]), lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)
    if not split_february:
        plot(rows)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--february-phase", action="store_true",
                        help="Fit January, February and March-October 2025 as separate phases.")
    parser.add_argument("--collapse-bukavu-march", action="store_true",
                        help="Fit separate 2025 phases and count Bukavu's linked March entries as one episode.")
    args = parser.parse_args()
    main(args.february_phase, args.collapse_bukavu_march)
