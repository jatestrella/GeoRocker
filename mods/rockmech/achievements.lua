-- rockmech/achievements.lua
-- 成就（個人學習）：每個成就是一個學到的岩石力學、採礦觀念或工具，第一次做到就解鎖。沒有獎勵（獎勵在地圖的工程目標，goals.lua）。
-- 跨地圖累積：解鎖時寫進世界資料夾的 achievements.txt（一行：玩家名稱 TAB 成就 id TAB 時間）。主選單（standalone/mainmenu.lua）
--   每次開起來把所有世界的 achievements.txt 合併到使用者資料夾的 georocker_achievements.txt，進世界前複製一份成 achievements_all.txt；
--   這裡兩個都讀，別張地圖解鎖過的算已經解鎖（不再跳通知）。
-- 解鎖：rockmech.achieve(玩家名稱, id)、整個帳戶 rockmech.achieve_account(acc, id)、附近的人 rockmech.achieve_near(pos, r, id)。
-- 畫面：解鎖時畫面上方中間跳一個框幾秒；背包「成就」頁列出全部（解鎖的亮、附日期，沒解鎖的灰）。
local S = rockmech.S
local F = core.formspec_escape

-- 成就清單（順序就是背包頁的順序）
local LIST = {
	{id = "core_log", title = S("Reading the core"), desc = S("Log a core box into the field notebook")},
	{id = "schmidt", title = S("Rebound"), desc = S("Take a Schmidt hammer reading")},
	{id = "plt", title = S("Point load"), desc = S("Do a point load test on core")},
	{id = "compass", title = S("Joint attitude"), desc = S("Measure joints with the geological compass")},
	{id = "stress_measure", title = S("In-situ stress"), desc = S("Measure stress on a rock face")},
	{id = "mohr", title = S("Mohr circle"), desc = S("Read a Mohr circle on the analysis tablet")},
	{id = "bolt", title = S("Pinned"), desc = S("Install a rock bolt")},
	{id = "prism", title = S("Watching the walls"), desc = S("Attach a monitoring prism")},
	{id = "blast", title = S("Fire in the hole"), desc = S("Fire a blast")},
	{id = "smooth_blast", title = S("Smooth wall"), desc = S("Fire a smooth blast on the perimeter")},
	{id = "rockfall_hit", title = S("Hard lesson"), desc = S("Get hit by falling rock")},
	{id = "breakthrough", title = S("Breakthrough"), desc = S("Hole through a tunnel between its two portals")},
	{id = "cutoff", title = S("Cutoff grade"), desc = S("Sort copper ore at the pre-sorting plant")},
	{id = "exam", title = S("Back to school"), desc = S("Pass a training exam")},
	{id = "exam_all", title = S("Top of the class"), desc = S("Pass every training exam")},
}
local BY = {}
for _, a in ipairs(LIST) do BY[a.id] = a end
rockmech.achievement_list = LIST

-- 已解鎖：玩家 → {id → 時間（os.time）}
local got = {}
local WORLD = core.get_worldpath() .. "/achievements.txt"
local function read(path)
	local f = io.open(path, "r")
	if not f then return end
	for line in f:lines() do
		local who, id, t = line:match("^([^\t]+)\t([^\t]+)\t(%d+)")
		if who and BY[id] then
			got[who] = got[who] or {}
			local t0 = got[who][id]
			if not t0 or tonumber(t) < t0 then got[who][id] = tonumber(t) end
		end
	end
	f:close()
end
read(core.get_worldpath() .. "/achievements_all.txt")     -- 主選單合併的（別張地圖）
read(WORLD)                                               -- 這張地圖

function rockmech.achieved(name, id) return got[name] and got[name][id] end

-- 解鎖框：畫面上方中間，SHOW 秒
local SHOW = 5
local toasts = {}
local function toast(player, a)
	local name = player:get_player_name()
	local old = toasts[name]
	if old then for _, id in ipairs(old.ids) do player:hud_remove(id) end end
	local ids = {
		player:hud_add({type = "image", position = {x = 0.5, y = 0}, offset = {x = 0, y = 70}, alignment = {x = 0, y = 0},
			scale = {x = 1, y = 1}, text = "[fill:420x64:#101418d8", z_index = 20}),
		player:hud_add({type = "text", position = {x = 0.5, y = 0}, offset = {x = 0, y = 56}, alignment = {x = 0, y = 0},
			number = 0xffd060, text = S("Achievement unlocked"), z_index = 21}),
		player:hud_add({type = "text", position = {x = 0.5, y = 0}, offset = {x = 0, y = 82}, alignment = {x = 0, y = 0},
			number = 0xffffff, text = a.title .. "  —  " .. a.desc, style = 1, z_index = 21}),
	}
	local tk = {ids = ids}
	toasts[name] = tk
	core.sound_play("rockmech_coin", {to_player = name, gain = 0.7, pitch = 1.3}, true)
	core.after(SHOW, function()
		local p = core.get_player_by_name(name)
		if p and toasts[name] == tk then
			for _, id in ipairs(ids) do p:hud_remove(id) end
			toasts[name] = nil
		end
	end)
end
core.register_on_leaveplayer(function(player) toasts[player:get_player_name()] = nil end)

function rockmech.achieve(name, id)
	local a = BY[id]
	if not a or not name or name == "" then return end
	got[name] = got[name] or {}
	if got[name][id] then return end
	local t = os.time()
	got[name][id] = t
	local f = io.open(WORLD, "a")
	if f then f:write(("%s\t%s\t%d\n"):format(name, id, t)); f:close() end
	core.log("action", ("[rockmech] achievement %s %s"):format(name, id))
	local player = core.get_player_by_name(name)
	if player then
		toast(player, a)
		rockmech.notify(name, core.colorize("#ffd060", S("Achievement: @1", a.title)))
	end
end
-- 帳戶的人都解鎖（線上的；單機帳戶就是玩家自己）
function rockmech.achieve_account(acc, id)
	if not acc or acc == "" then return end
	local members = rockmech.account_members and rockmech.account_members(acc) or {acc}
	for _, m in ipairs(members) do
		if core.get_player_by_name(m) then rockmech.achieve(m, id) end
	end
end
-- pos 附近 r m 內的玩家（爆破這種不知道是誰按的）
function rockmech.achieve_near(pos, r, id)
	for _, p in ipairs(core.get_connected_players()) do
		if vector.distance(p:get_pos(), pos) <= r then rockmech.achieve(p:get_player_name(), id) end
	end
end

-- 背包「成就」頁
local function page(player)
	local name = player:get_player_name()
	local mine = got[name] or {}
	local n = 0
	for _, a in ipairs(LIST) do if mine[a.id] then n = n + 1 end end
	local fs = {("label[0,0;%s]"):format(F(S("Achievements @1 / @2", n, #LIST)))}
	local y = 0.6
	for _, a in ipairs(LIST) do
		local t = mine[a.id]
		local line = t and core.colorize("#ffd060", "★ " .. a.title) .. "  " .. a.desc .. core.colorize("#a0a0a0", "   " .. os.date("%Y-%m-%d", t))
			or core.colorize("#8a8a8a", "☆ " .. a.title .. "  " .. a.desc)
		fs[#fs + 1] = ("label[0,%g;%s]"):format(y, F(line))
		y = y + 0.45
	end
	return table.concat(fs), y
end
rockmech.achievements_page = page        -- 測試用

if core.get_modpath("sfinv") and sfinv then
	sfinv.register_page("rockmech:achievements", {
		title = S("Achievements"),
		get = function(self, player, context)
			local body, y = page(player)
			return sfinv.make_formspec(player, context, body, false, y > 8.6 and ("size[8,%g]"):format(y + 0.5) or nil)
		end,
	})
end
