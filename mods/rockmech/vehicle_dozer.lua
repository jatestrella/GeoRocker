-- rockmech/vehicle_dozer.lua
-- 推土機（車身 3×3×3、鏟刀 3 寬伸出車頭 1 m、車尾多 1 m）。由 vehicles.lua 載入。
--   E：放鏟／收鏟（鏟刀與推臂實際抬放）。
--   放鏟：往前開時把鏟刀那一排（車身蓋到的 3～4 欄、高 3 層）與車身前排壓著的薄碎石推到前面，
--         那堆最高 2 格、滿了往前一排（最多 3 排），推不動就停；往前時只壓得過很薄的碎石。
--   收鏟：不推。收鏟或倒車可爬 1 格。HUD 顯示鏟刀前那堆碎石的量
--   空白鍵：設計坡度（關 → 0% → +5% → +10% → −10% → −5%）。開著時放鏟往前，鏟刀把碎石削／填到設計坡面：
--         切換坡度的那一刻，在鏟刀那一排、履帶底的高度起算，沿當時的車頭方向升降；之後收放鏟刀、來回推都對著同一個面，
--         推出來的高度不跟著車子的高低走。多的碎石照樣推成前面那堆。
--   松土（ripping）：放鏟往前被岩石擋住，一直往前頂 RIP_T 秒，就把擋住的岩石耙碎成碎石（原地，跟手挖一樣），接著推走。
--         耙不耙得動看可裂性：岩體強度 σcm（Hoek 2002，含 GSI、相似比、爆破擾動 D）≤ rockmech_dozer_rip_sigcm（預設 10 MPa）。
--         頁岩、煤、風化帶耙得動；花崗岩、安山岩這類硬岩要先爆破（擾動後 σcm 變低）。

local V = rockmech.vehicles
local S = rockmech.S
local NLEV = V.NLEV
local box_tex, face_cells, ground_y, passable = V.box_tex, V.face_cells, V.ground_y, V.passable
local deposit_column, update_hud = V.deposit_column, V.update_hud
local collapse = rockmech.collapse

local def = {desc = S("Bulldozer"), short = S("Dozer"), color = "#e8c828", cap = 0, speed = 2.5,
	half = 1.5, lat = {-1, 0, 1}, eye_up = 1.65, eye_fwd = 0.15, mirror = {x = 1.0, y = 1.4, z = -0.2},
	seat = {x = 0, y = 0.0, z = -1.0},        -- 駕駛艙中間
	cab_eye = {x = 0, y = 1.0, z = -0.5},     -- 駕駛的眼睛：駕駛艙中間、擋風玻璃後 40 cm
	tilt = {front = 1.3, rear = -2.1, side_z = -0.4, side_x = 1.1}, max_grade = math.rad(30),   -- 履帶推土機
	exhaust = {x = 0.5, y = 1.1, z = 1.0},   -- 排氣管口（排煙，vehicles.lua 的 V.exhaust）
	stepheight = 0.3,   -- 放鏟時只壓得過很薄的碎石（要推走，不是爬過去）
	item_desc = S("Right-click to get in; E lowers/raises the blade")}
do   -- 圖示：履帶、車身、駕駛室、前面的推土鏟、後面的松土器
	local c, r = def.color, {}
	V.icon_track(r, 3, 23, 21, 7)
	r[#r + 1] = {6, 15, 17, 8, c}; r[#r + 1] = {6, 7, 9, 8, c}; r[#r + 1] = {8, 9, 5, 4, "#9fd0ff"}
	r[#r + 1] = {22, 20, 4, 2, "#3a3a3a"}; r[#r + 1] = {26, 13, 3, 17, "#3a3a3a"}
	r[#r + 1] = {1, 21, 2, 8, "#3a3a3a"}; r[#r + 1] = {1, 21, 5, 2, "#3a3a3a"}
	def.inv_image = V.icon(r)
end

-- 外觀（原點在 3×3×3 碰撞箱中心；車頭 z +1.5、鏟刀到 +2.5、車尾 −2.5；車底 y −1.5）：
-- 兩側履帶、車架、前方引擎蓋、中後段駕駛艙、車尾配重、排氣管；鏟刀由兩側推臂（繞車架上的樞軸轉）
-- 與兩支油壓缸（引擎蓋前端 → 鏟刀背）撐著
do
	local c = def.color
	local TRACK = V.TRACK
	local y = ("[fill:16x16:%s"):format(c)
	local grille = ("[fill:16x16:%s^[fill:12x9:2,4:#2a2a2a^[fill:12x1:2,6:#4a4a4a^[fill:12x1:2,9:#4a4a4a"):format(c)
	local win = V.cab_glass(c, 2, 2, 12, 8) .. "^[fill:16x2:0,14:#2a2a2a"
	local side = V.cab_side(c, {win = {x = 3, y = 2, w = 10, h = 8}, clear = true, sill = "#2a2a2a", doors = {{x = 2, y = 1, w = 12, h = 12.8}}})
	local side_l = V.flip_side(side)
	local blade = "[fill:16x16:#4a4a4a^[fill:16x2:0,14:#b0b0b0^[fill:16x1:0,0:#3a3a3a"
	local steel = box_tex("#3a3a3a")
	def.parts = {
		{pos = {x = -1.1, y = -1.0, z = -0.4}, size = {x = 0.7, y = 1.0, z = 3.8}, tex = {TRACK, TRACK, TRACK, TRACK, TRACK, TRACK}},
		{pos = {x = 1.1, y = -1.0, z = -0.4}, size = {x = 0.7, y = 1.0, z = 3.8}, tex = {TRACK, TRACK, TRACK, TRACK, TRACK, TRACK}},
		{pos = {x = 0, y = -0.75, z = -0.4}, size = {x = 1.5, y = 0.7, z = 3.6}, tex = box_tex("#3a3a3a")},       -- 車架
		{pos = {x = 0, y = -0.05, z = 0.7}, size = {x = 1.6, y = 1.0, z = 1.6}, tex = {y, y, y, y, grille, y}},    -- 引擎蓋
		{pos = {x = 0, y = 0.55, z = -0.9}, size = {x = 1.8, y = 1.9, z = 1.6}, alpha = true,                     -- 駕駛艙
			tex = {y, "[fill:16x16:#2a2a2a", side, side_l, win, y}},
		{pos = {x = 0, y = -0.6, z = -2.15}, size = {x = 1.6, y = 0.8, z = 0.7}, tex = box_tex("#b89a18")},      -- 車尾配重
		{pos = {x = 0.5, y = 0.75, z = 1.0}, size = {x = 0.12, y = 0.6, z = 0.12}, tex = box_tex("#202020")},     -- 排氣管
		{id = "blade", pos = {x = 0, y = -0.95, z = 2.15}, size = {x = 3.0, y = 1.1, z = 0.3}, tex = {blade, blade, blade, blade, blade, blade}},
		{id = "arm_l", pos = {x = 0, y = 0, z = 0}, size = {x = 0.15, y = 2.3, z = 0.22}, tex = steel},
		{id = "arm_r", pos = {x = 0, y = 0, z = 0}, size = {x = 0.15, y = 2.3, z = 0.22}, tex = steel},
		{id = "cyl_l", pos = {x = 0, y = 0, z = 0}, size = {x = 0.14, y = 0.8, z = 0.14}, tex = box_tex("#c0c0c0")},
		{id = "cyl_r", pos = {x = 0, y = 0, z = 0}, size = {x = 0.14, y = 0.8, z = 0.14}, tex = box_tex("#c0c0c0")},
	}
end
-- 推臂：樞軸 ARM_PIVOT（車架兩側）到鏟刀背 ARM_TIP（鏟刀放下時），長度固定；抬鏟 h（m）時推臂繞樞軸往上轉
local ARM_PIVOT = {x = 1.3, y = -0.8, z = -0.3}
local ARM_TIP = {x = 1.3, y = -1.05, z = 2.0}
local ARM_LEN = math.sqrt((ARM_TIP.y - ARM_PIVOT.y) ^ 2 + (ARM_TIP.z - ARM_PIVOT.z) ^ 2)
local CYL_BASE = {x = 0.6, y = 0.3, z = 1.4}      -- 油壓缸在引擎蓋前端的支點
local BLADE_UP = 0.8                              -- 收鏟時鏟刀抬高 (m)
local BLADE_RATE = 1.2                            -- 抬放速度 (m/s)
local function place_blade(self, h)
	local parts = self.parts
	if not parts then return end
	local th = math.asin(math.max(-1, math.min(1, (ARM_TIP.y + h - ARM_PIVOT.y) / ARM_LEN)))
	local tip_y, tip_z = ARM_PIVOT.y + ARM_LEN * math.sin(th), ARM_PIVOT.z + ARM_LEN * math.cos(th)
	if parts.blade then
		parts.blade:set_attach(self.object, "", {x = 0, y = (tip_y + 0.1) * 10, z = (tip_z + 0.15) * 10}, {x = 0, y = 0, z = 0})
	end
	for _, sd in ipairs({{-1, parts.arm_l, parts.cyl_l}, {1, parts.arm_r, parts.cyl_r}}) do
		local x = sd[1]
		V.seg_attach(self, sd[2], {x = x * ARM_PIVOT.x, y = ARM_PIVOT.y, z = ARM_PIVOT.z}, {x = x * ARM_TIP.x, y = tip_y, z = tip_z})
		local top = {x = x * CYL_BASE.x, y = tip_y + 0.55, z = tip_z}
		local base = {x = x * CYL_BASE.x, y = CYL_BASE.y, z = CYL_BASE.z}
		if sd[3] then
			sd[3]:set_properties({visual_size = {x = 0.14, y = vector.distance(base, top), z = 0.14}})
			V.seg_attach(self, sd[3], base, top)
		end
	end
end

-- 車身（碰撞箱）橫向蓋到的欄（相對車身中心的橫向位置，給 face_cells 的 lat）：
-- 車子沒對齊格線時 3 格寬的碰撞箱會蓋到 4 欄，鏟刀要清掉全部，不然沒清到的那欄會把車身擋住
local function body_lat(pos, s)
	local half = def.half
	local cl = pos.x * -s.z + pos.z * s.x
	local lat = {}
	for k = math.floor(cl - half + 0.52), math.floor(cl + half - 0.02 + 0.5) do lat[#lat + 1] = k - cl end
	return lat
end
local PILE_H, PILE_ROWS = 2, 3   -- 鏟刀前那堆：最高 2 格；前一排滿了往前一排倒，最多往前 3 排

-- 設計坡度（像推土機的 GPS 整平系統）：空白鍵依序切換，nil 是關（鏟刀貼著地面推）。
-- 換坡度的那一刻，在鏟刀那一排、履帶底的高度定一個設計坡面，沿當時的車頭方向升降 grade；
-- 坡面固定在地上：推土機轉向、收放鏟刀、車子被凸起抬高都不會改，再換坡度才重新起算
local GRADES = {nil, 0, 0.05, 0.10, -0.10, -0.05}
local N_GRADES = 6
local function grade_text(g)
	if not g then return S("Off (blade follows the ground)") end
	return ("%+d%%"):format(math.floor(g * 100 + 0.5))
end
local function design_at(d, x, z) return d.h + d.g * ((x - d.x) * d.dx + (z - d.z) * d.dz) end

-- 碎石（夯實碎石也算，推得動）在 c 削到只剩 keep 級，削下的加進 got／grade。
-- 不用 remove_node：它會讓周圍 5 格的碎石重新流動，剛推出去的那堆會流回鏟刀前。
-- 只保留開挖記錄與穩定判定（推走撐住岩石的碎石，上面的岩石照樣會掉）
local function cut_cell(c, node, k, keep, got, grade)
	local n = node.name
	local road = rockmech.road_level[n]
	local base = road and rockmech.RUBBLE or rockmech.rubble_base[n]
	local take = k - keep
	if take <= 0 then return end
	local p2 = road and 0 or node.param2
	local A = rockmech.assay
	local ca = road and A.new(0) or A.get(c, node)          -- 成分（assay.lua）：grade[base] 是這種碎石的料倉
	grade[base] = A.bin_put(grade[base] or {lv = 0, q = 0}, base, take, ca)
	got[base] = (got[base] or 0) + take
	if rockmech.fem_load_change then rockmech.fem_load_change(c, -take) end      -- 荷重變了（femstress.lua）
	if keep > 0 then
		local nn = road and (rockmech.modname .. ":road_l" .. keep) or rockmech.rubble_with_level(base, keep, p2)
		core.swap_node(c, {name = nn, param2 = p2})
		A.set(c, nn, ca)
		return
	end
	core.swap_node(c, {name = "air"})
	A.set(c, "air", ca)          -- swap_node 留下的 metadata 清掉
	collapse.mark_excavated(c)
	collapse.queue_stability_check(c, n)
	rockmech.shotcrete_uncover(c)
end

-- 表土、底土：鏟刀直接刮鬆（變成同樣多的鬆土）再推，不用松土（保護範圍裡的不動）
local function scrape(p, name)
	if rockmech.topsoil_loosen and core.get_item_group(core.get_node(p).name, "rockmech_topsoil") > 0
			and not core.is_protected(p, name or "") then
		return rockmech.topsoil_loosen(p)
	end
	return false
end

-- 設計坡度：鏟刀那一排每一欄，高過設計面的碎石削掉，低於設計面的用削下來的碎石補到設計面。
-- 剩下的照樣推到前面那堆（下一排削到那堆時再拿來填）。設計面以上有岩石 → 回傳原因
local function grade_cut(self, pos, s, lat, y0, got, grade)
	local d = self.design
	local cols = face_cells(pos, s, 1, 2, y0, 1, lat)
	local low = {}
	local rocks = {}         -- 設計面以上的岩石（每一欄都收集，松土一次耙完）
	for _, c in ipairs(cols) do
		local t = design_at(d, c.x, c.z)
		for y = y0 + 2, y0 - 3, -1 do
			local p = {x = c.x, y = y, z = c.z}
			if y + 0.5 > t + 0.5 / NLEV then scrape(p, self.driver) end      -- 設計面以上的表土刮鬆
			local node = core.get_node(p)
			local k = rockmech.rubble_level[node.name] or rockmech.road_level[node.name]
			if k then
				local keep = math.max(0, math.min(k, math.floor((t - (y - 0.5)) * NLEV + 0.5)))
				cut_cell(p, node, k, keep, got, grade)
				if keep > 0 then break end
			elseif not passable(node.name) then
				if y + 0.5 > t + 0.5 / NLEV then
					-- 設計面以上的岩石（這一欄設計面以上的都算）：給松土用
					for yy = y, y0 + 2 do
						local q = {x = c.x, y = yy, z = c.z}
						if yy + 0.5 > t + 0.5 / NLEV and not passable(core.get_node(q).name) and not rockmech.rubble_level[core.get_node(q).name] then rocks[#rocks + 1] = q end
					end
				end
				break
			end
		end
		local top = V.ground_top(c.x, y0 + 2, c.z, 6)
		if top and top < t - 0.5 / NLEV then low[#low + 1] = {x = c.x, z = c.z, top = top, t = t} end
	end
	if #rocks > 0 then return S("Rock above the design grade in front of the blade"), rocks end
	-- 填：照缺的量從削下來的碎石補（先用最多的那種）
	for _, f in ipairs(low) do
		local need = math.floor((f.t - f.top) * NLEV + 0.5)
		local cy = math.floor(f.top + 0.5)       -- 地面那一格（不滿格的碎石）或它上面那格
		for base, lv in pairs(got) do
			if need <= 0 then break end
			local put = math.min(need, lv)
			self.pile = self.pile or {}
			local left = deposit_column(f.x, f.z, cy, base, put, 2, self.pile, rockmech.assay.bin_comp(grade[base], base))
			got[base] = lv - (put - left)
			if got[base] <= 0 then got[base] = nil end
			need = need - (put - left)
		end
	end
end

-- 放鏟往前：把鏟刀那一排（車頭外第一排、高度 0～2 三層）與車身前排壓著的高度 0 碎石收起來，
-- 倒到再前面（每欄最高 PILE_H 格，滿了往前一排，最多 PILE_ROWS 排），不放進車身的位置。
-- 設計坡度開著時改成削／填到設計面（grade_cut），車身前排不動（是剛填好的路面）。
-- 前面是岩石或倒不下 → 放回原處，回傳被擋住的原因（沒被擋住回傳 nil）
local function push(self, pos, s)
	local lat = body_lat(pos, s)
	local y0 = ground_y(pos, def.half)
	local got, grade = {}, {}
	local src
	if self.design then
		local why, rocks = grade_cut(self, pos, s, lat, y0, got, grade)
		if why then return why, rocks end
		src = face_cells(pos, s, 1, 2, y0, 1, lat)
	else
		src = face_cells(pos, s, 1, 2, y0, 3, lat)
		local rocks = {}
		for _, c in ipairs(src) do
			scrape(c, self.driver)
			local n = core.get_node(c).name
			if not rockmech.rubble_level[n] and not passable(n) then rocks[#rocks + 1] = c end
		end
		if #rocks > 0 then return S("Rock in front of the blade"), rocks end   -- 岩石：推不動（頂久了松土）
		for _, c in ipairs(face_cells(pos, s, 1, 1, y0, 1, lat)) do src[#src + 1] = c end
		for _, c in ipairs(src) do
			local node = core.get_node(c)
			local k = rockmech.rubble_level[node.name]
			if k then cut_cell(c, node, k, 0, got, grade) end
		end
	end
	local blocked = false
	local ycap = y0 + PILE_H - 1
	if self.design then
		-- 鏟刀前那堆疊在設計面上（前面還沒削的碎石上面），不是車底的高度：往上坡推時前面本來就比車底高
		ycap = math.floor(design_at(self.design, pos.x + s.x * 3, pos.z + s.z * 3) + 0.5) + PILE_H - 1
	end
	for base, lv in pairs(got) do
		local rest = lv
		for row = 1, PILE_ROWS do
			if rest <= 0 then break end
			local dst = face_cells(pos, s, 1, 2 + row, y0, 1, lat)
			local left = 0
			for i, c in ipairs(dst) do
				local share = math.ceil(rest / (#dst - i + 1))
				rest = rest - share
				-- 從 ycap 往下找落點，往上倒到 ycap 為止
				local y = ycap
				for _ = 1, 8 do
					if not passable(core.get_node({x = c.x, y = y - 1, z = c.z}).name) then break end
					y = y - 1
				end
				self.pile = self.pile or {}
				left = left + deposit_column(c.x, c.z, ycap, base, share, ycap - y + 1, self.pile, rockmech.assay.bin_comp(grade[base], base))
			end
			rest = left
		end
		if rest > 0 then
			-- 前面堆不下：剩下的放回鏟刀前，推土機停住
			blocked = true
			for _, c in ipairs(src) do
				if rest <= 0 then break end
				rest = deposit_column(c.x, c.z, c.y, base, rest, 2, nil, rockmech.assay.bin_comp(grade[base], base))
			end
		end
	end
	return blocked and S("The rubble ahead is piled full (max @1 blocks high, @2 rows ahead)", ("%d"):format(PILE_H), ("%d"):format(PILE_ROWS)) or nil
end

-- 松土：可裂性看岩體強度 σcm（MPa）；不是岩石（設施、木頭…）回傳 nil
local RIP_T = 3            -- 頂住岩石幾秒耙碎
local function rip_sigcm(p)
	local node = core.get_node(p)
	local lith = rockmech.lith_of_node[node.name]
	if not lith then return nil end
	local D = collapse.damage_at_xyz and collapse.damage_at_xyz(p.x, p.y, p.z)
	return collapse.rock.at(lith.name, p.y, node.param2, D).sigcm
end
-- 擋住的岩石：耙得動的、最硬的那格強度
local function rip_limit(owner)
	return rockmech.eff_rip_sigcm and owner and rockmech.eff_rip_sigcm(owner) or rockmech.cfg.dozer_rip_sigcm   -- 研發「推土機推力」
end
local function rippable(rocks, owner)
	local ok, hard = {}, nil
	local limit = rip_limit(owner)
	for _, p in ipairs(rocks) do
		local sc = rip_sigcm(p)
		if sc and sc <= limit and not core.is_protected(p, "") then ok[#ok + 1] = p
		elseif sc and sc > limit then hard = math.max(hard or 0, sc) end
	end
	return ok, hard
end
-- 耙碎：跟手挖一樣（岩石原地變滿格碎石、開挖記錄、穩定判定都照 collapse.lua）
local function rip(cells)
	for _, p in ipairs(cells) do core.dig_node(p) end
end
rockmech.dozer_rip_sigcm = rip_sigcm      -- 測試用

-- 鏟刀前那堆碎石的量（級）：鏟刀前 PILE_ROWS 排、高 3 層
local function pile_amount(pos, s)
	local y0 = ground_y(pos, def.half)
	local lv = 0
	for row = 1, PILE_ROWS do
		for _, c in ipairs(face_cells(pos, s, 1, 2 + row, y0, 3, body_lat(pos, s))) do
			lv = lv + (rockmech.rubble_level[core.get_node(c).name] or 0)
		end
	end
	return lv
end
-- 鏟刀（f = 1，車頭外第一排）或車尾（f = −1）伸出碰撞箱的那段會撞進岩石（碎石不算）：layers 是要檢查的高度
local function overhang_blocked(pos, s, f, layers)
	local y0 = ground_y(pos, def.half)
	for _, dy in ipairs(layers) do
		for _, c in ipairs(face_cells(pos, s, f, 2, y0 + dy, 1, body_lat(pos, s))) do
			local n = core.get_node(c).name
			if not rockmech.rubble_level[n] and not passable(n) then return true end
		end
	end
	return false
end

-- 停止推（停下、後退、收鏟）時，前面那堆照殘餘摩擦角攤開
local function settle_pile(self)
	if not self.pile then return end
	local cells = self.pile
	self.pile = nil
	table.sort(cells, function(a, b) return a.y > b.y end)
	for _, p in ipairs(cells) do collapse.check_cell(p) end
end

function def.hud(self)
	local ds = self.design
	return "  " .. (self.blade and S("[BLADE DOWN] drive forward to push rubble away") or S("[BLADE UP] not pushing rubble"))
		.. "\n" .. (ds and S("Design grade: @1, from (@2, @3) at height @4 (resets from the blade when switched)", grade_text(self.grade),
				("%d"):format(ds.x), ("%d"):format(ds.z), ("%.1f"):format(ds.h))
			or S("Design grade: @1 (resets from the blade when switched)", grade_text(self.grade)))
		.. "\n" .. S("Rubble in front of the blade: @1", V.volume_text(self.pile_lv or 0))
		.. (self.push_msg and ("\n" .. (self.push_plain and self.push_msg
			or S("Can't push: @1; back up and change direction, or clear the way first", self.push_msg))) or "")
end
function def.keys(self) return {{"E", S("Blade down (push rubble)"), on = self.blade}, {S("Space"), S("Design grade")}} end
function def.on_load(self, data)
	if data.blade ~= nil then self.blade = data.blade else self.blade = true end
	self.blade_h = self.blade and 0 or BLADE_UP
	self.grade, self.design = data.grade, data.design
end
function def.on_save(self, data) data.blade, data.grade, data.design = self.blade, self.grade, self.design end
function def.on_spawn(self) place_blade(self, self.blade_h) end

-- 推土、鏟刀與車尾伸出段撞岩石就停、越障高度、鏟刀抬放、鏟刀前碎石量
function def.move(self, ctx)
	local pos, s, fwd, obj = ctx.pos, ctx.s, ctx.fwd, ctx.obj
	-- 鏟刀（車頭外 1 m）、車尾（車尾外 1 m）伸出碰撞箱：往那邊開之前看有沒有人或車
	local la = ctx.speed * 0.1
	local p2 = {x = pos.x + ctx.dir.x * la, y = pos.y, z = pos.z + ctx.dir.z * la}
	local h = def.half
	if (fwd > 0 and V.objects_in(self, p2, ctx.yaw, -h, h, h, h + 1))
		or (fwd < 0 and V.objects_in(self, p2, ctx.yaw, -h, h, -h - 1, -h)) then
		ctx.speed, fwd = 0, 0
	end
	-- 設計坡面：換坡度後第一步定在鏟刀那一排、履帶底的高度（收放鏟刀不會改）
	if self.grade and not self.design then
		local c = {x = pos.x + s.x * 2, z = pos.z + s.z * 2}
		self.design = {x = c.x, z = c.z, h = math.floor((pos.y - def.half) * NLEV + 0.5) / NLEV, dx = s.x, dz = s.z, g = self.grade}
		update_hud(self)
	end
	if self.blade and fwd > 0 then
		self.push_plain = nil
		local why, rocks = push(self, pos, s)
		if why then ctx.speed = 0; settle_pile(self) end
		-- 松土：被岩石擋住，耙得動的頂 RIP_T 秒就耙碎；全部耙不動就說多硬
		local ok, hard = {}, nil
		if rocks then ok, hard = rippable(rocks, self.owner) end
		if #ok > 0 then
			self.rip_t = (self.rip_t or 0) + ctx.dtime
			if self.rip_t >= RIP_T then
				self.rip_t = 0
				rip(ok)
			else
				why = S("Ripping the rock in front of the blade (@1 s)", ("%d"):format(math.ceil(RIP_T - self.rip_t)))
				self.push_plain = true
			end
		else
			self.rip_t = 0
			if hard then
				why = S("Rock too hard to rip (rock mass strength @1 MPa > @2 MPa): blast it first",
					("%.0f"):format(hard), ("%.0f"):format(rip_limit(self.owner)))
			end
		end
		if why ~= self.push_msg then self.push_msg = why; update_hud(self) end
	else
		self.rip_t = 0
		settle_pile(self)
		if fwd > 0 and overhang_blocked(pos, s, 1, {1, 2}) then ctx.speed = 0 end   -- 收鏟：看鏟刀抬起的高度
		if self.push_msg then self.push_msg = nil; update_hud(self) end
	end
	if fwd < 0 and overhang_blocked(pos, s, -1, {1}) then ctx.speed = 0 end        -- 車尾：配重的高度
	-- 越障高度：放鏟往前（含停著）只壓得過很薄的碎石（要推走，不是爬過去）；倒車、收鏟可爬 1 格
	-- 設計坡度開著：前面已經削／填到設計面，順著設計面爬（碎石堆前還沒填到的地方會有一段台階）
	local sh = (self.blade and fwd >= 0) and (self.design and 0.6 or 0.3) or 1.1
	if sh ~= self.step_h then self.step_h = sh; obj:set_properties({stepheight = sh}) end
	-- 鏟刀抬放
	local goal = self.blade and 0 or BLADE_UP
	if self.blade_h ~= goal then
		local st = BLADE_RATE * ctx.dtime
		self.blade_h = math.abs(goal - self.blade_h) <= st and goal or self.blade_h + (goal > self.blade_h and st or -st)
		place_blade(self, self.blade_h)
	end
	-- 鏟刀前碎石量（有變才更新 HUD）
	self.pile_t = (self.pile_t or 0) + ctx.dtime
	if self.pile_t >= 0.3 then
		self.pile_t = 0
		local lv = pile_amount(pos, s)
		if lv ~= self.pile_lv then self.pile_lv = lv; update_hud(self) end
	end
end

function def.action(self, ctx)
	if ctx.ctrl.aux1 then
		self.t_act = 0.5
		self.blade = not self.blade
		update_hud(self)
	elseif ctx.ctrl.jump then
		self.t_act = 0.4
		local i = 1
		for k = 1, N_GRADES do if GRADES[k] == self.grade then i = k end end
		self.grade = GRADES[i % N_GRADES + 1]
		self.design = nil
		update_hud(self)
	end
end

-- 擋人：鏟刀（車頭外 z 1.5..2.5，從地面到抬起時的上緣）與車尾配重（z −2.5..−1.5）
def.overhangs = {
	{x0 = -1.5, x1 = 1.5, z0 = 1.5, z1 = 2.5, y0 = -1.5, y1 = 0.5, body = "z0"},
	{x0 = -0.8, x1 = 0.8, z0 = -2.5, z1 = -1.5, y0 = -1.5, y1 = -0.2, body = "z1"},
}
V.register("dozer", def)
