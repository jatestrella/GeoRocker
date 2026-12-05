# docs/wiki/figs.py
# wiki 的內嵌 SVG 圖（build.py 把內文裡的 <!--FIG:名稱--> 換成這裡產生的圖）。
# 顏色用 template.html 的 CSS 變數，深色模式跟著換。數字跟遊戲同一套（mods/rockmech/copper.lua 的 sort）。
import math

SIGMA, PREC = 0.6, 0.8          # config.lua：ores.copper.metal.sort_sigma、sort_precision


def phi(x):
	return 0.5 * (1 + math.erf(x / math.sqrt(2)))


def sort(c, T, sigma=SIGMA, p=PREC):
	"""拋掉的量 w、銅回收 R（copper.lua 的 M.sort）"""
	a = math.log(T / c) / sigma
	w, L = phi(a + sigma / 2), phi(a - sigma / 2)
	L = p * L + (1 - p) * w
	return w, 1 - L


def _pdf(x, c, sigma=SIGMA):
	mu = math.log(c) - sigma * sigma / 2
	return math.exp(-(math.log(x) - mu) ** 2 / (2 * sigma * sigma)) / (x * sigma * math.sqrt(2 * math.pi))


def _path(pts):
	return "M" + " L".join(f"{x:.1f},{y:.1f}" for x, y in pts)


def _txt(x, y, s, anchor="start", cls="", extra=""):
	return f'<text x="{x:.1f}" y="{y:.1f}" text-anchor="{anchor}" class="{cls}" {extra}>{s}</text>'


STYLE = """<style>
.sf text { font-size: 12px; fill: var(--text); }
.sf .mu { fill: var(--muted); }
.sf .ax { stroke: var(--text); stroke-width: 1; fill: none; }
.sf .gr { stroke: var(--line); stroke-width: 1; fill: none; }
.sf .rock { stroke: var(--link); stroke-width: 2; fill: none; }
.sf .cu { stroke: var(--accent); stroke-width: 2; fill: none; }
.sf .rockf { fill: var(--link); fill-opacity: 0.18; stroke: none; }
.sf .cuf { fill: var(--accent); fill-opacity: 0.22; stroke: none; }
.sf .cut { stroke: var(--text); stroke-width: 1.2; stroke-dasharray: 4 3; }
.sf .lr { fill: var(--link); } .sf .lc { fill: var(--accent); }
</style>"""


def dist_fig(c=0.005, T=0.003):
	"""左圖：一車礦各段的含銅分布。藍：岩塊的量（機率密度）；橘：銅在哪些段（含銅加權）。門檻左邊塗色＝拋掉的"""
	W, H = 330, 290
	x0, x1, y0, y1 = 44, 316, 200, 30
	xmax = 0.015
	xs = [xmax * i / 300 for i in range(1, 301)]
	rock = [(_pdf(x, c)) for x in xs]
	cu = [(x * _pdf(x, c) / c) for x in xs]
	ymax = max(max(rock), max(cu)) * 1.08
	X = lambda x: x0 + (x1 - x0) * x / xmax
	Y = lambda y: y0 - (y0 - y1) * y / ymax
	out = [f'<svg class="sf" viewBox="0 0 {W} {H}" width="{W}" role="img" aria-label="一車礦各段含銅量的分布與門檻">']
	# 塗色：門檻左邊
	for ys, cls in ((rock, "rockf"), (cu, "cuf")):
		pts = [(X(x), Y(y)) for x, y in zip(xs, ys) if x <= T]
		if pts:
			out.append(f'<path class="{cls}" d="{_path([(X(xs[0]), y0)] + pts + [(pts[-1][0], y0)])} Z"/>')
	out.append(f'<path class="rock" d="{_path([(X(x), Y(y)) for x, y in zip(xs, rock)])}"/>')
	out.append(f'<path class="cu" d="{_path([(X(x), Y(y)) for x, y in zip(xs, cu)])}"/>')
	# 軸
	out.append(f'<path class="ax" d="M{x0},{y1 - 6} L{x0},{y0} L{x1},{y0}"/>')
	for g in (0, 0.005, 0.01, 0.015):
		out.append(f'<path class="ax" d="M{X(g):.1f},{y0} L{X(g):.1f},{y0 + 4}"/>')
		out.append(_txt(X(g), y0 + 17, f"{g * 100:g} %", "middle"))
	out.append(_txt((x0 + x1) / 2, y0 + 36, "各段的含銅量", "middle"))
	out.append(_txt(x0 - 8, (y0 + y1) / 2, "多少", "middle", "", f'transform="rotate(-90 {x0 - 8} {(y0 + y1) / 2})"'))
	# 門檻、平均
	out.append(f'<path class="cut" d="M{X(T):.1f},{y1} L{X(T):.1f},{y0}"/>')
	out.append(_txt(X(T) + 4, y1 + 10, f"門檻 T = {T * 100:g} %"))
	out.append(f'<path class="gr" d="M{X(c):.1f},{y1 + 18} L{X(c):.1f},{y0}" stroke-dasharray="2 3"/>')
	out.append(_txt(X(c) + 4, y1 + 28, f"平均 c = {c * 100:g} %", cls="mu"))
	w, R = sort(c, T)
	Lraw = phi(math.log(T / c) / SIGMA - SIGMA / 2)
	# 圖例（圖下方）
	ly = y0 + 58
	out.append(f'<path class="rock" d="M{x0},{ly - 4} L{x0 + 22},{ly - 4}"/>')
	out.append(_txt(x0 + 28, ly, f"岩塊的量；塗色面積 = 拋掉的量 w = {w * 100:.0f} %", cls="lr"))
	out.append(f'<path class="cu" d="M{x0},{ly + 14} L{x0 + 22},{ly + 14}"/>')
	out.append(_txt(x0 + 28, ly + 18, f"銅在哪裡；塗色面積 = 拋掉的銅 L = {Lraw * 100:.1f} %", cls="lc"))
	out.append("</svg>")
	return "".join(out)


def curve_fig(cuts=(0.002, 0.003, 0.005)):
	"""右圖：進料品位 → 拋掉的量、銅回收；三種門檻（虛線越密門檻越低）"""
	W, H = 330, 290
	x0, x1, y0, y1 = 44, 316, 200, 30
	cmax = 0.02
	X = lambda c: x0 + (x1 - x0) * c / cmax
	Y = lambda v: y0 - (y0 - y1) * v
	dash = {0.002: "2 3", 0.003: "", 0.005: "7 4"}
	out = [f'<svg class="sf" viewBox="0 0 {W} {H}" width="{W}" role="img" aria-label="進料品位與拋掉的量、銅回收的關係">']
	for v in (0.25, 0.5, 0.75, 1.0):
		out.append(f'<path class="gr" d="M{x0},{Y(v):.1f} L{x1},{Y(v):.1f}"/>')
	out.append(f'<path class="ax" d="M{x0},{y1 - 4} L{x0},{y0} L{x1},{y0}"/>')
	for v in (0, 0.5, 1.0):
		out.append(_txt(x0 - 5, Y(v) + 4, f"{v * 100:.0f} %", "end"))
	for g in (0, 0.005, 0.01, 0.015, 0.02):
		out.append(f'<path class="ax" d="M{X(g):.1f},{y0} L{X(g):.1f},{y0 + 4}"/>')
		out.append(_txt(X(g), y0 + 17, f"{g * 100:g} %", "middle"))
	out.append(_txt((x0 + x1) / 2, y0 + 36, "進料含銅 c", "middle"))
	cs = [cmax * i / 200 for i in range(2, 201)]
	for T in cuts:
		d = f' stroke-dasharray="{dash[T]}"' if dash.get(T) else ""
		ws = [sort(c, T) for c in cs]
		out.append(f'<path class="rock" d="{_path([(X(c), Y(w)) for c, (w, _) in zip(cs, ws)])}"{d}/>')
		out.append(f'<path class="cu" d="{_path([(X(c), Y(R)) for c, (_, R) in zip(cs, ws)])}"{d}/>')
	out.append(_txt(X(0.012), Y(0.86), "銅回收", cls="lc"))
	out.append(_txt(X(0.012), Y(0.20), "拋掉的量", cls="lr"))
	# 圖例：線型 = 門檻
	ly = y0 + 58
	for i, T in enumerate(cuts):
		lx = x0 + i * 92
		d = f' stroke-dasharray="{dash[T]}"' if dash.get(T) else ""
		out.append(f'<path class="ax" d="M{lx},{ly - 4} L{lx + 22},{ly - 4}"{d}/>')
		out.append(_txt(lx + 27, ly, f"門檻 {T * 100:g} %"))
	out.append("</svg>")
	return "".join(out)


def sort_figs():
	return ('<figure class="figs">' + STYLE + dist_fig() + curve_fig()
		+ '<figcaption>左：一車礦（平均 0.5 %）各段的含銅分布，門檻 0.3 % 左邊的段被拋掉；兩塊面積就是公式裡的 w 和 L。'
		+ '右：進料品位不同時，拋掉的量（藍）和銅回收（橘，含分選精度 0.8）。</figcaption></figure>')


FIGS = {"sort": sort_figs}
