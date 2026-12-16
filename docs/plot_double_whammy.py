"""P-h diagram of a mild vs hot hour at matched evaporating pressure.

Input : hourly_ph.csv (export of int_telemetry_derived, compressor-running rows, hourly means)
Output: dashboard/static/double_whammy.png
Run from the repo root: python docs/plot_double_whammy.py
"""
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import pandas as pd

CSV = "hourly_ph.csv"
OUT = "dashboard/static/double_whammy.png"
OUT_DARK = "dashboard/static/double_whammy_dark.png"

# Light and dark palettes; the dashboard picks one with prefers-color-scheme.
THEMES = {
    "light": dict(bg="white", fg="black", grid="#c9c9c9", mild="#1f77b4", hot="#d62728",
                  orange="darkorange", red="darkred", box_ec="0.7"),
    "dark": dict(bg="#0b0b0d", fg="#e5e7eb", grid="#3f3f46", mild="#60a5fa", hot="#f87171",
                 orange="#fb923c", red="#fca5a5", box_ec="#52525b"),
}
P_EVAP_TOL_BAR = 0.1
# Ambient temperature (deg C) per (location_id, hour UTC), from rpt_compressor_envelope_hourly.t_ambient_c
AMBIENT_C = {(4, "2026-11-18 18:00:00"): 25.1, (2, "2026-11-26 18:00:00"): 35.3}


def pick_pair(d):
    d = d.copy()
    d["hod"] = d.hr.dt.hour
    best = None
    keys = ["hod"] + [k for k in ("compressor_model_code", "active_refrigerant_code") if k in d.columns]
    for _, g in d.groupby(keys):
        g = g.sort_values("t_cond_c")
        cand = g[(g.P_evap - g.P_evap.iloc[0]).abs() < P_EVAP_TOL_BAR]
        if len(cand) > 1:
            span = cand.t_cond_c.iloc[-1] - cand.t_cond_c.iloc[0]
            if best is None or span > best[0]:
                best = (span, cand.iloc[0], cand.iloc[-1])
    return best[1], best[2]


def get_loop(r):
    h1, h2a, h4 = (r[k] / 1000.0 for k in ("h1_suction_j_kg", "h2a_discharge_j_kg", "h4_liquid_j_kg"))
    return [h1, h2a, h4, h4, h1], [r.P_evap, r.P_cond, r.P_cond, r.P_evap, r.P_evap]


def amb(r):
    v = AMBIENT_C.get((int(r.location_id), str(r.hr)[:19])) if "location_id" in r.index else None
    return f", {v:.1f} °C ambient" if v is not None else ""


def plot_double_whammy(mild, hot, theme="light", out=OUT):
    T = THEMES[theme]
    fig, ax = plt.subplots(figsize=(9, 6.5), facecolor=T["bg"])
    ax.set_facecolor(T["bg"])
    for sp in ax.spines.values():
        sp.set_color(T["fg"])
    ax.tick_params(colors=T["fg"])
    hm, pm = get_loop(mild)
    hh, ph = get_loop(hot)
    ax.plot(hm, pm, "o-", color=T["mild"], lw=2.5,
            label=f"Mild hour ({mild.t_cond_c:.1f} °C condensing{amb(mild)}, COP {mild.cop:.2f})")
    ax.plot(hh, ph, "s--", color=T["hot"], lw=2.5,
            label=f"Hot hour ({hot.t_cond_c:.1f} °C condensing{amb(hot)}, COP {hot.cop:.2f})")

    # per-kg quantities, computed from the data
    cool_m, cool_h = hm[0] - hm[2], hh[0] - hh[2]      # h1 - h4
    work_m, work_h = hm[1] - hm[0], hh[1] - hh[0]      # h2a - h1
    # Less cooling: arrow along the liquid-side corner (h4 moves right)
    ymid = (pm[0] * pm[2]) ** 0.5
    ax.annotate("", xy=(hh[2], ymid), xytext=(hm[2], ymid),
                arrowprops=dict(arrowstyle="->", color=T["orange"], lw=2.5))
    ax.text(hh[2] + 3, ymid * 1.04, "Less cooling per kg\n(h4 moves right)",
            color=T["orange"], fontweight="bold", va="bottom")
    # More work: arrow along the condensing line (h2a moves right)
    ytop = max(pm[1], ph[1]) * 1.07
    ax.annotate("", xy=(hh[1], ytop), xytext=(hm[1], ytop),
                arrowprops=dict(arrowstyle="->", color=T["red"], lw=2.5))
    ax.text(hm[1] - 4, ytop * 1.03, "More compressor work per kg (h2a moves right)",
            color=T["red"], fontweight="bold", ha="right", va="bottom")

    txt = (f"Cooling per kg (h1-h4): {cool_m:.1f} -> {cool_h:.1f} kJ/kg ({100*(cool_h/cool_m-1):+.1f}%)\n"
           f"Compressor work per kg (h2a-h1): {work_m:.1f} -> {work_h:.1f} kJ/kg ({100*(work_h/work_m-1):+.1f}%)")
    ax.text(0.5, 0.74, txt, transform=ax.transAxes, ha="center",
            color=T["fg"], bbox=dict(boxstyle="round", fc=T["bg"], ec=T["box_ec"]))

    ax.set_yscale("log")
    ticks = [5, 6, 8, 10, 12, 15, 20, 25]
    ax.set_yticks(ticks)
    ax.set_yticklabels([str(t) for t in ticks])
    ax.minorticks_off()
    ax.set_ylim(min(pm[0], ph[0]) * 0.9, max(pm[1], ph[1]) * 1.4)
    ax.set_xlabel("Specific enthalpy (kJ/kg)", color=T["fg"])
    ax.set_ylabel("Pressure (bar, log scale)", color=T["fg"])
    ax.set_title("Hotter condenser: less cooling per kg, more work per kg", color=T["fg"])
    ax.grid(True, which="major", ls=":", color=T["grid"], alpha=0.8)
    leg = ax.legend(loc="upper center", bbox_to_anchor=(0.5, -0.14), ncol=1, facecolor=T["bg"], edgecolor=T["box_ec"])
    for t in leg.get_texts():
        t.set_color(T["fg"])
    fig.tight_layout()
    fig.savefig(out, dpi=200, bbox_inches="tight", facecolor=T["bg"])
    plt.close(fig)


if __name__ == "__main__":
    df = pd.read_csv(CSV, parse_dates=["hr"])
    mild, hot = pick_pair(df)
    cols = [c for c in ("location_id", "hr", "t_cond_c", "P_evap", "cop", "compressor_model_code", "active_refrigerant_code") if c in mild.index]
    print(mild[cols], hot[cols], sep="\n")
    print("dh_comp mild/hot (kJ/kg):",
          (mild.h2a_discharge_j_kg - mild.h1_suction_j_kg) / 1000,
          (hot.h2a_discharge_j_kg - hot.h1_suction_j_kg) / 1000)
    plot_double_whammy(mild, hot, "light", OUT)
    plot_double_whammy(mild, hot, "dark", OUT_DARK)
