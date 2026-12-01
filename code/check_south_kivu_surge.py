"""Visualize the South Kivu surge and test sensitivity to prior armed clashes."""
import csv
import hashlib
import io
import json
import os
import zipfile
from collections import Counter
from datetime import date
from pathlib import Path

import matplotlib
import numpy as np
from matplotlib.dates import DateFormatter, MonthLocator, date2num
from scipy.interpolate import PchipInterpolator
from shapely.geometry import Point, shape

import fit_south_kivu_multilevel as model

matplotlib.use("Agg")
import matplotlib.pyplot as plt

ROOT = model.ROOT
DATA = ROOT / "data"
WINDOW = "March-October 2025"
BATTLE = "Prior local and provincial clashes"
BASE = "Original split-period model"
RECENT = "Prior clashes, 2023 reference"
BURGUNDY = "#722E39"
TEAL = "#17686A"
PAPER = "#FCFAF7"


def checked(path, expected):
    with path.open("rb") as source:
        if hashlib.file_digest(source, "sha256").hexdigest() != expected:
            raise ValueError(f"Frozen input hash differs: {path}")
    return path


def clash_counts():
    """Count dated UCDP state-based and non-state events on OCHA territory polygons."""
    raw = Path(os.environ.get("SOUTH_KIVU_INPUTS", DATA / "raw"))
    ged = checked(Path(os.environ.get("SOUTH_KIVU_GED", raw / "ged261-csv.zip")),
                  "8c941d84954e555ee2e54f40fa04d9203bf1e2f962203d0a9930966c4947c667")
    boundaries = checked(raw / "ocha_adm2.geojson",
                         "a7069ec8f9a84957badb30c2b89a57a874dc5acd39d44e281b197e0a2256003c")
    with model.PANEL.open(encoding="utf-8-sig") as source:
        names = {r["territory_id"]: r["territory_name"] for r in csv.DictReader(source)}
    all_polygons = [(f["properties"]["adm2_pcode"], shape(f["geometry"]))
                    for f in json.loads(boundaries.read_text(encoding="utf-8"))["features"]]
    assert len(names) == 9 and set(names) <= {k for k, _ in all_polygons}
    counts, ids = Counter(), set()
    def bbox_intersects(a, b):
        return a[0] <= b[2] and a[2] >= b[0] and a[1] <= b[3] and a[3] >= b[1]

    focus_bounds = [p.bounds for k, p in all_polygons if k in names]
    candidates = [(k, p, p.bounds) for k, p in all_polygons
                  if any(bbox_intersects(p.bounds, b) for b in focus_bounds)]
    with zipfile.ZipFile(ged) as archive:
        member, = (n for n in archive.namelist() if "/" not in n and n.lower().endswith(".csv"))
        with io.TextIOWrapper(archive.open(member), encoding="utf-8-sig") as source:
            for r in csv.DictReader(source):
                day, end = r["date_start"][:10], r["date_end"][:10]
                if (r["country"] != "DR Congo (Zaire)" or r["type_of_violence"] not in {"1", "2"}
                        or r["where_prec"] not in {"1", "2"} or not "2020-12" <= day[:7] <= "2025-10"
                        or day[:7] != end[:7] or day > end):
                    continue
                lon, lat = float(r["longitude"]), float(r["latitude"])
                point = Point(lon, lat)
                matches = [k for k, p, (x0, y0, x1, y1) in candidates
                           if x0 <= lon <= x1 and y0 <= lat <= y1 and p.intersects(point)]
                if len(matches) == 1 and matches[0] in names:
                    assert r["id"] not in ids
                    ids.add(r["id"])
                    counts[names[matches[0]], day[:7]] += 1
    return counts


def fit_models(clashes):
    areas, months, years, phases, counts = model.read_panel(split_february=True)
    dates = [date(int(y), int(m), 1) for y, m in zip(years, months)]
    keys = [f"{y if m > 1 else y-1:04}-{m-1 if m > 1 else 12:02}" for y, m in zip(years, months)]
    local = np.array([clashes[a, month] for a, month in zip(areas, keys)])
    other = np.array([sum(clashes[b, m] for b in set(areas) if b != a) for a, m in zip(areas, keys)])
    x, mean, sd = model.design(areas, months, phases, model.PHASES[:-1] + model.SPLIT_2025_PHASES, .8)
    windows = [(w, phases == w) for w in (model.PHASES[5], WINDOW)]
    assert [int(mask.sum()) for _, mask in windows] == [54, 72]
    rows, reports = [], []
    for source, observed in zip(model.SOURCES, counts):
        for adjusted in (False, True):
            basis = np.column_stack([x, np.log1p(local), np.log1p(other)]) if adjusted else x
            prior = np.r_[mean[:-1], 0., 0., mean[-1]] if adjusted else mean
            spread = np.r_[sd[:-1], .65, .65, sd[-1]] if adjusted else sd
            mode, cov = model.fit(basis, observed, prior, spread)
            rng = np.random.default_rng(51727)
            draws = rng.multivariate_normal(mode, cov, 6000)
            diag = model.diagnostics(areas, observed, mode, np.exp(basis @ mode[:-1]), draws,
                                     np.exp(draws[:, :-1] @ basis.T), rng)
            reports.append(dict(source=source, conflicts_in_model=adjusted, **diag))
            for short in ((False, True) if adjusted else (False,)):
                # Hold recorded prior conflict at each area's same-month reference mean
                # on the log scale on both sides of each contrast.
                ref = (years == 2023) if short else (years <= 2023)
                prediction = basis.copy()
                if adjusted:
                    for area in set(areas):
                        for month in range(1, 13):
                            same = (areas == area) & (months == month)
                            prediction[same, -2:] = basis[same & ref, -2:].mean(axis=0)
                means = np.exp(draws[:, :-1] @ prediction.T)
                spec = RECENT if short else (BATTLE if adjusted else BASE)
                for period, post in windows:
                    before = ref & np.isin(months, months[post])
                    for name in sorted(set(areas)) + ["South Kivu"]:
                        eligible = np.ones(len(areas), dtype=bool) if name == "South Kivu" else areas == name
                        mult = 9 if name == "South Kivu" else 1
                        contrast = mult * (means[:, post & eligible].mean(axis=1)
                                           - means[:, before & eligible].mean(axis=1))
                        lo, center, hi = np.quantile(contrast, [.05, .50, .95])
                        rows.append(dict(source=source, period=period, area=name, specification=spec,
                                         low_90=lo, median=center, high_90=hi))
    exposure = [dict(area=a, month=d, local_previous_month=l, rest_of_province_previous_month=o)
                for a, d, l, o in zip(areas, dates, local, other)]
    assert len(rows) == 120 and len(exposure) == 522
    assert all(np.isfinite(r["low_90"]) and r["low_90"] <= r["median"] <= r["high_90"] for r in rows)
    return rows, exposure, reports


def write_csv(path, rows):
    with path.open("w", encoding="utf-8", newline="") as output:
        writer = csv.DictWriter(output, rows[0].keys(), lineterminator="\n")
        writer.writeheader()
        writer.writerows(rows)


def violence_figure(clashes):
    with (DATA / "clean/south_kivu_acled_ucdp_territory_month.csv").open(encoding="utf-8-sig") as source:
        rows = list(csv.DictReader(source))
    dates = sorted({date.fromisoformat(r["month"]) for r in rows})
    assert len(dates) == 58 and dates[0] == date(2021, 1, 1) and dates[-1] == date(2025, 10, 1)
    deaths = Counter()
    for row in rows:
        deaths[date.fromisoformat(row["month"])] += int(row["ucdp_civilian_deaths"])
    battle = Counter()
    for (_, month), count in clashes.items():
        battle[date.fromisoformat(month + "-01")] += count
    fig, axes = plt.subplots(2, 1, figsize=(11.6, 7.3), sharex=True, facecolor=PAPER)
    fig.subplots_adjust(left=.105, right=.96, top=.77, bottom=.22, hspace=.39)
    x = date2num(dates)
    curve_x = np.sort(np.r_[np.linspace(x[0], x[-1], 1600), x])
    for ax, values, color, label in zip(axes, (deaths, battle), (BURGUNDY, TEAL),
                                        ("Recorded civilian deaths", "Recorded armed-clash events")):
        counts = np.array([values[d] for d in dates])
        interpolate = PchipInterpolator(x, counts)
        curve = np.maximum(interpolate(curve_x), 0)
        assert np.allclose(interpolate(x), counts) and curve.max() <= counts.max() + 1e-8
        ax.fill_between(curve_x, curve, color=color, alpha=.22, zorder=2)
        ax.plot(curve_x, curve, color=color, linewidth=1.85, zorder=3)
        ax.scatter(x, counts, s=9, color=color, zorder=4)
        ax.set_ylim(0, counts.max() * 1.13)
        ax.set_title(label, loc="left", fontweight="bold")
        ax.set_facecolor(PAPER)
        ax.spines[["top", "right", "left"]].set_visible(False)
        ax.grid(axis="y", alpha=.25, zorder=0)
        ax.tick_params(length=0)
        for d, ls in [(date(2024, 6, 30), "-"), (date(2024, 8, 4), "--")]:
            ax.axvline(d, ls=ls, lw=1, color="#756B68", zorder=3)
        ax.axvspan(date(2025, 1, 21), date(2025, 3, 1), color="#ECD6A9", alpha=.6, zorder=0)
    axes[0].annotate(f"{deaths[date(2025, 2, 1)]} in February", (date(2025, 2, 1), deaths[date(2025, 2, 1)]),
                     xytext=(15, -8), textcoords="offset points", color=BURGUNDY)
    for low, high, selected in [
        (date(2024, 7, 1), date(2024, 12, 20), range(7, 13)),
        (date(2025, 1, 1), date(2025, 10, 20), range(1, 11)),
    ]:
        reference = np.mean([deaths[date(y, m, 1)] for y in range(2021, 2024) for m in selected])
        axes[0].hlines(reference, low, high, color="#30272A", ls=":", lw=1.35, zorder=4)
    axes[1].xaxis.set_major_locator(MonthLocator(bymonth=(1, 7)))
    axes[1].xaxis.set_major_formatter(DateFormatter("%b %Y"))
    axes[1].set_xlim(date(2020, 12, 24), date(2025, 10, 22))
    fig.text(.105, .92, "South Kivu’s deadliest month coincided with the offensive", fontsize=20, weight="bold")
    fig.text(.105, .864, "January 2021 to October 2025   |   Provincial monthly counts from UCDP GED 26.1",
             fontsize=11)
    fig.text(.105, .158, "Dots mark monthly counts. Smooth curves connect them.",
             fontsize=10)
    fig.text(.105, .122, "Solid vertical line  30 Jun 2024 withdrawal completed     Dashed line  4 Aug 2024 ceasefire began",
             fontsize=10)
    fig.text(.105, .088, "Shading  M23 took Minova on 21 Jan, Kavumu Airport on 14 Feb, and Bukavu on 16 Feb 2025.",
             fontsize=10)
    fig.text(.105, .050, "Dotted horizontal lines  Civilian-death averages for the same months in 2021–2023.",
             fontsize=10)
    fig.savefig(ROOT / "figures/south_kivu_surge_timeline.png", dpi=180)
    plt.close(fig)


def sensitivity_figure(rows):
    fig, axes = plt.subplots(1, 2, figsize=(12.1, 5.7), sharey=True, facecolor=PAPER)
    fig.subplots_adjust(left=.31, right=.965, top=.73, bottom=.25, wspace=.22)
    specs = (BASE, BATTLE, RECENT)
    for ax, area in zip(axes, ("Kabare", "Bukavu")):
        for index, (source, color) in enumerate(zip(model.SOURCES, (BURGUNDY, TEAL))):
            for i, spec in enumerate(specs):
                r, = (r for r in rows if (r["area"], r["period"], r["source"], r["specification"])
                      == (area, WINDOW, source, spec))
                y = i + (-.125 if index == 0 else .125)
                ax.hlines(y, r["low_90"], r["high_90"], color=color, lw=2)
                ax.scatter(r["median"], y, color=color, zorder=2, label=source if i == 0 else None)
        ax.set_title(area, fontsize=14, fontweight="bold")
        ax.set_facecolor(PAPER)
        ax.axvline(0, color="#756B68", lw=1)
        ax.grid(axis="x", alpha=.25)
        ax.set_yticks(range(3), ["Seasonal model", "+ Previous-month clashes", "+ Use 2023 as reference"])
        ax.spines[["top", "right", "left"]].set_visible(False)
        ax.tick_params(length=0, pad=8)
        ax.set_xlim(-1, 11)
    axes[0].invert_yaxis()
    h, labels = axes[0].get_legend_handles_labels()
    fig.legend(h, labels, loc="lower center", bbox_to_anchor=(.57, .035), ncol=2, frameon=False)
    fig.text(.055, .91, "Did the local increases survive the conflict adjustment?", fontsize=20, weight="bold")
    fig.text(.055, .85, "March–October 2025 versus the same months in the reference years", fontsize=11)
    fig.text(.63, .155, "Fitted change in reported incidents per month  |  90% model intervals",
             ha="center", fontsize=10)
    fig.savefig(ROOT / "figures/south_kivu_surge_model_checks.png", dpi=180)
    plt.close(fig)


if __name__ == "__main__":
    clashes = clash_counts()
    rows, exposure, reports = fit_models(clashes)
    write_csv(DATA / "intermediate/south_kivu_surge_model_checks.csv", rows)
    write_csv(DATA / "intermediate/south_kivu_lagged_clashes.csv", exposure)
    summary = json.dumps({"clashes": sum(clashes.values()), "model_diagnostics": reports}, indent=2)
    (DATA / "intermediate/south_kivu_surge_diagnostics.json").write_text(summary + "\n", encoding="utf-8")
    print(summary)
    violence_figure(clashes)
    sensitivity_figure(rows)

