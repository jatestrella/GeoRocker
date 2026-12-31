-- rockmech/vehicle_jumbo.lua
-- 隧道開挖的兩台台車（由 vehicles.lua 載入），共用同一款鉸接式底盤（3 寬 × 3 高 × 約 11 m：前段鑽臂座與駕駛室、
-- 中間鉸接、後段動力箱與電纜捲盤；車尾那段倒車、轉彎前自己檢查，見 V.tail_guard）：
--   鑽堡（雙臂鑿岩台車，Sandvik DT／Epiroc Boomer 類，全長含鑽臂約 13 m）：
--     E：照爆破孔設計圖在車頭前方的工作面鑽一整片孔（寬 × 高的孔網、孔距 1 m；橫向以車身中心線為中、從地面那層往上）。
--        每個孔位沿車頭方向往前找第一個露出的岩面（最遠 REACH 格）；兩支鑽臂輪流鑽，鑽的時候不能開車。
--     空白鍵：爆破孔設計圖（● 裝藥孔／◎ 周邊孔／○ 空孔／· 不鑽，寬 3～13、高 3～9）。● ◎ ○ 都會鑽，鑽好的孔記住設計（meta plan）。
--     爆破孔設計圖紙（rockmech:blast_plan）：拿在手上右鍵畫；對鑽堡按右鍵，畫好的紙 → 鑽堡換成這張，空白紙 → 抄下鑽堡的設計圖。
--     雷射導線（survey.lua）：車在雷射線附近時，孔網的中心線對齊雷射線、最底排在設計底板（雷射高程往下），
--     每個孔記下設計底板（不必先研發勻滑開炸）；HUD 顯示車身離雷射線多遠、車頭偏幾度。地圖有隧道設計時，設計圖畫面多一個「設計斷面」。
--   裝藥台車（Normet Charmec 類：吊臂＋工作籃、乳化炸藥罐）：
--     E：吊臂把工作籃伸到前方工作面，一孔一孔裝藥（設計是空孔的跳過），每孔 n 條，從駕駛的物品欄扣乳膠炸藥（創造模式不扣）。
--     空白鍵：設定每孔幾條（1～4）。
-- 真的工地也是分開的：鑽堡只鑽孔，裝藥台車裝藥（鑽孔時旁邊已有裝藥孔不安全）。

local S = rockmech.S
local V = rockmech.vehicles
local box_tex, seg_attach, to_local, update_hud = V.box_tex, V.seg_attach, V.to_local, V.update_hud

local REACH = 3            -- 孔位從車頭外第一排往前找岩面最多幾格
local MAX_W, MAX_H = 13, 9  -- 孔網最大（雙車道公路隧道 12 × 8 m）
local SG = dofile(core.get_modpath("rockmech") .. "/surveygeom.lua")
local HOLE = "rockmech:drill_hole"
local EMULSION = "rockmech:emulsion"

-- 底盤：外觀零件（不含車頭作業裝置）與共用的設定
local function carrier(def, extra_parts, opts)
	def.half, def.rear = 1.5, 9.5
	def.lat = {-1, 0, 1}
	def.tail_lat, def.tail_dy = {-1.1, 0, 1.1}, {1.2, 2.2}
	def.eye_up, def.eye_fwd = 1.6, 0.8
	def.mirror = {x = 1.35, y = 1.3, z = 0.4}
	def.cab_eye = {x = -0.55, y = 0.9, z = 0.15}     -- 駕駛的眼睛：駕駛室裡、擋風玻璃後 45 cm
	def.rearcam = {x = 0, y = 1.2, z = -9.7}
	def.tilt = {front = 0.4, rear = -7.0, side_z = -3.3, side_x = 1.15}
	def.max_grade = math.rad(15)
	def.speed = 2.5
	local c = def.color
	local o = ("[fill:16x16:%s"):format(c)
	local win = V.cab_glass(c, 1, 2, 14, 9) .. "^[fill:16x2:0,14:#2a2a2a"
	local side = V.cab_side(c, {win = {x = 3, y = 2, w = 11, h = 8}, clear = true, sill = "#2a2a2a", doors = {{x = 2, y = 1, w = 13, h = 12.8}}})
	local side_l = V.flip_side(side)
	local grille = ("[fill:16x16:%s^[fill:14x8:1,4:#2a2a2a^[fill:14x1:1,6:#4a4a4a^[fill:14x1:1,9:#4a4a4a"):format(c)
	local reel = "[fill:16x16:#2c2c2c^[fill:12x12:2,2:#3c3c3c^[fill:4x4:6,6:#1c1c1c"
	local WHEEL, TREAD = V.WHEEL, V.TREAD
	local wheel = {TREAD, TREAD, WHEEL, WHEEL, TREAD, TREAD}
	local parts = {
		{pos = {x = 0, y = -0.85, z = -0.5}, size = {x = 2.4, y = 0.6, z = 4.0}, tex = box_tex("#2a2a2a")},    -- 前段底盤
		{pos = {x = 0, y = -0.8, z = -2.8}, size = {x = 1.0, y = 0.5, z = 0.7}, tex = box_tex("#1e1e1e")},     -- 鉸接
		{pos = {x = 0, y = -0.85, z = -6.2}, size = {x = 2.4, y = 0.6, z = 6.4}, tex = box_tex("#2a2a2a")},    -- 後段底盤
		{pos = {x = 0, y = -0.4, z = 1.4}, size = {x = 2.2, y = 0.9, z = 0.8}, tex = box_tex("#4a4a4a")},      -- 作業裝置座
		{pos = {x = 0, y = 0.45, z = -0.5}, size = {x = 2.4, y = 1.9, z = 2.2}, alpha = true, tex = {o, "[fill:16x16:#2a2a2a", side, side_l, win, o}},   -- 駕駛室（車窗半透明）
		{pos = {x = 0, y = 0.45, z = -1.56}, size = {x = 2.36, y = 1.86, z = 0.04}, tex = box_tex(c)},   -- 駕駛室後牆
		opts and opts.deck and {pos = {x = 0, y = 0.2, z = -6.0}, size = {x = 2.4, y = 1.6, z = 2.4}, tex = {o, o, grille, grille, o, o}}   -- 動力箱（短：前面是載料平台）
			or {pos = {x = 0, y = 0.2, z = -5.0}, size = {x = 2.4, y = 1.6, z = 3.2}, tex = {o, o, grille, grille, o, o}},   -- 動力箱
		{pos = {x = 0, y = 0.45, z = -8.4}, size = {x = 2.2, y = 1.9, z = 1.6}, tex = {reel, reel, reel, reel, reel, reel}},   -- 電纜捲盤
	}
	for _, w in ipairs({{x = -1.15, z = 0.4}, {x = 1.15, z = 0.4}, {x = -1.15, z = -7.0}, {x = 1.15, z = -7.0}}) do
		parts[#parts + 1] = {pos = {x = w.x, y = -0.9, z = w.z}, size = {x = 0.6, y = 1.2, z = 1.2}, tex = wheel}
	end
	for _, p in ipairs(extra_parts) do parts[#parts + 1] = p end
	def.parts = parts
	-- 擋人：車尾那段（車頭作業裝置那段由各車加）
	def.overhangs = {{x0 = -1.3, x1 = 1.3, z0 = -9.5, z1 = -1.5, y0 = -1.5, y1 = 1.4, body = "z1"}}
end

-- 車頭作業裝置伸出碰撞箱（車頭外 front_len m）：往前開前看前方幾排有沒有岩石（碎石不算）、人或車
local function front_blocked(self, def, ctx, front_len)
	local y0 = V.ground_y(ctx.pos, def.half)
	for dist = 2, 1 + math.ceil(front_len) do
		for _, c in ipairs(V.face_cells(ctx.pos, ctx.s, 1, dist, y0 + 1, 1, def.lat)) do
			local n = core.get_node(c).name
			if not rockmech.rubble_level[n] and not V.passable(n) then return true end
		end
	end
	local la = ctx.speed * 0.1
	local p2 = {x = ctx.pos.x + ctx.dir.x * la, y = ctx.pos.y, z = ctx.pos.z + ctx.dir.z * la}
	return V.objects_in(self, p2, ctx.yaw, -1.1, 1.1, def.half, def.half + front_len)
end
-- 共用的行駛：作業中不能開；往前看車頭作業裝置、倒車看車尾
local function carrier_move(def, front_len, busy)
	def.busy = busy
	function def.can_turn(self, pos, yaw, yaw2)
		return not busy(self) and V.tail_can_turn(self, pos, yaw, yaw2, def)
	end
	function def.move(self, ctx)
		if busy(self) then ctx.speed = 0; return end
		if ctx.speed > 0 and front_blocked(self, def, ctx, front_len) then ctx.speed = 0; return end
		V.tail_guard(self, def, ctx)
	end
end

-- 車頭前方工作面上，孔網 w × h 各孔位（橫向以車身中心線為中、從地面那層往上）沿車頭方向往前找：
-- fn(i, j, p, prev, name)：p 是這一格、prev 是前一格；回傳 true 就停（這個孔位找完）
-- g（雷射導線，可省略）：{c = 雷射線在工作面那一格 {x, z}, base = 最底排的高程}：橫向以雷射線為中、從 base 往上
local function scan_face(pos, s, half, w, h, fn, g)
	local y0 = g and g.base or V.ground_y(pos, half)
	local px, pz = -s.z, s.x   -- 往右
	for j = 0, h - 1 do
		for i = 0, w - 1 do
			local l = i - math.floor((w - 1) / 2)
			local prev
			for dist = 2, 2 + REACH do
				local p = {x = math.floor(pos.x + s.x * dist + px * l + 0.5), y = y0 + j, z = math.floor(pos.z + s.z * dist + pz * l + 0.5)}
				if g then   -- 橫向那一軸換成雷射線那一格起算
					if s.x ~= 0 then p.z = g.c.z + pz * l else p.x = g.c.x + px * l end
				end
				if fn(i, j, p, prev, core.get_node(p).name) then break end
				prev = p
			end
		end
	end
end

local function dust(face, dtime)
	core.add_particlespawner({
		amount = 3, time = dtime,
		minpos = vector.subtract(face, 0.1), maxpos = vector.add(face, 0.1),
		minvel = {x = -1, y = 0, z = -1}, maxvel = {x = 1, y = 1.5, z = 1},
		minacc = {x = 0, y = -6, z = 0}, maxacc = {x = 0, y = -6, z = 0},
		minexptime = 0.3, maxexptime = 0.8, minsize = 0.5, maxsize = 1.2,
		texture = "[fill:4x4:#9a9088",
	})
end
-- 孔口岩面上的點（世界座標）
local function face_point(above, under, k)
	return vector.add(above, vector.multiply(vector.subtract(under, above), k or 0.5))
end

-- 支撐台車（vehicle_support.lua）共用同一款底盤
V.jumbo_carrier, V.jumbo_carrier_move = carrier, carrier_move

-- 雷射導線（survey.lua）：車附近的雷射線 → 孔網要對齊的 {c, base, floor, name}；
-- 雷射線在工作面那一格離車身中心線超過 6 m、或跟車頭方向差超過 60° 就不對齊
local GUIDE_DIST = 3       -- 工作面：車身中心往前幾 m
local function guide(pos, s, half)
	local L = rockmech.survey and rockmech.survey.lines_near(pos)
	if not L then return nil end
	local c, y = SG.at_face(L.O, L.D, pos, s, GUIDE_DIST)
	if not c then return nil end
	local px, pz = -s.z, s.x
	if math.abs((c.x - pos.x) * px + (c.z - pos.z) * pz) > 6.5 then return nil end
	local fl = SG.floor_row(y)
	return {c = c, base = math.max(V.ground_y(pos, half), fl), floor = fl, name = L.name, line = L}
end
V.jumbo_guide = guide

---------------------------------------------------------------- 鑽堡
do
	local HOLE_TIME = 0.5      -- 一支鑽臂鑽一個孔 (s)
	local FEED_LEN = 3.0       -- 推進樑長 (m)
	local BOOM_BASE = {{x = -0.6, y = 0.0, z = 1.2}, {x = 0.6, y = 0.0, z = 1.2}}   -- 鑽臂根部（車身座標）
	local BOOM_REST = {{x = -0.6, y = -0.1, z = 2.4}, {x = 0.6, y = -0.1, z = 2.4}} -- 收起時臂端（推進樑中心）
	local FRONT = 2.4          -- 收起的推進樑伸出車頭 (m)

	local def = {desc = S("Drill jumbo"), color = "#d86a18", cap = 0,
		item_desc = S("Right-click to get in; E drills, Space edits the pattern")}
	do   -- 圖示：輪式車身、護頂、往前伸的兩支鑽臂
		local c, r = def.color, {}
		r[#r + 1] = {2, 16, 19, 8, c}; r[#r + 1] = {2, 8, 9, 2, c}
		r[#r + 1] = {3, 10, 1, 6, "#3a3a3a"}; r[#r + 1] = {9, 10, 1, 6, "#3a3a3a"}
		r[#r + 1] = {16, 9, 4, 10, "#3a3a3a"}
		r[#r + 1] = {18, 10, 13, 2, "#b0b0b0"}; r[#r + 1] = {18, 15, 13, 2, "#b0b0b0"}
		r[#r + 1] = {29, 9, 2, 4, "#e0e0e0"}; r[#r + 1] = {29, 14, 2, 4, "#e0e0e0"}
		V.icon_wheel(r, 7, 26, 4); V.icon_wheel(r, 17, 26, 4)
		def.inv_image = V.icon(r)
	end
	local steel = box_tex("#3a3a3a")
	carrier(def, {
		{id = "boom1", pos = {x = 0, y = 0, z = 0}, size = {x = 0.3, y = 1, z = 0.3}, tex = box_tex(def.color)},
		{id = "boom2", pos = {x = 0, y = 0, z = 0}, size = {x = 0.3, y = 1, z = 0.3}, tex = box_tex(def.color)},
		{id = "feed1", pos = {x = 0, y = 0, z = 0}, size = {x = 0.22, y = 0.22, z = FEED_LEN}, tex = steel},
		{id = "feed2", pos = {x = 0, y = 0, z = 0}, size = {x = 0.22, y = 0.22, z = FEED_LEN}, tex = steel},
	})
	def.overhangs[#def.overhangs + 1] = {x0 = -1.0, x1 = 1.0, z0 = 1.5, z1 = 1.5 + FRONT, y0 = -1.0, y1 = 0.5, body = "z0"}

	-- 鑽臂 i 的臂端（推進樑中心，車身座標）擺到 tip；鑽臂從根部到推進樑中段，推進樑朝車頭方向
	local function place_boom(self, i, tip)
		local ps = self.parts
		if not ps then return end
		local base = BOOM_BASE[i]
		local boom, feed = ps["boom" .. i], ps["feed" .. i]
		if boom then
			boom:set_properties({visual_size = {x = 0.3, y = math.max(0.1, vector.distance(base, tip)), z = 0.3}})
			seg_attach(self, boom, base, tip)
		end
		if feed then feed:set_attach(self.object, "", {x = tip.x * 10, y = tip.y * 10, z = tip.z * 10}, {x = 0, y = 0, z = 0}) end
	end
	local function rest_booms(self)
		for i = 1, 2 do place_boom(self, i, BOOM_REST[i]) end
	end
	-- 鑽臂伸到孔位（推進樑前端頂著岩面）
	local function boom_to_hole(self, i, h)
		local lp = to_local(self, face_point(h.above, h.under))
		place_boom(self, i, {x = lp.x, y = lp.y, z = lp.z - FEED_LEN / 2})
	end

	-- 爆破孔設計圖：寬 w、高 h，cells 是 w·h 個字元（由左到右、由下到上）：c 裝藥孔、p 周邊孔、r 空孔、n 不鑽
	-- 周邊孔由玩家自己點（plan.manual）；舊存檔沒有 manual 的照舊：研發「勻滑開炸」後，周邊的裝藥孔自動當周邊孔。
	-- 沒研發「勻滑開炸」時周邊孔照一般裝藥孔鑽、裝。
	local MARK = {c = "●", p = "◎", r = "○", n = "·"}
	local NEXT = {c = "p", p = "r", r = "n", n = "c"}
	local NEXT_PLAIN = {c = "r", p = "r", r = "n", n = "c"}   -- 還沒研發：點不出周邊孔
	local function smooth_of(owner) return rockmech.eff_smooth_blast and rockmech.eff_smooth_blast(owner) or false end
	-- 周邊孔：頂拱、兩側的裝藥孔（底排不算）
	local function perimeter(w, h, cells)
		local function k(i, j) return cells:sub(j * w + i + 1, j * w + i + 1) end
		local function outside(i, j) return i < 0 or i >= w or j >= h or k(i, j) == "n" end
		local t = {}
		for j = 0, h - 1 do for i = 0, w - 1 do
			local c = k(i, j)
			if c == "c" and j > 0 and (outside(i - 1, j) or outside(i + 1, j) or outside(i, j + 1)) then c = "p" end
			t[#t + 1] = c
		end end
		return table.concat(t)
	end
	local function preset(w, h, kind, smooth)
		local t = {}
		local cx, cy = math.floor((w - 1) / 2), math.floor((h - 1) / 2)
		for j = 0, h - 1 do for i = 0, w - 1 do
			local k = "c"
			local d = math.abs(i - cx) + math.abs(j - cy)
			if kind == "cut" and d == 0 then k = "r" end
			if kind == "cut4" and d == 1 then k = "r" end
			if kind == "none" then k = "n" end
			-- 設計斷面：頂上兩排兩邊削角（馬蹄形），中心一個空孔
			if kind == "arch" then
				local e = math.min(i, w - 1 - i)
				if (j == h - 1 and e < 3) or (j == h - 2 and e < 1) then k = "n" elseif d == 0 then k = "r" end
			end
			t[#t + 1] = k
		end end
		local cells = table.concat(t)
		return (smooth and kind ~= "all") and perimeter(w, h, cells) or cells
	end
	local function pattern(self)
		if not self.plan then self.plan = {w = 5, h = 5, cells = preset(5, 5, "cut", smooth_of(self.owner)), manual = true} end
		return self.plan
	end
	local function cell(plan, i, j) return plan.cells:sub(j * plan.w + i + 1, j * plan.w + i + 1) end
	rockmech.vehicle_jumbo_preset = preset   -- 測試用

	-- 依設計圖找出要鑽的孔：{under（岩石）, above（孔口那格）, plan}
	local function hole_list(self, pos, s, g)
		local plan = pattern(self)
		local list = {}
		-- 周邊孔記成 p，裝藥台車裝勻滑開炸藥包（要研發「勻滑開炸」；沒研發照一般裝藥孔）
		local smooth = smooth_of(self.owner)
		local cells = (smooth and not plan.manual) and perimeter(plan.w, plan.h, plan.cells) or plan.cells
		scan_face(pos, s, def.half, plan.w, plan.h, function(i, j, p, prev, n)
			local k = cells:sub(j * plan.w + i + 1, j * plan.w + i + 1)
			if k == "n" then return true end
			if k == "p" and not smooth then k = "c" end
			if rockmech.lith_of_node[n] then
				if prev and core.get_node(prev).name == "air" then list[#list + 1] = {under = p, above = prev, plan = k} end
				return true
			end
			return not V.passable(n)   -- 碎石、其他方塊擋住：這個孔位不鑽
		end, g)
		return list
	end
	rockmech.vehicle_jumbo_holes = hole_list   -- 測試用

	-- 坑道坡度（設計圖畫面切換）：nil 水平；n = 下坡，每往前 n m 降 1 m。
	-- 鑽孔時每個孔記下設計底板（meta floor，drilling.lua 的爆破只破碎到這一層）：平常是最底排孔那層，
	-- 下坡時離上次降的開挖面往前滿 n m 的那一輪，底板低一格（炸完地板降 1 m，鑽堡開下去下一輪接著挖）
	local NEXT_SLOPE = {[0] = 8, [8] = 5, [5] = 0}      -- 水平 → 1:8 → 1:5 → 水平（0 = 水平）
	local function slope_text(n)
		if not n then return S("Level") end
		return S("Decline 1:@1 (@2%)", ("%d"):format(n), ("%d"):format(math.floor(100 / n + 0.5)))
	end
	rockmech.vehicle_jumbo_slope_text = slope_text

	function def.hud(self)
		local plan = pattern(self)
		local s = "\n" .. S("Blast hole pattern @1 × @2", ("%d"):format(plan.w), ("%d"):format(plan.h)) .. (self.slope and ("  " .. S("Tunnel: @1", slope_text(self.slope))) or "")
		if self.drill then s = s .. "  " .. S("Drilling @1 / @2", ("%d"):format(self.drill.done), ("%d"):format(#self.drill.list)) end
		if self.guide_text then s = s .. "\n" .. self.guide_text end
		return s
	end
	function def.keys(self) return {{"E", S("Drill to pattern"), on = self.drill ~= nil}, {S("Space"), S("Edit pattern")}} end
	function def.on_load(self, data)
		if data.plan and data.plan.cells and #data.plan.cells == data.plan.w * data.plan.h then self.plan = data.plan end
		self.slope, self.slope_ref = data.slope, data.slope_ref
	end
	function def.on_save(self, data) data.plan, data.slope, data.slope_ref = self.plan, self.slope, self.slope_ref end
	function def.on_spawn(self) rest_booms(self) end
	carrier_move(def, FRONT, function(self) return self.drill ~= nil end)

	-- 鑽孔：兩支鑽臂各拿下一個孔，HOLE_TIME 秒鑽好
	-- 雷射導線的 HUD：車身中心離雷射線多遠（左右）、車頭偏幾度、設計底板
	local function guide_text(ctx)
		local L = rockmech.survey and rockmech.survey.lines_near(ctx.pos)
		if not L then return nil end
		local along, right, y = SG.offset(L.O, L.D, ctx.pos)
		local f = {x = ctx.dir.x, z = ctx.dir.z}
		if L.D.x * f.x + L.D.z * f.z < 0 then right = -right end      -- 看向車頭方向的左右
		local off = math.floor(math.abs(right) * 10 + 0.5) / 10
		local side = off < 0.15 and S("on the line") or right > 0 and S("@1 m right", ("%.1f"):format(off)) or S("@1 m left", ("%.1f"):format(off))
		local hd = SG.heading_diff(L.D, f)
		local ha = math.floor(math.abs(hd) + 0.5)
		local head = ha == 0 and S("heading on line") or hd > 0 and S("heading @1° right", ha) or S("heading @1° left", ha)
		return S("Laser @1: @2, @3, design floor y = @4", L.name, side, head, SG.floor_row(y))
	end

	function def.step(self, ctx)
		self.guide_t = (self.guide_t or 0) + ctx.dtime
		if self.guide_t >= 0.5 and ctx.d then
			self.guide_t = 0
			local t = guide_text(ctx)
			if t ~= self.guide_text then self.guide_text = t; update_hud(self) end
		end
		local dr = self.drill
		if not dr then return end
		for i = 1, 2 do
			local b = dr.booms[i]
			if not b.hole and dr.next <= #dr.list then
				b.hole, b.t = dr.list[dr.next], 0
				dr.next = dr.next + 1
				boom_to_hole(self, i, b.hole)
			end
			if b.hole then
				b.t = b.t + ctx.dtime * rockmech.eff_dig_mult(self.owner)
				local h = b.hole
				dust(face_point(h.above, h.under, 0.45), ctx.dtime)
				if b.t >= HOLE_TIME then
					if rockmech.make_hole(h.under, h.above) then
						local meta = core.get_meta(h.above)
						meta:set_string("plan", h.plan)
						if h.floor then meta:set_string("floor", tostring(h.floor)) end
						meta:set_string("infotext", h.plan == "r" and S("Drill hole (design: relief hole, do not charge)")
							or h.plan == "p" and S("Drill hole (design: perimeter hole, smooth-blasting cartridge)") or S("Drill hole (design: charged hole)"))
					end
					dr.done = dr.done + 1
					b.hole = nil
					update_hud(self)
				end
			end
		end
		if dr.done >= #dr.list then
			self.drill = nil
			self.msg = S("Drilled @1 holes", ("%d"):format(dr.done))
			rest_booms(self)
			update_hud(self)
		end
	end

	-- 設計圖編輯畫面：鑽堡上（空白鍵）和爆破孔設計圖紙（拿在手上右鍵）共用。
	-- ed = {plan, owner, jumbo = 鑽堡（紙的時候 nil）, slot = 紙在物品欄哪一格, name = 紙的名稱}
	local PAPER = "rockmech:blast_plan"
	local editing = {}   -- 玩家名 → ed
	local function plan_formspec(ed)
		local plan, self = ed.plan, ed.jumbo
		local smooth = smooth_of(ed.owner)
		local cs = (plan.w > 9 or plan.h > 7) and 0.7 or 0.9
		local W = math.max(9, plan.w * cs + 1.5)
		local extra = self and 0 or 0.95
		local fs = {("formspec_version[6]size[%.2f,%.2f]"):format(W, plan.h * cs + 4.6 + extra),
			"label[0.5,0.5;" .. core.formspec_escape(S("Blast hole pattern (looking at the face; the bottom row is at floor level)")) .. "]",
			"label[0.5,1.0;" .. core.formspec_escape(smooth and S("Click a cell to toggle: ● charged  ◎ perimeter  ○ relief  · not drilled")
				or S("Click a cell to toggle: ● charged hole  ○ relief hole  · not drilled")) .. "]",
			"style_type[button;font_size=*1.3]"}
		local x0 = (W - plan.w * cs) / 2
		for j = 0, plan.h - 1 do
			for i = 0, plan.w - 1 do
				local y = 1.5 + (plan.h - 1 - j) * cs
				fs[#fs + 1] = ("button[%.2f,%.2f;%.2f,%.2f;c_%d_%d;%s]"):format(x0 + i * cs, y, cs - 0.05, cs - 0.05, i, j, MARK[cell(plan, i, j)])
			end
		end
		local y = 1.7 + plan.h * cs
		fs[#fs + 1] = "style_type[button;font_size=*1]"
		fs[#fs + 1] = ("label[0.5,%.2f;%s]button[1.6,%.2f;0.7,0.7;w_dec;−]button[2.35,%.2f;0.7,0.7;w_inc;+]"):format(y + 0.35,
			core.formspec_escape(S("Width @1", ("%d"):format(plan.w))), y, y)
		fs[#fs + 1] = ("label[3.5,%.2f;%s]button[4.6,%.2f;0.7,0.7;h_dec;−]button[5.35,%.2f;0.7,0.7;h_inc;+]"):format(y + 0.35,
			core.formspec_escape(S("Height @1", ("%d"):format(plan.h))), y, y)
		-- 坑道坡度（只有鑽堡）：研發「勻滑開炸」才能設定
		if self then
			if not smooth then
				fs[#fs + 1] = ("label[6.3,%.2f;%s]"):format(y + 0.35, core.formspec_escape(S("Decline: research @1 first", S("Smooth blasting"))))
			else
				fs[#fs + 1] = ("button[6.3,%.2f;%.2f,0.7;slope;%s]"):format(y, math.max(2.6, W - 6.8), core.formspec_escape(slope_text(self.slope)))
			end
		else
			-- 紙：名稱
			y = y + 0.95
			fs[#fs + 1] = ("label[0.5,%.2f;%s]field[1.6,%.2f;%.2f,0.7;pname;;%s]field_close_on_enter[pname;false]"):format(y + 0.35,
				core.formspec_escape(S("Name")), y, W - 2.1, core.formspec_escape(ed.name or ""))
		end
		y = y + 1.0
		fs[#fs + 1] = ("button[0.5,%.2f;2.6,0.8;p_all;%s]button[3.2,%.2f;2.6,0.8;p_cut;%s]button[5.9,%.2f;2.6,0.8;p_cut4;%s]"):format(
			y, core.formspec_escape(S("Charge all")), y, core.formspec_escape(S("Center relief-hole cut")), y, core.formspec_escape(S("Cross relief-hole cut")))
		y = y + 0.95
		fs[#fs + 1] = ("button[0.5,%.2f;2.6,0.8;p_none;%s]button_exit[%.2f,%.2f;2.6,0.8;ok;%s]"):format(y, core.formspec_escape(S("Clear")),
			W - 3.1, y, core.formspec_escape(S("Done")))
		local TD = rockmech.cfg.tunnel_design
		if TD then
			fs[#fs + 1] = ("button[3.2,%.2f;%.2f,0.8;p_design;%s]"):format(y, math.max(2.6, W - 6.4),
				core.formspec_escape(S("Design section @1 × @2 m", ("%g"):format(TD.w), ("%g"):format(TD.h))))
		end
		return table.concat(fs)
	end
	local function show_plan(ed, name)
		editing[name] = ed
		core.show_formspec(name, "rockmech:jumbo_plan", plan_formspec(ed))
	end
	local function show_jumbo_plan(self, name)
		local plan = pattern(self)
		-- 舊存檔的設計圖：周邊孔改成畫在圖上（研發過的照舊自動判定的位置）
		if not plan.manual then
			if smooth_of(self.owner) then plan.cells = perimeter(plan.w, plan.h, plan.cells) end
			plan.manual = true
		end
		show_plan({plan = plan, owner = self.owner, jumbo = self}, name)
	end

	-- 爆破孔設計圖紙：meta plan = "寬,高,格子"、name = 名稱
	local function paper_plan(stack)
		local m = stack:get_meta()
		local w, h, cells = m:get_string("plan"):match("^(%d+),(%d+),([cprn]+)$")
		w, h = tonumber(w), tonumber(h)
		if not w or #cells ~= w * h then return nil end
		return {w = w, h = h, cells = cells, manual = true}, m:get_string("name")
	end
	-- 寫到 slot 那格的紙上（一疊空白紙只拿一張來寫，其餘放回物品欄）
	local function write_paper(player, slot, plan, pname)
		local inv = player:get_inventory()
		local st = inv:get_stack("main", slot)
		if st:get_name() ~= PAPER then return false end
		local one = ItemStack(PAPER)
		local m = one:get_meta()
		m:set_string("plan", ("%d,%d,%s"):format(plan.w, plan.h, plan.cells))
		pname = (pname or ""):sub(1, 40)
		m:set_string("name", pname)
		m:set_string("description", S("Blast hole pattern @1 × @2", ("%d"):format(plan.w), ("%d"):format(plan.h)) .. (pname ~= "" and ("  " .. pname) or ""))
		st:take_item(1)
		inv:set_stack("main", slot, one)
		if not st:is_empty() then
			local left = inv:add_item("main", st)
			if not left:is_empty() then core.add_item(player:get_pos(), left) end
		end
		return true
	end
	rockmech.vehicle_jumbo_paper = {read = paper_plan, write = write_paper}   -- 測試用
	local function open_paper(itemstack, user, pointed)
		if not user or not user:is_player() then return itemstack end
		if pointed and pointed.type == "object" then return itemstack end   -- 對著車：交給車的右鍵（鑽堡讀設計圖）
		local name = user:get_player_name()
		local owner = rockmech.account_of and rockmech.account_of(name) or name
		local plan, pname = paper_plan(itemstack)
		if not plan then
			plan = {w = 5, h = 5, cells = preset(5, 5, "cut", smooth_of(owner)), manual = true}
		end
		show_plan({plan = plan, owner = owner, slot = user:get_wield_index(), name = pname}, name)
		return itemstack
	end
	core.register_craftitem(PAPER, {
		description = S("Blast hole pattern sheet") .. "\n" .. S("Right-click to draw; right-click a drill jumbo to load it (a blank sheet copies the jumbo's pattern)"),
		short_description = S("Blast hole pattern sheet"),
		inventory_image = "[fill:16x16:#00000000^[fill:12x14:2,1:#f2eedc^[fill:2x2:4,4:#303030^[fill:2x2:7,4:#303030^[fill:2x2:10,4:#303030"
			.. "^[fill:2x2:4,8:#303030^[fill:2x2:10,8:#303030^[fill:2x2:4,12:#303030^[fill:2x2:7,12:#303030^[fill:2x2:10,12:#303030^[fill:2x2:7,8:#c03020",
		stack_max = 20,
		on_secondary_use = open_paper,
		on_place = function(itemstack, placer, pt)
			local n = pt and pt.under and core.get_node(pt.under)
			local nd = n and core.registered_nodes[n.name]
			if nd and nd.on_rightclick and not (placer and placer:get_player_control().sneak) then
				return nd.on_rightclick(pt.under, n, placer, itemstack, pt)
			end
			return open_paper(itemstack, placer)
		end,
	})
	-- 拿著紙對鑽堡按右鍵：畫好的紙 → 鑽堡換成這張；空白紙 → 把鑽堡的設計圖抄到紙上
	function def.rightclick(self, clicker)
		local st = clicker:get_wielded_item()
		if st:get_name() ~= PAPER then return false end
		local name = clicker:get_player_name()
		local plan, pname = paper_plan(st)
		if plan then
			self.plan = plan
			update_hud(self)
			rockmech.notify(name, S("Drill jumbo now uses pattern @1", S("@1 × @2", ("%d"):format(plan.w), ("%d"):format(plan.h)) .. (pname ~= "" and ("  " .. pname) or "")))
		else
			local p = pattern(self)
			if not p.manual and smooth_of(self.owner) then p = {w = p.w, h = p.h, cells = perimeter(p.w, p.h, p.cells), manual = true} end
			write_paper(clicker, clicker:get_wield_index(), p, "")
			rockmech.notify(name, S("Copied the drill jumbo's pattern onto the sheet"))
		end
		return true
	end

	core.register_on_player_receive_fields(function(player, formname, fields)
		if formname ~= "rockmech:jumbo_plan" then return end
		local name = player:get_player_name()
		local ed = editing[name]
		if not ed then return true end
		local self = ed.jumbo
		if self and not self.object:get_pos() then editing[name] = nil; return true end
		if fields.pname then ed.name = fields.pname end
		local plan = ed.plan
		local function set(p)
			ed.plan = p
			if self then self.plan = p end
			plan = p
		end
		if fields.quit or fields.ok then
			editing[name] = nil
			if self then update_hud(self)
			elseif not write_paper(player, ed.slot, plan, ed.name) then
				rockmech.notify(name, S("The sheet is no longer in that slot; the drawing was not saved"))
			end
			return true
		end
		local smooth = smooth_of(ed.owner)
		local function resize(w, h)
			w, h = math.max(3, math.min(MAX_W, w)), math.max(3, math.min(MAX_H, h))
			if w ~= plan.w or h ~= plan.h then set({w = w, h = h, cells = preset(w, h, "cut", smooth), manual = true}) end
		end
		local nxt = smooth and NEXT or NEXT_PLAIN
		for k in pairs(fields) do
			local i, j = k:match("^c_(%d+)_(%d+)$")
			if i then
				local idx = tonumber(j) * plan.w + tonumber(i) + 1
				if idx <= #plan.cells then
					plan.cells = plan.cells:sub(1, idx - 1) .. nxt[plan.cells:sub(idx, idx)] .. plan.cells:sub(idx + 1)
				end
			end
		end
		if fields.w_dec then resize(plan.w - 1, plan.h) end
		if fields.w_inc then resize(plan.w + 1, plan.h) end
		if fields.h_dec then resize(plan.w, plan.h - 1) end
		if fields.h_inc then resize(plan.w, plan.h + 1) end
		if fields.p_all then plan.cells = preset(plan.w, plan.h, "all", smooth) end
		if fields.p_cut then plan.cells = preset(plan.w, plan.h, "cut", smooth) end
		if fields.p_cut4 then plan.cells = preset(plan.w, plan.h, "cut4", smooth) end
		if fields.p_none then plan.cells = preset(plan.w, plan.h, "none", smooth) end
		local TD = rockmech.cfg.tunnel_design
		if fields.p_design and TD then
			local w, h = math.max(3, math.min(MAX_W, math.floor(TD.w + 0.5))), math.max(3, math.min(MAX_H, math.floor(TD.h + 0.5)))
			set({w = w, h = h, cells = preset(w, h, "arch", smooth), manual = true})
		end
		if self and fields.slope then
			local n = NEXT_SLOPE[self.slope or 0]
			self.slope = n ~= 0 and n or nil
			self.slope_ref = nil          -- 換坡度：下一輪起算
		end
		show_plan(ed, name)
		return true
	end)

	function def.action(self, ctx)
		local ctrl, d = ctx.ctrl, ctx.d
		if ctrl.aux1 and not self.drill then
			self.t_act = 0.5
			local g = guide(ctx.pos, ctx.s, def.half)
			local list = hole_list(self, ctx.pos, ctx.s, g)
			if #list == 0 then
				self.msg = S("No rock face to drill within @1 m ahead (point the front at the rock wall)", ("%d"):format(REACH + 1))
			else
				-- 設計底板（研發「勻滑開炸」才有）：最底排孔那層；下坡時離上次降的開挖面滿 slope m 就低一格
				local smooth = rockmech.eff_smooth_blast and rockmech.eff_smooth_blast(self.owner)
				local y0 = V.ground_y(ctx.pos, def.half)
				local fx, fz = 0, 0
				for _, h in ipairs(list) do fx, fz = fx + h.under.x, fz + h.under.z end
				fx, fz = fx / #list, fz / #list
				local drop = false
				if self.slope and smooth then
					local r = self.slope_ref
					local adv = r and ((fx - r.x) * ctx.s.x + (fz - r.z) * ctx.s.z) or math.huge
					if adv >= self.slope - 0.5 then drop = true; self.slope_ref = {x = fx, z = fz} end
				end
				if g then   -- 雷射導線：設計底板照雷射（坡度由雷射決定，不用下坡設定）
					drop = false
					for _, h in ipairs(list) do h.floor = g.floor end
				elseif smooth then for _, h in ipairs(list) do h.floor = y0 - (drop and 1 or 0) end end
				if drop then self.msg = S("This round lowers the floor by 1 m") end
				self.drill = {list = list, next = 1, done = 0, booms = {{}, {}}}
				if g then self.msg = S("Drilling along laser @1 (design floor y = @2)", g.name, g.floor)
				elseif not drop then self.msg = nil end
			end
			update_hud(self)
		elseif ctrl.jump and d and not self.drill then
			self.t_act = 0.5
			show_jumbo_plan(self, d:get_player_name())
		end
	end

	V.register("jumbo", def)
end

---------------------------------------------------------------- 裝藥台車
do
	local CHARGE_TIME = 0.6    -- 裝一個孔 (s)
	local BOOM_BASE = {x = 0, y = 0.3, z = 1.2}       -- 吊臂根部（車身座標）
	local BASKET_REST = {x = 0, y = 0.2, z = 2.3}     -- 收起時工作籃中心
	local BASKET = {x = 1.2, y = 0.9, z = 1.0}
	local FRONT = 1.4          -- 收起的工作籃伸出車頭 (m)

	local def = {desc = S("Charging unit"), color = "#2a7ac0", cap = 0,
		item_desc = S("Right-click to get in; E charges, Space sets sticks per hole")}
	do   -- 圖示：輪式車身、後面的炸藥罐、吊臂與工作籃
		local c, r = def.color, {}
		r[#r + 1] = {2, 17, 19, 7, c}; r[#r + 1] = {2, 10, 8, 7, "#e8e8e0"}; r[#r + 1] = {2, 13, 8, 1, c}
		V.icon_line(r, 16, 16, 24, 8, 2, c)
		r[#r + 1] = {22, 3, 9, 1, "#e8c020"}; r[#r + 1] = {22, 8, 9, 1, "#e8c020"}
		r[#r + 1] = {22, 3, 1, 6, "#e8c020"}; r[#r + 1] = {30, 3, 1, 6, "#e8c020"}
		V.icon_wheel(r, 7, 26, 4); V.icon_wheel(r, 17, 26, 4)
		def.inv_image = V.icon(r)
	end
	local rail = "[fill:16x16:#00000000^[fill:16x2:0,0:#e8c020^[fill:2x16:0,0:#e8c020^[fill:2x16:14,0:#e8c020^[fill:16x6:0,10:#e8c020"
	local tank = "[fill:16x16:#e8e8e0^[fill:16x3:0,6:" .. def.color
	carrier(def, {
		{id = "boom", pos = {x = 0, y = 0, z = 0}, size = {x = 0.35, y = 1, z = 0.35}, tex = box_tex(def.color)},
		{id = "basket", pos = BASKET_REST, size = BASKET, tex = {rail, "[fill:16x16:#3a3a3a", rail, rail, rail, rail}},
		{pos = {x = 0, y = 0.35, z = -2.4}, size = {x = 1.6, y = 1.4, z = 1.1}, tex = {tank, tank, tank, tank, tank, tank}},   -- 乳化炸藥罐
	})
	def.overhangs[#def.overhangs + 1] = {x0 = -0.8, x1 = 0.8, z0 = 1.5, z1 = 1.5 + FRONT, y0 = -0.5, y1 = 0.8, body = "z0"}

	local function place_basket(self, b)
		local ps = self.parts
		if not ps then return end
		if ps.boom then
			ps.boom:set_properties({visual_size = {x = 0.35, y = math.max(0.1, vector.distance(BOOM_BASE, b)), z = 0.35}})
			seg_attach(self, ps.boom, BOOM_BASE, {x = b.x, y = b.y - BASKET.y / 2, z = b.z - BASKET.z / 2})
		end
		if ps.basket then
			ps.basket:set_properties({use_texture_alpha = true})
			ps.basket:set_attach(self.object, "", {x = b.x * 10, y = b.y * 10, z = b.z * 10}, {x = 0, y = 0, z = 0})
		end
	end

	local function per_hole(self) return self.cart or 2 end

	-- 前方工作面（寬 15、高 10 的範圍，含雙車道斷面）上的鑽孔：設計是空孔的跳過
	local function hole_list(self, pos, s)
		local list = {}
		scan_face(pos, s, def.half, 15, 10, function(i, j, p, prev, n)
			if rockmech.hole_kind(n) == HOLE then
				if core.get_meta(p):get_string("plan") ~= "r" then list[#list + 1] = p end
				return true
			end
			return not V.passable(n) or rockmech.lith_of_node[n] ~= nil
		end)
		return list
	end
	rockmech.vehicle_charger_holes = hole_list   -- 測試用

	-- 駕駛的物品欄裡的乳膠炸藥（item：別的炸藥，例如勻滑開炸藥包；創造模式不限）
	local SMOOTH = "rockmech:smooth_cartridge"
	local function stock(d, item)
		if not d then return math.huge end
		if core.is_creative_enabled(d:get_player_name()) then return math.huge end
		local n = 0
		for _, st in ipairs(d:get_inventory():get_list("main") or {}) do
			if st:get_name() == (item or EMULSION) then n = n + st:get_count() end
		end
		return n
	end

	function def.hud(self)
		local s = "\n" .. S("@1 emulsion sticks per hole", ("%d"):format(per_hole(self)))
		local d = self.driver and core.get_player_by_name(self.driver)
		local n = stock(d)
		s = s .. "  " .. (n == math.huge and S("(not used up in creative mode)") or S("@1 sticks in inventory", ("%d"):format(n)))
		local sm = stock(d, SMOOTH)
		if sm ~= math.huge and sm > 0 then s = s .. "  " .. S("Smooth-blasting cartridges @1", ("%d"):format(sm)) end
		if self.charging then s = s .. "  " .. S("Charging @1 / @2", ("%d"):format(self.charging.done), ("%d"):format(#self.charging.list)) end
		return s
	end
	function def.keys(self) return {{"E", S("Charge (face ahead)"), on = self.charging ~= nil}, {S("Space"), S("Sticks per hole")}} end
	function def.on_load(self, data) self.cart = data.cart end
	function def.on_save(self, data) data.cart = self.cart end
	function def.on_spawn(self) place_basket(self, BASKET_REST) end
	carrier_move(def, FRONT, function(self) return self.charging ~= nil end)

	function def.step(self, ctx)
		local cg = self.charging
		if not cg then return end
		local p = cg.list[cg.done + 1]
		if not p then
			self.charging = nil
			place_basket(self, BASKET_REST)
			update_hud(self)
			return
		end
		if cg.t == 0 then
			-- 工作籃伸到孔口前方、稍低（人站在籃裡裝）
			local lp = to_local(self, p)
			place_basket(self, {x = lp.x, y = lp.y - 0.5, z = lp.z - 0.9})
		end
		cg.t = cg.t + ctx.dtime
		if cg.t >= CHARGE_TIME then
			cg.t = 0
			local d = ctx.d
			-- 周邊孔（鑽堡研發「勻滑開炸」時設計成 p）：裝一條勻滑開炸藥包；身上沒有就照一般裝乳膠炸藥
			if core.get_meta(p):get_string("plan") == "p" and rockmech.hole_kind(core.get_node(p).name) == HOLE and stock(d, SMOOTH) > 0 then
				if rockmech.load_smooth(p, self.driver and core.get_player_by_name(self.driver))
					and d and stock(d, SMOOTH) ~= math.huge then d:get_inventory():remove_item("main", ItemStack(SMOOTH)) end
				cg.done = cg.done + 1
				if cg.done >= #cg.list then self.msg = S("Charged @1 holes", ("%d"):format(cg.done)) end
				update_hud(self)
				return
			end
			local n = math.min(per_hole(self), stock(d))
			if n <= 0 then
				self.msg = S("Out of emulsion (charged @1 holes)", ("%d"):format(cg.done))
				self.charging = nil
				place_basket(self, BASKET_REST)
				update_hud(self)
				return
			end
			local loaded = 0
			for _ = 1, n do
				local hn = rockmech.hole_kind(core.get_node(p).name)
				if hn == HOLE or hn == "rockmech:charged_hole" then
					if rockmech.load_charge(p, p, self.driver and core.get_player_by_name(self.driver)) then loaded = loaded + 1 end
				end
			end
			if d and loaded > 0 and stock(d) ~= math.huge then d:get_inventory():remove_item("main", ItemStack(EMULSION .. " " .. loaded)) end
			cg.done = cg.done + 1
			if cg.done >= #cg.list then self.msg = S("Charged @1 holes", ("%d"):format(cg.done)) end
			update_hud(self)
		end
	end

	local editing = {}
	local function cart_formspec(self)
		local fs = {"formspec_version[6]size[7,3.2]label[0.5,0.6;" .. core.formspec_escape(S("Emulsion sticks per hole")) .. "]"}
		for k = 1, 4 do
			fs[#fs + 1] = ("button[%.2f,1.2;1.3,0.9;n_%d;%s%d]"):format(0.5 + (k - 1) * 1.5, k, k == per_hole(self) and "▶ " or "", k)
		end
		fs[#fs + 1] = "button_exit[4.5,2.3;2,0.7;ok;" .. core.formspec_escape(S("Done")) .. "]"
		return table.concat(fs)
	end
	core.register_on_player_receive_fields(function(player, formname, fields)
		if formname ~= "rockmech:charger_cart" then return end
		local name = player:get_player_name()
		local self = editing[name]
		if not self or not self.object:get_pos() then return true end
		for k = 1, 4 do
			if fields["n_" .. k] then self.cart = k end
		end
		if fields.quit or fields.ok then
			editing[name] = nil
		else
			core.show_formspec(name, "rockmech:charger_cart", cart_formspec(self))
		end
		update_hud(self)
		return true
	end)

	function def.action(self, ctx)
		local ctrl, d = ctx.ctrl, ctx.d
		if ctrl.aux1 and not self.charging then
			self.t_act = 0.5
			local list = hole_list(self, ctx.pos, ctx.s)
			if #list == 0 then
				self.msg = S("No holes to charge within @1 m ahead", ("%d"):format(REACH + 1))
			else
				self.charging = {list = list, done = 0, t = 0}
				self.msg = nil
			end
			update_hud(self)
		elseif ctrl.jump and d and not self.charging then
			self.t_act = 0.5
			editing[d:get_player_name()] = self
			core.show_formspec(d:get_player_name(), "rockmech:charger_cart", cart_formspec(self))
		end
	end

	V.register("charger", def)
end
