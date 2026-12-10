-- rockmech/tunnelsection.lua
-- 隧道設計斷面的幾何（純函式，tunnelgoals.lua 用；單元測試 tests/tunnelsection_spec.lua）
--   斷面：寬 w、高 h 格，頂上兩排兩邊削角（馬蹄形，跟鑽堡的「設計斷面」一樣）
--   切片：沿設計線（a → b）每 1 m（水平距離）一片，片的位置、底板那一層、往右的水平方向
--   座標：x 東、y 上、z 北；設計線的 y 是底板（路面上第一格）

local T = {}
local floor = math.floor
local function round(v) return floor(v + 0.5) end

-- 斷面裡的格子：{{i, j}…}（i = 0…w−1 由左到右、j = 0…h−1 由下往上）
function T.mask(w, h)
	w, h = floor(w), floor(h)
	local m = {}
	for j = 0, h - 1 do for i = 0, w - 1 do
		local e = math.min(i, w - 1 - i)
		if not ((j == h - 1 and e < 3) or (j == h - 2 and e < 1)) then m[#m + 1] = {i, j} end
	end end
	m.w, m.h = w, h
	return m
end

-- 寬度是偶數時斷面中心落在兩格之間：兩種對齊（中心偏左一格、偏右一格）都試，取挖得比較多的
function T.offsets(w)
	w = floor(w)
	local c = floor((w - 1) / 2)
	if c * 2 == w - 1 then return {c} end
	return {c, w - 1 - c}
end

-- 設計線：n = 片數 − 1（0…n），at(t) → 中心 x, z（實數）、底板 y（整數格）；rx, rz = 往右的水平單位向量
function T.line(a, b)
	local dx, dz = b.x - a.x, b.z - a.z
	local L = math.sqrt(dx * dx + dz * dz)
	if L < 1 then return nil end
	local hx, hz = dx / L, dz / L
	return {
		n = floor(L), len = L, rx = hz, rz = -hx,
		at = function(t)
			local f = math.min(t, L) / L
			return a.x + dx * f, a.z + dz * f, round(a.y + (b.y - a.y) * f)
		end,
	}
end

-- 一片裡斷面每一格的位置（對齊 c）：fn(x, y, z)
function T.cells(line, mask, t, c, fn)
	local x, z, y0 = line.at(t)
	for _, ij in ipairs(mask) do
		local u = ij[1] - c
		fn(round(x + u * line.rx), y0 + ij[2], round(z + u * line.rz))
	end
end

-- 從一端往裡數挖進幾 m：slice(t) → 挖開了沒, 上面有沒有頂；從 t0 走到 t1（step ±1）。
-- 上面沒頂的片（洞口外的山坡、路塹，崩到地表的地方）跳過：不算長度、也不管挖了沒；
-- 有頂的片碰到沒挖開的就停。數到 need 就停。
function T.advance(slice, t0, t1, step, need)
	local n = 0
	for t = t0, t1, step do
		local ok, roofed = slice(t)
		if roofed then
			if not ok then break end
			n = n + 1
			if need and n >= need then break end
		end
	end
	return n
end

-- 連續為真的區間：flags[0…n] → {{t0, t1}…}
function T.zones(flags, n)
	local out, s = {}, nil
	for t = 0, n do
		if flags[t] and not s then s = t end
		if not flags[t] and s then out[#out + 1] = {s, t - 1}; s = nil end
	end
	if s then out[#out + 1] = {s, n} end
	return out
end

return T
