from __future__ import annotations

import csv
import math
import os
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable

import matplotlib.pyplot as plt
import numpy as np


ROOT_DIR = Path(__file__).resolve().parent
RESULTS_DIR = ROOT_DIR / "results"
FIG_DIR = ROOT_DIR / "figures"
FIG_DIR.mkdir(exist_ok=True)

SCENARIOS = [
    ("baseline", "Sin manejo (baseline)", "#00BF63"),
    ("invasion", "Metapoblacion (7 grupos)", "#0072B2"),
    ("eutanasia80", "Pulso P1 (40+40)", "#E69F00"),
    ("extract30yr", "Extraccion (30/año)", "#D55E00"),
]

OBS_POINTS = [
    (1993, 4, "Fundadores"),
    (2020, 98, "Castelblanco 2021"),
    (2021, 181, "Censo 2021-22"),
]


@dataclass(frozen=True)
class Summary:
    mean: float
    sd: float
    q05: float
    q95: float


def _read_tsv(path: Path) -> list[dict[str, str]]:
    with path.open("r", encoding="utf-8", newline="") as f:
        return list(csv.DictReader(f, delimiter="\t"))


def _extract_replica_id(path: Path) -> int:
    m = re.search(r"_rep(\d+)\.tsv$", path.name)
    return int(m.group(1)) if m else -1


def _summarize(values: Iterable[float]) -> Summary:
    arr = np.array(list(values), dtype=float)
    if arr.size == 0:
        return Summary(mean=math.nan, sd=math.nan, q05=math.nan, q95=math.nan)
    mean = float(np.mean(arr))
    sd = float(np.std(arr, ddof=1)) if arr.size > 1 else 0.0
    q05, q95 = (float(np.quantile(arr, q)) for q in (0.05, 0.95))
    return Summary(mean=mean, sd=sd, q05=q05, q95=q95)


def _demography_dir() -> Path:
    # Optional override so we can generate Fig.1–Fig.4 from a given run without
    # overwriting results/.
    demo_dir = os.environ.get("DEMO_DIR")
    if demo_dir:
        p = Path(demo_dir).expanduser()
        if p.is_dir():
            return p

    demo_run_id = os.environ.get("DEMO_RUN_ID")
    if demo_run_id:
        name = demo_run_id.strip()
        if not name.startswith("results_run_"):
            name = f"results_run_{name}"
        p = ROOT_DIR / name
        if p.is_dir():
            return p

    return RESULTS_DIR


def load_demography() -> dict[str, dict[int, list[int]]]:
    data: dict[str, dict[int, list[int]]] = {}
    demo_dir = _demography_dir()
    for scn, _, _ in SCENARIOS:
        series: dict[int, list[int]] = {}
        for path in sorted(demo_dir.glob(f"{scn}_rep*.tsv"), key=_extract_replica_id):
            rows = _read_tsv(path)
            for row in rows:
                year = int(row["year"])
                if year < 1994 or year > 2070:
                    continue
                series.setdefault(year, []).append(int(row["N_total"]))
        if series:
            data[scn] = series
    if not data:
        raise RuntimeError(f"No se encontraron TSV demograficos en {demo_dir}.")
    return data


def plot_trayectorias(demo: dict[str, dict[int, list[int]]]) -> None:
    plt.figure(figsize=(7.6, 5.0))

    for scn, label, color in SCENARIOS:
        years = sorted(demo[scn].keys())
        summaries = [_summarize(demo[scn][y]) for y in years]
        means = [s.mean for s in summaries]
        q05 = [s.q05 for s in summaries]
        q95 = [s.q95 for s in summaries]

        plt.fill_between(years, q05, q95, color=color, alpha=0.15, linewidth=0)
        plt.plot(years, means, color=color, linewidth=1.5, label=label)

    for year, n, _ in OBS_POINTS:
        plt.scatter([year], [n], marker="D", s=40, color="#333333", zorder=5)

    plt.axvline(2026, color="gray", linestyle="--", linewidth=0.8)
    plt.title("Proyecciones poblacionales por escenario")
    plt.xlabel("Año")
    plt.ylabel("Poblacion total (N)")
    plt.legend(loc="lower center", bbox_to_anchor=(0.5, -0.25), ncol=2, frameon=False)
    plt.tight_layout()

    plt.savefig(FIG_DIR / "fig1_trayectorias.pdf")
    plt.close()


def plot_estructura_sexual() -> None:
    demo_dir = _demography_dir()
    baseline_files = sorted(demo_dir.glob("baseline_rep*.tsv"), key=_extract_replica_id)
    if not baseline_files:
        return

    males: dict[int, list[int]] = {}
    females: dict[int, list[int]] = {}
    for path in baseline_files:
        for row in _read_tsv(path):
            year = int(row["year"])
            if year < 1994 or year > 2070:
                continue
            males.setdefault(year, []).append(int(row["N_males"]))
            females.setdefault(year, []).append(int(row["N_females"]))

    years = sorted(males.keys())
    m_sum = [_summarize(males[y]) for y in years]
    f_sum = [_summarize(females[y]) for y in years]

    plt.figure(figsize=(7.0, 4.5))
    plt.fill_between(years, [s.q05 for s in m_sum], [s.q95 for s in m_sum], color="#E69F00", alpha=0.15, linewidth=0)
    plt.plot(years, [s.mean for s in m_sum], color="#E69F00", linewidth=1.5, label="Machos")
    plt.fill_between(years, [s.q05 for s in f_sum], [s.q95 for s in f_sum], color="#00BF63", alpha=0.15, linewidth=0)
    plt.plot(years, [s.mean for s in f_sum], color="#00BF63", linewidth=1.5, label="Hembras")

    plt.title("Estructura sexual - baseline")
    plt.xlabel("Año")
    plt.ylabel("Individuos")
    plt.legend(loc="lower center", bbox_to_anchor=(0.5, -0.25), ncol=2, frameon=False)
    plt.tight_layout()
    plt.savefig(FIG_DIR / "fig2_estructura_sexual.pdf")
    plt.close()


def plot_tasa_crecimiento(demo: dict[str, dict[int, list[int]]]) -> None:
    baseline = demo.get("baseline")
    if not baseline:
        return

    years = sorted(baseline.keys())
    means = np.array([_summarize(baseline[y]).mean for y in years], dtype=float)

    # r annual defined as log(N_t / N_{t-1})
    r = np.log(means[1:] / means[:-1])
    r_years = years[1:]

    plt.figure(figsize=(7.0, 4.5))
    plt.plot(r_years, r, color="#00BF63", linewidth=1.5)
    plt.axhline(0.115, color="#D55E00", linestyle="--", linewidth=1.0)
    plt.title("Tasa de crecimiento (baseline)")
    plt.xlabel("Año")
    plt.ylabel("r anual")
    plt.tight_layout()
    plt.savefig(FIG_DIR / "fig3_tasa_crecimiento.pdf")
    plt.close()


def plot_comparacion_escenarios(demo: dict[str, dict[int, list[int]]]) -> None:
    key_years = [2020, 2025, 2030, 2040, 2050, 2060, 2070]

    # build matrix: scenarios x years
    labels = [label for _, label, _ in SCENARIOS]
    colors = [color for _, _, color in SCENARIOS]
    x = np.arange(len(key_years))
    width = 0.18

    plt.figure(figsize=(7.8, 5.0))

    for i, (scn, label, color) in enumerate(SCENARIOS):
        means = []
        sds = []
        for y in key_years:
            s = _summarize(demo[scn].get(y, []))
            means.append(s.mean)
            sds.append(s.sd)
        offset = (i - 1.5) * width
        plt.bar(x + offset, means, width=width, color=color, label=label)
        ymin = [max(0.0, m - sd) for m, sd in zip(means, sds)]
        ymax = [m + sd for m, sd in zip(means, sds)]
        yerr_low = [m - lo for m, lo in zip(means, ymin)]
        yerr_high = [hi - m for hi, m in zip(ymax, means)]
        plt.errorbar(x + offset, means, yerr=[yerr_low, yerr_high], fmt="none", ecolor="black", elinewidth=0.8, capsize=2)

    plt.xticks(x, [str(y) for y in key_years])
    plt.title("Comparacion de escenarios")
    plt.xlabel("Año")
    plt.ylabel("Poblacion (media +/- DE)")
    plt.legend(loc="lower center", bbox_to_anchor=(0.5, -0.33), ncol=1, frameon=False)
    plt.tight_layout()
    plt.savefig(FIG_DIR / "fig4_comparacion_escenarios.pdf")
    plt.close()


def _find_latest_results_run(required: Path | None = None) -> Path | None:
    candidates = [p for p in ROOT_DIR.iterdir() if p.is_dir() and p.name.startswith("results_run_")]
    if not candidates:
        return None
    candidates.sort(key=lambda p: p.stat().st_mtime, reverse=True)
    if required is None:
        return candidates[0]
    for p in candidates:
        if (p / required).exists():
            return p
    return None


def plot_dfe_dinamica() -> None:
    run_dir = _find_latest_results_run(required=Path("dfe/run_summary_dfe.txt"))
    if run_dir is None:
        return
    dfe_dir = run_dir / "dfe"
    if not (dfe_dir / "run_summary_dfe.txt").exists():
        return

    def read_mode(pattern: str) -> dict[int, dict[str, list[float]]]:
        series: dict[int, dict[str, list[float]]] = {}
        for path in sorted(dfe_dir.glob(pattern), key=_extract_replica_id):
            for row in _read_tsv(path):
                year = int(row["year"])
                if year < 1994 or year > 2070:
                    continue
                series.setdefault(year, {}).setdefault("He", []).append(float(row["He"]))
                series.setdefault(year, {}).setdefault("load_mean", []).append(float(row["load_mean"]))
        return series

    modes = {
        "DFE": (read_mode("DFE_rep*.tsv"), "#D55E00"),
        "Neutral": (read_mode("NEUTRAL_rep*.tsv"), "#0072B2"),
    }
    if not modes["DFE"][0] or not modes["Neutral"][0]:
        return

    years = sorted(set(modes["DFE"][0].keys()) & set(modes["Neutral"][0].keys()))

    fig, (ax1, ax2) = plt.subplots(2, 1, figsize=(7.2, 8.0), sharex=True)

    for mode, (series, color) in modes.items():
        he_sum = [_summarize(series[y]["He"]) for y in years]
        load_sum = [_summarize(series[y]["load_mean"]) for y in years]

        ax1.fill_between(years, [s.q05 for s in he_sum], [s.q95 for s in he_sum], color=color, alpha=0.15, linewidth=0)
        ax1.plot(years, [s.mean for s in he_sum], color=color, linewidth=1.5, label=mode)

        ax2.fill_between(years, [s.q05 for s in load_sum], [s.q95 for s in load_sum], color=color, alpha=0.15, linewidth=0)
        ax2.plot(years, [s.mean for s in load_sum], color=color, linewidth=1.5, label=mode)

    ax1.set_title("Heterocigosidad esperada")
    ax1.set_ylabel("He")
    ax1.legend(loc="lower center", bbox_to_anchor=(0.5, -0.28), ncol=2, frameon=False)

    ax2.set_title("Carga genetica")
    ax2.set_xlabel("Año")
    ax2.set_ylabel("Carga genetica media")

    plt.tight_layout()
    plt.savefig(FIG_DIR / "fig5_dfe_dinamica.pdf")
    plt.close(fig)


def plot_sensibilidad_k() -> None:
    run_dir = _find_latest_results_run(required=Path("sens_k"))
    if run_dir is None:
        return
    sens_k_dir = run_dir / "sens_k"
    if not sens_k_dir.exists():
        return

    k_levels = [1000, 1500, 2000]
    series: dict[int, dict[int, list[int]]] = {K: {} for K in k_levels}
    for K in k_levels:
        for path in sorted(sens_k_dir.glob(f"K{K}_rep*.tsv"), key=_extract_replica_id):
            for row in _read_tsv(path):
                year = int(row["year"])
                if year < 1994 or year > 2070:
                    continue
                series[K].setdefault(year, []).append(int(row["N_total"]))

    plt.figure(figsize=(7.2, 4.8))
    colors = {1000: "#0072B2", 1500: "#00BF63", 2000: "#D55E00"}

    for K in k_levels:
        years = sorted(series[K].keys())
        sums = [_summarize(series[K][y]) for y in years]
        plt.fill_between(years, [s.q05 for s in sums], [s.q95 for s in sums], color=colors[K], alpha=0.15, linewidth=0)
        plt.plot(years, [s.mean for s in sums], color=colors[K], linewidth=1.5, label=f"K = {K}")

    plt.scatter([2021], [181], marker="D", s=40, color="#333333", zorder=5)
    plt.title("Sensibilidad de K (baseline)")
    plt.xlabel("Año")
    plt.ylabel("Poblacion total (N)")
    plt.legend(loc="lower center", bbox_to_anchor=(0.5, -0.28), ncol=3, frameon=False)
    plt.tight_layout()
    plt.savefig(FIG_DIR / "fig6_sensibilidad_K.pdf")
    plt.close()


def main() -> None:
    demo = load_demography()
    plot_trayectorias(demo)
    plot_estructura_sexual()
    plot_tasa_crecimiento(demo)
    plot_comparacion_escenarios(demo)
    plot_dfe_dinamica()
    plot_sensibilidad_k()


if __name__ == "__main__":
    main()
