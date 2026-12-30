-- rockmech/signpost.lua
-- 路標（單機的村莊地圖）：路邊一根木柱，幾支木臂指向目的地，木臂上方寫名稱和沿路距離。
--   小鎮中心（出生點那段路旁）：每條出鎮道路的目的地（地磅站、翻山道路），加上近處沒有道路的點（鐵路裝車點、隧道洞口，直線 600 m 內）。
--   每條往地磅站的路起點：指向地磅站、指回小鎮。翻山道路兩端：指向另一端；南端也指附近的點。
-- 距離：沿道路中線（haul_line、pass_line）算，沒有道路的點用直線；10 m 進位，1 km 以上寫 km。
-- 柱子是方塊（不能挖、炸不掉）；木臂是不存檔的物件，附近有人才放（跟車輛商的銷售員一樣）。
-- 等小鎮、各條道路都蓋好才放，只放一次（mod storage signposts）；舊世界也會補上（只放在空地上，不拆東西）。

local cfg = rockmech.cfg
if not (cfg.career and cfg.village and not cfg.teacher) then return end
local S = rockmech.S
local storage = rockmech.collapse.storage

local KEY = "signposts"
local POST = "rockmech:signpost"
local ARM = "rockmech:signpost_arm"
local NEAR = 64
local POINT_R = 600                 -- 沒有道路的點：直線這麼近才標
local WOOD = "[fill:16x16:#8a6a44^[fill:16x1:0,3:#7a5c3a^[fill:16x1:0,11:#7a5c3a"

local function noop() end
core.register_node(POST, {
	description = S("Signpost"),
	drawtype = "nodebox", paramtype = "light", sunlight_propagates = true,
	node_box = {type = "fixed", fixed = {{-0.08, -0.5, -0.08, 0.08, 0.5, 0.08}}},
	tiles = {WOOD},
	is_ground_content = false, groups = {not_in_creative_inventory = 1}, on_blast = noop, drop = "",
})
core.register_entity(ARM, {
	initial_properties = {
		physical = false, pointable = false, visual = "cube", visual_size = {x = 1.3, y = 0.26, z = 0.06},
		textures = {WOOD, WOOD, WOOD, WOOD, WOOD, WOOD},
		nametag = "", nametag_color = "#fff2c0", nametag_bgcolor = "#3a2a18c0", static_save = false,
	},
})

local function dist_text(d)
	if d >= 1000 then return S("@1 km", ("%.1f"):format(d / 1000)) end
	return S("@1 m", ("%d"):format(math.max(10, math.floor(d / 10 + 0.5) * 10)))
end
local function line_of(key)
	local s = storage:get_string(key)
	local l = s ~= "" and core.deserialize(s) or nil
	return l and #l >= 2 and l or nil
end
local function length(l, i1, i2)
	local d = 0
	for i = (i1 or 1) + 1, i2 or #l do d = d + math.sqrt((l[i][1] - l[i - 1][1]) ^ 2 + (l[i][2] - l[i - 1][2]) ^ 2) end
	return d
end
local function nearest(l, x, z)
	local bi, bd = 1, math.huge
	for i, p in ipairs(l) do
		local d = (p[1] - x) ^ 2 + (p[2] - z) ^ 2
		if d < bd then bi, bd = i, d end
	end
	return bi, math.sqrt(bd)
end
local function dist2d(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.z - b.z) ^ 2) end
-- 道路線上第 i 點往前（step > 0）或往回的方向
local function dir_along(l, i, step)
	local j = math.max(1, math.min(#l, i + step))
	if j == i then return nil end
	return {x = l[j][1] - l[i][1], z = l[j][2] - l[i][2]}
end

local function town_label() return cfg.field_base and S("Base") or S("Town") end

-- 柱子放在道路點 (x, z) 旁邊（垂直道路方向 dir 往兩側找空地）。回傳柱子底的位置
local function bad_ground(name)
	return name:find("asphalt", 1, true) or name:find("concrete", 1, true) or name:find("camp_", 1, true)
		or name:find("office_", 1, true) or name:find("scale", 1, true) or name:find("rail", 1, true) or name:find("ballast", 1, true)
end
local function find_spot(x, z, dir)
	local L = math.sqrt(dir.x ^ 2 + dir.z ^ 2)
	if L < 1e-6 then dir, L = {x = 1, z = 0}, 1 end
	local px, pz = -dir.z / L, dir.x / L
	local ax, az = dir.x / L, dir.z / L
	-- 沿路前後挪（主街兩側都是店家地塊時，挪到店與店之間或街尾）
	for _, along in ipairs({0, 4, -4, 8, -8, 12, -12, 16, -16, 24, -24, 32, -32}) do
	for d = 3, 9 do
		for _, side in ipairs({1, -1}) do
			local cx, cz = math.floor(x + ax * along + px * d * side + 0.5), math.floor(z + az * along + pz * d * side + 0.5)
			if not (rockmech.village.in_village and rockmech.village.in_village(cx, cz, 0)) then
				for y = 80, -40, -1 do
					local n = core.get_node({x = cx, y = y, z = cz}).name
					if n == "ignore" then break end
					local def = core.registered_nodes[n]
					if def and def.walkable then
						local free = true
						for h = 1, 3 do
							local a = core.get_node({x = cx, y = y + h, z = cz}).name
							if not rockmech.air_like(a) then free = false end
						end
						if free and not bad_ground(n) then return {x = cx, y = y + 1, z = cz} end
						break
					end
				end
			end
		end
	end
	end
end

-- 目的地、柱子位置
local function plan()
	local V = rockmech.village
	local P = V and V.get()
	if not P then return nil end
	local spawn = rockmech.career_spawn and rockmech.career_spawn(cfg.career_camp_dx or 0)
	local main = P.roads[1].points
	local mi = math.floor(#main / 2) + 1
	local center = {x = main[mi][1], z = main[mi][2]}
	local cdir = {x = main[math.min(#main, mi + 1)][1] - main[math.max(1, mi - 1)][1], z = main[math.min(#main, mi + 1)][2] - main[math.max(1, mi - 1)][2]}
	local pass = cfg.pass_road and line_of("pass_line")
	local posts = {}
	local town = {at = center, dir = cdir, arms = {}}
	posts[#posts + 1] = town
	local function arm(post, toward, label, d)
		post.arms[#post.arms + 1] = {dx = toward.x, dz = toward.z, text = label .. "  " .. dist_text(d)}
	end
	local function toward_pt(from, p) return {x = p.x - from.x, z = p.z - from.z} end
	-- 地磅站
	-- 兩座以上：照南北叫北地磅站、南地磅站（穿山隧道）
	local gates = cfg.haul_gates or {}
	local function gate_label(i)
		if #gates >= 2 then
			local north, south = 1, 1
			for k, g in ipairs(gates) do
				if g.z > gates[north].z then north = k end
				if g.z < gates[south].z then south = k end
			end
			if i == north then return S("North weighbridge station") end
			if i == south then return S("South weighbridge station") end
		end
		return cfg.spoil and S("Weighbridge station (spoil site)") or S("Weighbridge station")
	end
	for i = 1, #gates do
		local l = line_of("haul_line" .. (i == 1 and "" or ("_" .. i)))
		local gate_label = gate_label(i)
		if l then
			local start = {x = l[1][1], z = l[1][2]}
			local len = length(l)
			-- 路口：往地磅站、回小鎮
			local jp = {at = start, dir = dir_along(l, 1, 2) or {x = 1, z = 0}, arms = {}}
			arm(jp, dir_along(l, 1, 3) or {x = 1, z = 0}, gate_label, len)
			-- 起點在翻山道路上（不在小鎮）：回小鎮沿翻山道路
			local via_pass = pass and select(2, nearest(pass, start.x, start.z)) < 12 and dist2d(start, center) > 250
			if via_pass then
				local k = nearest(pass, start.x, start.z)
				local back = dir_along(pass, k, -3)
				if back then arm(jp, back, town_label(), length(pass, 1, k) + dist2d(center, {x = pass[1][1], z = pass[1][2]})) end
				local p1 = {x = pass[1][1], z = pass[1][2]}
				arm(town, toward_pt(center, p1), gate_label, dist2d(center, p1) + length(pass, 1, k) + len)
			else
				arm(jp, toward_pt(start, center), town_label(), dist2d(start, center))
				arm(town, toward_pt(center, start), gate_label, dist2d(center, start) + len)
			end
			posts[#posts + 1] = jp
		end
	end
	-- 翻山道路：小鎮那端、南端
	if pass then
		local p1, pn = {x = pass[1][1], z = pass[1][2]}, {x = pass[#pass][1], z = pass[#pass][2]}
		local plen = length(pass)
		arm(town, toward_pt(center, p1), S("Pass road"), dist2d(center, p1) + plen)
		local np = {at = p1, dir = dir_along(pass, 1, 2) or {x = 1, z = 0}, arms = {}}
		arm(np, dir_along(pass, 1, 3) or {x = 0, z = -1}, S("Pass road"), plen)
		posts[#posts + 1] = np
		local sp = {at = pn, dir = dir_along(pass, #pass, -2) or {x = 1, z = 0}, arms = {}, points = true}
		arm(sp, dir_along(pass, #pass, -3) or {x = 0, z = 1}, town_label(), plen + dist2d(center, p1))
		posts[#posts + 1] = sp
	end
	-- 沒有道路的點：直線 POINT_R 內的柱子才標（小鎮、翻山道路南端）
	local points = {}
	if rockmech.rail_load_pos then
		local r = rockmech.rail_load_pos()
		if r then points[#points + 1] = {p = r, label = S("Rail loading point")} end
	end
	if rockmech.fixed_yard_pos then          -- 固定收煤場（stockyard.lua）
		points[#points + 1] = {p = rockmech.fixed_yard_pos(), label = S("Coal buying shed")}
	end
	local td = cfg.tunnel_design
	if td then
		local n, s = td.a, td.b
		if n.z < s.z then n, s = s, n end
		points[#points + 1] = {p = n, label = S("North portal")}
		points[#points + 1] = {p = s, label = S("South portal")}
	end
	for _, post in ipairs(posts) do
		if post == town or post.points then
			for _, q in ipairs(points) do
				local d = dist2d(post.at, q.p)
				if d <= POINT_R and d > 15 then arm(post, toward_pt(post.at, q.p), q.label, d) end
			end
		end
	end
	-- 離得很近的柱子併成一支（翻山道路南端剛好是南地磅站的路口）：木臂照順序合併，同名的留第一支
	local merged = {}
	for _, post in ipairs(posts) do
		local into
		for _, m in ipairs(merged) do if dist2d(m.at, post.at) < 30 then into = m; break end end
		if into then
			local have = {}
			for _, a in ipairs(into.arms) do have[a.text] = true end
			for _, a in ipairs(post.arms) do if not have[a.text] then into.arms[#into.arms + 1] = a end end
		else
			merged[#merged + 1] = post
		end
	end
	return merged, spawn
end

-- 放柱子（區域要載入）：回傳存檔用的清單
local function place(posts)
	local out = {}
	for _, post in ipairs(posts) do
		if #post.arms > 0 then
			local base = find_spot(post.at.x, post.at.z, post.dir)
			if base then
				local n = math.min(4, #post.arms)
				local h = 1 + math.ceil(n * 0.5) + 1
				for k = 0, h - 1 do core.set_node({x = base.x, y = base.y + k, z = base.z}, {name = POST}) end
				local arms = {}
				local info = {}
				for i = 1, n do
					local a = post.arms[i]
					arms[#arms + 1] = {yaw = math.atan2(a.dz, a.dx), y = base.y + h - 0.7 - (i - 1) * 0.5, text = a.text}
					info[#info + 1] = a.text
				end
				out[#out + 1] = {x = base.x, y = base.y, z = base.z, arms = arms}
				core.log("action", ("[rockmech] 路標 %s：%s"):format(core.pos_to_string(base), table.concat(info, "；")))
			else
				core.log("warning", ("[rockmech] 路標：(%d, %d) 附近找不到空地"):format(post.at.x, post.at.z))
			end
		end
	end
	return out
end

local function ready()
	if storage:get_string("village_ground") ~= "1" then return false end
	if storage:get_string("career_site") == "" then return false end
	for i = 1, #(cfg.haul_gates or {}) do
		if cfg.plants and #cfg.plants > 0 and storage:get_string("haul_gate" .. (i == 1 and "" or ("_" .. i))) ~= "1" then return false end
	end
	if cfg.pass_road and storage:get_string("pass_road") ~= "1" then return false end
	return true
end

local building = false
local function build()
	if building then return end
	local posts = plan()
	if not posts then return end
	building = true
	local left = #posts
	local function one_done()
		left = left - 1
		if left > 0 then return end
		local ok, res = pcall(place, posts)
		if not ok then core.log("error", "[rockmech] 路標：" .. tostring(res)); res = {} end
		storage:set_string(KEY, core.serialize(res))
		building = false
	end
	for _, post in ipairs(posts) do
		core.emerge_area({x = post.at.x - 10, y = -40, z = post.at.z - 10}, {x = post.at.x + 10, y = 80, z = post.at.z + 10},
			function(_, _, rem) if rem == 0 then one_done() end end)
	end
end
rockmech.signpost_build = build

-- 木臂：附近有人才放
local arms = {}       -- 柱子序號 → {物件…}
local list
local function all()
	if not list then
		local s = storage:get_string(KEY)
		list = s ~= "" and core.deserialize(s) or nil
	end
	return list
end
local t = 0
core.register_globalstep(function(dtime)
	t = t + dtime
	if t < 2 then return end
	t = 0
	local L = all()
	if not L then
		if storage:get_string(KEY) == "" and ready() then build() end
		list = nil
		return
	end
	local players = core.get_connected_players()
	for i, p in ipairs(L) do
		local near = false
		for _, pl in ipairs(players) do
			if vector.distance(pl:get_pos(), p) < NEAR then near = true; break end
		end
		local objs = arms[i] or {}
		arms[i] = objs
		for k, a in ipairs(p.arms) do
			local o = objs[k]
			local alive = o and o:get_pos()
			if near and not alive then
				local pos = {x = p.x + math.cos(a.yaw) * 0.72, y = a.y, z = p.z + math.sin(a.yaw) * 0.72}
				o = core.add_entity(pos, ARM)
				if o then
					o:set_yaw(a.yaw)
					o:set_properties({nametag = a.text})
				end
				objs[k] = o
			elseif not near and alive then
				o:remove(); objs[k] = nil
			end
		end
	end
end)
