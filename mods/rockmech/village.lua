-- rockmech/village.lua
-- 村莊配置（新的隨機、自訂世界）：營地不再是一整片混凝土地坪，而是沿著道路分散的店家，像 Minecraft 的村莊。
-- 這裡只決定「路在哪、每家店的地塊在哪、面向哪」（純計算，由種子和地形決定，每次算出來都一樣）；蓋房子在各店的建造函式。
--
-- 道路：主路從村莊中心往兩側各延伸約 120 m，每步 4 m，方向照雜訊緩慢彎曲；遇到陡的方向就改走比較緩的方向
--   （每步試 ±0°、±20°、±40°，挑坡度最緩、又不太偏離原方向的）。主路上再長出 2–3 條岔路（各 40–80 m）。
-- 地塊：店家照清單（LOTS）一家一家沿路找位置：路的左右兩側、離路邊 2 m，面向道路；
--   地塊內地面高差 ≤ MAX_RELIEF m、不壓到道路和別的地塊（各留 3 m）。找不到就退到離路遠一點、或放寬高差再找。
-- 回傳 {roads = {{points = {{x, z}, …}}, …}, lots = {{kind, x, z（地塊中心）, w, d（沿路寬、垂直路深）, rot（0..3，門朝 +z 轉幾個 90°）,
--   y（地塊整地後的地面高度）}, …}}

local V = {}

local STEP = 4
local MAX_RELIEF = 3
local STREET_HALF = 56      -- 主街半長 (m)：店家沿主街兩側排（小鎮）
-- 店家（kind、沿路寬 w、深 d）。順序 = 找位置的順序（大的先找）
-- 小店：地塊 10 × 11 → 店面外牆 8 × 7、室內 7 × 5（使用者 2026-11-16：室內深 3 格太小）
V.LOTS = {
	{kind = "vehicle_dealer", w = 16, d = 22},     -- 重型機械車輛商：後面是玻璃正面的展售店（7 m 深），前面是交車區（兩台車），接著道路
	{kind = "receiving", w = 8, d = 14},           -- 收料場：收料車、地磅
	{kind = "garage", w = 14, d = 12},             -- 修車廠：工房＋待修空地
	{kind = "lecture_hall", w = 13, d = 10},       -- 大學講堂
	-- 房型（career.lua 的 HOUSE）：小屋外牆 9 × 6 → 地塊 11 × 9；中屋 13 × 8 → 15 × 11；兩層大屋 13 × 8＋側翼 → 15 × 14
	-- （左右各留 1 m 屋簷、正面留 2 m 門口）
	{kind = "consulting", w = 15, d = 14},         -- 工程顧問公司（採礦設備）：兩層大屋
	{kind = "staffing", w = 15, d = 14},           -- 人力派遣：操作員宿舍（長椅在屋裡）：兩層大屋
	{kind = "tech_office", w = 15, d = 11},        -- 技師事務所（最多三位技師）：中屋
	{kind = "research", w = 15, d = 11},           -- 研究所（地質師、經濟分析師）：中屋
	{kind = "tech_office", w = 11, d = 9},         -- 第二間技師事務所（一位）：小屋
	{kind = "blasting", w = 11, d = 9},            -- 爆破器材行：小屋
	{kind = "hardware", w = 11, d = 9},            -- 五金工具行：小屋
	{kind = "crusher", w = 12, d = 12, outer = true},      -- 收煤站（破碎站）：一律在小鎮最外圍（其他店都排好，再往外找）
}

local function hash(a, b, seed)
	local v = math.sin(a * 127.1 + b * 311.7 + seed * 74.7) * 43758.5453
	return v - math.floor(v)
end
-- 平滑雜訊 0..1（格點間距 L m 的雙線性內插）：整地邊界彎彎曲曲，不要一條直線
local function vnoise(x, z, L, seed)
	local fx, fz = x / L, z / L
	local ix, iz = math.floor(fx), math.floor(fz)
	local tx, tz = fx - ix, fz - iz
	tx, tz = tx * tx * (3 - 2 * tx), tz * tz * (3 - 2 * tz)
	local a, b = hash(ix, iz, seed), hash(ix + 1, iz, seed)
	local c, d = hash(ix, iz + 1, seed), hash(ix + 1, iz + 1, seed)
	return (a + (b - a) * tx) + ((c + (d - c) * tx) - (a + (b - a) * tx)) * tz
end

-- ground(x, z)：地面高度（公式地形）。路照地形自由彎曲；只有建築正前方那一段是正方向（V.plan 的門前路）
local CORE = 0
local HALF = math.pi / 2
local function grow_road(ground, x, z, ang, steps, seed, id, cx, cz)
	local pts = {{x, z}}
	local straight = 0
	for i = 1, steps do
		local core_zone = (x - (cx or 0)) ^ 2 + (z - (cz or 0)) ^ 2 < CORE * CORE
		local choices
		if core_zone then
			ang = math.floor(ang / HALF + 0.5) * HALF
			straight = straight + 1
			choices = straight >= 3 and {0, HALF, -HALF} or {0}
		else
			ang = ang + (hash(i, id, seed) - 0.5) * 0.35          -- 緩慢彎曲
			choices = {0, 0.35, -0.35, 0.7, -0.7}
		end
		local best, bscore
		for _, da in ipairs(choices) do
			local a = ang + da
			local nx, nz = x + STEP * math.sin(a), z + STEP * math.cos(a)
			local grade = math.abs(ground(nx, nz) - ground(x, z)) / STEP
			local score = grade + (core_zone and 0.25 or 0.15) * math.abs(da)
			if not bscore or score < bscore then best, bscore = a, score end
		end
		if core_zone and best ~= ang then straight = 0 end
		ang = best
		x, z = x + STEP * math.sin(ang), z + STEP * math.cos(ang)
		pts[#pts + 1] = {math.floor(x + 0.5), math.floor(z + 0.5)}
	end
	return pts, ang
end

-- 兩點之間的路段格子（每 1 m）
local function road_cells(roads)
	local cells = {}
	for _, r in ipairs(roads) do
		for i = 2, #r.points do
			local a, b = r.points[i - 1], r.points[i]
			local n = math.max(math.abs(b[1] - a[1]), math.abs(b[2] - a[2]))
			for k = 0, n do
				local x = math.floor(a[1] + (b[1] - a[1]) * k / math.max(1, n) + 0.5)
				local z = math.floor(a[2] + (b[2] - a[2]) * k / math.max(1, n) + 0.5)
				for dx = -1, 1 do for dz = -1, 1 do cells[(x + dx) .. "," .. (z + dz)] = true end end      -- 路寬 3 m
			end
		end
	end
	return cells
end
V.road_cells = road_cells

-- 道路縱斷面（rockmech.roadprofile）：每條路沿中線每 1 m 一點（r.line = {{x, z}, …}）、路面高程 r.h（最上面那格的頂面），
-- 坡度上限 ROAD_GRADE（門前路、接到門前的短路 DRIVE_GRADE），短距離平滑。路面照這個高度鋪（不滿格的柏油），
-- 橫向是平的；比地面高就填、低就挖，路邊再做 1:1 的邊坡（V.build_ground）
local ROAD_GRADE, DRIVE_GRADE = 0.08, 0.15
local function road_line(r)
	local RP = rockmech.roadprofile
	local pts = RP.resample(r.points, 1)
	local line = {}
	for i, p in ipairs(pts) do line[i] = {math.floor(p.x * 10 + 0.5) / 10, math.floor(p.z * 10 + 0.5) / 10} end
	return line
end
-- 路面高程：最近的中線點（d 以內；沒有縱斷面的舊配置回傳 nil）
local function height_on(roads, x, z, d)
	local best, h = (d or 3) ^ 2, nil
	for _, r in ipairs(roads) do
		if r.h then
			for i, q in ipairs(r.line) do
				local dd = (q[1] - x) ^ 2 + (q[2] - z) ^ 2
				if dd < best then best, h = dd, r.h[i] end
			end
		end
	end
	return h
end
-- 設計一條路的縱斷面：ground(x, z) 是地面那格的高度（頂面 = ground + 1）；fixed(i, q) 回傳固定的高程或 nil
local function design_road(r, ground, grade, fixed_of, smooth, curve)
	r.line = road_line(r)
	local g, fixed = {}, {}
	for i, q in ipairs(r.line) do
		g[i] = ground(q[1], q[2]) + 1
		local f = fixed_of and fixed_of(i, q, #r.line)
		if f then fixed[i] = f end
	end
	local h = rockmech.roadprofile.design(g, {grade = grade, fixed = fixed, smooth = smooth or 6, curve = curve or 3})
	r.h = {}
	for i, v in ipairs(h) do r.h[i] = math.floor(v * 100 + 0.5) / 100 end
end
-- 路面每一格的高程：key → {h, d2}（離最近的中線點的距離平方）
local function road_heights(roads)
	local out = {}
	for _, r in ipairs(roads) do
		if r.h then
			for i, q in ipairs(r.line) do
				local cx, cz = math.floor(q[1] + 0.5), math.floor(q[2] + 0.5)
				for dx = -2, 2 do for dz = -2, 2 do
					local x, z = cx + dx, cz + dz
					local d2 = (x - q[1]) ^ 2 + (z - q[2]) ^ 2
					local k = x .. "," .. z
					local o = out[k]
					if not o or d2 < o[2] then out[k] = {r.h[i], d2} end
				end end
			end
		end
	end
	return out
end

-- 地塊的四個角（rot：門朝 +z 轉幾個 90°；w 沿路、d 垂直路）
local function lot_rect(L)
	local w, d = L.w, L.d
	if L.rot % 2 == 1 then w, d = d, w end
	return L.x - w / 2, L.z - d / 2, L.x + w / 2, L.z + d / 2
end
V.lot_rect = lot_rect
-- 地塊本地座標（dx 往右、dz 朝正面；跟 career_placer 一樣）的矩形 → 世界座標的 x1, z1, x2, z2（沿座標軸）
function V.local_rect(L, dx1, dx2, dz1, dz2)
	local r = L.rot % 4
	local fx, fz = ({0, 1, 0, -1})[r + 1], ({1, 0, -1, 0})[r + 1]
	local rx, rz = fz, -fx
	local xs, zs = {}, {}
	for _, dx in ipairs({dx1, dx2}) do for _, dz in ipairs({dz1, dz2}) do
		xs[#xs + 1] = L.x + dx * rx + dz * fx
		zs[#zs + 1] = L.z + dx * rz + dz * fz
	end end
	local up = unpack or table.unpack
	return math.min(up(xs)), math.min(up(zs)), math.max(up(xs)), math.max(up(zs))
end
-- 車輛商：後面是展售店（本地 dz −hd+1 … −hd+7），前面是交車區（店門口外 1 m 到地塊正面）
function V.dealer_store(L)
	local hd = math.floor(L.d / 2)
	return -hd + 1, -hd + 7
end
function V.dealer_yard(L)
	local hw, hd = math.floor(L.w / 2), math.floor(L.d / 2)
	local _, zf = V.dealer_store(L)
	return V.local_rect(L, -hw + 1, hw - 1, zf + 1, hd - 1)      -- 緊接著店門口（中間不留草地）
end

-- 選址（參考 Luanti 的 settlements／mg_villages：先找適合的地點，不硬把地形削平）：出生點 R m 內、每 40 m 一個候選，
-- 看主街那條帶子（沿街 ±STREET_HALF、兩側 ±20 m 放街屋，每 8 m 取樣）高差最小的，東西向、南北向取比較平的；
-- 離出生點遠一點扣一點分。V.plan 的主街也照沿線比較平的方向，兩邊一致
-- cx, cz：找的範圍的中心（沒給：出生點）；分數加上離中心的距離
-- ok(x, z)（可省）：候選點能不能當小鎮中心（銅礦地圖：離礦體夠遠，career.lua）；都不行就照原本挑最平的
V.FOOT = STREET_HALF + 30      -- 小鎮佔地的半徑（主街半長＋兩側店家），選址避開東西用
function V.site(ground, R, cx, cz, ok)
	R = R or 500
	cx, cz = cx or 0, cz or 0
	local best, bx, bz
	local best2, bx2, bz2      -- 不管 ok 的最佳
	local function strip(x, z, ax)
		local lo, hi = math.huge, -math.huge
		for a = -STREET_HALF, STREET_HALF, 8 do for b = -20, 20, 8 do
			local h = ax and ground(x + a, z + b) or ground(x + b, z + a)
			lo, hi = math.min(lo, h), math.max(hi, h)
		end end
		return hi - lo
	end
	for dx = -R, R, 40 do for dz = -R, R, 40 do
		if dx * dx + dz * dz <= R * R then
			local x, z = cx + dx, cz + dz
			local score = math.min(strip(x, z, true), strip(x, z, false)) + math.sqrt(dx * dx + dz * dz) / 100
			if not best2 or score < best2 then best2, bx2, bz2 = score, x, z end
			if (not ok or ok(x, z)) and (not best or score < best) then best, bx, bz = score, x, z end
		end
	end end
	if not best then bx, bz = bx2, bz2 end
	return bx or cx, bz or cz
end

-- strike：地層走向的方位角（度），有的話主街沿走向（小鎮沿著走向的谷地發展）
function V.plan(ground, seed, cx, cz, strike)
	cx, cz = cx or 0, cz or 0
	seed = (seed or 0) % 997
	local roads = {}
	-- 主街（小鎮中心）：正東西或正南北的直街，長 2 × STREET_HALF，取沿線地形起伏小的那個方向；
	-- 兩端再接照地形彎的路往外
	local function line_relief(sx, sz)
		local lo, hi = math.huge, -math.huge
		for t = -STREET_HALF, STREET_HALF, STEP do
			local h = ground(cx + sx * t, cz + sz * t)
			lo, hi = math.min(lo, h), math.max(hi, h)
		end
		return hi - lo
	end
	local sx, sz = 1, 0
	if strike then
		local a = math.rad(strike)
		if math.abs(math.cos(a)) > math.abs(math.sin(a)) then sx, sz = 0, 1 end
	elseif line_relief(0, 1) < line_relief(1, 0) then sx, sz = 0, 1 end
	local street = {}
	for t = -STREET_HALF, STREET_HALF, STEP do street[#street + 1] = {cx + sx * t, cz + sz * t} end
	local a0 = math.atan2(sx, sz)      -- grow_road：x += sin(a)、z += cos(a)
	local p1 = grow_road(ground, cx + sx * STREET_HALF, cz + sz * STREET_HALF, a0, 20, seed, 1, cx, cz)
	local p2 = grow_road(ground, cx - sx * STREET_HALF, cz - sz * STREET_HALF, a0 + math.pi, 20, seed, 2, cx, cz)
	-- 主路：p2 反過來、主街、p1
	local main = {}
	for i = #p2, 2, -1 do main[#main + 1] = p2[i] end
	local s1 = #main + 1
	for _, p in ipairs(street) do main[#main + 1] = p end
	local s2 = #main
	for i = 2, #p1 do main[#main + 1] = p1[i] end
	roads[1] = {points = main, main = true}
	design_road(roads[1], ground, ROAD_GRADE)
	-- 橫街：從主街兩端垂直分出去（十字或丁字路口），先直走 CROSS m，再順著地形往外長。
	-- 一端兩側都有（十字），另一端只有一側（丁字）。主街中段不分岔，街屋才排得整齊
	local CROSS = 32
	local b = 0
	local both = hash(3, 4, seed) < 0.5 and 1 or -1
	for _, e in ipairs({1, -1}) do
		local ex, ez = cx + sx * e * STREET_HALF, cz + sz * e * STREET_HALF
		local sides = (e == both) and {1, -1} or {hash(e, 6, seed) < 0.5 and 1 or -1}
		for _, sd in ipairs(sides) do
			b = b + 1
			local nx, nz = sd * sz, -sd * sx
			local pts = {}
			for t = 0, CROSS, STEP do pts[#pts + 1] = {ex + nx * t, ez + nz * t} end
			local last = pts[#pts]
			local tail = grow_road(ground, last[1], last[2], math.atan2(nx, nz), 6 + math.floor(hash(b, 7, seed) * 8), seed, 10 + b, cx, cz)
			for i = 2, #tail do pts[#pts + 1] = tail[i] end
			local r = {points = pts}
			local h0 = height_on(roads, ex, ez)          -- 路口接主街的路面
			design_road(r, ground, ROAD_GRADE, function(i) if i == 1 then return h0 end end)
			roads[#roads + 1] = r
		end
	end
	-- 地塊
	local cells = road_cells(roads)
	local taken = {}
	local lots = {}
	-- 不壓到路（留 1 m）、跟別的地塊留 1 m（像小鎮一樣密）
	local function free(L)
		local x1, z1, x2, z2 = lot_rect(L)
		for x = math.floor(x1) - 1, math.ceil(x2) + 1 do for z = math.floor(z1) - 1, math.ceil(z2) + 1 do
			if taken[x .. "," .. z] then return false end
		end end
		for x = math.floor(x1) - 1, math.ceil(x2) + 1 do for z = math.floor(z1) - 1, math.ceil(z2) + 1 do
			if cells[x .. "," .. z] then return false end
		end end
		return true
	end
	local function relief(L)
		local x1, z1, x2, z2 = lot_rect(L)
		local lo, hi, hs = math.huge, -math.huge, {}
		for x = math.floor(x1), math.ceil(x2), 2 do for z = math.floor(z1), math.ceil(z2), 2 do
			local h = ground(x, z)
			lo, hi = math.min(lo, h), math.max(hi, h)
			hs[#hs + 1] = h
		end end
		table.sort(hs)
		return hi - lo, hs[math.floor(#hs / 2) + 1]
	end
	-- 候選位置：所有道路每個點、左右兩側
	local cand = {}
	for ri, r in ipairs(roads) do
		for i = 2, #r.points - 1 do
			local p, q = r.points[i], r.points[i + 1]
			local ang = math.atan2(q[1] - p[1], q[2] - p[2])
			for _, side in ipairs({1, -1}) do cand[#cand + 1] = {x = p[1], z = p[2], ang = ang, side = side, ri = ri, i = i} end
		end
	end
	-- 離中心近的先試（店家集中在村子中間）
	table.sort(cand, function(a, b)
		local da, db = (a.x - cx) ^ 2 + (a.z - cz) ^ 2, (b.x - cx) ^ 2 + (b.z - cz) ^ 2
		if da ~= db then return da < db end
		return a.ri * 1000 + a.i * 2 + a.side < b.ri * 1000 + b.i * 2 + b.side
	end)
	local function dist2(x, z) return (x - cx) ^ 2 + (z - cz) ^ 2 end
	-- 主街的街屋：兩側（side）各往兩端（dir）排，四個「排到哪裡」的游標（沿街距離，從中心起算）。
	-- 每家店放在離中心最近、還排得下的那個游標：沿街寬 w、門朝主街，地塊正面離路邊 1 m（free 的間距），店與店隔 1 m。
	-- 地不平（高差、門口跟街面差太多）就往外跳 2 m 再試，排到主街盡頭就換下一個游標
	local fronts = {}
	for _, side in ipairs({1, -1}) do for _, dir in ipairs({1, -1}) do fronts[#fronts + 1] = {side = side, dir = dir, cur = 0} end end
	local function place_on_street(spec)
		table.sort(fronts, function(a, b) return a.cur < b.cur end)
		for _, f in ipairs(fronts) do
			while f.cur + spec.w <= STREET_HALF do
				local along = f.dir * (f.cur + spec.w / 2)
				local nx, nz = f.side * sz, -f.side * sx              -- 主街的法線（往地塊那一側）
				local face = math.atan2(-nx, -nz)                       -- 門朝主街
				local rot = math.floor(((face / (math.pi / 2)) % 4) + 0.5) % 4
				-- 路寬 3 m（中線 ±1）、地塊離路留 1 m：地塊邊緣在中線外 3 m 以上（進位，不會差半格壓到）
				local off = math.ceil(3 + spec.d / 2)
				local L = {kind = spec.kind, w = spec.w, d = spec.d, rot = rot, street = true}
				L.x = math.floor(cx + sx * along + 0.5) + nx * off
				L.z = math.floor(cz + sz * along + 0.5) + nz * off
				if free(L) then
					local r, med = relief(L)
					local sgx, sgz = cx + sx * along, cz + sz * along
					local sh = height_on(roads, sgx, sgz)
					if r <= MAX_RELIEF + 1 and math.abs((sh and sh - 1 or ground(sgx, sgz)) - med) <= 1.5 then
						L.y = math.floor(med + 0.5)
						f.cur = f.cur + spec.w + 1
						return L
					end
				end
				f.cur = f.cur + 2
			end
		end
	end
	for _, spec in ipairs(V.LOTS) do
	if not (V.skip and V.skip[spec.kind]) then      -- 不蓋的店（有堆置處的地圖沒有收煤站，career.lua 設 V.skip）
		local placed = not spec.outer and place_on_street(spec) or nil
		-- 最外圍：離中心最遠那家店再往外 10 m 以上
		local min_d2 = 0
		if spec.outer then
			local m = 0
			for _, L in ipairs(lots) do m = math.max(m, math.sqrt(dist2(L.x, L.z))) end
			min_d2 = (m + 10) ^ 2
		end
		for pass = 1, placed and 0 or 3 do
			local lim, off = MAX_RELIEF + (pass - 1) * 2, 0.5 + (pass - 1) * 3
			for _, c in ipairs(cand) do
				if dist2(c.x, c.z) >= min_d2 then
				-- 面向道路：門朝向路，rot 照路的垂直方向取最近的 90°
				local nx, nz = c.side * math.cos(c.ang), -c.side * math.sin(c.ang)       -- 路的法線（往地塊那一側）
				local face = math.atan2(-nx, -nz)                                        -- 門朝路
				local rot = math.floor(((face / (math.pi / 2)) % 4) + 0.5) % 4
				local L = {kind = spec.kind, w = spec.w, d = spec.d, rot = rot}
				local dd = (rot % 2 == 1) and spec.w or spec.d
				local dist = 1.5 + off + dd / 2
				L.x, L.z = math.floor(c.x + nx * dist + 0.5), math.floor(c.z + nz * dist + 0.5)
				if free(L) then
					local r, med = relief(L)
					-- 門前那段路的地面跟地塊差 1.5 m 以內（不要門口對著山壁或懸崖）
					local fx, fz = ({0, 1, 0, -1})[rot + 1], ({1, 0, -1, 0})[rot + 1]
					local hd = ((rot % 2 == 1) and spec.w or spec.d) / 2 + 2
					local ok = true
					for _, k in ipairs({-0.4, 0, 0.4}) do
						local hw2 = ((rot % 2 == 1) and spec.d or spec.w) * k
						local gx, gz = L.x + fx * hd + fz * hw2, L.z + fz * hd - fx * hw2
						if math.abs(ground(gx, gz) - med) > 1.5 then ok = false end
					end
					if ok and r <= lim then
						L.y = math.floor(med + 0.5)
						L.rx, L.rz = c.x, c.z          -- 接到的路上那一點（門前路從這裡接）
						placed = L
						break
					end
				end
				end
			end
			if placed then break end
		end
		if placed then
			lots[#lots + 1] = placed
			local x1, z1, x2, z2 = lot_rect(placed)
			for x = math.floor(x1), math.ceil(x2) do for z = math.floor(z1), math.ceil(z2) do taken[x .. "," .. z] = true end end
		end
		if placed and not placed.street then      -- 主街的街屋門口就是主街，不用另外拉門前路
			-- 門前路：沿著建築正面、正東西或正南北的一段直路（中線在正面外 2 m，寬 3 m、長 = 建築寬），接到彎曲的路上
			local r = placed.rot
			local fx, fz = ({0, 1, 0, -1})[r + 1], ({1, 0, -1, 0})[r + 1]
			local wx, wz = fz, -fx
			local hd = ((r % 2 == 1) and placed.w or placed.d) / 2 + 2      -- 中心到門前路中線
			local hw = ((r % 2 == 1) and placed.d or placed.w) / 2          -- 正面的半寬
			local mx, mz = placed.x + fx * hd, placed.z + fz * hd
			local seg = {points = {{math.floor(mx - wx * hw + 0.5), math.floor(mz - wz * hw + 0.5)},
				{math.floor(mx + wx * hw + 0.5), math.floor(mz + wz * hw + 0.5)}}, front = true}
			-- 門前路跟地塊一樣高；接到路上那一段：一頭是門前、一頭是那條路的路面
			local ly = placed.y + 1
			local hr = height_on(roads, placed.rx, placed.rz)
			design_road(seg, ground, DRIVE_GRADE, function() return ly end, 0, 0)
			roads[#roads + 1] = seg
			-- 離路比較遠（第 2、3 輪往外退）：門前路中點拉一段接到路上
			local link = {points = {{math.floor(mx + 0.5), math.floor(mz + 0.5)}, {placed.rx, placed.rz}}, front = true}
			design_road(link, ground, DRIVE_GRADE, function(i, q, n) if i == 1 then return ly elseif i == n then return hr end end, 0, 1)
			roads[#roads + 1] = link
			for k in pairs(road_cells({seg, link})) do cells[k] = true end
			placed.rx, placed.rz = nil, nil
		end
	end
	end
	return {roads = roads, lots = lots, cx = cx, cz = cz}
end

-- 鋪路、整地（VoxelManip：不算開挖，天然邊坡照舊）。plan：V.plan 的結果；done()：做完呼叫
--   路：3 m 寬，路面是壓實碎石，高度照當地地面（順著地形），路上 4 m 內的樹、草清掉
--   地塊（外推 1 m）：整平到 L.y，高的削掉（12 m 內）、低的用表土填，表面是表土
function V.build_ground(plan, done, progress)
	local x1, z1, x2, z2 = math.huge, math.huge, -math.huge, -math.huge
	local function grow(x, z) x1, z1, x2, z2 = math.min(x1, x), math.min(z1, z), math.max(x2, x), math.max(z2, z) end
	local cells = road_cells(plan.roads)
	for k in pairs(cells) do
		local x, z = k:match("^(%-?%d+),(%-?%d+)$")
		grow(tonumber(x) - 10, tonumber(z) - 10); grow(tonumber(x) + 10, tonumber(z) + 10)
	end
	for _, L in ipairs(plan.lots) do local a, b, c, d = lot_rect(L); grow(a - 10, b - 10); grow(c + 10, d + 10) end
	local sy = math.floor(rockmech.cfg.surface_y or 0)
	-- 高度範圍：地塊高度和地形起伏以內（不要整根 180 m 都生成，進遊戲比較快）
	local ylo, yhi = sy, sy
	for _, L in ipairs(plan.lots) do ylo, yhi = math.min(ylo, L.y), math.max(yhi, L.y) end
	local H = rockmech.cfg.terrain and rockmech.cfg.terrain.h or 30
	local pmin = {x = math.floor(x1), y = ylo - 16, z = math.floor(z1)}
	local pmax = {x = math.ceil(x2), y = math.max(yhi, sy + H) + 24, z = math.ceil(z2)}
	local total
	core.emerge_area(pmin, pmax, function(_, _, left)
		total = total or (left + 1)
		if progress then progress(1 - left / total) end
		if left > 0 then return end
		local vm = core.get_voxel_manip()
		local e1, e2 = vm:read_from_map(pmin, pmax)
		local area = VoxelArea:new({MinEdge = e1, MaxEdge = e2})
		local data = vm:get_data()
		local c_air = core.get_content_id("air")
		local c_soil = core.get_content_id("rockmech:topsoil")
		local c_road = core.get_content_id(rockmech.ASPHALT)      -- 街道鋪柏油
		-- 地面：從上往下第一個走得上去、不是樹（樹幹、樹葉、蘋果）的方塊
		local skip = {}
		for _, n in ipairs({"default:tree", "default:leaves", "default:apple", "rockmech:grass"}) do
			if core.registered_nodes[n] then skip[core.get_content_id(n)] = true end
		end
		local function solid(c)
			if c == c_air or skip[c] then return false end
			local d = core.registered_nodes[core.get_name_from_content_id(c)]
			return d and d.walkable ~= false
		end
		-- 村莊範圍（道路、地塊各外推 2 m）裡不滿 1 m 的薄表土先拿掉：路面、地塊都在整格的地面上，路不會比旁邊高出一截
		local thin = {}
		for k = 1, (rockmech.RUBBLE_LEVELS or 8) - 1 do
			local n = "rockmech:topsoil_" .. k
			if core.registered_nodes[n] then thin[core.get_content_id(n)] = true end
		end
		-- strip：順便把薄表土、樹拿掉（只在村莊範圍 margin 裡做；其他地方薄表土算地面，整地範圍的外框才不會留一圈直線的台階）
		local function top_at(x, z, strip)
			if not area:contains(x, pmin.y, z) then return nil end
			for y = pmax.y, pmin.y, -1 do
				local i = area:index(x, y, z)
				local c = data[i]
				if strip and (thin[c] or skip[c]) then data[i] = c_air
				elseif not skip[c] and (thin[c] or solid(c)) then return y end
			end
		end
		-- 範圍的外緣照雜訊彎曲（離路 2–6 m、離地塊 3–7 m）：薄表土拿掉的邊界不會是一條直線
		local margin = {}
		local function edge_r(x, z, base) return base + 4 * vnoise(x, z, 9, 17) end
		for k in pairs(cells) do
			local x, z = k:match("^(%-?%d+),(%-?%d+)$")
			x, z = tonumber(x), tonumber(z)
			for dx = -6, 6 do for dz = -6, 6 do
				local r = edge_r(x + dx, z + dz, 2)
				if dx * dx + dz * dz <= r * r then margin[(x + dx) .. "," .. (z + dz)] = true end
			end end
		end
		for _, L in ipairs(plan.lots) do
			local a, b, c, d = lot_rect(L)
			for x = math.floor(a) - 7, math.ceil(c) + 7 do for z = math.floor(b) - 7, math.ceil(d) + 7 do
				local ex, ez = math.max(a - x, 0, x - c), math.max(b - z, 0, z - d)
				local r = edge_r(x, z, 3)
				if ex * ex + ez * ez <= r * r then margin[x .. "," .. z] = true end
			end end
		end
		for k in pairs(margin) do
			local x, z = k:match("^(%-?%d+),(%-?%d+)$")
			top_at(tonumber(x), tonumber(z), true)
		end
		-- 村莊範圍（道路、地塊外推 8 m）的地表：裸露的岩石表面一層換成表土（郊外照舊有露頭）
		local bonded = {}
		local liths = rockmech.cfg.lithologies or {}
		for name in pairs(core.registered_nodes) do
			local lith = rockmech.lith_of_node and rockmech.lith_of_node[name]
			if lith and not (liths[lith] and (liths[lith].ore or liths[lith].bare)) then bonded[core.get_content_id(name)] = true end    -- 礦石露頭照舊露著
		end
		local S = rockmech.cfg.strata
		local function bare(x, z) return S and S.pods and rockmech.stress.pod_bare(S, x, z) end     -- 煤透鏡的露頭那一片是裸地（stress.pod_bare）
		local wide = {}
		for k in pairs(cells) do
			local x, z = k:match("^(%-?%d+),(%-?%d+)$")
			x, z = tonumber(x), tonumber(z)
			for dx = -8, 8, 1 do for dz = -8, 8, 1 do wide[(x + dx) .. "," .. (z + dz)] = true end end
		end
		for _, L in ipairs(plan.lots) do
			local a, b, c, d = lot_rect(L)
			for x = math.floor(a) - 11, math.ceil(c) + 11 do for z = math.floor(b) - 11, math.ceil(d) + 11 do wide[x .. "," .. z] = true end end      -- 含緩坡（外推 10 m）
		end
		for k in pairs(wide) do
			local x, z = k:match("^(%-?%d+),(%-?%d+)$")
			x, z = tonumber(x), tonumber(z)
			if area:contains(x, pmin.y, z) then
				local t = top_at(x, z)
				if t then
					local i = area:index(x, t, z)
					if bonded[data[i]] and not bare(x, z) then data[i] = c_soil end
				end
			end
		end
		local function clear_above(x, y, z, h)
			for yy = y + 1, math.min(pmax.y, y + h) do data[area:index(x, yy, z)] = c_air end
		end
		-- 單格凸塊：種樹那一欄的表土是整格、旁邊是薄的，薄的拿掉、樹清掉以後那一欄比四周高一格。
		-- 比四個鄰格都高的欄，最上面那格拿掉（做兩輪）
		for _ = 1, 2 do
			local tops = {}
			for k in pairs(wide) do
				local x, z = k:match("^(%-?%d+),(%-?%d+)$")
				tops[k] = top_at(tonumber(x), tonumber(z))
			end
			for k, t in pairs(tops) do
				local x, z = k:match("^(%-?%d+),(%-?%d+)$")
				x, z = tonumber(x), tonumber(z)
				local hi, n = -math.huge, 0
				for _, d in ipairs({{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) do
					local u = tops[(x + d[1]) .. "," .. (z + d[2])]
					if u then hi = math.max(hi, u); n = n + 1 end
				end
				if t and n == 4 and t > hi then data[area:index(x, t, z)] = c_air end
			end
		end
		-- 地塊外圍 10 m 做 1:1 的緩坡（不要垂直切壁）：離地塊 d m 的地面限制在 L.y ± d 之間，高的削、低的填，表面是表土。
		-- 距離用圓角（歐氏）再乘上雜訊，坡腳是彎曲的線，不是一圈方框
		for _, L in ipairs(plan.lots) do
			local a, b, c, d = lot_rect(L)
			local xa, za, xb, zb = math.floor(a) - 1, math.floor(b) - 1, math.ceil(c) + 1, math.ceil(d) + 1
			for x = xa - 10, xb + 10 do for z = za - 10, zb + 10 do
				local ex, ez = math.max(xa - x, 0, x - xb), math.max(za - z, 0, z - zb)
				local dd = math.floor(math.sqrt(ex * ex + ez * ez) * (0.7 + 0.6 * vnoise(x, z, 7, 23)) + 0.5)
				if dd >= 1 and area:contains(x, pmin.y, z) then
					local t = top_at(x, z)
					if t then
						local hi, lo = L.y + dd, L.y - dd
						if t > hi then
							for y = hi + 1, t do data[area:index(x, y, z)] = c_air end
							data[area:index(x, hi, z)] = c_soil
						elseif t < lo then
							for y = t, lo do data[area:index(x, y, z)] = c_soil end
						end
					end
				end
			end end
		end
		-- 地塊
		local lotted = {}
		for _, L in ipairs(plan.lots) do
			local a, b, c, d = lot_rect(L)
			for x = math.floor(a) - 1, math.ceil(c) + 1 do for z = math.floor(b) - 1, math.ceil(d) + 1 do
				local t = top_at(x, z) or L.y
				for y = math.min(t, L.y) - 0, L.y do
					local i = area:index(x, y, z)
					if y > t or y == L.y then data[i] = c_soil end
				end
				clear_above(x, L.y, z, 12)
				lotted[x .. "," .. z] = true
			end end
		end
		-- 路：有縱斷面（新的配置）就照設計高程鋪：路面那格是不滿格的柏油（頂面 = 設計高程），底下用表土填到地面，上面挖掉；
		-- 舊的配置照舊貼著地面
		local RH = road_heights(plan.roads)
		local NL = rockmech.RUBBLE_LEVELS or 8
		local c_lev = {}
		for k = 1, NL do c_lev[k] = core.get_content_id(rockmech.asphalt_with_level(k)) end
		local surf = {}          -- 鋪好的路面高程（路肩用）
		for k in pairs(cells) do
			if not lotted[k] then
				local x, z = k:match("^(%-?%d+),(%-?%d+)$")
				x, z = tonumber(x), tonumber(z)
				local t = top_at(x, z)
				local rh = RH[k]
				if t and rh and area:contains(x, math.ceil(rh[1]) + 4, z) and area:contains(x, math.ceil(rh[1]) - 16, z) then
					local S = rh[1]
					local yb = math.ceil(S) - 1
					local lv = math.floor((S - yb) * NL + 0.5)
					if lv <= 0 then yb, lv = yb - 1, NL end
					for y = t + 1, yb - 1 do data[area:index(x, y, z)] = c_soil end      -- 填
					for y = yb + 1, math.max(t, yb) do data[area:index(x, y, z)] = c_air end      -- 挖
					data[area:index(x, yb, z)] = c_lev[lv]
					clear_above(x, yb, z, 4)
					surf[k] = S
				elseif t then
					data[area:index(x, t, z)] = c_road
					clear_above(x, t, z, 4)
				end
			end
		end
		-- 路肩：路邊 3 m 內（不是路、不是地塊）的地面限制在 路面 ± 離路邊的距離（1:1 邊坡），高的削掉、低的用表土填
		local side = {}
		for k, S in pairs(surf) do
			local x, z = k:match("^(%-?%d+),(%-?%d+)$")
			x, z = tonumber(x), tonumber(z)
			for dx = -3, 3 do for dz = -3, 3 do
				local q = (x + dx) .. "," .. (z + dz)
				if not cells[q] and not lotted[q] then
					local d = math.sqrt(dx * dx + dz * dz)
					local o = side[q]
					if d <= 3.2 and (not o or d < o[2]) then side[q] = {S, d, x + dx, z + dz} end
				end
			end end
		end
		for _, o in pairs(side) do
			local S, d, x, z = o[1], o[2], o[3], o[4]
			local t = area:contains(x, pmin.y, z) and top_at(x, z)
			if t then
				local hi, lo = math.floor(S + d), math.ceil(S - d)       -- 地面頂面的上下限（取整往緩的那邊）
				if t + 1 > hi and area:contains(x, hi - 1, z) then
					for y = hi, math.min(t + 1, pmax.y) do data[area:index(x, y, z)] = c_air end      -- 連上面的草
					data[area:index(x, hi - 1, z)] = c_soil
				elseif t + 1 < lo and area:contains(x, lo - 1, z) then
					for y = t + 1, lo - 1 do data[area:index(x, y, z)] = c_soil end
				end
			end
		end
		-- 最後再平滑一次（地塊、緩坡、道路都做完以後；地塊本身不動）：比四個鄰格都高的欄拿掉最上面那格（道路往下一格重鋪），
		-- 比四個鄰格都低的單格凹洞填一格。做兩輪
		for _ = 1, 2 do
			local tops = {}
			for k in pairs(wide) do
				if not lotted[k] then
					local x, z = k:match("^(%-?%d+),(%-?%d+)$")
					tops[k] = top_at(tonumber(x), tonumber(z))
				end
			end
			for k, t in pairs(tops) do
				local x, z = k:match("^(%-?%d+),(%-?%d+)$")
				x, z = tonumber(x), tonumber(z)
				local hi, lo, n = -math.huge, math.huge, 0
				for _, d in ipairs({{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) do
					local q = (x + d[1]) .. "," .. (z + d[2])
					local u = tops[q] or (lotted[q] and nil)
					if u then hi, lo = math.max(hi, u), math.min(lo, u); n = n + 1 end
				end
				if t and n == 4 and not surf[k] then
					local road = cells[k]
					if t > hi then
						data[area:index(x, t, z)] = c_air
						if road then data[area:index(x, t - 1, z)] = c_road end
					elseif t < lo then
						data[area:index(x, t + 1, z)] = road and c_road or c_soil
					end
				end
			end
		end
		vm:set_data(data)
		vm:write_to_map(true)
		-- VoxelManip 寫入不會通知節理跡線：整個範圍標記重畫（岩石表面換成表土的地方，跡線才會消失）
		if rockmech.jointmesh and rockmech.jointmesh.dirty_box then rockmech.jointmesh.dirty_box(pmin, pmax) end
		if done then done() end
	end)
end

-- 存起來的村莊配置（mod storage "village_plan"）：建造時算一次，之後建築、NPC、保護、出生點都照它
local KEY = "village_plan"
local cache
function V.store(plan)
	cache = plan
	rockmech.collapse.storage:set_string(KEY, core.serialize({roads = plan.roads, lots = plan.lots, cx = plan.cx, cz = plan.cz}))
end
function V.get()
	if cache == nil then
		local s = rockmech.collapse.storage:get_string(KEY)
		cache = s ~= "" and core.deserialize(s) or false
	end
	return cache or nil
end
-- 第 n 個（預設第 1 個）kind 的地塊；沒有村莊回傳 nil
function rockmech.village_lot(kind, n)
	local P = V.get()
	if not P then return nil end
	local k = 0
	for _, L in ipairs(P.lots) do
		if L.kind == kind then
			k = k + 1
			if k == (n or 1) then return L end
		end
	end
end
-- 小鎮道路在 (x, z) 的路面高程（最近的中線點，3 m 內；舊的配置沒有縱斷面 → nil）：往電廠、相連地圖的路從這裡接
function V.road_height(x, z)
	local P = V.get()
	return P and height_on(P.roads, x, z) or nil
end
-- (x, z) 在不在村莊的地塊或道路上（保護、爆炸不炸村莊建築用）
function V.in_village(x, z, margin)
	local P = V.get()
	if not P then return false end
	margin = margin or 0
	for _, L in ipairs(P.lots) do
		local a, b, c, d = lot_rect(L)
		if x >= a - margin and x <= c + margin and z >= b - margin and z <= d + margin then return true end
	end
	return false
end

rockmech.village = V
return V
