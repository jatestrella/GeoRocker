-- rockmech/linkpath.lua
-- 隧道貫通的判斷（純函式；引擎那邊在 breakthrough.lua）：兩個點（洞口的測量樁）之間有沒有「空氣連通」、連通的長度夠不夠短。
--   不能翻山：路徑只能在 ylo–yhi 之間（洞口地面上下兩倍隧道高度），翻山的空氣自然被擋掉。
--   長度門檻：連通的路徑長度不超過 maxlen（容許沒照設計線挖、彎過去接上，但彎太多不算）。
--   可以斜著走（26 個方向，斜一格算 √2、√3），但不能鑽斜角的縫：斜走經過的格子都要是空的。
-- 兩段：
--   粗查（coarse）：4 m 的小格子，有空氣的格子跟 26 個鄰格相連，從兩端各自找連到哪裡。
--     沒連上 → 兩邊工作面還差幾 m（各自連到的「有頂蓋的空氣」沿設計線最遠到哪裡）；連上 → 再細查。
--   細查（fine）：一格一格的 A*（權重 W，路徑不一定最短，但找到的一定不超過門檻；找不到就是真的沒有）。
-- pass(x, y, z) → 0 實心、1 空氣、2 空氣而且頭上有頂（隧道裡，不是露天）
-- cell(cx, cy, cz) → nil（沒有空氣）或 {tmin, tmax}（格子裡有頂的空氣沿設計線的位置，沒有就是 nil）
-- step()：每做一些就呼叫一次（引擎拿來讓出時間，coroutine.yield）
local M = {}
M.C = 4                 -- 粗查格子大小（m）
M.R = 3                 -- 兩端：離樁 R m 以內的空氣都算到了（樁可能放高一兩格、站在路面上）
M.W = 2                 -- 細查 A* 的權重（大 → 直直往前衝，展開的格子少）
local C, R = M.C, M.R
local sqrt, floor, max, min = math.sqrt, math.floor, math.max, math.min

local function dist(ax, ay, az, b) return sqrt((ax - b.x) ^ 2 + (ay - b.y) ^ 2 + (az - b.z) ^ 2) end

-- a、b：兩端 {x, y, z}；maxlen：長度門檻；ylo、yhi：高度範圍
function M.job(a, b, maxlen, ylo, yhi)
	local L = dist(a.x, a.y, a.z, b)
	local u = L > 0 and {x = (b.x - a.x) / L, y = (b.y - a.y) / L, z = (b.z - a.z) / L} or {x = 0, y = 0, z = 1}
	return {a = a, b = b, maxlen = maxlen, ylo = ylo, yhi = yhi, L = L, u = u}
end

-- 沿設計線的位置（從 a 量起，m）
function M.t(j, x, y, z)
	local u, a = j.u, j.a
	return (x - a.x) * u.x + (y - a.y) * u.y + (z - a.z) * u.z
end

-- 這一點可不可能在夠短的路徑上：高度範圍內、到兩端的直線距離加起來不超過門檻（橢球）
function M.allowed(j, x, y, z)
	if y < j.ylo or y > j.yhi then return false end
	return dist(x, y, z, j.a) + dist(x, y, z, j.b) <= j.maxlen + 2 * R
end

local function key(x, y, z) return (x + 32768) + (y + 32768) * 65536 + (z + 32768) * 4294967296 end
M.key = key

local DIRS = {}
for dz = -1, 1 do for dy = -1, 1 do for dx = -1, 1 do
	if dx ~= 0 or dy ~= 0 or dz ~= 0 then DIRS[#DIRS + 1] = {dx, dy, dz} end
end end end

---------------------------------------------------------------------------
-- 粗查
---------------------------------------------------------------------------
local function cell_ok(j, cx, cy, cz)
	local x0, y0, z0 = cx * C, cy * C, cz * C
	if y0 + C - 1 < j.ylo or y0 > j.yhi then return false end
	local h = C / 2
	local mx, my, mz = x0 + h - 0.5, y0 + h - 0.5, z0 + h - 0.5
	return dist(mx, my, mz, j.a) + dist(mx, my, mz, j.b) - 2 * h * sqrt(3) <= j.maxlen + 2 * R
end

local function cells_near(p)
	local out = {}
	for cz = floor((p.z - R) / C), floor((p.z + R) / C) do
		for cy = floor((p.y - R) / C), floor((p.y + R) / C) do
			for cx = floor((p.x - R) / C), floor((p.x + R) / C) do out[#out + 1] = {cx, cy, cz} end
		end
	end
	return out
end

-- 從 p 那端找連到的格子：回傳 {[key] = true}、沿設計線最遠（from_a：最大的 t；否則最小的 t）
local function flood(j, cell, p, from_a, step, info)
	local seen, queue = {}, {}
	local best = from_a and 0 or j.L
	for _, c in ipairs(cells_near(p)) do
		local k = key(c[1], c[2], c[3])
		seen[k] = true
		queue[#queue + 1] = c
	end
	local head, n = 1, 0
	while head <= #queue do
		local c = queue[head]; head = head + 1
		local cx, cy, cz = c[1], c[2], c[3]
		local ci = info[key(cx, cy, cz)]
		if ci == nil then ci = cell_ok(j, cx, cy, cz) and cell(cx, cy, cz) or false; info[key(cx, cy, cz)] = ci end
		if ci then
			if from_a and ci.tmax then best = max(best, ci.tmax) end
			if not from_a and ci.tmin then best = min(best, ci.tmin) end
			for _, d in ipairs(DIRS) do
				local nx, ny, nz = cx + d[1], cy + d[2], cz + d[3]
				local k = key(nx, ny, nz)
				if not seen[k] then
					seen[k] = true
					queue[#queue + 1] = {nx, ny, nz}
				end
			end
		end
		n = n + 1
		if step and n % 50 == 0 then step() end
	end
	return seen, best
end

-- 回傳 {linked = 粗查連上了沒, reach_a, reach_b（兩端各挖到設計線上的哪裡，m）, gap（還差幾 m）}
function M.coarse(j, cell, step)
	local info = {}
	local seen_a, ta = flood(j, cell, j.a, true, step, info)
	for _, c in ipairs(cells_near(j.b)) do
		local ci = info[key(c[1], c[2], c[3])]
		if ci and seen_a[key(c[1], c[2], c[3])] then return {linked = true, gap = 0} end
	end
	local _, tb = flood(j, cell, j.b, false, step, info)
	local ra, rb = max(0, ta), max(0, j.L - tb)
	return {linked = false, reach_a = ra, reach_b = rb, gap = max(0, j.L - ra - rb)}
end

---------------------------------------------------------------------------
-- 細查：A*（權重 W、可重開、用真正的下限剪枝）
---------------------------------------------------------------------------
-- 26 個方向：每個方向的代價、斜走經過的格子（方塊框裡除了起點的其他格）
local STEPS = {}
for _, d in ipairs(DIRS) do
	local via = {}
	for ez = 0, d[3], (d[3] < 0 and -1 or 1) do
		for ey = 0, d[2], (d[2] < 0 and -1 or 1) do
			for ex = 0, d[1], (d[1] < 0 and -1 or 1) do
				if (ex ~= 0 or ey ~= 0 or ez ~= 0) and not (ex == d[1] and ey == d[2] and ez == d[3]) then
					via[#via + 1] = {ex, ey, ez}
				end
			end
		end
	end
	STEPS[#STEPS + 1] = {d = d, cost = sqrt(d[1] ^ 2 + d[2] ^ 2 + d[3] ^ 2), via = via}
end

-- 最小堆（f 小的先）
local function push(h, f, x, y, z, g)
	local n = #h + 1
	h[n] = {f, x, y, z, g}
	while n > 1 do
		local p = floor(n / 2)
		if h[p][1] <= h[n][1] then break end
		h[p], h[n] = h[n], h[p]
		n = p
	end
end
local function pop(h)
	local top = h[1]
	local n = #h
	h[1] = h[n]; h[n] = nil
	n = n - 1
	local i = 1
	while true do
		local l, r, s = 2 * i, 2 * i + 1, i
		if l <= n and h[l][1] < h[s][1] then s = l end
		if r <= n and h[r][1] < h[s][1] then s = r end
		if s == i then break end
		h[s], h[i] = h[i], h[s]
		i = s
	end
	return top
end

-- 回傳連通的長度（不超過門檻；不一定最短）或 nil（沒有夠短的連通）
function M.fine(j, pass, step, limit)
	local a, b, maxlen, W = j.a, j.b, j.maxlen, M.W
	local g, heap = {}, {}
	local function open(x, y, z)
		if not M.allowed(j, x, y, z) then return false end
		return pass(x, y, z) > 0
	end
	local function h(x, y, z) return max(0, dist(x, y, z, b) - R) end
	-- 起點：離 a R m 以內的空氣
	for z = a.z - R, a.z + R do for y = a.y - R, a.y + R do for x = a.x - R, a.x + R do
		local d = dist(x, y, z, a)
		if d <= R and open(x, y, z) then
			g[key(x, y, z)] = d
			push(heap, d + W * h(x, y, z), x, y, z, d)
		end
	end end end
	local n = 0
	limit = limit or 2e6
	while #heap > 0 do
		local top = pop(heap)
		local x, y, z, gx = top[2], top[3], top[4], top[5]
		if g[key(x, y, z)] == gx then
			local db = dist(x, y, z, b)
			if db <= R and gx + db <= maxlen then return gx + db end
			for _, s in ipairs(STEPS) do
				local d = s.d
				local nx, ny, nz = x + d[1], y + d[2], z + d[3]
				local ng = gx + s.cost
				local k = key(nx, ny, nz)
				local old = g[k]
				if (not old or ng < old - 1e-9) and ng + h(nx, ny, nz) <= maxlen and open(nx, ny, nz) then
					local ok = true
					for _, v in ipairs(s.via) do
						if not open(x + v[1], y + v[2], z + v[3]) then ok = false; break end
					end
					if ok then
						g[k] = ng
						push(heap, ng + W * h(nx, ny, nz), nx, ny, nz, ng)
					end
				end
			end
			n = n + 1
			if n > limit then return nil end
			if step and n % 200 == 0 then step() end
		end
	end
	return nil
end

return M
