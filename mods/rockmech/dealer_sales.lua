-- rockmech/dealer_sales.lua
-- 車輛商的銷售員（小鎮，新世界）：店裡多幾個人，只在展售店裡面走動，右鍵一樣打開車輛商店。
-- 店的範圍照 career.lua build_village_shops 蓋車輛商的算法（地塊、village.dealer_store、半寬 hw）；
-- 不存檔（static_save = false），有玩家在附近就補到 COUNT 個。
local S = rockmech.S
local NPC = "rockmech:dealer_sales"
local COUNT = 3
local NEAR = 48            -- 玩家離店多近才補人（m）
local SPEED = 1.0

local function walkable(pos)
	local def = core.registered_nodes[core.get_node(pos).name]
	return def and def.walkable
end
local function clear(pos)
	local n = core.get_node(pos).name
	if n == "ignore" then return false end
	local def = core.registered_nodes[n]
	return def and not def.walkable and (def.liquidtype or "none") == "none"
end

-- 店裡面：世界座標的範圍 {x1, z1, x2, z2, y（站的那一格）}、站得住的格子
local store
local function store_box()
	if store then return store end
	if rockmech.cfg.field_base then return end      -- 野外基地沒有展售店
	local dl = rockmech.village_lot and rockmech.village_lot("vehicle_dealer")
	if not (dl and rockmech.village and rockmech.village.dealer_store and rockmech.career_placer) then return end      -- 沒有小鎮（舊營地、教學地圖）
	local zb, zf = rockmech.village.dealer_store(dl)
	local hw = math.floor(dl.w / 2) - 1
	local _, at = rockmech.career_placer(dl.x, dl.z, dl.y, dl.rot)
	local a, b = at(-hw + 1, 1, zb + 1), at(hw - 1, 1, zf - 1)
	store = {x1 = math.min(a.x, b.x), x2 = math.max(a.x, b.x), z1 = math.min(a.z, b.z), z2 = math.max(a.z, b.z), y = a.y}
	return store
end
local function inside(pos, box)
	return pos.x > box.x1 - 0.6 and pos.x < box.x2 + 0.6 and pos.z > box.z1 - 0.6 and pos.z < box.z2 + 0.6 and math.abs(pos.y - (box.y - 0.5)) < 1.5
end
-- 隨便挑一格站得住的（腳下實心、上面兩格空）；最外圈留給牆邊的擺設和門口
local function random_spot(box)
	for _ = 1, 30 do
		local x, z = math.random(box.x1, box.x2), math.random(box.z1, box.z2)
		local c = {x = x, y = box.y, z = z}
		if walkable({x = x, y = box.y - 1, z = z}) and clear(c) and clear({x = x, y = box.y + 1, z = z}) then
			return {x = x, y = box.y - 0.5, z = z}
		end
	end
end
-- 打招呼：玩家走到銷售員旁邊，其中一位說一句（同一個玩家 GREET_GAP 秒內只招呼一次，不會三個人一起講）；
-- 平常的台詞（右鍵、自己蹦一句）在 npc_lines.lua
local GREET_GAP = 90
local GREETINGS = {S("Welcome!"), S("Welcome! Looking for a vehicle today?"), S("Hello, take your time looking around.")}
local greeted = {}      -- 玩家 → 上次被招呼的時間
local function greet(o, player)
	local name = player:get_player_name()
	local now = core.get_us_time() / 1e6
	if greeted[name] and now - greeted[name] < GREET_GAP then return end
	greeted[name] = now
	if not rockmech.npc_say then return end
	local info = core.get_player_information(name)
	rockmech.npc_say(o, player, core.get_translated_string(info and info.lang_code ~= "" and info.lang_code or "zh_TW", GREETINGS[math.random(#GREETINGS)]))
end
core.register_on_leaveplayer(function(player) greeted[player:get_player_name()] = nil end)
local function yaw_to(from, to) return (math.atan2 or math.atan)(-(to.x - from.x), to.z - from.z) end

local objs = {}

core.register_entity(NPC, {
	initial_properties = {
		physical = true, collide_with_objects = false, collisionbox = {-0.3, 0, -0.3, 0.3, 1.7, 0.3},
		visual = "mesh", mesh = "character.b3d", textures = {rockmech.npc_skin("sales1")},
		nametag = S("Salesperson"), nametag_color = "#80b0ff", stepheight = 0.6, static_save = false,
	},
	on_activate = function(self, data)
		self.object:set_armor_groups({immortal = 1})
		self.object:set_acceleration({x = 0, y = -9.81, z = 0})
		self.object:set_animation({x = 0, y = 79}, 30)
		local look = tonumber(data) or math.random(3)
		self.look = look
		self.object:set_properties({textures = {rockmech.npc_skin("sales" .. look)}})
		self.idle = math.random(2, 8)
	end,
	get_staticdata = function(self) return tostring(self.look or 1) end,
	on_rightclick = function(self, clicker)
		if rockmech.hand_first and rockmech.hand_first(clicker) then return end
		if rockmech.career_open_shop then rockmech.career_open_shop(clicker, "vehicle") end
	end,
	on_punch = function() return true end,
	on_step = function(self, dtime)
		local box = store_box()
		if not box then self.object:remove(); return end
		local pos = self.object:get_pos()
		local vel = self.object:get_velocity()
		local function anim(kind)
			if self.anim == kind then return end
			self.anim = kind
			if kind == "walk" then self.object:set_animation({x = 168, y = 187}, 20)
			else self.object:set_animation({x = 0, y = 79}, 30) end
		end
		local function stop()
			self.object:set_velocity({x = 0, y = vel.y, z = 0})
			anim("stand")
		end
		-- 跑出店外（被推出去、掉下去）或卡住太久：回到店裡隨便一格
		if not inside(pos, box) or (self.stuck or 0) > 4 then
			local s = random_spot(box)
			if s then self.object:set_pos(s) end
			self.stuck, self.best, self.tgt = 0, nil, nil
			return
		end
		-- 有人在旁邊：停下來看著他
		for _, p in ipairs(core.get_connected_players()) do
			local pp = p:get_pos()
			if vector.distance(pp, pos) < 3 then
				self.tgt = nil
				stop()
				self.object:set_yaw(yaw_to(pos, pp))
				greet(self.object, p)
				return
			end
		end
		if self.tgt then
			local dx, dz = self.tgt.x - pos.x, self.tgt.z - pos.z
			local dt = math.sqrt(dx * dx + dz * dz)
			if dt < 0.5 then
				self.tgt, self.best, self.stuck = nil, nil, 0
				stop()
			else
				if not self.best or dt < self.best - 0.2 then self.best, self.stuck = dt, 0
				else self.stuck = (self.stuck or 0) + dtime end
				if (self.stuck or 0) > 1.5 then self.tgt, self.best, self.stuck = nil, nil, 0; stop(); return end   -- 被擋住：換個地方
				self.object:set_velocity({x = dx / dt * SPEED, y = vel.y, z = dz / dt * SPEED})
				self.object:set_yaw(yaw_to(pos, self.tgt))
				anim("walk")
			end
			return
		end
		-- 沒事：站一下，再走到店裡另一個地方，或轉頭看看
		self.idle = (self.idle or 5) - dtime
		if self.idle <= 0 then
			self.idle = math.random(4, 12)
			if math.random() < 0.6 then self.tgt = random_spot(box)
			else self.object:set_yaw(math.random() * 2 * math.pi) end
		end
		stop()
	end,
})

-- 補人：有玩家在店附近、店那一塊已經載入，就補到 COUNT 個（三個人造型各不一樣）
local t = 0
core.register_globalstep(function(dtime)
	t = t + dtime
	if t < 3 then return end
	t = 0
	local box = store_box()
	if not box then return end
	local c = {x = (box.x1 + box.x2) / 2, y = box.y, z = (box.z1 + box.z2) / 2}
	local near
	for _, p in ipairs(core.get_connected_players()) do
		if vector.distance(p:get_pos(), c) < NEAR then near = true; break end
	end
	if not near then return end
	for i = 1, COUNT do
		local o = objs[i]
		if not (o and o:get_pos()) then
			local s = random_spot(box)
			if s then objs[i] = core.add_entity(s, NPC, tostring(i)) end
		end
	end
end)
rockmech.dealer_sales_box = store_box      -- 測試用
rockmech.dealer_sales_spot = random_spot
