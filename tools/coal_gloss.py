# 煤的光澤貼圖（mods/rockmech/nodes.lua 疊在煤方塊上的 overlay，依世界座標對齊、一張蓋 4×4 格）
#   rockmech_coal_gloss_side.png：側面，順著層面的鏡煤條帶（淡、斷續、左右接得起來）＋零星亮點
#   rockmech_coal_gloss_top.png ：頂面和底面（層面），只有亮點
# 用法：python tools/coal_gloss.py mods/rockmech/textures
import os, random, sys
from PIL import Image

N = 64
COL = (205, 212, 228)

def glints(m, rnd, count):
    for _ in range(count):
        x, y = rnd.randrange(N), rnd.randrange(N)
        a = rnd.uniform(0.7, 1.0)
        m[y][x] = max(m[y][x], a)
        m[y][(x + 1) % N] = max(m[y][(x + 1) % N], a * 0.3)
        m[(y + 1) % N][x] = max(m[(y + 1) % N][x], a * 0.3)

def bands(m, rnd):
    y = rnd.randrange(3)
    while y < N:
        a = rnd.uniform(0.25, 0.45)
        x = 0
        while x < N:                          # 一段亮、一段斷開
            run = rnd.randint(4, 14)
            for i in range(run):
                xx = (x + i) % N
                m[y][xx] = max(m[y][xx], a * rnd.uniform(0.75, 1.0))
            x += run + rnd.randint(1, 4)
        y += rnd.randint(5, 10)

# 不透明方塊的 overlay 是用透明度門檻畫的（不到一半就丟掉、超過就整個不透明），半透明畫不出來，
# 所以像素一律不透明，深淺直接算進顏色：從高品位煤的底色 BG 往 COL 混 v
BG = (26, 26, 30)

def save(m, path):
    im = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    px = im.load()
    for y in range(N):
        for x in range(N):
            v = min(1.0, m[y][x])
            if v > 0.05:
                px[x, y] = tuple(round(BG[i] + (COL[i] - BG[i]) * v) for i in range(3)) + (255,)
    im.save(path)

out = sys.argv[1] if len(sys.argv) > 1 else "."
side = [[0.0] * N for _ in range(N)]
bands(side, random.Random(11))
glints(side, random.Random(12), 48)
save(side, os.path.join(out, "rockmech_coal_gloss_side.png"))
top = [[0.0] * N for _ in range(N)]
glints(top, random.Random(13), 80)
save(top, os.path.join(out, "rockmech_coal_gloss_top.png"))
