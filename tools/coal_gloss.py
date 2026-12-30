# 煤的光澤貼圖 rockmech_coal_gloss.png（mods/rockmech/nodes.lua 疊在煤方塊上的 overlay，依世界座標對齊、一張 128×128 蓋 8×8 格，
# 看不出一格一格重複）：零星的亮點，平均每格約 1 個，少數是小十字的閃光，讓人一眼看出煤是特別的。
# 不透明方塊的 overlay 是用透明度門檻畫的（不到一半就丟掉），所以點一律不透明，亮度直接是顏色。
# 用法：python tools/coal_gloss.py mods/rockmech/textures
import os, random, sys
from PIL import Image

N = 128
COUNT = 64                 # 128×128 = 64 格
SPARKLE = 0.3              # 小十字的比例
COL = (250, 252, 255)
BG = (26, 26, 30)

def put(px, x, y, v):
    px[x % N, y % N] = tuple(round(BG[i] + (COL[i] - BG[i]) * v) for i in range(3)) + (255,)

rnd = random.Random(2026)
im = Image.new("RGBA", (N, N), (0, 0, 0, 0))
px = im.load()
used = set()
n = 0
while n < COUNT:
    x, y = rnd.randrange(N), rnd.randrange(N)
    if any(((x + dx) % N, (y + dy) % N) in used for dx in range(-3, 4) for dy in range(-3, 4)):
        continue                                   # 點跟點之間留空
    used.add((x, y))
    put(px, x, y, 1.0)
    if rnd.random() < SPARKLE:
        for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            put(px, x + dx, y + dy, 0.55)
    n += 1
im.save(os.path.join(sys.argv[1] if len(sys.argv) > 1 else ".", "rockmech_coal_gloss.png"))
