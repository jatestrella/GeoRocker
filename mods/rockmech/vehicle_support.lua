-- rockmech/vehicle_support.lua
-- 隧道支撐台車（由 vehicles.lua 載入，單機版商店才有）。底盤同鑽堡（vehicle_jumbo.lua 的 carrier）。
-- 實務上通常分成三台，也有合成一台的多功能台車：
--   岩栓台車（rock bolter）：E 在前方斷面的頂拱、側牆自己鑽孔再插岩栓。設定長度 2～6 m、間距 1／2 m。
--   噴凝土台車（shotcrete sprayer）：E 把前方斷面露出的岩面噴 1～3 層（設定；最多 3 層）。用量同手噴：一袋 9 格。
--   鋼支保安裝台車（steel set erector）：E 在前方斷面沿岩面架整圈鋼拱（從牆腳往頂拱）。設定間距 1／2 m。
--   多功能支撐台車：三種都會，設定畫面選工作。比三台貴：省掉在隧道裡換車的功夫。
-- 空白鍵：設定畫面＝安裝設定＋車上材料（V.store_rows：從背包裝滿／卸回背包，收車時還給玩家）。
-- 前方斷面：車頭外第 2～4 m 三個斷面，橫向車身中心線左右各 SIDE m、高度從地面那層往上 HIGH m；
-- 從車頭正前方的空間往外找（同一個開挖空間），貼著岩石的頂拱、側牆格（地板、工作面不算）。
-- 材料放在車上（CAP）：岩栓、噴凝土、鋼拱都是五金行、大地工程顧問的商品，先買好再裝上車。
-- 手做照舊（鑿岩機鑽孔再一支一支插、噴凝土一次 3×3、鋼拱一格一格放）：機器省事才有市場。

local S = rockmech.S
local V = rockmech.vehicles
local box_tex, seg_attach, to_local, update_hud = V.box_tex, V.seg_attach, V.to_local, V.update_hud
local carrier, carrier_move = V.jumbo_carrier, V.jumbo_carrier_move

local D0, D1 = 2, 4          -- 前方斷面：車頭方向離車身中心 D0..D1 m
local SIDE, HIGH = 8, 10     -- 橫向左右各幾 m、地面那層往上幾 m
local BOLT_ITEM, SHOT, ARCH = "rockmech:rock_bolt", "rockmech:shotcrete", "rockmech:steel_arch"
local TIME = {bolt = 1.5, arch = 0.3, spray = 0.07}   -- 一支岩栓（鑽孔＋插）、一格鋼拱、一格噴凝土（一袋 9 格約 0.6 s）
local ITEM_OF = {bolt = BOLT_ITEM, spray = SHOT, arch = ARCH}
local SPRAY_PER_BAG = 9
local CAP = {bolt = 100, arch = 100, spray = 30}     -- 車上最多載幾支岩栓、幾支鋼拱、幾袋噴凝土
local LAYERS = 3                                     -- 噴凝土最多 3 層（groundsupport.lua）

---------------------------------------------------------------- 外觀
-- 每種工作一支作業臂＋自己的工具頭（多功能台車三支並排），車上載的材料看得到（裝多少看多少）：
--   岩栓：鑽桿推進樑＋岩栓推進樑並排、旁邊是岩栓彈匣（Boltec／DS 類）；車上一捆岩栓
--   噴凝土：兩節伸縮臂＋噴嘴（Spraymec 類）；車上混凝土料斗（有料是灰色）、速凝劑桶、料管
--   鋼支保：夾爪（夾著一段鋼拱去架）；車上平台疊著鋼拱
-- 工具頭零件用工具座標：a 往岩面（0 = 工具前端，往後是負的）、s 斷面切線方向、t 第三軸；大小 sa、ss、st
local STEEL, DARK, ARCH_C = "#3a3a3a", "#2a2a2a", "#6c737a"
local MAG_TEX = "[fill:16x16:#4a4a4a^[fill:2x16:2,0:#c0c0c0^[fill:2x16:7,0:#c0c0c0^[fill:2x16:12,0:#c0c0c0"
local TOOL = {
	bolt = {joint = {a = -1.4, t = -0.24}, boom_w = 0.3, parts = {
		{"feed1", a = -1.2, s = -0.15, sa = 2.4, ss = 0.16, st = 0.16, c = STEEL},      -- 鑽桿推進樑
		{"feed2", a = -1.2, s = 0.15, sa = 2.4, ss = 0.16, st = 0.16, c = "#5a5a5a"},   -- 岩栓推進樑
		{"rod", a = -0.9, s = 0.15, t = 0.11, sa = 1.8, ss = 0.06, st = 0.06, c = "#d8d8d8"},   -- 正要打進去的岩栓
		{"mag", a = -1.3, s = 0.45, sa = 1.5, ss = 0.34, st = 0.34, tex = MAG_TEX},       -- 彈匣
		{"cradle", a = -1.4, s = 0.12, t = -0.16, sa = 0.4, ss = 0.95, st = 0.14},       -- 托架（車身顏色）
	}},
	spray = {joint = {a = -0.75}, boom_w = 0.26, stand = 1.2, parts = {   -- stand：噴嘴離岩面幾 m
		{"motor", a = -0.6, sa = 0.3, ss = 0.4, st = 0.4},
		{"noz", a = -0.3, sa = 0.4, ss = 0.22, st = 0.22, c = DARK},
		{"tip", a = -0.05, sa = 0.1, ss = 0.13, st = 0.13, c = "#9a9a9a"},
	}},
	arch = {joint = {a = -0.7}, boom_w = 0.34, parts = {
		{"yoke", a = -0.55, sa = 0.3, ss = 0.95, st = 0.3, c = STEEL},
		{"f1", a = -0.25, s = -0.38, sa = 0.5, ss = 0.12, st = 0.26, c = "#6a6a6a"},
		{"f2", a = -0.25, s = 0.38, sa = 0.5, ss = 0.12, st = 0.26, c = "#6a6a6a"},
		{"held", a = -0.1, sa = 0.2, ss = 1.6, st = 0.16, c = ARCH_C, hide = true},     -- 夾著的鋼拱（作業時才有）
	}},
}
-- 各車的作業臂：根部、收起時工具前端（車身座標）；front：收起的工具伸出車頭幾 m
local RIGS = {
	bolter = {front = 2.6, booms = {bolt = {base = {x = 0, y = 0, z = 1.2}, rest = {x = 0, y = -0.1, z = 4.1}}}},
	sprayer = {front = 1.7, booms = {spray = {base = {x = 0, y = 0.3, z = 1.2}, rest = {x = 0, y = 0.1, z = 3.2}}}},
	erector = {front = 1.5, booms = {arch = {base = {x = 0, y = 0, z = 1.2}, rest = {x = 0, y = -0.2, z = 2.9}}}},
	support_rig = {front = 2.6, booms = {
		bolt = {base = {x = -0.6, y = 0, z = 1.2}, rest = {x = -0.6, y = -0.2, z = 4.1}},
		spray = {base = {x = 0, y = 0.5, z = 1.2}, rest = {x = 0, y = 0.45, z = 3.1}},
		arch = {base = {x = 0.65, y = 0, z = 1.2}, rest = {x = 0.65, y = -0.35, z = 2.9}}}},
}
-- 車上載料（駕駛室後面、動力箱前面的平台，車身座標 z -4.8 ～ -1.6）：x、寬
local DECK = {
	bolter = {bolt = {x = 0, w = 1.6}},
	sprayer = {spray = {x = 0, w = 1.8, ibc = true}},
	erector = {arch = {x = 0, w = 2.1}},
	support_rig = {spray = {x = 0.6, w = 1.1, z = -2.6, len = 1.8}, bolt = {x = -0.6, w = 1.0}, arch = {x = -0.6, w = 1.0, y = 0.05, layers = 2}},
}
local ARCH_LAYERS = 4
local function tex6(top, side, ends) return {top, top, side, side, ends or side, ends or side} end
local BOLTS_SIDE = "[fill:16x16:#7a7a7a^[fill:16x2:0,2:#c8c8c8^[fill:16x2:0,7:#c8c8c8^[fill:16x2:0,12:#c8c8c8"
local BOLTS_END = "[fill:16x16:#3a3a3a^[fill:3x3:2,2:#c8c8c8^[fill:3x3:7,2:#c8c8c8^[fill:3x3:12,2:#c8c8c8^[fill:3x3:2,8:#c8c8c8^[fill:3x3:7,8:#c8c8c8^[fill:3x3:12,8:#c8c8c8"
local ARCH_SIDE = "[fill:16x16:#4c535a^[fill:16x4:0,0:#7c838a^[fill:16x4:0,12:#7c838a"
local CONCRETE, EMPTY = "[fill:16x16:#9c978d^[fill:3x2:4,5:#8a857c^[fill:4x2:9,10:#aaa59b", "[fill:16x16:#1a1a1a"
local IBC = "[fill:16x16:#e8e8e0^[fill:16x1:0,5:#9a9a9a^[fill:16x1:0,10:#9a9a9a^[fill:1x16:5,0:#9a9a9a^[fill:1x16:10,0:#9a9a9a"

local function is_rock(name) return core.get_item_group(name, "rockmech_rock") > 0 end
local function is_arch(name) return core.get_item_group(name, "rockmech_steelarch") > 0 end
-- 開挖空間裡的格：空氣、噴凝土、孔、岩栓、燈（不能站的）、鋼拱
local function open_cell(name)
	if name == "air" or is_arch(name) then return true end
	local d = core.registered_nodes[name]
	return d ~= nil and d.walkable == false and (d.liquidtype or "none") == "none"
end

-- 前方斷面的頂拱、側牆格：{p, dir（往岩面）, roof, t（沿隧道的座標）, c（斷面內的座標：頂拱用橫向、側牆用高度）, j}
-- 每個斷面從車頭正前方（中心線、地面那三層）往外找相連的開挖空間
local function section_cells(pos, s, half)
	local y0 = V.ground_y(pos, half)
	local px, pz = -s.z, s.x   -- 往右
	local out = {}
	for dist = D0, D1 do
		local function at(l, j)
			return {x = math.floor(pos.x + s.x * dist + px * l + 0.5), y = y0 + j, z = math.floor(pos.z + s.z * dist + pz * l + 0.5)}
		end
		local seen, queue = {}, {}
		for j = 0, 2 do
			if open_cell(core.get_node(at(0, j)).name) then queue[#queue + 1] = {0, j}; seen[0 .. ":" .. j] = true end
		end
		local qi = 1
		while qi <= #queue do
			local l, j = queue[qi][1], queue[qi][2]
			qi = qi + 1
			local p = at(l, j)
			local up = at(l, j + 1)
			local roof = is_rock(core.get_node(up).name)
			local side
			for _, dl in ipairs({-1, 1}) do
				if is_rock(core.get_node(at(l + dl, j)).name) then side = dl end
			end
			if roof or side then
				local dir = roof and {x = 0, y = 1, z = 0} or {x = px * side, y = 0, z = pz * side}
				out[#out + 1] = {p = p, dir = dir, roof = roof, t = p.x * s.x + p.z * s.z, c = roof and l or j, j = j, l = l}
			end
			for _, nb in ipairs({{l - 1, j}, {l + 1, j}, {l, j + 1}, {l, j - 1}}) do
				local k = nb[1] .. ":" .. nb[2]
				if not seen[k] and math.abs(nb[1]) <= SIDE and nb[2] >= 0 and nb[2] <= HIGH then
					seen[k] = true
					if open_cell(core.get_node(at(nb[1], nb[2])).name) then queue[#queue + 1] = nb end
				end
			end
		end
	end
	-- 由下往上、由中間往兩側（鋼拱從牆腳架到頂拱）
	table.sort(out, function(a, b)
		if a.t ~= b.t then return a.t < b.t end
		if a.j ~= b.j then return a.j < b.j end
		return math.abs(a.l) < math.abs(b.l)
	end)
	return out
end
rockmech.vehicle_support_cells = section_cells    -- 測試用

-- 設定（各工作分開，多功能台車換工作不會洗掉）
local function blen(self) return self.blen or 4 end      -- 岩栓長度
local function bsp(self) return self.bsp or 2 end        -- 岩栓間距
local function asp(self) return self.asp or 1 end        -- 鋼拱間距
local function slay(self) return self.slay or 1 end      -- 噴凝土一次噴幾層

-- 間距 2 m：沿隧道、斷面內都隔一格
local function on_grid(c, spacing) return spacing == 1 or (c.t % 2 == 0 and c.c % 2 == 0) end
local function on_ring(c, spacing) return spacing == 1 or c.t % 2 == 0 end

-- 沿 dir 從 under 往裡連續幾格岩石（最多 n）
local function rock_run(under, dir, n)
	for k = 0, n - 1 do
		if not rockmech.lith_of_node[core.get_node(vector.add(under, vector.multiply(dir, k))).name] then return k end
	end
	return n
end

-- 工作清單：{kind, p, dir, depth}
local function task_list(self, mode, pos, s, half)
	local cells = section_cells(pos, s, half)
	if #cells == 0 then return nil end
	local list = {}
	if mode == "bolt" then
		for _, c in ipairs(cells) do
			local n = core.get_node(c.p)
			local under = vector.add(c.p, c.dir)
			if on_grid(c, bsp(self)) and not is_arch(n.name) then        -- 岩栓打在兩支鋼拱之間
				local hk = rockmech.hole_kind(n.name)
				if hk == "rockmech:drill_hole" then
					list[#list + 1] = {kind = "bolt", p = c.p, dir = c.dir, hole = true}
				elseif rockmech.air_like(n.name) and rockmech.lith_of_node[core.get_node(under).name] then
					local depth = rock_run(under, c.dir, blen(self))
					list[#list + 1] = {kind = "bolt", p = c.p, dir = c.dir, under = under, depth = depth}
				end
			end
		end
	elseif mode == "arch" then
		local axis = s.x ~= 0 and "x" or "z"
		for _, c in ipairs(cells) do
			local n = core.get_node(c.p).name
			if on_ring(c, asp(self)) and (n == "air" or core.get_item_group(n, "shotcrete_lining") > 0) then
				list[#list + 1] = {kind = "arch", p = c.p, dir = c.dir, axis = axis}
			end
		end
	else
		for _ = 1, slay(self) do      -- 一層一層噴：整個斷面噴完一層再噴下一層
			for _, c in ipairs(cells) do list[#list + 1] = {kind = "spray", p = c.p, dir = c.dir} end
		end
	end
	return list
end

local MODE_NAME = {bolt = S("Rock bolting"), spray = S("Shotcrete"), arch = S("Steel sets")}
local OUT_OF = {bolt = S("Out of rock bolts (Space to load)"), spray = S("Out of shotcrete (Space to load)"),
	arch = S("Out of steel arches (Space to load)")}
local STORE = {bolt = {BOLT_ITEM, CAP.bolt, S("Rock bolts")}, arch = {ARCH, CAP.arch, S("Steel arches")},
	spray = {SHOT, CAP.spray, S("Shotcrete (bags)")}}

-- 一台支撐台車：kind、名稱、顏色、會做的工作（第一個是預設）、價格寫在 config.lua 的商店
local function make(kind, desc, color, modes)
	local RIG, DK = RIGS[kind], DECK[kind]
	local FRONT = RIG.front
	local def = {desc = desc, color = color, cap = 0, store = {}}
	local multi = #modes > 1
	local can = {}
	for _, m in ipairs(modes) do can[m] = true; def.store[#def.store + 1] = STORE[m] end
	def.item_desc = S("Right-click to get in; E works on the tunnel section ahead, Space for settings and materials")
	do   -- 圖示：側面（車頭朝右）：車身、駕駛室、後面平台上的材料、作業臂和工具
		local r = {}
		r[#r + 1] = {2, 17, 20, 7, color}; r[#r + 1] = {14, 9, 7, 8, color}; r[#r + 1] = {15, 10, 5, 4, "#9ac0d8"}
		if kind == "bolter" then
			r[#r + 1] = {2, 14, 11, 3, "#c0c0c0"}; r[#r + 1] = {2, 15, 11, 1, "#7a7a7a"}
			V.icon_line(r, 20, 17, 23, 10, 2, color)
			r[#r + 1] = {20, 8, 12, 1, STEEL}; r[#r + 1] = {20, 10, 12, 1, "#5a5a5a"}; r[#r + 1] = {23, 9, 9, 1, "#e0e0e0"}
			r[#r + 1] = {22, 4, 6, 3, "#4a4a4a"}; r[#r + 1] = {23, 5, 1, 1, "#c0c0c0"}; r[#r + 1] = {26, 5, 1, 1, "#c0c0c0"}
		elseif kind == "sprayer" then
			r[#r + 1] = {2, 9, 7, 8, "#5a5a5a"}; r[#r + 1] = {2, 9, 7, 2, "#9c978d"}; r[#r + 1] = {9, 12, 4, 5, "#e8e8e0"}
			V.icon_line(r, 19, 16, 25, 9, 3, color); V.icon_line(r, 25, 9, 28, 5, 2, "#b0b0b0")
			r[#r + 1] = {27, 2, 3, 3, DARK}; r[#r + 1] = {30, 1, 1, 1, "#a4a29c"}; r[#r + 1] = {31, 3, 1, 1, "#a4a29c"}
		elseif kind == "erector" then
			for i = 0, 3 do r[#r + 1] = {2, 10 + i * 2, 11, 1, i % 2 == 0 and ARCH_C or "#4c535a"} end
			V.icon_line(r, 20, 17, 24, 9, 2, color)
			r[#r + 1] = {23, 6, 6, 2, STEEL}; r[#r + 1] = {23, 3, 1, 3, "#6a6a6a"}; r[#r + 1] = {28, 3, 1, 3, "#6a6a6a"}
			r[#r + 1] = {21, 2, 10, 1, ARCH_C}; r[#r + 1] = {20, 3, 1, 1, ARCH_C}; r[#r + 1] = {31, 3, 1, 1, ARCH_C}
		else
			r[#r + 1] = {2, 10, 5, 7, "#5a5a5a"}; r[#r + 1] = {2, 10, 5, 2, "#9c978d"}; r[#r + 1] = {7, 14, 6, 3, "#c0c0c0"}
			V.icon_line(r, 19, 16, 27, 4, 2, color); r[#r + 1] = {27, 2, 3, 3, DARK}
			V.icon_line(r, 20, 17, 24, 11, 2, color); r[#r + 1] = {23, 10, 9, 1, STEEL}; r[#r + 1] = {23, 12, 9, 1, "#5a5a5a"}
			V.icon_line(r, 21, 18, 24, 16, 2, color); r[#r + 1] = {25, 14, 1, 4, "#6a6a6a"}; r[#r + 1] = {29, 14, 1, 4, "#6a6a6a"}; r[#r + 1] = {25, 15, 5, 1, STEEL}
		end
		V.icon_wheel(r, 7, 26, 4); V.icon_wheel(r, 17, 26, 4)
		def.inv_image = V.icon(r)
	end
	local extra = {}
	local function part(id, pos, size, tex) extra[#extra + 1] = {id = id, pos = pos, size = size, tex = tex} end
	local ZERO = {x = 0, y = 0, z = 0}
	for _, m in ipairs(modes) do
		local T = TOOL[m]
		part(m .. "_boom", ZERO, {x = T.boom_w, y = 1, z = T.boom_w}, box_tex(m == "spray" and "#b0b0b0" or color))
		if m == "spray" then part("spray_boom2", ZERO, {x = 0.42, y = 1, z = 0.42}, box_tex(color)) end   -- 伸縮臂外節
		for _, q in ipairs(T.parts) do part(m .. "_" .. q[1], ZERO, {x = q.ss, y = q.st, z = q.sa}, q.tex and tex6(q.tex, q.tex) or box_tex(q.c or color)) end
	end
	-- 車上載料
	for m, d in pairs(DK) do
		local z, len = d.z or -3.2, d.len or 2.8
		if m == "bolt" then
			part(nil, {x = d.x, y = -0.42, z = z}, {x = d.w + 0.2, y = 0.2, z = len + 0.1}, box_tex(DARK))                     -- 托架
			part("load_bolt", {x = d.x, y = -0.17, z = z}, {x = d.w, y = 0.3, z = len}, tex6(BOLTS_SIDE, BOLTS_SIDE, BOLTS_END))
		elseif m == "spray" then
			local sd = ("[fill:16x16:%s^[fill:16x3:0,12:#3a3a3a"):format(color)
			part("hopper", {x = d.x, y = 0.05, z = z == -3.2 and -2.5 or z}, {x = d.w, y = 1.1, z = d.len or 1.6}, {EMPTY, sd, sd, sd, sd, sd})
			if d.ibc then part(nil, {x = d.x, y = 0.0, z = -4.15}, {x = 1.1, y = 1.1, z = 1.1}, box_tex(IBC)) end
			part("hose1", ZERO, {x = 0.14, y = 1, z = 0.14}, box_tex(DARK)); part("hose2", ZERO, {x = 0.14, y = 1, z = 0.14}, box_tex(DARK))
		else
			local y0 = d.y or -0.48
			if not d.y then part(nil, {x = d.x, y = -0.5, z = z}, {x = d.w + 0.2, y = 0.08, z = len + 0.1}, box_tex("#4a4a4a")) end
			for i = 1, d.layers or ARCH_LAYERS do
				part("load_arch" .. i, {x = d.x, y = y0 + (i - 0.5) * 0.16, z = z}, {x = d.w, y = 0.15, z = len}, tex6(ARCH_C, ARCH_SIDE))
			end
		end
	end
	carrier(def, extra, {deck = true})
	def.overhangs[#def.overhangs + 1] = {x0 = -1.2, x1 = 1.2, z0 = 1.5, z1 = 1.5 + FRONT, y0 = -1.0, y1 = 0.9, body = "z0"}

	-- 工具座標軸：A 往岩面；S 斷面切線方向（頂拱：橫向，側牆：往上，收起：橫向）
	local function frame(A)
		if math.abs(A.y) > 0.5 then return {x = 1, y = 0, z = 0}, {x = 0, y = 0, z = 1} end
		if math.abs(A.x) > 0.5 then return {x = 0, y = 1, z = 0}, {x = 0, y = 0, z = 1} end
		return {x = 1, y = 0, z = 0}, {x = 0, y = 1, z = 0}
	end
	local function at(tip, A, Sx, T, a, sv, t)
		return {x = tip.x + A.x * a + Sx.x * sv + T.x * t, y = tip.y + A.y * a + Sx.y * sv + T.y * t, z = tip.z + A.z * a + Sx.z * sv + T.z * t}
	end
	local function seg(self, o, a, b, w)
		if not o then return end
		o:set_properties({visual_size = {x = w, y = math.max(0.05, vector.distance(a, b)), z = w}})
		seg_attach(self, o, a, b)
	end
	-- 工具 m 的前端擺到 tip（車身座標）、朝 A；作業臂從根部接到工具的接頭
	local function pose(self, m, tip, A, holding)
		local ps = self.parts
		if not ps then return end
		local T, B = TOOL[m], RIG.booms[m]
		local Sx, Tt = frame(A)
		for _, q in ipairs(T.parts) do
			local o = ps[m .. "_" .. q[1]]
			if o then
				local p = at(tip, A, Sx, Tt, q.a or 0, q.s or 0, q.t or 0)
				local function ext(v) return math.abs(A[v]) * q.sa + math.abs(Sx[v]) * q.ss + math.abs(Tt[v]) * q.st end
				o:set_properties({visual_size = {x = ext("x"), y = ext("y"), z = ext("z")}, is_visible = not q.hide or holding == true})
				o:set_attach(self.object, "", {x = p.x * 10, y = p.y * 10, z = p.z * 10}, ZERO)
			end
		end
		local j = at(tip, A, Sx, Tt, T.joint.a or 0, T.joint.s or 0, T.joint.t or 0)
		seg(self, ps[m .. "_boom"], B.base, j, T.boom_w)
		if m == "spray" then   -- 伸縮臂：外節固定長度，內節伸出去
			local d = vector.distance(B.base, j)
			seg(self, ps.spray_boom2, B.base, vector.add(B.base, vector.multiply(vector.subtract(j, B.base), math.min(1, 1.6 / math.max(d, 0.01)))), 0.42)
		end
	end
	local FWD = {x = 0, y = 0, z = 1}
	local function rest(self, m)
		if m then return pose(self, m, RIG.booms[m].rest, FWD) end
		for mm in pairs(RIG.booms) do pose(self, mm, RIG.booms[mm].rest, FWD) end
	end
	-- 車上的材料：裝多少看多少
	local function show_load(self)
		local ps = self.parts
		if not ps then return end
		for m, d in pairs(DK) do
			local n = V.store_count(self, ITEM_OF[m])
			if m == "bolt" and ps.load_bolt then ps.load_bolt:set_properties({is_visible = n > 0})
			elseif m == "spray" and ps.hopper then
				local sd = ("[fill:16x16:%s^[fill:16x3:0,12:#3a3a3a"):format(color)
				ps.hopper:set_properties({textures = {n > 0 and CONCRETE or EMPTY, sd, sd, sd, sd, sd}})
			elseif m == "arch" then
				local L = d.layers or ARCH_LAYERS
				local k = math.ceil(n / CAP.arch * L)
				for i = 1, L do
					local o = ps["load_arch" .. i]
					if o then o:set_properties({is_visible = i <= k}) end
				end
			end
		end
	end
	-- 料管：料斗 → 駕駛室頂 → 噴凝土臂根部
	local function hoses(self)
		local ps, d = self.parts, DK.spray
		if not ps or not d then return end
		local h = {x = d.x + (d.w / 2 - 0.15) * (d.x >= 0 and 1 or -1), y = 0.6, z = (d.z or -2.5) + 0.5}
		local top = {x = h.x, y = 1.45, z = 0.4}
		seg(self, ps.hose1, h, top, 0.14)
		seg(self, ps.hose2, top, RIG.booms.spray.base, 0.14)
	end
	local function mode_of(self) return can[self.mode] and self.mode or modes[1] end

	function def.hud(self)
		local m = mode_of(self)
		local s = "\n" .. (multi and (MODE_NAME[m] .. "  ") or "")
		if m == "bolt" then s = s .. S("Bolt length @1 m, spacing @2 m", ("%d"):format(blen(self)), ("%d"):format(bsp(self)))
		elseif m == "arch" then s = s .. S("Steel set spacing @1 m", ("%d"):format(asp(self)))
		else s = s .. S("@1 layer(s) per pass", ("%d"):format(slay(self))) end
		s = s .. "  " .. S("On board @1 / @2", ("%d"):format(V.store_count(self, ITEM_OF[m])), ("%d"):format(CAP[m]))
		local w = self.work
		if w then s = s .. "  " .. S("Working @1 / @2", ("%d"):format(w.i - 1), ("%d"):format(#w.list)) end
		return s
	end
	function def.keys(self)
		return {{"E", MODE_NAME[mode_of(self)], on = self.work ~= nil}, {S("Space"), S("Settings, materials")}}
	end
	function def.on_load(self, data) self.mode, self.blen, self.bsp, self.asp, self.slay = data.mode, data.blen, data.bsp, data.asp, data.slay end
	function def.on_save(self, data) data.mode, data.blen, data.bsp, data.asp, data.slay = self.mode, self.blen, self.bsp, self.asp, self.slay end
	function def.on_spawn(self) rest(self); show_load(self); hoses(self) end
	carrier_move(def, FRONT, function(self) return self.work ~= nil end)

	local function finish(self, msg)
		local w = self.work
		self.work = nil
		self.msg = msg
		if w then rest(self, w.mode) end
		show_load(self)
		if w and w.done > 0 and rockmech.cfg.fem.drive and w.center then rockmech.fem_queue(w.center, 1) end
		update_hud(self)
	end
	local DONE = {
		bolt = function(n) return S("Installed @1 rock bolts", ("%d"):format(n)) end,
		spray = function(n) return S("Sprayed @1 m² of shotcrete", ("%d"):format(n)) end,
		arch = function(n) return S("Erected @1 m of steel arch", ("%d"):format(n)) end,
	}

	function def.step(self, ctx)
		local w = self.work
		if not w then return end
		if not ctx.d then return end       -- 沒人開：停著等
		local tk = w.list[w.i]
		if not tk then return finish(self, DONE[w.mode](w.done)) end
		if w.t == 0 then   -- 工具頭轉到這一格的岩面
			local dir = tk.dir or {x = 0, y = 0, z = 1}
			local c = to_local(self, tk.p)
			local q = to_local(self, vector.add(tk.p, dir))
			local A = {x = q.x - c.x, y = q.y - c.y, z = q.z - c.z}
			local ax = math.abs(A.x) >= math.abs(A.y) and math.abs(A.x) >= math.abs(A.z) and "x" or math.abs(A.y) >= math.abs(A.z) and "y" or "z"
			A = {x = 0, y = 0, z = 0}; A[ax] = (q[ax] - c[ax]) >= 0 and 1 or -1
			local face = vector.add(c, vector.multiply(A, w.mode == "arch" and 0.45 or 0.5))
			local tip = w.mode == "spray" and vector.subtract(face, vector.multiply(A, TOOL.spray.stand)) or face
			pose(self, w.mode, tip, A, w.mode == "arch")
			w.nozzle, w.face = tip, face
		end
		w.t = w.t + ctx.dtime * (w.mode == "bolt" and rockmech.eff_dig_mult(self.owner) or 1)
		if w.t < TIME[w.mode] then return end
		w.t = 0
		w.i = w.i + 1
		local item = ITEM_OF[w.mode]
		if w.mode == "spray" then
			if w.credit <= 0 then
				if V.store_take(self, item, 1) < 1 then return finish(self, OUT_OF.spray .. "  " .. DONE.spray(w.done)) end
				w.credit = SPRAY_PER_BAG
			end
			if rockmech.spray_cell(tk.p) then
				w.credit = w.credit - 1; w.done = w.done + 1
				if w.nozzle then   -- 噴出去的混凝土
					local a, b = V.to_world(self, w.nozzle), V.to_world(self, w.face)
					local v = vector.multiply(vector.subtract(b, a), 4)
					core.add_particlespawner({amount = 6, time = 0.1, minpos = a, maxpos = a,
						minvel = vector.subtract(v, 0.6), maxvel = vector.add(v, 0.6), minexptime = 0.2, maxexptime = 0.3,
						minsize = 1, maxsize = 2, texture = "[fill:4x4:#a4a29c"})
				end
			end
		else
			if V.store_count(self, item) < 1 then return finish(self, OUT_OF[w.mode] .. "  " .. DONE[w.mode](w.done)) end
			local ok = false
			if w.mode == "bolt" then
				if tk.hole then ok = rockmech.install_bolt(tk.p)
				elseif tk.depth >= 1 and rockmech.make_hole(tk.under, tk.p) then
					core.get_meta(tk.p):set_float("depth", tk.depth)
					ok = rockmech.install_bolt(tk.p)
				end
			else
				local n = core.get_node(tk.p).name
				if n == "air" or core.get_item_group(n, "shotcrete_lining") > 0 then
					rockmech.steelarch_place(tk.p, tk.axis)
					ok = true
				end
			end
			if ok then V.store_take(self, item, 1); w.done = w.done + 1 end
		end
		if w.i % 4 == 0 then update_hud(self); show_load(self) end
	end

	-- 設定畫面：上面是安裝設定（多功能台車三種都列出來，先選工作），下面是車上材料
	local editing = {}
	local FORM = "rockmech:support_" .. kind
	local E = core.formspec_escape
	local function row(fs, y, label, btns)
		fs[#fs + 1] = ("label[0.5,%.2f;%s]"):format(y + 0.35, E(label))
		fs[#fs + 1] = btns
	end
	local function formspec(self)
		local m = mode_of(self)
		local fs = {}
		local y = 0.4
		if multi then
			for i, mm in ipairs(modes) do
				fs[#fs + 1] = ("button[%.2f,%.2f;2.4,0.8;m_%s;%s]"):format(0.5 + (i - 1) * 2.55, y, mm, E((mm == m and "▶ " or "") .. MODE_NAME[mm]))
			end
			y = y + 1.1
		end
		for _, mm in ipairs(modes) do
			if multi then
				fs[#fs + 1] = ("label[0.3,%.2f;%s]"):format(y + 0.2, E(MODE_NAME[mm])); y = y + 0.5
			end
			if mm == "bolt" then
				row(fs, y, S("Bolt length @1 m", ("%d"):format(blen(self))), ("button[4.5,%.2f;0.8,0.7;l_dec;−]button[5.4,%.2f;0.8,0.7;l_inc;+]"):format(y, y))
				y = y + 0.8
				row(fs, y, S("Spacing"), ("button[4.5,%.2f;1.7,0.7;bsp;%s]"):format(y, E(S("@1 m", ("%d"):format(bsp(self))))))
				y = y + 0.8
			elseif mm == "arch" then
				row(fs, y, S("Spacing"), ("button[4.5,%.2f;1.7,0.7;asp;%s]"):format(y, E(S("@1 m", ("%d"):format(asp(self))))))
				y = y + 0.8
			else
				row(fs, y, S("Layers per pass"), ("button[4.5,%.2f;0.8,0.7;s_dec;−]button[5.4,%.2f;0.8,0.7;s_inc;+]label[6.5,%.2f;%d]"):format(y, y, y + 0.35, slay(self)))
				y = y + 0.8
			end
		end
		fs[#fs + 1] = ("box[0.3,%.2f;7.6,0.03;#888888]label[0.3,%.2f;%s]"):format(y + 0.15, y + 0.5, E(S("Materials on board")))
		y = y + 0.9
		fs[#fs + 1] = V.store_rows(self, y)
		y = y + #modes * 1.2
		fs[#fs + 1] = ("button_exit[5.8,%.2f;2.2,0.8;ok;%s]"):format(y + 0.1, E(S("Done")))
		return ("formspec_version[6]size[8.5,%.2f]"):format(y + 1.3) .. table.concat(fs)
	end
	core.register_on_player_receive_fields(function(player, formname, fields)
		if formname ~= FORM then return end
		local name = player:get_player_name()
		local self = editing[name]
		if not self or not self.object:get_pos() then return true end
		for _, mm in ipairs(modes) do
			if fields["m_" .. mm] then self.mode = mm end
		end
		if fields.l_dec then self.blen = math.max(2, blen(self) - 1) end
		if fields.l_inc then self.blen = math.min(6, blen(self) + 1) end
		if fields.bsp then self.bsp = 3 - bsp(self) end
		if fields.asp then self.asp = 3 - asp(self) end
		if fields.s_dec then self.slay = math.max(1, slay(self) - 1) end
		if fields.s_inc then self.slay = math.min(LAYERS, slay(self) + 1) end
		if not self.work then V.store_fields(self, player, fields); show_load(self) end   -- 作業中不能裝卸
		if fields.quit or fields.ok then editing[name] = nil
		else core.show_formspec(name, FORM, formspec(self)) end
		update_hud(self)
		return true
	end)

	function def.action(self, ctx)
		local ctrl, d = ctx.ctrl, ctx.d
		if ctrl.aux1 and not self.work and d then
			self.t_act = 0.5
			local m = mode_of(self)
			local list = task_list(self, m, ctx.pos, ctx.s, def.half)
			if not list then
				self.msg = S("No tunnel wall or roof to work on in the @1 m ahead", ("%d"):format(D1 - D0 + 1))
			elseif #list == 0 then
				self.msg = m == "bolt" and S("Nothing to bolt in the @1 m ahead (bolts go between steel arches)", ("%d"):format(D1 - D0 + 1))
					or S("Already done in the @1 m ahead", ("%d"):format(D1 - D0 + 1))
			elseif V.store_count(self, ITEM_OF[m]) < 1 then
				self.msg = OUT_OF[m]
			else
				local c = list[math.ceil(#list / 2)].p
				self.work = {mode = m, list = list, i = 1, t = 0, done = 0, credit = 0, center = vector.copy(c)}
				self.msg = nil
			end
			update_hud(self)
		elseif ctrl.jump and d then
			self.t_act = 0.5
			editing[d:get_player_name()] = self
			core.show_formspec(d:get_player_name(), FORM, formspec(self))
		end
	end

	V.register(kind, def)
end

make("bolter", S("Rock bolter"), "#3a8a4a", {"bolt"})
make("sprayer", S("Shotcrete sprayer"), "#c8a828", {"spray"})
make("erector", S("Steel set erector"), "#a83a30", {"arch"})
make("support_rig", S("Multi-purpose support rig"), "#5a4a9a", {"bolt", "arch", "spray"})
