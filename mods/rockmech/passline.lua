-- rockmech/passline.lua
-- 翻山道路的線形（純函數，不碰 core；單元測試 tests/passline_spec.lua）。
-- 從鞍部往兩邊山腳各排一串之字形的路段：每段沿等高線走、固定坡度往下，段長 leg m（第一段半長），段尾接平的髮夾彎
-- （半圓，半徑 r）。髮夾彎兩邊的路段在彎前 blend m 內往上坡、下坡各錯開 r（照坡度算的路段間距不夠的地方，
-- 路面離開等高線，挖、填幾公尺）。山脊上：兩邊最上面那一點之間直線過去，路面比鞍部低 notch m（路塹）。
--
-- o = {ground(x, z)：地面高（相對 surface_y）, crest(x)：山脊線 z, W：山的半寬, x0：鞍部的 x,
--      grade：坡度, leg：段長, r：髮夾彎半徑, blend：錯開的長度, notch：鞍部路塹深, floor：到這個高度就是山腳}
-- 回傳一串 {x, z, y}（y：路面的地面高，相對 surface_y），北邊山腳 → 鞍部 → 南邊山腳

local P = {}

-- 等高線：side = 1 北坡、-1 南坡，在 x 這一排找地面高 = y 的 z（山脊線往外二分；山脊比 y 低就回傳山脊線）
local function contour(o, x, y, side)
	local a = o.crest(x)
	local b = a + side * (o.W + 40)
	if o.ground(x, a) <= y then return a end
	for _ = 1, 40 do
		local m = (a + b) / 2
		if o.ground(x, m) > y then a = m else b = m end
	end
	return (a + b) / 2
end
P.contour = contour

-- 一邊的路（從鞍部往山腳）：回傳點串，第一點在鞍部
local function side_path(o, side, top)
	local g, L, R, B = o.grade, o.leg, o.r or 8, o.blend or 80
	local legs = {}
	local x, y, dir, len = o.x0, top, side, L / 2
	while y > o.floor and #legs < 60 do
		local pts = {}
		local n = math.floor(len)
		for t = 0, n do
			local yy = y - g * t
			if yy < o.floor then break end
			pts[#pts + 1] = {x = x + dir * t, y = yy}
		end
		legs[#legs + 1] = {pts = pts, dir = dir}
		x, y, dir, len = x + dir * n, y - g * n, -dir, L
		if #pts <= n then break end         -- 到山腳了
	end
	local out = {}
	local up = -side                       -- 往上坡的 z 方向
	for k, leg in ipairs(legs) do
		local pts = leg.pts
		local n = #pts
		local last = k < #legs and n == math.floor(k == 1 and L / 2 or L) + 1
		for i, p in ipairs(pts) do
			local off = 0
			if last then off = off + R * math.max(0, 1 - (n - i) / B) end           -- 下一個彎的上方路段：往上坡錯開
			if k > 1 then off = off - R * math.max(0, 1 - (i - 1) / B) end         -- 上一個彎的下方路段：往下坡錯開
			local z = contour(o, p.x, p.y, side) + up * off
			if not (k > 1 and i == 1) then out[#out + 1] = {x = p.x, z = z, y = p.y} end
		end
		if last then
			-- 髮夾彎：從這段的尾（上坡側）繞半圓到下一段的頭（下坡側），平的
			local e = pts[n]
			local zc = contour(o, e.x, e.y, side)
			local zA, zB = zc + up * R, zc - up * R
			local m = math.max(4, math.ceil(math.pi * R))
			for j = 1, m - 1 do
				local f = math.pi * j / m
				out[#out + 1] = {x = e.x + leg.dir * R * math.sin(f), z = zA + (zB - zA) * (1 - math.cos(f)) / 2, y = e.y}
			end
			out[#out + 1] = {x = e.x, z = zB, y = e.y}
		end
	end
	return out
end

function P.plan(o)
	local top = o.ground(o.x0, o.crest(o.x0)) - (o.notch or 3)
	local north = side_path(o, 1, top)
	local south = side_path(o, -1, top)
	local line = {}
	for i = #north, 1, -1 do line[#line + 1] = north[i] end
	-- 過山脊：北邊最上面那點 → 南邊最上面那點，直線、平的
	local a, b = north[1], south[1]
	local d = math.abs(b.z - a.z)
	for t = 1, math.floor(d) - 1 do
		line[#line + 1] = {x = a.x + (b.x - a.x) * t / d, z = a.z + (b.z - a.z) * t / d, y = top}
	end
	for i = 1, #south do line[#line + 1] = south[i] end
	return line, top
end

return P
