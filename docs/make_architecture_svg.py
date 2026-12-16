"""Writes dashboard/static/architecture.svg. Edit BOXES / sizes below and run:  python docs/make_architecture_svg.py"""
from pathlib import Path

BOXES = [  # (title, subtitle)
    ("Open-Meteo", "real historical weather"),
    ("Numba simulator", "100 ms physics, 4 sites"),
    ("Data lake (GCS)", "Parquet staging"),
    ("BigQuery raw", "loader checks manifest"),
    ("dbt", "staging → interm. → marts"),
    ("Evidence", "dashboard on Cloud Run"),
]
BOX_W, BOX_H, GAP, MARGIN, TOP = 160, 70, 24, 20, 62
HEIGHT = 150
# Extra path drawn above the main row: (from box index, to box index, label)
BYPASS = (0, 2, "real weather, also as daily parquets")
FILL, STROKE = "#e6f4ea", "#2e7d32"

width = MARGIN * 2 + len(BOXES) * BOX_W + (len(BOXES) - 1) * GAP
out = [
    f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} {HEIGHT}" width="100%" role="img" '
    f'aria-label="Pipeline: {" to ".join(t for t, _ in BOXES)}">',
    f'<defs><marker id="a" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto">'
    f'<path d="M0,0 L10,5 L0,10 z" fill="{STROKE}"/></marker></defs>',
    '<style>text{font-family:system-ui,-apple-system,Segoe UI,sans-serif;fill:#111}'
    '.t{font-size:15px;font-weight:600}.s{font-size:11.5px;fill:#333}.l{font-size:11.5px;fill:#6b7280}</style>',
]
for i, (title, sub) in enumerate(BOXES):
    x = MARGIN + i * (BOX_W + GAP)
    out.append(f'<rect x="{x}" y="{TOP}" width="{BOX_W}" height="{BOX_H}" rx="8" fill="{FILL}" stroke="{STROKE}" stroke-width="1.5"/>')
    out.append(f'<text class="t" x="{x + BOX_W/2}" y="{TOP + 30}" text-anchor="middle">{title}</text>')
    out.append(f'<text class="s" x="{x + BOX_W/2}" y="{TOP + 50}" text-anchor="middle">{sub}</text>')
    if i < len(BOXES) - 1:
        out.append(f'<line x1="{x + BOX_W + 2}" y1="{TOP + BOX_H/2}" x2="{x + BOX_W + GAP - 3}" y2="{TOP + BOX_H/2}" '
                   f'stroke="{STROKE}" stroke-width="2" marker-end="url(#a)"/>')
src, dst, label = BYPASS
x0 = MARGIN + src * (BOX_W + GAP) + BOX_W / 2
x1 = MARGIN + dst * (BOX_W + GAP) + BOX_W / 2
ytop = 26
out.append(f'<path d="M{x0},{TOP - 2} L{x0},{ytop} L{x1},{ytop} L{x1},{TOP - 4}" fill="none" stroke="{STROKE}" '
           f'stroke-width="2" stroke-dasharray="6 4" marker-end="url(#a)"/>')
out.append(f'<text class="l" x="{(x0 + x1) / 2}" y="{ytop - 7}" text-anchor="middle">{label}</text>')
out.append("</svg>")
target = Path(__file__).resolve().parent.parent / "dashboard" / "static" / "architecture.svg"
target.parent.mkdir(parents=True, exist_ok=True)
target.write_text("\n".join(out))
print("wrote", target)
