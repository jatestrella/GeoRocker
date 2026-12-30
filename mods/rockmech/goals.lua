-- rockmech/goals.lua
-- 工程目標（任務）：世界資料夾的 goals.txt 一行一步（地圖範本的資料夾裡放一份，建新遊戲時跟 rockmech.conf 一起複製進世界），
-- 遊戲自動偵測完成條件，一步完成才換下一步。畫面右上角顯示目前這一步（目標、進度），背包（I）「目標」頁列出全部和提示。
-- 沒有 goals.txt 的世界什麼都不顯示。進度記在 mod storage，每個帳戶一份（單機是玩家、分組是整組）。
--
-- goals.txt 的格式（# 開頭是註解）：
--   條件 參數 | 目標 | 提示 | 獎勵（提示、獎勵可以省略；獎勵是金額，例如 $5000 或 5000，完成那一步就入帳）
--   業主出資的地圖（rockmech_funding = owner）不發獎金，改記每一步完成時的總花費（工程紀錄）
-- 條件類型（別的模組用 rockmech.goals.register 加）：
--   visit x,z 半徑    或 visit x,y,z 半徑    走到那附近（有給 y 時高低也要在半徑內）
--   money 金額                              資金達到
--   borehole 孔數                           鑽了幾孔岩心（野帳本裡的孔）
--   item 物品名稱 [數量]                    背包裡有
--   blast [次數]                            起爆了幾次（鑽孔、貼面、ANFO；拒爆不算）
--   yard                                    劃了堆置處
--   sold 噸數                               累計賣出的純礦噸數（堆置處、地磅站、火車、收煤站、訂單都算）
--   own 車種,車種…                         每一種車都至少有一台（例如 own truck,excavator）
--   connect、advance、fault                  隧道：貫通（breakthrough.lua）、進洞幾 m、穿過斷層帶（tunnelgoals.lua）
local S = rockmech.S
local F = core.formspec_escape
local storage = rockmech.collapse.storage

local G = {types = {}}
rockmech.goals = G

-- def.parse(參數字串) → args（失敗回傳 nil, 錯誤訊息）
-- def.check(player, acc, args, st) → 完成了沒, 進度文字（st：這一步自己的暫存，跟著存檔）
function G.register(kind, def) G.types[kind] = def end

---------------------------------------------------------------------------
-- 讀 goals.txt（等所有模組都登記完條件類型才解析）
---------------------------------------------------------------------------
local steps, errors = {}, {}
G.steps, G.errors = steps, errors

local function split(line)
	local parts = {}
	for piece in (line .. "|"):gmatch("([^|]*)|") do parts[#parts + 1] = piece:match("^%s*(.-)%s*$") end
	return parts
end

local function load()
	local f = io.open(core.get_worldpath() .. "/goals.txt", "r")
	if not f then return end
	local ln = 0
	for line in f:lines() do
		ln = ln + 1
		line = line:gsub("\r$", "")
		if line:match("%S") and not line:match("^%s*#") then
			local p = split(line)
			local kind, argstr = (p[1] or ""):match("^(%S+)%s*(.*)$")
			local def = kind and G.types[kind]
			local args, err
			if not def then err = S("unknown condition \"@1\"", kind or "")
			elseif (p[2] or "") == "" then err = S("no goal text")
			else args, err = def.parse(argstr) end
			local reward = 0
			if args and (p[4] or "") ~= "" then
				reward = tonumber((p[4]:gsub("[%$,%s]", "")))
				if not reward then args, err = nil, S("reward must be an amount, like $5000") end
			end
			if args then
				steps[#steps + 1] = {kind = kind, args = args, title = p[2], hint = p[3] or "", reward = reward}
			else
				errors[#errors + 1] = S("goals.txt line @1: @2", ln, err or "?")
			end
		end
	end
	f:close()
	for _, e in ipairs(errors) do core.log("warning", "[rockmech] " .. core.get_translated_string("en", e)) end
end
core.register_on_mods_loaded(load)

---------------------------------------------------------------------------
-- 進度（每個帳戶）：{i = 目前第幾步, t0 = 開始的遊戲時間, done = {[k] = 完成時離開始幾秒}, st = {[k] = 暫存}}
---------------------------------------------------------------------------
local KEY = "goals:"
local cache = {}
local function get(acc)
	local g = cache[acc]
	if g then return g end
	g = core.deserialize(storage:get_string(KEY .. acc)) or {}
	g.i, g.t0, g.done, g.st = g.i or 1, g.t0 or core.get_gametime(), g.done or {}, g.st or {}
	cache[acc] = g
	return g
end
local function save(acc) storage:set_string(KEY .. acc, core.serialize(cache[acc])) end
local function money(v) return ((rockmech.money_text and rockmech.money_text(v) or ("$%.0f"):format(v)):gsub("^%+", "")) end
local function minutes(sec) return ("%d"):format(math.floor((sec or 0) / 60 + 0.5)) end

function G.progress(acc) return get(acc) end          -- 測試用
function G.reset(acc)
	cache[acc] = nil
	storage:set_string(KEY .. acc, "")
end

---------------------------------------------------------------------------
-- 右上角：目前這一步（兩行：第幾步＋目標、進度）
---------------------------------------------------------------------------
local huds = {}           -- 玩家 → {t, p}
local function hud_set(player, title, prog)
	local name = player:get_player_name()
	local h = huds[name]
	if not title then
		if h then player:hud_remove(h.t); player:hud_remove(h.p); huds[name] = nil end
		return
	end
	if not h then
		h = {
			t = player:hud_add({type = "text", position = {x = 1, y = 0}, offset = {x = -16, y = 16}, alignment = {x = -1, y = 1},
				number = 0xffe080, text = "", style = 1, z_index = 10}),
			p = player:hud_add({type = "text", position = {x = 1, y = 0}, offset = {x = -16, y = 40}, alignment = {x = -1, y = 1},
				number = 0xffffff, text = "", z_index = 10}),
		}
		huds[name] = h
	end
	if h.title ~= title then player:hud_change(h.t, "text", title); h.title = title end
	if h.prog ~= prog then player:hud_change(h.p, "text", prog); h.prog = prog end
end
core.register_on_leaveplayer(function(player) huds[player:get_player_name()] = nil end)

local SHOW_DONE = 30      -- 全部完成後右上角再留幾秒

local function tick(player)
	local name = player:get_player_name()
	local acc = rockmech.account_of(name)
	local g = get(acc)
	local now = core.get_gametime()
	local s = steps[g.i]
	if not s then
		hud_set(player, g.all_t and now - g.t0 - g.all_t < SHOW_DONE and S("All goals complete") or nil, "")
		return
	end
	g.st[g.i] = g.st[g.i] or {}
	local ok, done, prog = pcall(G.types[s.kind].check, player, acc, s.args, g.st[g.i])
	if not ok then
		core.log("error", "[rockmech] goals: " .. tostring(done))
		done, prog = false, ""
	end
	if done then
		g.done[g.i] = now - g.t0
		if rockmech.owner_funded then
			g.cost = g.cost or {}
			g.cost[g.i] = rockmech.spent(name)
		end
		g.i = g.i + 1
		if not steps[g.i] then g.all_t = now - g.t0 end
		save(acc)
		rockmech.notify_account(acc, core.colorize("#ffe080", S("Goal complete: @1", s.title)))
		if rockmech.owner_funded then
			rockmech.notify_account(acc, S("Total spent @1, @2 min", money(rockmech.spent(name)), minutes(g.done[g.i - 1])))
		elseif s.reward ~= 0 then
			rockmech.add_money(name, s.reward)
			rockmech.notify_account(acc, S("Reward @1", money(s.reward)))
		end
		if steps[g.i] then rockmech.notify_account(acc, S("Next goal: @1", steps[g.i].title))
		else rockmech.notify_account(acc, core.colorize("#ffe080", S("All goals complete (@1 min)", minutes(g.all_t)))) end
		core.sound_play("rockmech_coin", {to_player = name, gain = 0.6}, true)
		return tick(player)
	end
	hud_set(player, S("Goal @1/@2: @3", g.i, #steps, s.title), prog or "")
end

G.tick = tick             -- 測試用
local t = 0
core.register_globalstep(function(dtime)
	t = t + dtime
	if t < 1 or #steps == 0 then return end
	t = 0
	for _, player in ipairs(core.get_connected_players()) do tick(player) end
end)

---------------------------------------------------------------------------
-- 背包「目標」頁
---------------------------------------------------------------------------
local function page(player)
	local acc = rockmech.account_of(player:get_player_name())
	local g = get(acc)
	local fs = {("label[0,0;%s]"):format(F(S("Goals")))}
	local y = 0.6
	for k, s in ipairs(steps) do
		local line
		local title = s.reward ~= 0 and not rockmech.owner_funded and s.title .. "  " .. S("(reward @1)", money(s.reward)) or s.title
		if g.done[k] then
			local rec = g.cost and g.cost[k] and S("Total spent @1, @2 min", money(g.cost[k]), minutes(g.done[k])) or S("@1 min", minutes(g.done[k]))
			line = core.colorize("#80e080", "✓ " .. k .. ". " .. title .. "   " .. rec)
		elseif k == g.i then line = core.colorize("#ffe080", "▶ " .. k .. ". " .. title)
		else line = core.colorize("#a0a0a0", "    " .. k .. ". " .. title) end
		fs[#fs + 1] = ("label[0,%g;%s]"):format(y, F(line))
		y = y + 0.45
	end
	local cur = steps[g.i]
	if cur and cur.hint ~= "" then
		y = y + 0.2
		fs[#fs + 1] = ("label[0,%g;%s]"):format(y, F(S("Hint")))
		fs[#fs + 1] = ("textarea[0.3,%g;7.9,1.8;;;%s]"):format(y + 0.4, F(cur.hint))
		y = y + 2.2
	elseif not cur then
		y = y + 0.2
		fs[#fs + 1] = ("label[0,%g;%s]"):format(y, F(core.colorize("#ffe080", S("All goals complete (@1 min)", minutes(g.all_t)))))
		y = y + 0.6
	end
	for _, e in ipairs(errors) do
		fs[#fs + 1] = ("label[0,%g;%s]"):format(y, F(core.colorize("#ff8080", e)))
		y = y + 0.45
	end
	return table.concat(fs), y
end

G.page = page             -- 測試用
if core.get_modpath("sfinv") and sfinv then
	sfinv.register_page("rockmech:goals", {
		title = S("Goals"),
		is_in_nav = function() return #steps > 0 or #errors > 0 end,
		get = function(self, player, context)
			local body, y = page(player)
			return sfinv.make_formspec(player, context, body, false, y > 8.6 and ("size[8,%g]"):format(y + 0.5) or nil)
		end,
	})
end

-- 重新開始（老師、測試）：/goals_reset [玩家]
core.register_chatcommand("goals_reset", {
	params = "[player]", description = S("Restart the goals from step 1"), privs = {server = true},
	func = function(name, param)
		local who = param ~= "" and param or name
		G.reset(rockmech.account_of(who))
		return true, S("Goals restarted for @1", who)
	end,
})

---------------------------------------------------------------------------
-- 通用的條件
---------------------------------------------------------------------------
local function num(s) return tonumber(s) end

G.register("visit", {
	parse = function(a)
		local xyz, r = a:match("^(%S+)%s+(%S+)$")
		local v = {}
		for n in (xyz or ""):gmatch("[^,]+") do v[#v + 1] = num(n) end
		r = num(r)
		if not r or (#v ~= 2 and #v ~= 3) then return nil, S("use: visit x,z radius  or  visit x,y,z radius") end
		if #v == 2 then return {x = v[1], z = v[2], r = r} end
		return {x = v[1], y = v[2], z = v[3], r = r}
	end,
	check = function(player, acc, a)
		local p = player:get_pos()
		local d = math.sqrt((p.x - a.x) ^ 2 + (p.z - a.z) ^ 2)
		local ok = d <= a.r and (not a.y or math.abs(p.y - a.y) <= a.r)
		return ok, S("@1 m away", ("%.0f"):format(math.max(0, d - a.r)))
	end,
})

G.register("money", {
	parse = function(a)
		local n = num(a)
		if not n then return nil, S("use: money amount") end
		return {n = n}
	end,
	check = function(player, acc, a)
		local m = rockmech.money(player:get_player_name())      -- money() 吃玩家名稱，自己換成帳戶
		return m >= a.n, money(m) .. " / " .. money(a.n)
	end,
})

G.register("borehole", {
	parse = function(a)
		local n = num(a)
		if not n then return nil, S("use: borehole count") end
		return {n = n}
	end,
	check = function(player, acc, a)
		local c = rockmech.boreholes and #rockmech.boreholes(acc) or 0
		return c >= a.n, S("@1 / @2 holes", math.min(c, a.n), a.n)
	end,
})

-- 計數（mod storage，每個帳戶一份）：爆破次數、賣出的純礦噸數
local function acc_of(name) return rockmech.account_of and rockmech.account_of(name) or name end
function rockmech.count_blast(name)
	local k = "goal_blasts:" .. acc_of(name)
	storage:set_int(k, storage:get_int(k) + 1)
end
function rockmech.count_sold(acc, t)
	if not acc or acc == "" or not t or t <= 0 then return end
	local k = "goal_sold:" .. acc
	storage:set_float(k, storage:get_float(k) + t)
end
G.register("blast", {
	parse = function(a)
		local n = a == "" and 1 or num(a)
		if not n then return nil, S("use: blast [count]") end
		return {n = n}
	end,
	check = function(player, acc, a)
		local c = storage:get_int("goal_blasts:" .. acc)
		return c >= a.n, ("%d / %d"):format(math.min(c, a.n), a.n)
	end,
})
G.register("yard", {
	parse = function() return {} end,
	check = function(player, acc)
		return storage:get_string("yard:" .. acc) ~= "", ""
	end,
})
G.register("sold", {
	parse = function(a)
		local n = num(a)
		if not n then return nil, S("use: sold tons") end
		return {n = n}
	end,
	check = function(player, acc, a)
		local c = storage:get_float("goal_sold:" .. acc)
		return c >= a.n, ("%.1f / %d t"):format(math.min(c, a.n), a.n)
	end,
})

-- own 車種,車種…：每一種都至少有一台（V.count_owned 數 mod storage 的車輛登記，5 秒查一次）
local own_cache = {}
G.register("own", {
	parse = function(a)
		local kinds = {}
		for k in a:gmatch("[^,%s]+") do kinds[#kinds + 1] = k end
		if #kinds == 0 then return nil, S("use: own kind,kind") end
		return {kinds = kinds}
	end,
	check = function(player, acc, a)
		local V = rockmech.vehicles
		local key = acc .. "|" .. table.concat(a.kinds, ",")
		local now = core.get_us_time() / 1e6
		local c = own_cache[key]
		if not c or now - c.t > 5 then
			local parts, done = {}, true
			for _, k in ipairs(a.kinds) do
				local n = V.count_owned(acc, k)
				local def = V.TYPES[k]
				parts[#parts + 1] = (def and (def.short or def.desc) or k) .. (n > 0 and " ✓" or " ✗")
				if n == 0 then done = false end
			end
			c = {t = now, done = done, text = table.concat(parts, "  ")}
			own_cache[key] = c
		end
		return c.done, c.text
	end,
})

G.register("item", {
	parse = function(a)
		local item, n = a:match("^(%S+)%s*(%S*)$")
		if not item then return nil, S("use: item name [count]") end
		if not core.registered_items[item] then return nil, S("unknown item \"@1\"", item) end
		return {item = item, n = num(n) or 1}
	end,
	check = function(player, acc, a)
		local c = 0
		for _, st in ipairs(player:get_inventory():get_list("main") or {}) do
			if st:get_name() == a.item then c = c + st:get_count() end
		end
		return c >= a.n, ("%d / %d"):format(math.min(c, a.n), a.n)
	end,
})
