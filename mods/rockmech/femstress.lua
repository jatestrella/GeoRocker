-- rockmech/femstress.lua
-- 開挖周圍彈性應力場（fem.lua）。
-- 地質羅盤點一格 → 以該格為中心讀 ±radius 的地圖，丟到背景執行緒解應力，解完用一兩行回報：
--   這一格的 σ1、σ3、FS（強度用現有的 Hoek-Brown 岩體強度，加張力截斷），以及範圍內臨空格最小的 FS。
-- 有臨空面的格取面上的應力（和崩落判定同一個數），內部的格取周圍 1 格內岩石格的平均。
-- 範圍外用粗網格（rockmech_fem_coarse）：先解大範圍的粗網格，它的位移當細網格的外緣，開口比範圍大也看得到。
-- 支護（岩栓、噴凝土）是面上的力，沿打設方向推進岩體。目前不含節理：岩體是均質彈性體。
-- 滿格碎石是軟的元素（rockmech_fem_rubble_e），岩壁收斂壓它就有水平與垂直的反力；貼著碎石的岩面照樣判定，碎石的應力當圍壓。
-- 參數在設定 rockmech_fem_*。
-- drive（rockmech_fem_drive）：由應力解決定崩落。開挖後排一次求解（同時只有一個工作，附近的開挖併在一起），
-- 解完檢查對著開挖空間的臨空面：取面上的應力（格中心看不到一格厚的梁的彎曲），與同一面相鄰的格平均以消掉角點奇異，
-- 拉力超過 σt 或軸差超過強度 → 該格變碎石，再解下一輪（最多 failure.max_cascade 輪）。
-- 檢查的面：對著開挖空間的面，加上離開挖點 NEAR 格內的所有臨空面（懸臂的拉力在上緣，上緣常常是天然地表）——
-- 後者只在觸發點真的挖過岩石時（砍樹、鏟土、放東西、碎石流動不算）；
-- 更遠的天然岩面不判定，避免別處的天然崖壁平白崩掉。

local cfg = rockmech.cfg
local fcfg = cfg.fem
local S = rockmech.S
local fem = rockmech.fem
core.register_async_dofile(rockmech.modpath .. "/fem.lua")

local function in_situ(job, c, sv)
	local th = math.rad(cfg.sH_azimuth or 0)
	local s2, c2, sc = math.sin(th) ^ 2, math.cos(th) ^ 2, math.sin(th) * math.cos(th)
	local sH, sh = rockmech.stress.horizontal({KH = cfg.KH, Kh = cfg.Kh, sH0 = cfg.sH0, sh0 = cfg.sh0, k0 = cfg.k0}, sv / 1000)
	sH, sh = sH * 1000, sh * 1000
	job.syy[c] = sv
	job.sxx[c] = s2 * sH + c2 * sh
	job.szz[c] = c2 * sH + s2 * sh
	job.sxz[c] = (sH - sh) * sc
end

-- 開挖前的地表：surface_y（挖掉的算回去，開挖才會放出應力）。生成時就有的露天坑是天然地形、已經平衡，
-- 坑裡的地表是坑的地面，否則一解就等於整個坑同時開挖
local has_terrain = cfg.solo and rockmech.stress.has_terrain(cfg)        -- 單機版：岩柱讀不到頂時用公式地形
local natural_surface = rockmech.stress.natural_surface
local function natural_top(x, z)
	local surface = cfg.surface_y or 0
	local h = cfg.open_pit and rockmech.stress.pit_surface(cfg.open_pit, surface, x, z)
	return h and math.floor(h) or surface
end

-- 支護（support.lua）→ job.press：力沿打設方向作用在面上。to_cell(世界 x, y, z) → 格索引或 nil；
-- scale = 1 m² 的力換成這個網格一面的壓力（粗網格 1/C²）
local function set_press(job, g, to_cell, scale)
	if not g.support then return end
	local sum = {}
	local pface = g.support.pface or {}
	for key, p0 in pairs(g.support.face) do
		local p = p0 - (pface[key] or 0)     -- 木柱在應力解裡是有勁度的元素，不是推力（make_job）
		local k = key % 8
		local i = (key - k) / 8 - 1
		local x = i % g.nx
		local r = (i - x) / g.nx
		local y = r % g.ny
		local c = to_cell(g.ox + x, g.oy + y, g.oz + (r - y) / g.ny)
		if c then sum[c * 8 + k] = (sum[c * 8 + k] or 0) + p * 1000 * scale end
	end
	local press, m = {}, 0
	for key, p in pairs(sum) do
		local k = key % 8
		press[m + 1], press[m + 2], press[m + 3] = (key - k) / 8, k, p
		m = m + 3
	end
	job.press = press
end

-- 土的參數表（下面 cid_tables 建）：粗網格、細網格都用，先宣告
local K0_SOIL, gamma_of_cid, soil_cid, soil_set, topsoil_f, cid_tables, gamma_s, fluid_f, fluid_g, rubble_lv_cid, water_cid

-- 粗網格（子模型的外圍）：同樣的格數，每格 C³ 公尺，一半以上是岩石就算實心。
-- 原點對齊 C 的倍數，附近的開挖共用同一個粗網格，上次的解當初始值。
-- 頂面對齊粗格（現地應力與重力才平衡，沒有開挖時 Δu = 0）。還沒生成的區塊：地表以下算岩石
local function make_coarse(pos)
	local C, r = fcfg.coarse, fcfg.radius
	local n = 2 * r + 1
	local half = r * C + (C - 1) / 2
	local function snap(v) return math.floor((v - half) / C + 0.5) * C end
	local a = {x = snap(pos.x), y = snap(pos.y), z = snap(pos.z)}
	local g = rockmech.collapse.read_grid(a, vector.add(a, n * C - 1))
	cid_tables()
	local job = {nx = n, ny = n, nz = n, h = C, a = a, solid = {}, sxx = {}, syy = {}, szz = {}, sxz = {},
		nu = fcfg.nu, tol = fcfg.tol, max_iter = fcfg.max_iter, blend = fcfg.coarse_blend, native = fcfg.native,
		soft = {}, soft_e = fcfg.rubble_e, soil = {}, gam = {}, soil_e = rockmech.materials.defaults("rockmech:topsoil").e_rel}
	-- 土佔多數的粗格是土元素（勁度、單位重、K0 跟細網格一樣）；以前一律當岩石，細網格的外緣在土裡幾乎是固定的
	local use_soil = fcfg.soil
	local gam_soil = gamma_s(soil_cid)
	local sy, sz = g.nx, g.nx * g.ny
	local data, bonded = g.data, g.bonded_of
	local rubble = fcfg.rubble_e > 0 and g.rubble_of or {}
	local ignore, surf = core.CONTENT_IGNORE, cfg.surface_y or 0
	local base = 1 + (a.x - g.ox) + (a.y - g.oy) * sy + (a.z - g.oz) * sz
	local mid = math.floor((C - 1) / 2)
	local gam_sum, gam_n = 0, 0
	for z = 0, n - 1 do for x = 0, n - 1 do
		local cx, cz = C * x + mid, C * z + mid
		local top = natural_top(a.x + cx, a.z + cz)
		local col = 1 + (a.x + cx - g.ox) + (a.z + cz - g.oz) * sz
		for ly = g.ny - 1, 0, -1 do
			if bonded[data[col + ly * sy]] then
				top = math.max(top, g.oy + ly)
				break
			end
		end
		-- 岩柱到讀進來的頂還沒完（高山底下、山體還沒生成）：天然地表當頂，還沒生成的格在它底下都算岩石
		local usurf = surf
		local tc = data[col + (g.ny - 1) * sy]
		if has_terrain and (bonded[tc] or tc == ignore) then
			top = math.max(top, natural_surface(cfg, a.x + cx, a.z + cz))
			usurf = math.max(surf, top)
		end
		local ktop = math.floor((top - a.y) / C)
		for y = 0, n - 1 do
			local c = 1 + x + y * n + z * n * n
			local count, loose, nsoil = 0, 0, 0
			for dz = 0, C - 1 do for dy = 0, C - 1 do
				local row = base + C * x + (C * y + dy) * sy + (C * z + dz) * sz
				local under = a.y + C * y + dy <= usurf
				for dx = 0, C - 1 do
					local id = data[row + dx]
					if bonded[id] or (under and id == ignore) then
						count = count + 1
						if use_soil and soil_set[id] then nsoil = nsoil + 1 end
					elseif rubble[id] == 1 then loose = loose + 1 end
				end
			end end
			local solid = 2 * count > C * C * C
			local soft = not solid and 2 * (count + loose) > C * C * C
			local is_soil = solid and 2 * nsoil > count
			job.solid[c] = solid or soft
			job.soft[c] = (soft or is_soil) or nil
			local lith = cfg.lithologies[g.lith_of[data[base + cx + (C * y + mid) * sy + cz * sz]]]
			local gamma = lith and lith.gamma or cfg.failure.gamma_other
			if solid and not is_soil then gam_sum, gam_n = gam_sum + gamma, gam_n + 1 end
			in_situ(job, c, gamma * C * math.max(0, ktop - y + 0.5))
			if soft then job.sxx[c], job.syy[c], job.szz[c], job.sxz[c] = 0, 0, 0, 0 end
			if is_soil then
				local sv = gam_soil * C * math.max(0, ktop - y + 0.5)
				job.soil[c], job.gam[c] = true, gam_soil * C
				job.syy[c], job.sxz[c], job.sxx[c], job.szz[c] = sv, 0, K0_SOIL * sv, K0_SOIL * sv
			end
		end
	end end
	job.gamma = C * (gam_n > 0 and gam_sum / gam_n or 25)    -- 單位立方體的方程式：γ·h，解出 Δu / h
	set_press(job, g, function(wx, wy, wz)
		local x, y, z = math.floor((wx - a.x) / C), math.floor((wy - a.y) / C), math.floor((wz - a.z) / C)
		if x >= 0 and y >= 0 and z >= 0 and x < n and y < n and z < n then return 1 + x + y * n + z * n * n end
	end, 1 / (C * C))
	return job
end

-- 上覆的鬆散材料（碎石、鬆土、崩積土、表土）的重量（collapse.lua 的 loose_of：cid → 厚度比例）：
--   頂面荷重 q = γ·h：岩石格正上方疊著的鬆散材料，h = 那一疊的厚度（不滿格照比例）
--   側向土壓 K₀·γ·z（Jaky：K₀ = 1 − sin φ，φ = 殘餘摩擦角）：靠在岩壁上的鬆散材料，z = 那一格中心到鬆散材料表面的深度
-- 天然表土（mapgen 鋪的，stress.natural_soil 算得出厚度）的重量也算進現地應力 σ₀，所以沒動過的地形兩邊抵銷、照樣平衡；
-- 剝掉表土等於卸載，堆上碎石等於加載。γ 用非岩性格的單位重（rockmech_failure_gamma_other）
local K0_S = 1 - math.sin(math.rad(cfg.slope.phi_r))
-- K0_SOIL：表土的 K₀（cid_tables 裡算：表土在 woodwork.lua 才註冊）
-- 材料表（materials.lua）的單位重、整格表土的 content id（第一次用到才查：內容 id 要等全部註冊完）
function cid_tables()
	if gamma_of_cid then return end
	gamma_of_cid, topsoil_f = {}, {}
	for name, def in pairs(core.registered_nodes) do
		local p = rockmech.materials.defaults(name)
		if p and p.kind == "soil" then gamma_of_cid[core.get_content_id(name)] = p.gamma end
		if def.groups and (def.groups.rockmech_topsoil or 0) > 0 then        -- 表土 → 厚度比例
			local k = tonumber(name:match("_(%d)$"))
			topsoil_f[core.get_content_id(name)] = k and k / rockmech.RUBBLE_LEVELS or 1
		end
	end
	soil_cid = core.get_content_id("rockmech:topsoil")
	-- 整格的土元素：表土和底土（woodwork.lua；底土就是頂面沒有草的表土）
	soil_set = {[soil_cid] = true}
	if core.registered_nodes["rockmech:subsoil"] then soil_set[core.get_content_id("rockmech:subsoil")] = true end
	K0_SOIL = 1 - math.sin(math.rad(rockmech.materials.defaults("rockmech:topsoil").phi))
	-- 穩定液（slurry.lua）：cid → 液面高度比例
	-- 其他流體（新拌混凝土，concrete.lua）：cid → 比例，fluid_g：cid → 單位重 γ（沒列的用穩定液的）
	fluid_f, fluid_g = {}, {}
	rubble_lv_cid, water_cid = {}, {}
	for name in pairs(rockmech.liquid_is_water or {}) do water_cid[core.get_content_id(name)] = true end
	for name, lv in pairs(rockmech.rubble_level or {}) do rubble_lv_cid[core.get_content_id(name)] = lv end
	for name, k in pairs(rockmech.slurry_level or {}) do fluid_f[core.get_content_id(name)] = k / rockmech.RUBBLE_LEVELS end
	for name, v in pairs(rockmech.fluid_extra or {}) do
		local cid = core.get_content_id(name)
		fluid_f[cid], fluid_g[cid] = v[1], v[2]
	end
end
function gamma_s(cid) return gamma_of_cid[cid] or cfg.failure.gamma_other end
-- 網格 g 的第 i 格（content id cid）液體的單位重：水和混合液照 param2（皂土比例的顏色快取，slurry.lua）內插，
-- 純穩定液、新拌混凝土照表
local function liq_gamma(g, i, cid)
	local GF = rockmech.SLURRY_GAMMA or 11
	if water_cid and water_cid[cid] then
		local GW = rockmech.WATER_GAMMA or 9.81
		return GW + ((g.p2 and g.p2[i] or 0) / 255) * (GF - GW)
	end
	return fluid_g[cid] or GF
end
-- 碎石孔隙液（世界座標的 hash）的單位重：成分記在 rockmech.slurry_wetc（沒有 = 純穩定液）
local function pore_gamma(h)
	local c = rockmech.slurry_wetc and rockmech.slurry_wetc[h]
	if not c then return rockmech.SLURRY_GAMMA or 11 end
	return rockmech.liquid_gamma(c)
end
-- 網格 g 裡 (gx, ly, gz) 那一欄、ly 那一格以上（含）的液柱重量 Σγ·h (kPa)，和 ly 頂面的深度 z、那一欄的臨界深度 hc；
-- ly 那一格不是液體就是 0。新拌混凝土照雙線性包絡線（見 make_job 的液壓那段）。
-- 液柱頂上被蓋住（溝壁破洞、洞穴頂、懸空的岩簷底下）：靜水壓看的是整片連通液體的液面，不是這一欄自己的高度——
-- 沿著連通的液體找最高的開口（上面是空氣的那一欄），從那裡算到這一欄液柱頂的壓力，再往下加這一欄自己的
local fluid_col
-- 泡滿液的碎石（孔隙和上面的空隙都滿，slurry.lua）：跟液體連通，液壓穿得過去
local function saturated(g, x, y, z, cid)
	local lv = rubble_lv_cid and rubble_lv_cid[cid]
	local wet = lv and rockmech.slurry_wet
	local w = wet and wet[core.hash_node_position({x = x + g.ox, y = y + g.oy, z = z + g.oz})]
	if not w then return false end
	return w >= math.floor((rockmech.RUBBLE_POROSITY or 0.35) * lv + 0.5) + rockmech.RUBBLE_LEVELS - lv
end
local function open_top(g, gx, yt, gz)
	local gsy, gsz = g.nx, g.nx * g.ny
	local air = core.CONTENT_AIR
	g._flr = g._flr or {}
	local i0 = 1 + gx + yt * gsy + gz * gsz
	if g._flr[i0] ~= nil then return g._flr[i0] end
	local seen, queue, best = {[i0] = true}, {{gx, yt, gz}}, false
	local k = 1
	while queue[k] and k <= 8000 do
		local c = queue[k]; k = k + 1
		local x, y, z = c[1], c[2], c[3]
		local up = y + 1 <= g.ny - 1 and g.data[1 + x + (y + 1) * gsy + z * gsz]
		if (not up or up == air) and (not best or y > best[2]) then best = {x, y, z} end
		for _, d in ipairs({{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, -1}}) do
			local nx_, ny_, nz_ = x + d[1], y + d[2], z + d[3]
			if nx_ >= 0 and ny_ >= 0 and nz_ >= 0 and nx_ < g.nx and ny_ < g.ny and nz_ < g.nz then
				local j = 1 + nx_ + ny_ * gsy + nz_ * gsz
				if not seen[j] and (fluid_f[g.data[j]] or saturated(g, nx_, ny_, nz_, g.data[j])) then
					seen[j] = true; queue[#queue + 1] = {nx_, ny_, nz_}
				end
			end
		end
	end
	for j in pairs(seen) do g._flr[j] = best end
	return best
end
-- 連通液面 o（open_top 找到的開口格）算到高度 yt 那一格頂面的液壓 (kPa)
local function head_at(g, o, yt)
	local GF = rockmech.SLURRY_GAMMA or 11
	local gsy, gsz = g.nx, g.nx * g.ny
	local ox, oz = o[1], o[3]
	if not fluid_f[g.data[1 + ox + o[2] * gsy + oz * gsz]] then          -- 開口是泡滿液的碎石：液面在它的頂
		return pore_gamma(core.hash_node_position({x = ox + g.ox, y = o[2] + g.oy, z = oz + g.oz})) * (o[2] - yt)
	end
	local ylow = o[2]
	while ylow - 1 >= yt + 1 and fluid_f[g.data[1 + ox + (ylow - 1) * gsy + oz * gsz]] do ylow = ylow - 1 end
	return fluid_col(g, ox, ylow, oz) + GF * (ylow - (yt + 1))
end
fluid_col = function(g, gx, ly, gz)
	local gsy, gsz = g.nx, g.nx * g.ny
	local function cid_at(y) return g.data[1 + gx + y * gsy + gz * gsz] end
	if not fluid_f or ly > g.ny - 1 or not fluid_f[cid_at(ly)] then return 0, 0, 0 end
	local GF = rockmech.SLURRY_GAMMA or 11
	local yt, yb = ly, ly
	while yt + 1 <= g.ny - 1 and fluid_f[cid_at(yt + 1)] do yt = yt + 1 end
	while yb - 1 >= 0 and fluid_f[cid_at(yb - 1)] do yb = yb - 1 end
	local H = 0
	for y = yb, yt do H = H + fluid_f[cid_at(y)] end
	local hc = H / 3
	local q, z = 0, 0
	-- 頂上蓋住：先加開口那一欄算到這一欄液柱頂（yt 的頂面）的壓力
	local above = yt + 1 <= g.ny - 1 and cid_at(yt + 1)
	if above and above ~= core.CONTENT_AIR and fluid_f[cid_at(yt)] >= 1 then
		local o = open_top(g, gx, yt, gz)
		if o and o[2] > yt then q = head_at(g, o, yt) end
	end
	for y = yt, ly, -1 do
		local cid = cid_at(y)
		local f, gm = fluid_f[cid], liq_gamma(g, 1 + gx + y * gsy + gz * gsz, cid)
		if gm > GF and z >= hc then gm = GF end
		q, z = q + gm * f, z + f
	end
	return q, z, hc
end

-- 網格 g 裡 (gx, ly, gz)（g 的索引，0 起算）往上連續的鬆散材料。整格表土是應力解的元素（自己有重量），不算鬆散材料。
-- 有效應力：碎石孔隙裡的穩定液（slurry.lua 的 rockmech.slurry_wet）不推顆粒，另外算液壓 u（K = 1）：
--   沒泡到液的那段用 γ（材料表的單位重，含孔隙的乾單位重）；泡在液裡的那段用浮單位重 γ′ = γ − (1 − n)·γ_f
--   （n：孔隙率 rockmech_rubble_porosity）；u 從那一欄的液面往下照 γ_f 增加（碎石上面的液柱、碎石上面的自由液、泡液的那段）。
-- 回傳：厚度 (m)、ly 底面的有效垂直應力 σ′v、液壓 u (kPa)，和 ly 那一格中心的 σ′v、u（側壓用）。
-- only_nat：只算天然的（地圖生成的不滿格表土），玩家放的碎石、灌的液不算（天然地形那一解用）
local function loose_col(g, gx, ly, gz, only_nat)
	local sy, sz = g.nx, g.nx * g.ny
	local cells, y = {}, ly
	while y <= g.ny - 1 do
		local cid = g.data[1 + gx + y * sy + gz * sz]
		local f = (not soil_set[cid] or not fcfg.soil) and g.loose_of[cid]
		if not f then break end
		if not only_nat or topsoil_f[cid] then cells[#cells + 1] = {f = f, cid = cid, y = y} end
		y = y + 1
	end
	if #cells == 0 then return 0, 0, 0, 0, 0 end
	local GF = rockmech.SLURRY_GAMMA or 11
	local n = rockmech.RUBBLE_POROSITY or 0.35
	local NL = rockmech.RUBBLE_LEVELS
	local wet = not only_nat and rockmech.slurry_wet
	local u = only_nat and 0 or fluid_col(g, gx, y, gz)
	-- 頂上被蓋住、最上面那格碎石泡滿液：孔隙液壓從連通液面算下來（岩簷底下、洞裡的碎石）
	if not only_nat and u == 0 and y <= g.ny - 1 and g.data[1 + gx + y * sy + gz * sz] ~= core.CONTENT_AIR then
		local top = cells[#cells]
		if top.y == y - 1 and saturated(g, gx, top.y, gz, top.cid) then
			local o = open_top(g, gx, top.y, gz)
			if o and o[2] > top.y then u = head_at(g, o, top.y) end
		end
	end
	local h, q, qm, um = 0, 0, 0, 0
	for i = #cells, 1, -1 do
		local c = cells[i]
		local gd = gamma_s(c.cid)
		local w = wet and wet[core.hash_node_position({x = gx + g.ox, y = c.y + g.oy, z = gz + g.oz})] or 0
		local fs, ff = 0, 0                 -- 泡在液裡的那段碎石、碎石上面的自由液 (m)
		if w > 0 then
			local pc = math.floor(n * c.f * NL + 0.5)
			fs = (pc > 0 and math.min(1, w / pc) or 1) * c.f
			ff = math.max(0, w - pc) / NL
		end
		local gf = w > 0 and pore_gamma(core.hash_node_position({x = gx + g.ox, y = c.y + g.oy, z = gz + g.oz})) or GF
		local dq = gd * (c.f - fs) + (gd - (1 - n) * gf) * fs
		local du = gf * (ff + fs)
		if i == 1 then qm, um = q + dq / 2, u + du / 2 end
		h, q, u = h + c.f, q + dq, u + du
	end
	return h, q, u, qm, um
end
-- 地下水：水的單位重、天然水位的水面高程（slurry.lua 的天然水位是 y ≤ 那一格都飽和，水面在那一格頂）
local GAMMA_W = 9.81
local function gw_nat(x, z)
	local w = rockmech.water_table_natural and rockmech.water_table_natural(x, z)
	return w and w + 0.5
end
-- 組工作：box 內的岩石格、每格的現地應力（kPa，壓為正）。
-- 現地應力是開挖前的狀態，由座標算（挖掉的算回去，所以開挖才會放出應力）；
-- 開挖過的位置上的岩石是回填，從沒受過上覆荷重，現地應力為 0
local function make_job(pos)
	local r = fcfg.radius
	local a = vector.subtract(pos, r)
	local b = vector.add(pos, r)
	local g = rockmech.collapse.read_grid(a, b)      -- 往上多讀，找每一欄的岩石頂面
	local n = 2 * r + 1
	cid_tables()
	local job = {nx = n, ny = n, nz = n, solid = {}, sxx = {}, syy = {}, szz = {}, sxz = {},
		nu = fcfg.nu, tol = fcfg.tol, max_iter = fcfg.max_iter, gamma = 25, soft = {}, soft_e = fcfg.rubble_e, native = fcfg.native,
		soil = {}, gam = {}, soil_e = rockmech.materials.defaults("rockmech:topsoil").e_rel}
	local gam_soil = gamma_s(soil_cid)
	-- 天然地形（開挖前）：開挖過的格填回去（岩石頂以上是土、以下是岩石），fem.solve_nested 另外解一次，
	-- 只判定開挖造成的「穩定 → 不穩定」（天然台階凹角的應力集中不算）。土元素開著才做
	local nat = fcfg.soil and {solid = {}, soft = {}, soil = {}, gam = {}, sxx = {}, syy = {}, szz = {}, sxz = {}} or nil
	job.nat = nat
	local gsy, gsz = g.nx, g.nx * g.ny
	local gam_sum, gam_n = 0, 0
	local is_excavated_at = rockmech.collapse.is_excavated_at
	-- 木柱（timber.lua）：有勁度的元素，勁度 = 岩石 × 等效斷面積 A_eff / 1 m²（假設木材與岩石的 E 同級）。
	-- 跟碎石一樣沒有現地應力、不加重力，頂板往下收斂壓它才受力；這格的 σv × 1 m² 就是木柱的軸力
	local post_ids = rockmech.support_ids and rockmech.support_ids.post or {}
	local post_r = math.max(1e-4, cfg.support.post_fem_area or 0.5)
	-- 鋼支保（timber.lua）：自己的等效斷面積（support_ids.post_r：方塊 id → 勁度比）
	local post_rs = rockmech.support_ids and rockmech.support_ids.post_r or {}
	-- 木磚（timber.lua）：整格木頭，勁度 = 岩石 × block_fem，受力的算法跟木柱一樣
	local block_ids = rockmech.support_ids and rockmech.support_ids.wood_block or {}
	local block_r = math.max(1e-4, cfg.support.block_fem or 0.1)
	-- 鋼板樁、內支撐（retain.lua）：勁度比照等效斷面（板樁 EI、支撐 EA）
	local retain_r = rockmech.support_ids and rockmech.support_ids.retain_r or {}
	local pile_ids = rockmech.support_ids and rockmech.support_ids.pile or {}
	for z = 0, n - 1 do for x = 0, n - 1 do
		-- 這一欄的地表：岩石頂面，或 surface_y（挖掉的算回去，所以開挖才會放出應力）
		local gx, gz = a.x + x - g.ox, a.z + z - g.oz
		local top = natural_top(a.x + x, a.z + z)
		for ly = g.ny - 1, 0, -1 do
			if g.bonded_of[g.data[1 + gx + ly * gsy + gz * gsz]] then
				top = math.max(top, g.oy + ly)
				break
			end
		end
		local tc = g.data[1 + gx + (g.ny - 1) * gsy + gz * gsz]
		if has_terrain and (g.bonded_of[tc] or tc == core.CONTENT_IGNORE) then
			top = math.max(top, natural_surface(cfg, a.x + x, a.z + z))      -- 岩柱讀到頂還沒完：天然地表當頂
		end
		-- 開挖前的表土厚度 (m)：岩石頂上面連續的表土，挖掉的（記成開挖）算回去
		local soil_m = 0
		for ly = top - g.oy + 1, g.ny - 1 do
			local f = topsoil_f[g.data[1 + gx + ly * gsy + gz * gsz]]
			if not f and is_excavated_at(a.x + x, g.oy + ly, a.z + z) then f = 1 end
			if not f then break end
			soil_m = soil_m + f
		end
		local sv_soil = gam_soil * soil_m                                                      -- 天然表土的重量 (kPa)
		-- 地下水（groundwater.lua）：天然水位 H0、現在的水位 H（坑、井周圍降下來的漏斗）。土的 σ0 是有效應力（扣掉天然水位的
		-- 孔隙水壓），job.pu 給現在的孔隙水壓、天然地形那一解給天然的（fem.lua 的有效應力法）
		local H0c = gw_nat(a.x + x, a.z + z)
		local Hc = H0c and math.min(H0c, rockmech.groundwater_head and rockmech.groundwater_head(a.x + x, a.z + z) or H0c)
		for y = 0, n - 1 do
			local wy = a.y + y
			local gi = 1 + gx + (wy - g.oy) * gsy + gz * gsz
			local cid = g.data[gi]
			local c = 1 + x + y * n + z * n * n
			local key = g.lith_of[cid]
			local lith = key and cfg.lithologies[key]
			local gamma = lith and lith.gamma or cfg.failure.gamma_other
			local solid = g.bonded_of[cid] and true or false
			local soft = fcfg.rubble_e > 0 and g.rubble_of[cid] == 1
			if post_ids[cid] then soft = post_rs[cid] or post_r elseif block_ids[cid] then soft = block_r
			elseif retain_r[cid] then
				-- 擋土元素的作用方向（板樁的法向、支撐的軸向）：1 = x、3 = z（facedir 0/2 → z，1/3 → x）
				soft = retain_r[cid]; job.retain = job.retain or {}; job.retain[c] = (g.p2[gi] % 2 == 1) and 1 or 3
				if pile_ids[cid] then job.pile = job.pile or {}; job.pile[c] = true end
			end
			-- 整格表土：土的元素（勁度跟碎石一樣軟，但有現地應力、受重力；materials.lua）
			local soil = fcfg.soil and soil_set[cid]
			if soil then soft, gamma = true, gam_soil; job.soil[c], job.gam[c] = true, gam_soil end
			if solid then gam_sum, gam_n = gam_sum + gamma, gam_n + 1 end
			local sv = gamma * math.max(0, top + 0.5 - wy) + (wy <= top and sv_soil or 0)     -- kPa
			if soil then sv = gam_soil * math.max(0, top + 0.5 + soil_m - wy) end           -- 土：從開挖前的土面算
			local u0w = H0c and GAMMA_W * math.max(0, H0c - wy) or 0                         -- 天然水位的孔隙水壓
			if soil then
				sv = math.max(0, sv - u0w)                                                   -- 有效應力
				local uw = Hc and GAMMA_W * math.max(0, Hc - wy) or 0
				if uw > 0 then job.pu = job.pu or {}; job.pu[c] = uw end
			end
			job.solid[c] = solid or (soft and true) or false
			job.soft[c] = soft or nil
			if (soft and not soil) or ((solid or soil) and is_excavated_at(a.x + x, wy, a.z + z)) then
				job.syy[c], job.sxx[c], job.szz[c], job.sxz[c] = 0, 0, 0, 0
			elseif soil then
				-- 土的現地應力：水平 = K₀·σv（Jaky：K₀ = 1 − sin φ），沒有岩石的構造應力
				job.syy[c], job.sxz[c] = sv, 0
				job.sxx[c], job.szz[c] = K0_SOIL * sv, K0_SOIL * sv
			else
				in_situ(job, c, sv)
			end
			if nat then
				-- 挖過的格（含打鋼板樁的格、塞了碎石或木柱的洞）：天然地形照原本的土、岩石填回去（下面的分支），不會多出洞
				local dug = is_excavated_at(a.x + x, wy, a.z + z)
				if job.soft[c] and not job.soil[c] and not dug then
					nat.solid[c] = false             -- 地面上的碎石、木柱、支撐：人放的，天然地形沒有
				elseif not dug then
					nat.solid[c], nat.soft[c], nat.soil[c], nat.gam[c] = job.solid[c], job.soft[c], job.soil[c], job.gam[c]
					nat.sxx[c], nat.syy[c], nat.szz[c], nat.sxz[c] = job.sxx[c], job.syy[c], job.szz[c], job.sxz[c]
					if job.soil[c] and u0w > 0 then nat.pu = nat.pu or {}; nat.pu[c] = u0w end
				elseif wy > top then             -- 挖掉的土
					local s0 = math.max(0, gam_soil * math.max(0, top + 0.5 + soil_m - wy) - u0w)
					if u0w > 0 then nat.pu = nat.pu or {}; nat.pu[c] = u0w end
					nat.solid[c], nat.soft[c], nat.soil[c], nat.gam[c] = true, true, true, gam_soil
					nat.syy[c], nat.sxz[c], nat.sxx[c], nat.szz[c] = s0, 0, K0_SOIL * s0, K0_SOIL * s0
				else                              -- 挖掉的岩石
					nat.solid[c] = true
					in_situ(nat, c, (lith and lith.gamma or 25) * math.max(0, top + 0.5 - wy) + sv_soil)
				end
			end
		end
	end end
	-- 板樁格：剪力減積分的元素（一層 1 m 的元素彎曲，全積分會剪力鎖定、彎矩被低估，fem.lua job.bend）
	if job.pile then job.bend, job.bend_blend = job.pile, fcfg.coarse_blend end
	if gam_n > 0 then job.gamma = gam_sum / gam_n end
	set_press(job, g, function(wx, wy, wz)
		local x, y, z = wx - a.x, wy - a.y, wz - a.z
		if x >= 0 and y >= 0 and z >= 0 and x < n and y < n and z < n then return 1 + x + y * n + z * n * n end
	end, 1)
	-- 鬆散材料的重量：頂面 σ′v + u、側面 K₀·σ′v + u（有效應力，見上面 loose_col；沒泡液就是 γ·h、K₀·γ·z）
	-- 天然地形那一解（nat）：只有天然的不滿格表土的重量，沒有人放的碎石、支撐、設施
	local press_nat = {}
	if g.loose_of then
		local press = job.press or {}
		job.press = press
		local SIDES = {{1, 0, 1}, {-1, 0, 2}, {0, 1, 5}, {0, -1, 6}}
		for z = 0, n - 1 do for y = 0, n - 1 do for x = 0, n - 1 do
			local c = 1 + x + y * n + z * n * n
			-- 鋼板樁、支撐也受鬆散材料的側壓（牆後的土破壞變成碎石，就是主動土壓的楔形塊）
			if job.solid[c] and (not job.soft[c] or job.soil[c] or (job.retain and job.retain[c])) then
				local gx, ly, gz = a.x + x - g.ox, a.y + y - g.oy, a.z + z - g.oz
				for pass = 1, nat and 2 or 1 do
					local only_nat, list = pass == 2, pass == 2 and press_nat or press
					local h, q, u = loose_col(g, gx, ly + 1, gz, only_nat)
					if h > 0 then list[#list + 1], list[#list + 2], list[#list + 3] = c, 3, q + u end
					for _, d in ipairs(SIDES) do
						local nx_, nz_ = gx + d[1], gz + d[2]
						if nx_ >= 0 and nz_ >= 0 and nx_ < g.nx and nz_ < g.nz then
							local cid = g.data[1 + nx_ + ly * gsy + nz_ * gsz]
							local f = (not soil_set[cid] or not fcfg.soil) and g.loose_of[cid]
							if f and (not only_nat or topsoil_f[cid]) then
								local _, _, _, qm, um = loose_col(g, nx_, ly, nz_, only_nat)
								list[#list + 1], list[#list + 2], list[#list + 3] = c, d[3], K0_S * qm + um
							end
						end
					end
				end
			end
		end end end
	end
	-- 穩定液（slurry.lua）的液壓（K = 1）：側面 γ·(液面到那一格中心的深度)、頂面 γ·(上面的液柱高)。
	-- 新拌混凝土（concrete.lua）也是液體、γ 比較大（沉在穩定液底下）：上面的液柱照各層的 γ 加起來 Σγ·h。
	-- 新拌混凝土的側壓照雙線性包絡線（Lings、Ng、Nash 1994，連續壁設計常用）：液面往下到臨界深度 h_crit = H/3
	-- （H = 那一欄液柱的總深）照混凝土的 γ，再往下只照穩定液的 γ 增加（混凝土邊灌邊變稠，深處沒有全液壓）。
	-- 天然地形那一解沒有（人灌的）。job.fluid：裝著液體的格（find_failed：貼著液體的土面有液壓頂著，不算臨空）
	if next(fluid_f) then
		local GF = rockmech.SLURRY_GAMMA or 11
		local function fluid_above(gx, ly, gz) return fluid_col(g, gx, ly, gz) end
		local press = job.press or {}
		job.press = press
		local SIDES = {{1, 0, 1}, {-1, 0, 2}, {0, 1, 5}, {0, -1, 6}}
		for z = 0, n - 1 do for y = 0, n - 1 do for x = 0, n - 1 do
			local c = 1 + x + y * n + z * n * n
			local gx, ly, gz = a.x + x - g.ox, a.y + y - g.oy, a.z + z - g.oz
			local fcid = g.data[1 + gx + ly * gsy + gz * gsz]
			if fluid_f[fcid] then
				job.fluid = job.fluid or {}
				job.fluid[c] = true
				if fluid_g[fcid] then job.fresh = true end
			elseif job.solid[c] and (not job.soft[c] or job.soil[c] or (job.retain and job.retain[c])) then
				local q = fluid_above(gx, ly + 1, gz)
				if q > 0 then press[#press + 1], press[#press + 2], press[#press + 3] = c, 3, q end
				-- 底面貼著滿格的液體（洞穴頂、岩簷底）：液壓往上頂
				local fb = ly >= 1 and fluid_f[g.data[1 + gx + (ly - 1) * gsy + gz * gsz]]
				if fb and fb >= 1 then
					local ib = 1 + gx + (ly - 1) * gsy + gz * gsz
					local qb = fluid_above(gx, ly - 1, gz) - liq_gamma(g, ib, g.data[ib])
					if qb > 0 then press[#press + 1], press[#press + 2], press[#press + 3] = c, 4, qb end
				elseif ly >= 1 and saturated(g, gx, ly - 1, gz, g.data[1 + gx + (ly - 1) * gsy + gz * gsz]) then
					-- 底下是泡滿液的碎石：孔隙液壓一樣往上頂
					local o = open_top(g, gx, ly - 1, gz)
					local qb = o and o[2] > ly - 1 and head_at(g, o, ly - 1) or 0
					if qb > 0 then press[#press + 1], press[#press + 2], press[#press + 3] = c, 4, qb end
				end
				for _, d in ipairs(SIDES) do
					local nx_, nz_ = gx + d[1], gz + d[2]
					if nx_ >= 0 and nz_ >= 0 and nx_ < g.nx and nz_ < g.nz then
						local cid = g.data[1 + nx_ + ly * gsy + nz_ * gsz]
						local f = fluid_f[cid]
						if f then
							-- 不滿格：液體只貼著那一面的下面 f，合力 γ·f²/2；上面還有液柱就是整面 Σγh + γ·f/2
							-- qa：那一格頂面的液壓（上面的液柱；頂上蓋住時從連通液面算，見 fluid_col）
							local gf = liq_gamma(g, 1 + nx_ + ly * gsy + nz_ * gsz, cid)
							local qn, za, hc = fluid_above(nx_, ly, nz_)
							if gf > GF and za - f >= hc then gf = GF end        -- 臨界深度以下的新拌混凝土
							local qa = qn - gf * f
							local p = qa > 1e-6 and (qa + gf * f / 2) or gf * f * f / 2
							press[#press + 1], press[#press + 2], press[#press + 3] = c, d[3], p
						end
					end
				end
			end
		end end end
	end
	if nat then nat.press = press_nat end
	-- 判定要用：每格的岩性（collapse.rock 查強度）、是不是空的（碎石算空：貼著它的岩面要判定，反力在 face_fs）
	-- 設施的荷重（facilitydamage.lua 的 rockmech.facility_footing）：地基格頂面的均布壓力 q；天然地形沒有這些荷重
	local fac_top = {}
	if fcfg.facility_load and rockmech.facility_footing and rockmech.facility_controls then
		for _, cp in ipairs(core.find_nodes_in_area(vector.offset(a, -4, 0, -4), vector.offset(b, 4, 1, 4), rockmech.facility_controls)) do
			local cells, q = rockmech.facility_footing(cp)
			for _, gc in ipairs(cells or {}) do
				local x, y, z = gc.x - a.x, gc.y - a.y, gc.z - a.z
				if x >= 0 and y >= 0 and z >= 0 and x < n and y < n - 1 and z < n then
					local c = 1 + x + y * n + z * n * n
					fac_top[c] = (fac_top[c] or 0) + q
				end
			end
		end
	end
	local meta = {a = a, r = r, lith = {}, p2 = {}, open = {}, press = {}, dmg = {}, soil = {}, open_nat = nat and {},
		press_nat = {}, fac = {}}
	-- 土的強度（Mohr-Coulomb，materials.lua）：c 換成 MPa；下雨時 c 降低（weather.lua，跟原本表土的規則同一個參數）
	local sp = rockmech.materials.defaults("rockmech:topsoil")
	local rain = rockmech.rain_level and rockmech.rain_level() or 0
	local wet = math.max(0, 1 - (cfg.slope.rain_c_loss or 0) * rain)
	local soil_str = {c = sp.c / 1000 * wet, phi = math.rad(sp.phi), t = (sp.tensile or 0) / 1000 * wet}
	for c in pairs(job.soil) do meta.soil[c] = soil_str end
	-- 土的塑性（fem.lua 的 job.plastic）：同一組 c（kPa，下雨打折）、φ；迭代上限 rockmech_fem_plastic_iters
	-- 滿格碎石（應力解裡的軟元素）也走同一個迭代：c = 0、φ = 顆粒流的殘餘摩擦角 φr，加上拉力截斷（fem.lua）。
	-- 碎石只能頂（撐住上面、頂住旁邊），不能拉、不能靠剪力掛在岩壁上：它的重量和側壓照鬆散材料的荷重給
	local has_rubble = false
	for c, sft in pairs(job.soft) do
		if sft == true and not job.soil[c] then has_rubble = true; break end
	end
	if (next(job.soil) or has_rubble) and (fcfg.plastic_iters or 0) > 0 then
		-- 有新拌混凝土（大的液壓荷重，只維持一陣子）：塑性迭代要多一點才收斂（20 輪會把還在收斂的土判成流動）
		job.plastic = {c = sp.c * wet, phi = sp.phi, iters = job.fresh and math.max(fcfg.plastic_iters, 60) or fcfg.plastic_iters, pcg_iter = fcfg.plastic_pcg or 300,
			c_res = fcfg.soil_c_res or 0.5, rubble_phi = has_rubble and cfg.slope.phi_r or nil,
			rubble_iters = math.max(fcfg.plastic_iters, 60)}
	end
	local damage_at = rockmech.collapse.damage_at_xyz
	local press = job.press or {}
	for i = 1, #press, 3 do
		local key = press[i] * 8 + press[i + 1]
		meta.press[key] = (meta.press[key] or 0) + press[i + 2]
	end
	for i = 1, #press_nat, 3 do
		local key = press_nat[i] * 8 + press_nat[i + 1]
		meta.press_nat[key] = (meta.press_nat[key] or 0) + press_nat[i + 2]
	end
	for c, q in pairs(fac_top) do
		if job.solid[c] then
			press[#press + 1], press[#press + 2], press[#press + 3] = c, 3, q
			meta.press[c * 8 + 3] = (meta.press[c * 8 + 3] or 0) + q
			meta.fac[c + n] = true            -- 設施那一格：對著它的地基頂面要判定（承載）
		end
	end
	job.press = press
	for c = 1, n * n * n do
		local k = c - 1
		local x, y, z = k % n, math.floor(k / n) % n, math.floor(k / (n * n))
		local gi = 1 + (a.x + x - g.ox) + (a.y + y - g.oy) * gsy + (a.z + z - g.oz) * gsz
		meta.lith[c] = g.lith_of[g.data[gi]]
		meta.p2[c] = g.p2[gi]
		meta.dmg[c] = damage_at(a.x + x, a.y + y, a.z + z)       -- 爆破擾動帶的 D（沒有是 nil）
		meta.open[c] = not g.solid_of[g.data[gi]] or g.rubble_of[g.data[gi]] ~= nil or meta.fac[c] or false
		if nat then meta.open_nat[c] = meta.open[c] and not is_excavated_at(a.x + x, a.y + y, a.z + z) end
	end
	return job, meta
end

local function fs_text(f) return f == math.huge and "∞" or ("%.2f"):format(f) end
-- 破壞型式代碼（"拉"／"剪"，fsmask.lua 拿來比對）→ 顯示文字
local function mode_text(m) return m == "拉" and S("tension") or S("shear") end

-- 強度：剪力 q_f(σ3)/q、張力 σt/|σ3|（應力 MPa），取較小。回傳 FS, 破壞型式
local function strength_fs(job, meta, x, y, z, s1, s3)
	local n = job.nx
	local c = 1 + x + y * n + z * n * n
	local sm = meta.soil[c]
	if sm then
		-- 土：Mohr-Coulomb 加張力截斷 σt（材料表的 tensile）。q_f = 2c·cosφ/(1 − sinφ) + σ3·(Nφ − 1)，Nφ = (1 + sinφ)/(1 − sinφ)
		if s3 < 0 and -s3 >= sm.t then return sm.t > 0 and sm.t / -s3 or 0, "拉" end
		local sn = math.sin(sm.phi)
		local qf = 2 * sm.c * math.cos(sm.phi) / (1 - sn) + s3 * ((1 + sn) / (1 - sn) - 1)
		local q = s1 - s3
		return q > 0 and qf / q or math.huge, "剪"
	end
	local rm = rockmech.collapse.rock.at(meta.lith[c], meta.a.y + y, meta.p2[c], meta.dmg[c])
	local q = s1 - s3
	local fs, mode = q > 0 and rockmech.collapse.rock.q_fail(rm, math.max(0, s3)) / q or math.huge, "剪"
	if s3 < 0 and rm.sigt / -s3 < fs then fs, mode = rm.sigt / -s3, "拉" end
	return fs, mode
end

-- 六個面：往 (dx, dy, dz) 的臨空面上的點，與面上的兩個切向
local FACES = {
	{1, 0, 0, 0, 1, 0, 0, 0, 1}, {-1, 0, 0, 0, 1, 0, 0, 0, 1},
	{0, 1, 0, 1, 0, 0, 0, 0, 1}, {0, -1, 0, 1, 0, 0, 0, 0, 1},
	{0, 0, 1, 1, 0, 0, 0, 1, 0}, {0, 0, -1, 1, 0, 0, 0, 1, 0},
}
-- 格的類別：岩石 1、土 2、碎石和木柱 0（面上的應力只跟同一類的格平均）
local function cls_of(job, c)
	if job.soil[c] then return 2 end
	return job.soft[c] and 0 or 1
end
-- 格 (x, y, z) 往 f 的面：與同一面相鄰（±1 格、同樣對著空的）的面上應力平均 → FS, 破壞型式, σ1, σ3（MPa）
local function face_fs(job, res, meta, x, y, z, f)
	local n = job.nx
	local dx, dy, dz = f[1], f[2], f[3]
	local sum, m = {0, 0, 0, 0, 0, 0}, 0
	local k0 = cls_of(job, 1 + x + y * n + z * n * n)
	local xi = dx ~= 0 and (dx > 0 and 1 or 0) or 0.5
	local eta = dy ~= 0 and (dy > 0 and 1 or 0) or 0.5
	local zeta = dz ~= 0 and (dz > 0 and 1 or 0) or 0.5
	for a = -1, 1 do for b = -1, 1 do
		local cx, cy, cz = x + a * f[4] + b * f[7], y + a * f[5] + b * f[8], z + a * f[6] + b * f[9]
		if cx >= 1 and cy >= 1 and cz >= 1 and cx < n - 1 and cy < n - 1 and cz < n - 1
				and job.solid[1 + cx + cy * n + cz * n * n] and cls_of(job, 1 + cx + cy * n + cz * n * n) == k0
				and meta.open[1 + (cx + dx) + (cy + dy) * n + (cz + dz) * n * n] then
			local t = {fem.point_stress(job, res, cx, cy, cz, xi, eta, zeta)}
			for i = 1, 6 do sum[i] = sum[i] + t[i] end
			m = m + 1
		end
	end end
	if m == 0 then return math.huge end
	local st = {}
	for i = 1, 6 do st[i] = sum[i] / m end
	local k = dx > 0 and 1 or dx < 0 and 2 or dy > 0 and 3 or dy < 0 and 4 or dz > 0 and 5 or 6
	local p = meta.press[(1 + x + y * n + z * n * n) * 8 + k] or 0
	local out = 1 + (x + dx) + (y + dy) * n + (z + dz) * n * n
	if job.soft[out] then       -- 碎石壓在這一面的反力（受拉不算）
		p = p + math.max(0, (dx ~= 0 and res.sxx or dy ~= 0 and res.syy or res.szz)[out])
	end
	fem.free_face(st, dx ~= 0 and 1 or dy ~= 0 and 2 or 3, p)
	local s1, _, s3 = fem.principal(st[1], st[2], st[3], st[4], st[5], st[6])
	s1, s3 = s1 / 1000, s3 / 1000
	local fs, mode = strength_fs(job, meta, x, y, z, s1, s3)
	return fs, mode, s1, s3
end

-- 顯示用的 FS：有臨空面取最危險的面（與崩落判定同一個數），內部的格取周圍 1 格平均。回傳 FS, σ1, σ3, 破壞型式
local function cell_fs(job, res, meta, x, y, z)
	local n = job.nx
	if not (meta.lith[1 + x + y * n + z * n * n] or meta.soil[1 + x + y * n + z * n * n]) then return nil end
	if x >= 1 and y >= 1 and z >= 1 and x < n - 1 and y < n - 1 and z < n - 1 then
		local best, b1, b3, bm
		for _, f in ipairs(FACES) do
			if meta.open[1 + (x + f[1]) + (y + f[2]) * n + (z + f[3]) * n * n] then
				local fs, mode, s1, s3 = face_fs(job, res, meta, x, y, z, f)
				if not best or fs < best then best, b1, b3, bm = fs, s1, s3, mode end
			end
		end
		if best and b1 then return best, b1, b3, bm end
	end
	local s1, _, s3 = fem.cell_principal(job, res, x, y, z, 1)
	if not s1 then return nil end
	s1, s3 = s1 / 1000, s3 / 1000
	local fs, mode = strength_fs(job, meta, x, y, z, s1, s3)
	return fs, s1, s3, mode
end

-- 天然地形（res.nat，開挖過的填回去）時這一格的 FS：天然的臨空面裡最小的；當時不是臨空面（在土裡、岩體裡）回傳 ∞
local function natural_fs(job, res, meta, x, y, z)
	local nj = fem.natural_job(job)
	local nm = setmetatable({open = meta.open_nat, press = meta.press_nat}, {__index = meta})
	local n = job.nx
	local best = math.huge
	for _, f in ipairs(FACES) do
		if meta.open_nat[1 + (x + f[1]) + (y + f[2]) * n + (z + f[3]) * n * n] then
			local fs = face_fs(nj, res.nat, nm, x, y, z, f)
			if fs < best then best = fs end
		end
	end
	return best
end

-- 對著開挖空間、或離開挖點 near 格內（center 為 nil 時只看開挖空間）的臨空格裡，FS < 1 的格（由上往下）。
-- 回傳 failed, 檢查的面數
local NEAR = 8
local function find_failed(job, res, meta, center)
	local n = job.nx
	local a = meta.a
	local failed, faces, warned = {}, 0, {}
	for z = 2, n - 3 do for y = 2, n - 3 do for x = 2, n - 3 do
		if job.solid[1 + x + y * n + z * n * n] and (meta.lith[1 + x + y * n + z * n * n] or meta.soil[1 + x + y * n + z * n * n]) then
			local low, lmode = math.huge, nil
			for _, f in ipairs(FACES) do
				local ax, ay, az = x + f[1], y + f[2], z + f[3]
				local wx, wy, wz = a.x + ax, a.y + ay, a.z + az
				if meta.open[1 + ax + ay * n + az * n * n]
						and ((center and math.max(math.abs(wx - center.x), math.abs(wy - center.y), math.abs(wz - center.z)) <= NEAR)
							or meta.fac[1 + ax + ay * n + az * n * n]
							or rockmech.collapse.is_excavated({x = wx, y = wy, z = wz})) then
					faces = faces + 1
					local fs, mode = face_fs(job, res, meta, x, y, z, f)
					if fs < low then low, lmode = fs, mode end
				end
			end
			-- 土（塑性解，fem.lua 的 job.plastic）：應力不會超過破壞面，臨空面的 FS 只拿來顯示裂紋；
			-- 破壞 = 迭代上限到了還在流動（形成機構）。天然地形那一解也在流動的不算（天然就不穩，不是開挖造成的）
			local c0 = 1 + x + y * n + z * n * n
			local plastic_soil = job.plastic and meta.soil[c0]
			if plastic_soil then
				local fl = res.flow and res.flow[c0]
				local nat_fl = res.nat and res.nat.flow and res.nat.flow[c0]
				-- 降伏了、又有側面或下面緊鄰空氣（沒有任何支撐：土、碎石、板樁都算支撐）→ 表層剝落。
				-- 只有上面臨空的（水平地表）不算：底下和四周都撐著，降伏只是裂縫，不會掉。天然地形也降伏的不算
				local yielded = res.P and res.P[c0]
				local nat_y = res.nat and res.nat.P and res.nat.P[c0]
				local exposed = false
				if yielded and not nat_y then
					for _, f in ipairs(FACES) do
						local cn = c0 + f[1] + f[2] * n + f[3] * n * n
						-- 貼著穩定液的面有液壓頂著，不算臨空（液壓不夠就會在應力解裡流動、照「流動」判破壞）
						if f[2] ~= 1 and not job.solid[cn] and not (job.fluid and job.fluid[cn]) then exposed = true; break end
					end
				end
				if low < 1 then low = 1 end
				if (fl and not nat_fl) or exposed then low = 0 end
			elseif low < 1 and res.nat and natural_fs(job, res, meta, x, y, z) < 1 then
				low = math.huge          -- 天然地形就已經 FS < 1（台階凹角的應力集中）：不是開挖造成的，不算
			end
			if low < 1 then
				failed[#failed + 1] = {x = a.x + x, y = a.y + y, z = a.z + z}
			elseif low < cfg.fswarn.max then
				warned[#warned + 1] = {pos = {x = a.x + x, y = a.y + y, z = a.z + z}, fs = low, mode = lmode}
			end
		end
	end end end
	table.sort(failed, function(u, v) return u.y > v.y end)
	return failed, faces, warned
end

rockmech.fem_find_failed = find_failed     -- 測試用

-- 警戒裂紋：每次解完，範圍內判定過的面裡 1 ≤ FS < fswarn.max 的格（換掉這個範圍原本的記錄）
local cracks = {}
local function update_cracks(meta, n, warned)
	local x1, y1, z1 = meta.a.x + 2, meta.a.y + 2, meta.a.z + 2
	local x2, y2, z2 = meta.a.x + n - 3, meta.a.y + n - 3, meta.a.z + n - 3
	for k, c in pairs(cracks) do
		local p = c.pos
		if p.x >= x1 and p.x <= x2 and p.y >= y1 and p.y <= y2 and p.z >= z1 and p.z <= z2 then cracks[k] = nil end
	end
	for _, c in ipairs(warned) do cracks[core.pos_to_string(c.pos)] = c end
end

-- a..b 內有裂紋的格：{{pos, fs, mode}...}
function rockmech.fem_warned(a, b)
	local out = {}
	for _, c in pairs(cracks) do
		local p = c.pos
		if p.x >= a.x and p.x <= b.x and p.y >= a.y and p.y <= b.y and p.z >= a.z and p.z <= b.z then out[#out + 1] = c end
	end
	return out
end

-- 回報：點的那一格與範圍內臨空格最小的 FS
local function report(pos, job, res, meta)
	local n = job.nx
	local a = meta.a
	local lines = {}
	local x0, y0, z0 = pos.x - a.x, pos.y - a.y, pos.z - a.z
	local fs, s1, s3, mode = cell_fs(job, res, meta, x0, y0, z0)
	core.log("action", ("[rockmech] 應力解 %s 半徑 %d：%d 輪、殘差 %.1e、%.0f ms"):format(
		core.pos_to_string(pos), meta.r, res.iters, res.res, res.ms))
	if fs then
		lines[#lines + 1] = core.colorize("#80d0ff", S("[Compass]")) .. " " ..
			("σ1 %.2f　σ3 %.2f MPa　FS %s (%s)"):format(s1, s3, fs_text(fs), mode_text(mode))
	end
	local best, bp, bs1, bs3, bm
	local cnt, fails = 0, 0
	local solid = job.solid
	local function at(x, y, z)
		local c = 1 + x + y * n + z * n * n
		return x >= 0 and y >= 0 and z >= 0 and x < n and y < n and z < n and solid[c] and (not job.soft[c] or job.soil[c])
	end
	for z = 1, n - 2 do for y = 1, n - 2 do for x = 1, n - 2 do
		if at(x, y, z) and (meta.lith[1 + x + y * n + z * n * n] or meta.soil[1 + x + y * n + z * n * n]) and
				(not at(x + 1, y, z) or not at(x - 1, y, z) or not at(x, y + 1, z) or not at(x, y - 1, z)
				or not at(x, y, z + 1) or not at(x, y, z - 1)) then
			local f, a1, a3, m = cell_fs(job, res, meta, x, y, z)
			if f then
				cnt = cnt + 1
				if f < 1 then fails = fails + 1 end
				if not best or f < best then best, bp, bs1, bs3, bm = f, {x = a.x + x, y = a.y + y, z = a.z + z}, a1, a3, m end
			end
		end
	end end end
	-- 周圍有明顯比這一格更危險的才顯示
	if best and (not fs or best < 0.95 * fs) then
		lines[#lines + 1] = S("Lowest FS nearby @1 (@2) @@ @3", fs_text(best), mode_text(bm), core.pos_to_string(bp))
	end
	return table.concat(lines, "\n"), {fs = fs, s1 = s1, s3 = s3, mode = mode, min = best, min_pos = bp, fails = fails, count = cnt}
end
rockmech.fem_report = report

-- 天然地形的解（fem.solve_nested 的 res.nat）的快取：同一個範圍、天然地形（填回去之後的格子與現地應力）沒變就直接沿用，
-- 不送去背景再解；變了就用上次的位移當初始值。天然地形只在從頂上挖岩石、挖表土時才會變（人放的碎石、支撐不在天然地形裡）
local NAT_KEEP = 6
local nat_cache = {}          -- {key, sig, res}，最近用的在後面
local function nat_signature(nat)
	local h1, h2 = 0, 0
	for c, s in pairs(nat.solid) do
		if s then
			local v = c * 7 + (nat.soft[c] and 1 or 0) + (nat.soil[c] and 2 or 0)
			h1 = (h1 * 31 + v) % 2147483647
			h2 = (h2 * 37 + math.floor((nat.syy[c] or 0) * 10 + (nat.sxx[c] or 0))) % 2147483629
		end
	end
	local pr = nat.press or {}
	for i = 1, #pr, 3 do h2 = (h2 * 41 + pr[i] * 8 + pr[i + 1] + math.floor(pr[i + 2] * 10)) % 2147483629 end
	return h1 .. ":" .. h2
end
local function nat_lookup(key)
	for i = #nat_cache, 1, -1 do
		if nat_cache[i].key == key then return nat_cache[i], i end
	end
end

-- 同一個範圍上次的解當初始值，迭代會少很多（u 留在主執行緒）
local last_key, last_u, last_ckey, last_cu
local last_job, last_res, last_meta      -- 最後一次的解（HUD 用）
function rockmech.fem_run(pos, callback)
	local t0 = core.get_us_time()
	local job, meta = make_job(pos)
	local tj = core.get_us_time()
	local key = core.pos_to_string(meta.a)
	if key == last_key then job.u0 = last_u end
	-- 分兩個伺服器步：這一步組細網格，下一步組粗網格、送背景（每一步卡主執行緒的時間減半；粗網格只管遠場，晚一步讀地圖沒關係）
	core.after(0, function()
		local t1 = core.get_us_time()
		local ckey
		if fcfg.coarse > 1 then
			local cj = make_coarse(pos)
			cj.ox, cj.oy, cj.oz = cj.a.x - meta.a.x, cj.a.y - meta.a.y, cj.a.z - meta.a.z
			ckey = core.pos_to_string(cj.a)
			if ckey == last_ckey then cj.u0 = last_cu end
			job.coarse = cj
		end
		-- 天然地形：快取有、天然地形也沒變 → 不解；否則另外送一個背景工作（跟現況的解同時算，兩條執行緒）
		local nat, nat_sig, nat_hit = job.nat, nil, nil
		if nat then
			nat_sig = nat_signature(nat)
			local e = nat_lookup(key)
			if e and e.sig == nat_sig then nat_hit = e.res
			elseif e then nat.u0 = e.res.u end
		end
		local t_build = (tj - t0 + core.get_us_time() - t1) / 1000      -- 兩步各自組工作的時間（不含中間等的那一步）
		local res_main, res_nat = nil, nat_hit
		local function finish()
			if not res_main or (nat and not res_nat) then return end
			local res = res_main
			fem.lazy_stress(job, res)
			if nat then
				job.nat = nat
				nat.u0 = nil
				res.nat = fem.lazy_stress(fem.natural_job(job), res_nat)
				if not nat_hit then
					local _, i = nat_lookup(key)
					if i then table.remove(nat_cache, i) end
					nat_cache[#nat_cache + 1] = {key = key, sig = nat_sig, res = res_nat}
					if #nat_cache > NAT_KEEP then table.remove(nat_cache, 1) end
					res.ms = res.ms + res_nat.ms
				end
			end
			last_key, last_u, last_ckey, last_cu = key, res.u, ckey, res.cu
			last_job, last_res, last_meta = job, res, meta
			if rockmech.monitor_update then rockmech.monitor_update(job, res, meta) end     -- 監測稜鏡（monitor.lua）
			callback(job, res, meta, (core.get_us_time() - t0) / 1000, t_build)
		end
		-- 背景只傳回位移（job.lean），應力回主執行緒用到才算（fem.lazy_stress）
		job.lean = true
		if job.coarse then job.coarse.lean = true end
		-- 送背景的複本只帶 σyy（fem.pack_s0）；主執行緒的 job 保留完整的 σ0（判定要用）
		local s0p = {KH = cfg.KH or cfg.k0, Kh = cfg.Kh or cfg.k0, sH0 = cfg.sH0 or 0, sh0 = cfg.sh0 or 0, az = cfg.sH_azimuth or 0, k0s = K0_SOIL}
		local function pack(j)
			local t = fem.pack_s0(j, s0p)
			if j.coarse then t.coarse = fem.pack_s0(j.coarse, s0p) end
			return t
		end
		if nat and not nat_hit then
			core.handle_async(function(j) return core.rockmech_fem.solve_sub(j) end,
				function(r) res_nat = r; finish() end, pack(fem.natural_job(job)))
		end
		job.nat = nil                -- 現況的解不帶天然地形（handle_async 呼叫時就複製好 job，回來再放回去）
		core.handle_async(function(j)
			return core.rockmech_fem.solve_nested(j)
		end, function(r) res_main = r; finish() end, pack(job))
		job.nat = nat
	end)
end

-- 最後一次解涵蓋 pos 時回傳 {s1, s3, fs}（MPa），給 HUD
function rockmech.fem_cell(pos)
	if not (fcfg.drive and last_job) then return nil end
	local n = last_job.nx
	local x, y, z = pos.x - last_meta.a.x, pos.y - last_meta.a.y, pos.z - last_meta.a.z
	if x < 0 or y < 0 or z < 0 or x >= n or y >= n or z >= n then return nil end
	local c = 1 + x + y * n + z * n * n
	if not last_job.solid[c] or (last_job.soft[c] and not last_job.soil[c]) then return nil end
	local fs, s1, s3 = cell_fs(last_job, last_res, last_meta, x, y, z)
	return fs and {fs = fs, s1 = s1, s3 = s3}
end

-- 粗網格看到細網格範圍外有拉力大的開挖頂板（開挖點在房間邊緣時，跨中不在範圍內）：回傳該處的位置，派細網格去判定。
-- 粗網格的應力只用來找位置，FS < HOT_FS 才值得多解一次
local HOT_FS = 1.5
local function hot_spot(job, res, cur)
	local cj = job.coarse
	if not (cj and res.hot) then return nil end
	local C, a = cj.h, cj.a
	local mid = math.floor((C - 1) / 2)
	local collapse = rockmech.collapse
	for _, h in ipairs(res.hot) do
		local p = {x = a.x + C * h[1] + mid, y = a.y + C * h[2], z = a.z + C * h[3]}
		if math.max(math.abs(p.x - cur.pos.x), math.abs(p.y - cur.pos.y), math.abs(p.z - cur.pos.z)) > fcfg.radius / 2 then
			for dy = 0, C - 1 do
				local q = {x = p.x, y = p.y + dy, z = p.z}
				local node = core.get_node(q)
				local lith = rockmech.lith_of_node[node.name]
				if lith then
					if collapse.is_excavated({x = q.x, y = q.y - 1, z = q.z}) then
						local rm = collapse.rock.at(lith.name, q.y, node.param2)
						local s1, s3 = h[4] / 1000, h[5] / 1000
						local fs = math.min(collapse.rock.q_fail(rm, 0) / (s1 - s3), rm.sigt / -s3)
						if fs < HOT_FS then return q end
					end
					break
				end
			end
		end
	end
	return nil
end

-- 最後一次解涵蓋 (x, y, z) 時回傳格中心的應力 {σxx, σyy, σzz, σxz, σxy, σyz}（MPa），給關鍵塊體的夾持力
function rockmech.fem_tensor(x, y, z)
	if not last_job then return nil end
	local n = last_job.nx
	local cx, cy, cz = x - last_meta.a.x, y - last_meta.a.y, z - last_meta.a.z
	if cx < 2 or cy < 2 or cz < 2 or cx >= n - 2 or cy >= n - 2 or cz >= n - 2 then return nil end
	local c = 1 + cx + cy * n + cz * n * n
	if not last_job.solid[c] or last_job.soft[c] then return nil end
	local r = last_res
	return {r.sxx[c] / 1000, r.syy[c] / 1000, r.szz[c] / 1000, r.szx[c] / 1000, r.sxy[c] / 1000, r.syz[c] / 1000}
end

-- 頂到岩石、旁邊有自由面的碎石：解出來的 σv 當荷重，往自由面擠（每次解最多 SQUEEZE_MAX 欄，應力大的先）。
-- 四周都被圍住的碎石只受壓，不動
local SQUEEZE_MAX = 32
local function squeeze_rubble(job, res, meta)
	local n = job.nx
	local list = {}
	for c, s in pairs(job.soft) do
		local k = c - 1
		local x, y, z = k % n, math.floor(k / n) % n, math.floor(k / (n * n))
		local above = c + n
		if type(s) ~= "number" and not job.soil[c]          -- 木柱、土不是碎石
				and x >= 2 and y >= 2 and z >= 2 and x < n - 2 and y < n - 2 and z < n - 2
				and job.solid[above] and not job.soft[above] and res.syy[c] > 0 then
			for _, o in ipairs({1, -1, n * n, -n * n}) do
				if meta.open[c + o] and not job.soft[c + o] then
					list[#list + 1] = {x, y, z, res.syy[c]}
					break
				end
			end
		end
	end
	table.sort(list, function(p, q) return p[4] > q[4] end)
	for i = 1, math.min(#list, SQUEEZE_MAX) do
		local e = list[i]
		rockmech.collapse.squeeze({x = meta.a.x + e[1], y = meta.a.y + e[2], z = meta.a.z + e[3]}, e[4])
	end
end

-- 開挖後排解：同時只有一個工作；排隊中離得近的併成一個（範圍內都檢查得到）。
-- far：粗網格派來的，只判定對著開挖空間的面
local pending, busy = {}, false

-- 離所有玩家超過 active_range 的工作先擱置（連鎖崩落的每一輪都經過這裡），玩家回來才從那一輪接著解。
-- 擱置的工作存在世界裡，重開遊戲也接得上
local PARK_KEY = "fem_parked"
local parked = core.deserialize(rockmech.collapse.storage:get_string(PARK_KEY)) or {}
local function save_parked()
	rockmech.collapse.storage:set_string(PARK_KEY, #parked > 0 and core.serialize(parked) or "")
end
local function player_near(p)
	if fcfg.active_range <= 0 then return true end
	for _, pl in ipairs(core.get_connected_players()) do
		if vector.distance(pl:get_pos(), p) <= fcfg.active_range then return true end
	end
	return false
end
local function park(cur)
	core.log("action", ("[rockmech] 玩家離開，應力解暫停 %s 第 %d 輪"):format(core.pos_to_string(cur.pos), cur.round))
	for _, q in ipairs(parked) do
		if vector.distance(q.pos, cur.pos) <= fcfg.radius / 2 then
			q.round = math.min(q.round, cur.round)
			q.far = q.far and cur.far
			q.excav = q.excav or cur.excav
			save_parked()
			return
		end
	end
	parked[#parked + 1] = {pos = cur.pos, round = cur.round, far = cur.far, excav = cur.excav}
	save_parked()
end

-- 同一區（fcfg.radius / 2 內）最快 INTERVAL 秒解一次：這段時間內的觸發併進同一筆（fem_queue），主執行緒組工作不必每秒都做
local INTERVAL = rockmech.cfg.failure.interval or 5
local recent = {}         -- 最近解過的 {pos, t}
local pump_at             -- 已排定的下一次 pump 時間 (s)
local function now() return core.get_us_time() / 1e6 end
local function ready_in(p)
	local t, wait = now(), 0
	for i = #recent, 1, -1 do
		local r = recent[i]
		if t - r.t >= INTERVAL then table.remove(recent, i)
		elseif vector.distance(r.pos, p) <= fcfg.radius / 2 then wait = math.max(wait, r.t + INTERVAL - t) end
	end
	return wait
end
local pump
local function schedule_pump(wait)
	local at = now() + wait
	if pump_at and pump_at <= at + 0.01 then return end
	pump_at = at
	core.after(wait, function() pump_at = nil; pump() end)
end

pump = function()
	if busy then return end
	local cur
	while not cur do
		-- 第一個不用等的；都要等就排在最早可以的時候
		local best_wait, idx = math.huge, nil
		for i, q in ipairs(pending) do
			local w = ready_in(q.pos)
			if w <= 0 then idx = i; best_wait = 0; break end
			if w < best_wait then best_wait = w end
		end
		if not idx then
			if #pending > 0 then schedule_pump(best_wait) end
			return
		end
		cur = table.remove(pending, idx)
		if not player_near(cur.pos) then
			park(cur)
			cur = nil
		end
	end
	recent[#recent + 1] = {pos = cur.pos, t = now()}
	busy = true
	rockmech.fem_run(cur.pos, function(job, res, meta, ms, t_build)
		local t0 = core.get_us_time()
		-- 天然坡面（離觸發點 NEAR 格內、不是對著開挖空間的面）只在觸發點真的挖過岩石（或上一輪有破壞）時才判定：
		-- 天然地形視為已經平衡，砍樹、鏟土、放東西、碎石流動不會讓附近的天然邊坡平白垮掉
		local failed, faces, warned = find_failed(job, res, meta, (not cur.far and cur.excav) and cur.pos or nil)
		update_cracks(meta, job.nx, warned)
		-- 木柱（timber.lua）：木柱格的 σv × 1 m² = 軸力，超過承載力就壓斷；柱頂上方頂板破壞也一起斷。木磚一樣（壓碎）。
		-- 名牌寫軸力和上方頂板的 FS
		if rockmech.timber_fem_check then
			local n, a = job.nx, meta.a
			local function cell(wx, wy, wz)
				local x, y, z = wx - a.x, wy - a.y, wz - a.z
				if x < 1 or y < 1 or z < 1 or x >= n - 1 or y >= n - 1 or z >= n - 1 then return nil end
				return 1 + x + y * n + z * n * n, x, y, z
			end
			rockmech.timber_fem_check(a, n, failed, function(wx, wy, wz)
				local c, x, y, z = cell(wx, wy, wz)
				if not c or not job.solid[c] or job.soft[c] or not meta.lith[c] or not meta.open[c - n] then return nil end
				return (face_fs(job, res, meta, x, y, z, FACES[4]))
			end, function(wx, wy, wz)
				local c = cell(wx, wy, wz)
				if not c or type(job.soft[c]) ~= "number" then return nil end
				return math.max(0, res.syy[c])        -- kPa × 1 m² = kN（壓為正）
			end)
		end
		-- 鋼板樁彎矩、支撐軸力（retain.lua）
		if rockmech.retain_fem_check then rockmech.retain_fem_check(job, res, meta) end
		-- 鋼拱的軸力、彎矩（steelarch.lua）
		if rockmech.steelarch_fem_check then rockmech.steelarch_fem_check(job, res, meta) end
		if not cur.far then squeeze_rubble(job, res, meta) end
		if rockmech.fswarn_refresh then rockmech.fswarn_refresh(cur.pos) end
		if cur.excav or #failed > 0 then rockmech.collapse.queue_block_check(cur.pos) end
		local t_eval = (core.get_us_time() - t0) / 1000
		if #failed > 0 then      -- 只有真的有岩石破壞才記（每次都記 debug.txt 一天幾十 MB）
			core.log("action", ("[rockmech] 應力解驅動 %s 第 %d 輪：%d 輪迭代、解 %.0f ms、組工作 %.1f ms、判定 %.1f ms（%d 面）、總 %.0f ms → %d 格破壞")
				:format(core.pos_to_string(cur.pos), cur.round, res.iters, res.ms, t_build, t_eval, faces, ms, #failed))
		end
		if #failed > 0 then
			rockmech.collapse.apply_failure(failed, cur.round)
			if cur.round < cfg.failure.max_cascade then
				core.after(cfg.failure.cascade_delay, rockmech.fem_queue, cur.pos, cur.round + 1, cur.far, true)
			end
		end
		if cur.round < cfg.failure.max_cascade then
			local q = hot_spot(job, res, cur)
			if q then rockmech.fem_queue(q, cur.round + 1, true) end
		end
		busy = false
		pump()
	end)
end
-- excav：觸發點是挖過的岩石（省略時查開挖紀錄）；只有這樣才判定附近的天然坡面
function rockmech.fem_queue(pos, round, far, excav)
	local p = vector.round(pos)
	if excav == nil then excav = rockmech.collapse.is_excavated(p) end
	for _, q in ipairs(pending) do
		if vector.distance(q.pos, p) <= fcfg.radius / 2 then
			q.round = math.min(q.round, round)
			q.far = q.far and far
			q.excav = q.excav or excav
			return
		end
	end
	pending[#pending + 1] = {pos = p, round = round, far = far, excav = excav}
	core.after(0, pump)
end
-- 碎石、土的增減（倒車、推土機、輸送帶出料、挖走）：荷重變了也要重算。同一區（fcfg.radius / 2）累積變動
-- ≥ 1 m³（8 級，倒進和拿走都算）排一次應力解，判定附近的面。天然地形那一解沒有人放的碎石和它的荷重，
-- 所以只有「堆上去、挖走坡腳」造成的 穩定 → 不穩定 才算（天然解要開著：rockmech_fem_soil）
local load_acc = {}
function rockmech.fem_load_change(pos, dlev)
	if not fcfg.drive or not fcfg.soil or not dlev or dlev == 0 then return end
	local s = math.max(1, math.floor(fcfg.radius / 2))
	local k = math.floor(pos.x / s) .. "," .. math.floor(pos.y / s) .. "," .. math.floor(pos.z / s)
	local v = (load_acc[k] or 0) + math.abs(dlev)
	if v >= rockmech.RUBBLE_LEVELS then
		load_acc[k] = nil
		rockmech.fem_queue(pos, 1, false, true)
	else
		load_acc[k] = v
	end
end
-- 玩家手挖碎石、土（崩落時碎石自己流動不算：那是連鎖的一部分，有自己的輪數上限）
core.register_on_dignode(function(pos, oldnode, digger)
	if digger and digger.is_player and digger:is_player() and rockmech.rubble_level[oldnode.name] then
		rockmech.fem_load_change(pos, rockmech.rubble_level[oldnode.name])
	end
end)
local PARK_CHECK = 2      -- 每幾秒看一次玩家回來了沒
local park_t = 0
core.register_globalstep(function(dtime)
	park_t = park_t + dtime
	if park_t < PARK_CHECK or #parked == 0 then return end
	park_t = 0
	for i = #parked, 1, -1 do
		local q = parked[i]
		if player_near(q.pos) then
			table.remove(parked, i)
			save_parked()
			core.log("action", ("[rockmech] 玩家回來，應力解接著 %s 第 %d 輪"):format(core.pos_to_string(q.pos), q.round))
			rockmech.fem_queue(q.pos, q.round, q.far, q.excav)
		end
	end
end)

-- 玩家走到附近有開挖、但還沒解過的地方（例如重開遊戲）：解一次，裂紋才看得到
local WATCH_MOVE, WATCH_R = 6, 10
local watched
function rockmech.fem_watch(center)
	if not fcfg.drive or (watched and vector.distance(watched, center) <= WATCH_MOVE) then return end
	watched = vector.round(center)
	local is_excavated = rockmech.collapse.is_excavated
	for dz = -WATCH_R, WATCH_R, 2 do for dy = -WATCH_R, WATCH_R, 2 do for dx = -WATCH_R, WATCH_R, 2 do
		if is_excavated({x = watched.x + dx, y = watched.y + dy, z = watched.z + dz}) then
			rockmech.fem_queue(watched, 1, true)
			return
		end
	end end end
end

if fcfg.drive then
	local collapse = rockmech.collapse
	local orig = collapse.queue_failure_check
	collapse.queue_failure_check = function(pos, prev, r, round, far)
		orig(pos, prev, r, round)
		-- 被移除的是完整岩石才算開挖（碎石、土、樹、木頭不算；on_destruct 時那一格還是原本的方塊）
		local name = prev or core.get_node(vector.round(pos)).name
		rockmech.fem_queue(pos, round or 1, far, rockmech.lith_of_node[name] ~= nil)
	end
end

-- 羅盤點一格：解完送訊息給玩家
function rockmech.fem_request(pos, name)
	rockmech.fem_run(pos, function(job, res, meta)
		local text = report(pos, job, res, meta)
		local player = core.get_player_by_name(name)
		if player and rockmech.info_bubble then rockmech.info_bubble(player, text, pos)
		else core.chat_send_player(name, text) end
	end)
end
