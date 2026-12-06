-- 開始畫面：先是標題畫面（背景插圖、標題、開始遊戲／加入連線／操作說明／設定／離開），點進去才是各頁。
-- 進了世界就直接玩，遊戲裡不再跳標題畫面（mm_title 只剩圖）。打包時（make_package.ps1）放到 builtin/mainmenu/init.lua，取代 Luanti 的主選單（沒有公開伺服器清單）。
-- macOS（make_mac_package.py）：引擎在 Luanti.app 裡不改，start.command 用 MINETEST_USER_PATH 把使用者資料夾放在包裡的 data/，並在 minetest.conf 設 main_menu_script 指到這個檔。
--   開始遊戲：左邊開新遊戲（隨機地圖、自範本建立地圖、自訂地圖），右邊既有存檔（繼續、刪除）；存檔可以有很多個、自己取名。
--     地圖範本：standalone/maps/<id>/ 一個資料夾：map.conf（title、description、mode = solo|class、order）、
--     rockmech.conf（世界設定，建新遊戲時複製進世界資料夾）、其他檔案（例如 students.csv）也一起複製。
--     世界資料夾 worlds/gr_<日期時間>，名稱和來源記在裡面的 georocker.conf。
--     solo：單機（世界設定 rockmech_solo = true，沒有老師功能）。
--     random = true：每次新遊戲用新的種子，rockmech.conf 只放 rockmech_solo，地質由地圖產生器擲（mods/rockmech/worldgen.lua）。
--     custom = true：地圖頁多一組地質選項（地層、地形、0–100 的滑桿、種子），寫成 rockmech_gen_* 給地圖產生器。
--     class：在這台電腦開伺服器，開的人（名稱）是管理員＝老師；學生用「加入連線」連進來。
--   加入連線：輸入位址、埠、帳號、密碼，連到別人開的伺服器（課堂）。
--   設定：音量、全螢幕。
-- 遊戲裡 Esc →「回主選單」也會回到這裡。

local GAME = "georocker"
local F = core.formspec_escape
local DS = DIR_DELIM

-- 遊戲資料夾從 mining_sim 改名成 georocker（2026-11）：舊存檔的 world.mt 還寫 gameid = mining_sim，開的時候改成新的
for _, w in ipairs(core.get_worlds()) do
	if w.gameid == "mining_sim" then
		local mt = w.path .. DS .. "world.mt"
		local f = io.open(mt, "rb")
		local txt = f and f:read("*a")
		if f then f:close() end
		if txt then
			txt = txt:gsub("gameid%s*=%s*mining_sim", "gameid = " .. GAME)
			local o = io.open(mt, "wb")
			if o then o:write(txt); o:close() end
		end
	end
end

gamedata = gamedata or {}

-- 成就（mods/rockmech/achievements.lua）跨地圖累積：每次主選單開起來（包括從遊戲回來），把所有世界的 achievements.txt
-- 合併到使用者資料夾的 georocker_achievements.txt（同一個玩家、同一個成就留最早的時間）；進世界前複製成世界裡的 achievements_all.txt
local ACH = core.get_user_path() .. DS .. "georocker_achievements.txt"
do
	local all, order = {}, {}
	local function read(path)
		local f = io.open(path, "r")
		if not f then return end
		for line in f:lines() do
			local who, id, t = line:match("^([^\t]+)\t([^\t]+)\t(%d+)")
			if who then
				local k, n = who .. "\t" .. id, tonumber(t)
				if not all[k] then order[#order + 1] = k end
				if not all[k] or n < all[k] then all[k] = n end
			end
		end
		f:close()
	end
	read(ACH)
	for _, w in ipairs(core.get_worlds()) do
		if w.gameid == GAME or w.gameid == "mining_sim" then read(w.path .. DS .. "achievements.txt") end
	end
	if #order > 0 then
		local o = io.open(ACH, "w")
		if o then
			for _, k in ipairs(order) do o:write(k, "\t", all[k], "\n") end
			o:close()
		end
	end
end

-- 點陣字型（俐方體11號 Cubic 11，OFL，games/georocker/fonts）：整個遊戲的文字都用它。
-- 每次開都檢查一次（絕對路徑：資料夾搬了也跟著改），舊的安裝 git pull 之後也會換上；字型設定改了引擎會馬上重載
do
	-- 遊戲資料夾從 core.get_games() 找：Windows 包在引擎旁邊，macOS 在使用者資料夾（引擎在 Luanti.app 裡）
	local gpath = core.get_builtin_path() .. ".." .. DS .. "games" .. DS .. GAME
	for _, g in ipairs(core.get_games()) do if g.id == GAME then gpath = g.path end end
	local FONT = gpath .. DS .. "fonts" .. DS .. "Cubic_11.ttf"
	-- georocker_font：設定版本（改字級時加 1，舊的設定也會跟著換）
	if core.settings:get("font_path") ~= FONT or core.settings:get("georocker_font") ~= "3" then
		for _, k in ipairs({"font_path", "font_path_bold", "font_path_italic", "font_path_bold_italic",
				"mono_font_path", "mono_font_path_bold", "mono_font_path_italic", "mono_font_path_bold_italic"}) do
			core.settings:set(k, FONT)
		end
		-- 點陣字只有整數倍才清楚（11 px 的字放到 16 px 會糊）：22 = 剛好 2 倍；
		-- font_size_divisible_by 讓其他地方（標題放大、名牌）也落在 11 的倍數。Luanti 內建的 Esc 選單按鈕會有點擠
		core.settings:set("font_size", "22")
		core.settings:set("mono_font_size", "22")
		core.settings:set("font_size_divisible_by", "11")
		core.settings:set("mono_font_size_divisible_by", "11")
		core.settings:set("font_shadow", "0")
		core.settings:set("georocker_font", "3")
	end
end
-- 語言：沒設的話用繁中（系統是英文的電腦，遊戲裡的字才不會變英文）。語言要重開遊戲才生效
if (core.settings:get("language") or "") == "" then core.settings:set("language", "zh_TW") end

-- 上課世界（class_coal）的地形：平地、沒有洞穴和礦物，地形由遊戲自己造
local MAPGEN = {
	fixed_map_seed = "42", mg_name = "flat",
	mg_flags = "nocaves, nodungeons, light, nodecorations, nobiomes, noores",
	mgflat_spflags = "nolakes, nohills, nocaverns",
	mgflat_ground_level = "0", water_level = "-31000", mapgen_limit = "800", chunksize = "5",
}

local state = {page = "title", map = nil, msg = nil, confirm = false}

-- 自訂地圖的地質選項（mods/rockmech/worldgen.lua 的 rockmech_gen_*）。滑桿 0–100，旁邊顯示換算的實際值
-- 礦種（隨機地圖也可以選）：每種礦一個勾選框，至少勾一種。煤礦；大理岩（花蓮大南澳片岩：大理岩夾在黑色片岩裡，傾角比較陡）。
-- 勾兩種以上：每種礦一個地質區，隔著斷層（worldgen.lua 的 rockmech_gen_ores）。加一種礦：這裡加一列、worldgen.lua 加它的地質
-- 銅礦：斑岩銅礦（安山岩裡一根直立斑岩體，鐵帽、氧化帶、次生富集帶、原生帶）
local GEN_ORE = {{"coal", "煤礦", "煤"}, {"marble", "大理岩", "大理岩"}, {"copper", "銅礦", "銅"}}
local gen = {ores = {true, false, false}, wtdepth = 50, watertable = 0, strata = 2, terrain = 1, relief = 25, seams = 50, outcrop = 40, dip = 40, thickvar = 30, fold = 30,
	coal_scale = 20, coal_outcrop = 40, coalcont = 50, marble_scale = 20, marble_outcrop = 40, marble_schist = 30,
	copper_scale = 20, copper_outcrop = 40, copper_sat = 50, seed = ""}
local function chosen()
	local t = {}
	for i, o in ipairs(GEN_ORE) do if gen.ores[i] then t[#t + 1] = o end end
	return t
end
local function only(key) local c = chosen(); return #c == 1 and c[1][1] == key end
local function ore_keys()
	local t = {}
	for _, o in ipairs(chosen()) do t[#t + 1] = o[1] end
	return table.concat(t, ",")
end
-- 地層：選單文字照勾的礦（只有煤、只有大理岩、兩種以上）
local GEN_STRATA = {{"single", "單一煤層", "單一大理岩層", "每區一層礦", "斑岩銅礦"}, {"inter", "砂頁岩煤互層", "片岩大理岩互層", "每區互層", "斑岩銅礦"}}
local function strata_col() return #chosen() > 1 and 4 or only("marble") and 3 or only("copper") and 5 or 2 end
-- 傾角滑桿換算成各礦的傾角（煤 3–40°、大理岩 20–45°、銅礦的安山岩 5–25°）
local DIP = {coal = function(v) return math.max(3, math.floor(40 * v / 100 + 0.5)) end,
	marble = function(v) return math.floor(20 + 25 * v / 100 + 0.5) end,
	copper = function(v) return math.floor(5 + 20 * v / 100 + 0.5) end}
local GEN_TERRAIN = {{"geo", "依地質"}, {"hills", "丘陵"}, {"cuesta", "單面山"}}
-- 礦體規模參數 0.5–3（預設 1）；real：多少算真實規模（銅礦 3、煤和大理岩 2，跟 mods/rockmech/config.lua 的 ORE_REAL 一樣）
local function scale_text_for(real)
	return function(v) return ("%.2g（真實 = %d）"):format(math.floor((0.5 + 2.5 * v / 100) * 20 + 0.5) / 20, real) end
end
local scale_text = scale_text_for(2)
local GEN_SLIDERS = {
	-- cat：屬於哪個大類（GEN_CATS）
	{"relief", "地形起伏", function(v) return ("%d m"):format(math.floor(120 * v / 100 + 0.5)) end, cat = "terrain"},
	{"watertable", "地下水位", function(v) return v <= 0 and "忽略（沒有地下水）" or ("地表下 %d m"):format(math.floor(1 + 39 * v / 100 + 0.5)) end, cat = "terrain"},
	{"seams", "礦層數（互層）", function(v) return ("%d 層"):format(1 + math.floor(4 * v / 100 + 0.5)) end, cat = "strata"},
	{"dip", "地層傾角", function(v)
		local c, t = chosen(), {}
		if #c == 1 then return ("%d°"):format(DIP[c[1][1]](v)) end
		for _, o in ipairs(c) do t[#t + 1] = ("%s %d°"):format(o[3], DIP[o[1]](v)) end
		return table.concat(t, "／") end, cat = "strata"},
	{"thickvar", "厚度變化", function(v) return ("±%d%%"):format(math.floor(60 * v / 100 + 0.5)) end, cat = "strata"},
	{"fold", "褶皺", function(v) return ("振幅 %d m"):format(math.floor(25 * v / 100 + 0.5)) end, cat = "strata"},
	-- 每種礦自己的規模（0.5–3，2 = 真實規模；worldgen.lua 寫成 rockmech_ore_scale_<礦>）、離營地的距離，和各自的特性
	{"coal_scale", "礦體規模", scale_text, cat = "coal"},
	{"coal_outcrop", "露頭距離", function(v) return ("營地外 %d m"):format(math.floor(20 + 35 * v / 100 + 0.5)) end, cat = "coal"},
	{"coalcont", "煤層連續性", function(v) return ("%d%% 面積有煤"):format(math.max(5, math.floor(v + 0.5))) end, cat = "coal"},
	{"marble_scale", "礦體規模", scale_text, cat = "marble"},
	{"marble_outcrop", "露頭距離", function(v) return ("營地外 %d m"):format(math.floor(20 + 35 * v / 100 + 0.5)) end, cat = "marble"},
	{"marble_schist", "片岩夾層", function(v) return v <= 2 and "純大理岩" or ("約每 %d m 一層"):format(math.floor(40 - 34 * v / 100 + 0.5)) end, cat = "marble"},
	{"copper_scale", "礦體規模", scale_text_for(3), cat = "copper"},
	{"copper_outcrop", "礦體距離", function(v) return ("小鎮外 %d m"):format(math.floor(60 + 60 * v / 100 + 0.5)) end, cat = "copper"},
	{"copper_sat", "衛星礦體數", function(v) return ("每個礦區 %d 根"):format(math.floor(6 * v / 100 + 0.5)) end, cat = "copper"},
	{"wtdepth", "古地下水位", function(v) return ("地表下 %d m"):format(math.floor(10 + 30 * v / 100 + 0.5)) end, cat = "copper"},
}
-- 自訂地圖的頁籤（state.gen_tab）：每頁是一個大類的細項（下拉選單 drop、屬於它的滑桿）。need：有勾這種礦才有這一頁
local GEN_CATS = {
	{key = "terrain", label = "地形", drop = "terrain"},
	{key = "strata", label = "地層", drop = "strata"},
	{key = "coal", label = "煤礦", need = "coal"},
	{key = "marble", label = "大理岩", need = "marble"},
	{key = "copper", label = "銅礦", need = "copper"},
}
-- 內容區固定高度（最多細項的那一頁）：切換頁籤時畫面不動
local GEN_TAB_H = 0
for _, c in ipairs(GEN_CATS) do
	local h = c.drop and 0.9 or 0
	for _, sl in ipairs(GEN_SLIDERS) do if sl.cat == c.key then h = h + 0.75 end end
	GEN_TAB_H = math.max(GEN_TAB_H, h)
end
local function cat_shown(c)
	if not c.need then return true end
	for _, o in ipairs(chosen()) do if o[1] == c.need then return true end end
	return false
end
local function gen_randomize()
	math.randomseed(os.time())
	gen.strata, gen.terrain = math.random(1, 2), math.random(1, #GEN_TERRAIN)
	for _, sl in ipairs(GEN_SLIDERS) do gen[sl[1]] = math.random(0, 100) end
end

local function game_info()
	for _, g in ipairs(core.get_games()) do
		if g.id == GAME then return g end
	end
end

local function list_dir(path, dirs)
	local ok, t = pcall(core.get_dir_list, path, dirs)
	return ok and t or {}
end

-- 地圖清單（照 order 排）
local function maps()
	local g = game_info()
	if not g then return {} end
	local base = g.path .. DS .. "standalone" .. DS .. "maps"
	local out = {}
	for _, id in ipairs(list_dir(base, true)) do
		local dir = base .. DS .. id
		local s = Settings(dir .. DS .. "map.conf")
		out[#out + 1] = {id = id, dir = dir, title = s:get("title") or id, description = s:get("description") or "",
			mode = s:get("mode") or "solo", order = tonumber(s:get("order") or "") or 99, random = s:get("random") == "true",
			custom = s:get("custom") == "true", hidden = s:get("hidden") == "true",
			reseed = s:get("reseed") == "true", mapgen_limit = tonumber(s:get("mapgen_limit") or "")}
	end
	table.sort(out, function(a, b) return a.order < b.order end)
	return out
end

-- 存檔：本遊戲的世界。世界資料夾的 georocker.conf 記它的名稱（title，資料夾名是英數字）、
-- 從哪張地圖來（map）、mode（solo|class）、kind（隨機地圖、自訂地圖、範本名稱）。
-- 舊版一張地圖一個世界（map_<id>）也列出來
local function map_by_id(id)
	for _, m in ipairs(maps()) do if m.id == id then return m end end
end
-- 相連地圖（mods/rockmech/link.lua）：開到地圖邊緣換過去的世界，georocker.conf 記 home = 第一個世界的資料夾，清單上不另外列；
-- 第一個世界的 georocker.conf 記 current = 現在在哪個世界，「繼續遊戲」開那個，刪除時整組一起刪
local function saves()
	local out = {}
	local worlds = core.get_worlds()
	for i, w in ipairs(worlds) do
		if w.gameid == GAME then
			local c = Settings(w.path .. DS .. "georocker.conf")
			if not c:get("home") then
				local sv = {index = i, folder = w.name, path = w.path, title = c:get("title"), mode = c:get("mode"), kind = c:get("kind") or "",
					group = {w.name}}
				if not sv.mode then
					local m = map_by_id(w.name:match("^map_(.+)$") or "")
					sv.mode, sv.kind = m and m.mode or "solo", m and m.title or ""
				end
				sv.title = sv.title or w.name
				for j, x in ipairs(worlds) do
					if x.gameid == GAME and x.name ~= w.name then
						local xc = Settings(x.path .. DS .. "georocker.conf")
						if xc:get("home") == w.name then
							sv.group[#sv.group + 1] = x.name
							if c:get("current") == x.name then sv.index, sv.path, sv.kind = j, x.path, xc:get("kind") or sv.kind end
						end
					end
				end
				out[#out + 1] = sv
			end
		end
	end
	table.sort(out, function(a, b) return a.title:lower() < b.title:lower() end)
	return out
end
local function title_used(t)
	for _, sv in ipairs(saves()) do if sv.title == t then return true end end
	return false
end
local function unique_title(base)
	local t, k = base, 1
	while title_used(t) do k = k + 1; t = base .. " " .. k end
	return t
end
local function world_index(folder)
	for i, w in ipairs(core.get_worlds()) do if w.name == folder and w.gameid == GAME then return i, w end end
end

local function copy_file(src, dst)
	local f = io.open(src, "rb")
	if not f then return false end
	local s = f:read("*a")
	f:close()
	local o = io.open(dst, "wb")
	if not o then return false end
	o:write(s)
	o:close()
	return true
end

-- 從地圖 m 建立一個新存檔，名稱 title（空白就自動取 kind 加編號）。回傳 存檔 或 nil, 錯誤訊息
local function create_save(m, title, kind)
	title = (title or ""):match("^%s*(.-)%s*$")
	if title == "" then title = unique_title(kind) end
	if title_used(title) then return nil, "已經有叫「" .. title .. "」的存檔，換個名字" end
	-- 隨機地圖、自訂地圖：每次新的（或指定的）種子，地圖產生器（worldgen.lua）依種子擲地質
	-- 範本 map.conf：reseed = true 每次新的種子（地質由地圖產生器擲）；mapgen_limit 地圖範圍（真實地形比較大）
	local mg = MAPGEN
	if m.random or m.custom or m.reseed or m.mapgen_limit then
		mg = {}
		for k, v in pairs(MAPGEN) do mg[k] = v end
		if m.mapgen_limit then mg.mapgen_limit = tostring(m.mapgen_limit) end
		-- 隨機、自訂地圖：礦在整個世界重複出現（斷塊、銅礦區），範圍不設限（引擎上限 ±31 km）；範本、上課地圖維持固定大小
		if m.random or m.custom then mg.mapgen_limit = "31000" end
	end
	if m.random or m.custom or m.reseed then
		math.randomseed(os.time())
		local sd = m.custom and gen.seed:match("^%s*(.-)%s*$") or ""
		mg.fixed_map_seed = sd ~= "" and sd or tostring(math.random(1, 2000000000))
	end
	local folder = "gr_" .. os.date("%Y%m%d_%H%M%S")
	while world_index(folder) do folder = folder .. "x" end
	local err = core.create_world(folder, GAME, mg)
	if err then return nil, err end
	local _, w = world_index(folder)
	if not w then return nil, "建立世界失敗" end
	-- 地圖資料夾裡除了 map.conf 都複製進世界（rockmech.conf、students.csv…）
	for _, f in ipairs(list_dir(m.dir, false)) do
		if f ~= "map.conf" and not copy_file(m.dir .. DS .. f, w.path .. DS .. f) then return nil, "複製 " .. f .. " 失敗" end
	end
	if m.random then
		local c = Settings(w.path .. DS .. "rockmech.conf")
		c:set("rockmech_gen_ores", ore_keys())
		if not c:write() then return nil, "寫入地質選項失敗" end
	end
	if m.custom then
		local c = Settings(w.path .. DS .. "rockmech.conf")
		c:set("rockmech_gen_ores", ore_keys())
		c:set("rockmech_gen_strata", GEN_STRATA[gen.strata][1])
		c:set("rockmech_gen_terrain", GEN_TERRAIN[gen.terrain][1])
		for _, sl in ipairs(GEN_SLIDERS) do c:set("rockmech_gen_" .. sl[1], tostring(gen[sl[1]])) end
		if not c:write() then return nil, "寫入地質選項失敗" end
	end
	local c = Settings(w.path .. DS .. "georocker.conf")
	c:set("title", title)
	c:set("map", m.id)
	c:set("mode", m.mode)
	c:set("kind", kind)
	c:write()
	for _, sv in ipairs(saves()) do if sv.folder == folder then return sv end end
	return nil, "建立世界失敗"
end

-- 開放連線的兩種玩法（寫進世界設定 rockmech_multiplayer）
local NET_MODES = {{"coop", "合作"}, {"compete", "競爭"}}
local function start_world(sv, fields)
	if not sv then state.msg = "請先選一個存檔"; return end
	core.settings:set("creative_mode", "false")
	core.settings:set("enable_damage", "true")
	gamedata.selected_world = sv.index
	gamedata.address = ""
	if sv.mode == "class" or state.open_net then
		-- 開伺服器：名稱就是管理員（課堂：老師；單機地圖開放連線：朋友連進來一起玩，共用同一個帳戶）
		local name = (fields and fields.host_name or core.settings:get("name") or ""):match("^%s*(.-)%s*$")
		if not name:match("^[%w_%-]+$") or #name > 20 then state.msg = "名稱只能用英文字母、數字、- 和 _（最多 20 字）"; return end
		local port = tonumber(fields and fields.host_port or core.settings:get("port") or "30000")
		if not port or port < 1 or port > 65535 then state.msg = "埠要是 1–65535 的數字"; return end
		core.settings:set("name", name)
		core.settings:set("port", tostring(port))
		core.settings:set("enable_server", "true")
		core.settings:set("server_announce", "false")
		gamedata.playername = name
		gamedata.password = fields and fields.host_pass or ""
		gamedata.port = tostring(port)
		gamedata.singleplayer = false
		if sv.mode ~= "class" and sv.path then
			local c = Settings(sv.path .. DS .. "rockmech.conf")
			c:set("rockmech_multiplayer", NET_MODES[state.net_mode or 1][1])
			c:write()
		end
	else
		core.settings:set("enable_server", "false")
		gamedata.playername = "singleplayer"
		gamedata.password = ""
		gamedata.port = core.settings:get("port") or "30000"
		gamedata.singleplayer = true
	end
	if sv.path then copy_file(ACH, sv.path .. DS .. "achievements_all.txt") end      -- 成就總表（別張地圖解鎖過的）
	core.start()
end
local function host_fields(fs, y)
	fs[#fs + 1] = ("field[0.5,%g;4.2,0.8;host_name;%s;%s]"):format(y + 0.4, F("你的名稱（老師帳號）"), F(core.settings:get("name") or ""))
	fs[#fs + 1] = ("pwdfield[4.9,%g;4.2,0.8;host_pass;%s]"):format(y + 0.4, F("密碼"))
	fs[#fs + 1] = ("field[9.3,%g;4.2,0.8;host_port;%s;%s]"):format(y + 0.4, F("埠（學生連線用）"), F(core.settings:get("port") or "30000"))
	return y + 1.6
end
-- 開放連線（單機地圖用伺服器模式開，朋友用「加入連線」進來）：勾選框；勾了再出現名稱、密碼、埠、合作／競爭。回傳下一列的 y
local function net_fields(fs, x, y, w)
	fs[#fs + 1] = ("checkbox[%g,%g;open_net;%s;%s]"):format(x, y + 0.2, F("開放連線"), tostring(state.open_net == true))
	if not state.open_net then return y + 0.7 end
	local c = (w - 0.6) / 4
	y = y + 1.0
	fs[#fs + 1] = ("field[%g,%g;%g,0.8;host_name;%s;%s]"):format(x, y, c, F("你的名稱"), F(core.settings:get("name") or ""))
	fs[#fs + 1] = ("pwdfield[%g,%g;%g,0.8;host_pass;%s]"):format(x + c + 0.2, y, c, F("密碼"))
	fs[#fs + 1] = ("field[%g,%g;%g,0.8;host_port;%s;%s]"):format(x + 2 * (c + 0.2), y, c, F("埠"), F(core.settings:get("port") or "30000"))
	local items = {}
	for _, m in ipairs(NET_MODES) do items[#items + 1] = F(m[2]) end
	fs[#fs + 1] = ("dropdown[%g,%g;%g,0.8;net_mode;%s;%d;true]"):format(x + 3 * (c + 0.2), y, c, table.concat(items, ","), state.net_mode or 1)
	return y + 1.1
end
local function random_map() for _, m in ipairs(maps()) do if m.random then return m end end end
local function custom_map() for _, m in ipairs(maps()) do if m.custom then return m end end end
local function templates()
	local out = {}
	for _, m in ipairs(maps()) do if not (m.random or m.custom or m.hidden) then out[#out + 1] = m end end
	return out
end
-- 中文沒有空白，textarea 不會自動換行：照字寬（中文 1、英數 0.55）每 w 寬斷一行
local function wrap_cjk(text, w)
	local out, line, n = {}, {}, 0
	for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
		local cw = #ch > 1 and 1 or 0.55
		if n + cw > w then out[#out + 1] = table.concat(line); line, n = {}, 0 end
		line[#line + 1] = ch; n = n + cw
	end
	if #line > 0 then out[#out + 1] = table.concat(line) end
	return out
end

-- 記住密碼：明碼存在這台電腦的 minetest.conf（standalone_pass_<位址>_<帳號>），勾選框 standalone_remember
local function pass_key(addr, name) return (("standalone_pass_%s_%s"):format(addr, name):gsub("[^%w_]", "_")) end
local function remember() return core.settings:get("standalone_remember") ~= "false" end

local function join(fields)
	local addr = (fields.j_addr or ""):match("^%s*(.-)%s*$")
	local port = tonumber(fields.j_port or "")
	local name = (fields.j_name or ""):match("^%s*(.-)%s*$")
	if addr == "" then state.msg = "請輸入老師給的位址（IP）"; return end
	if not port then state.msg = "埠要是數字（老師沒說就用 30000）"; return end
	if name == "" then state.msg = "請輸入帳號"; return end
	core.settings:set("address", addr)
	core.settings:set("remote_port", tostring(port))
	core.settings:set("name", name)
	gamedata.address = addr
	gamedata.port = tostring(port)
	gamedata.playername = name
	local key = pass_key(addr, name)
	local pass = fields.j_pass or ""
	if pass == "" then pass = core.settings:get(key) or "" end
	if remember() and pass ~= "" then core.settings:set(key, pass)
	elseif not remember() then core.settings:remove(key) end
	gamedata.password = pass
	gamedata.selected_world = 0
	gamedata.singleplayer = false
	core.start()
end

local function vol() return math.floor((tonumber(core.settings:get("sound_volume")) or 0.8) * 100 + 0.5) end

local function header(fs, w)
	local g = game_info()
	fs[#fs + 1] = ("hypertext[0.5,0.4;%g,1.3;title;<center><style size=40><b>%s</b></style></center>]"):format((w or 14) - 1, F(g and g.title or GAME))
end

-- 標題畫面的圖（mods/mm_title/textures，menu/make_menu_art.ps1 產生）
local function art(file)
	local g = game_info()
	return g and F(g.path .. DS .. "mods" .. DS .. "mm_title" .. DS .. "textures" .. DS .. file) or ""
end
local TW, TH = 19.2, 10.8
local BUTTONS = "style_type[button;font=bold;font_size=*1.4;textcolor=#f4e6c8;bgcolor=#2a2016;border=false]"
	.. "style_type[button:hovered;bgcolor=#6a4a18;textcolor=#ffffff]"
local function title_frame()
	return {("formspec_version[6]size[%g,%g]padding[0,0]no_prepend[]bgcolor[#000000;both;#000000]"):format(TW, TH),
		("image[0,0;%g,%g;%s]"):format(TW, TH, art("mm_title_bg.png"))}
end

local HELP = table.concat({
	"<global margin=12 color=#f4e6c8 size=17>",
	"<big><b><style color=#ffcf60>操作說明</style></b></big>\n\n",
	"<b><style color=#ffcf60>基本</style></b>\n",
	"WASD 移動　空白鍵 跳　Shift 蹲下　I 物品欄　右鍵帳篷下的供應商買東西（車輛停到營地的交車區，設施給施工單）\n",
	"挖碎石就是把它拿起來（一次一塊，不進物品欄），右鍵放下或裝進車斗；拿著「回營地」旗子按左鍵回營地\n\n",
	"<b><style color=#ffcf60>地質與岩石力學</style></b>\n",
	"<b>地質羅盤</b>：右鍵一格岩石，顯示岩性、深度、應力、節理與破壞判定\n",
	"岩面出現<b>裂紋</b>代表快撐不住（安全係數 1～1.5）；安全係數 ≤ 1 就崩落。用岩柱、岩栓、噴凝土撐住，或縮小開挖跨度\n",
	"<b>岩芯鑽探</b>：鑽完岩芯箱放在孔口旁邊，拿野帳本對它右鍵判讀\n\n",
	"<b><style color=#ffcf60>鑽孔爆破</style></b>\n",
	"<b>鑿岩機</b>：對岩面按住左鍵鑽孔　<b>乳膠炸藥</b>：對鑽孔按右鍵裝藥（一孔最多 4 條）\n",
	"<b>打火石</b>：點一個裝藥孔，4 秒後爆　<b>起爆器</b>：右鍵，30 m 內的裝藥倒數 5 秒後依序起爆\n",
	"旁邊有<b>自由面</b>（空間、碎石、沒裝藥的空孔）威力較大：先鑽空孔或先炸中間的孔（拔心），外圈再炸\n\n",
	"<b><style color=#ffcf60>車輛</style></b>\n",
	"右鍵上車　Shift 下車　W／S 前進後退　A／D 轉向　Z 切換追蹤相機\n",
	"各車的作業鍵（E、空白鍵…）顯示在儀表板的按鈕上，開著的功能按鈕會亮\n",
})

local function formspec()
	if gamedata.errormessage then
		state.msg = gamedata.errormessage
		gamedata.errormessage = nil
	end
	if state.page == "title" then
		local fs = title_frame()
		fs[#fs + 1] = ("image[3.6,0.9;12,2.49;%s]"):format(art("mm_title_logo.png"))
		fs[#fs + 1] = BUTTONS
		local y = 4.3
		for _, b in ipairs({{"play", "開始遊戲"}, {"join_page", "加入連線"}, {"help", "操作說明"}, {"settings", "設定"}, {"quit", "離開"}}) do
			fs[#fs + 1] = ("button[7.1,%g;5,0.95;%s;%s]"):format(y, b[1], F(b[2]))
			y = y + 1.15
		end
		if state.msg then
			fs[#fs + 1] = ("box[0.4,%g;%g,1.2;#000000c0]textarea[0.6,%g;%g,1.1;;;%s]"):format(TH - 1.5, TW - 0.8, TH - 1.45, TW - 1.2, F(state.msg))
		end
		return table.concat(fs)
	elseif state.page == "help" then
		local fs = title_frame()
		fs[#fs + 1] = ("box[1.2,0.6;%g,%g;#0c0a08d8]"):format(TW - 2.4, TH - 2.2)
		fs[#fs + 1] = ("hypertext[1.6,0.9;%g,%g;help;%s]"):format(TW - 3.2, TH - 2.8, F(HELP))
		fs[#fs + 1] = BUTTONS
		fs[#fs + 1] = ("button[7.1,%g;5,0.9;back;%s]"):format(TH - 1.35, F("返回"))
		return table.concat(fs)
	end
	local cm = state.page == "new_custom"
	-- 自訂頁面的高度：其他部分 11.75，頁籤一列 0.9，內容區固定 GEN_TAB_H
	local PH = cm and (11.75 + 0.9 + GEN_TAB_H) or (state.page == "new_random" or state.page == "new_template") and 12 or 10.5
	local PW = state.page:sub(1, 4) == "new_" and 22 or 14     -- 開新遊戲的頁面比較寬（選項多）
	local fs = {("formspec_version[6]size[%g,%g]bgcolor[#00000000;true]"):format(PW, PH), ("box[0,0;%g,%g;#000000b0]"):format(PW, PH)}
	header(fs, PW)
	if state.page == "main" then
		-- 左邊：開新遊戲的三種方式；右邊：既有存檔
		fs[#fs + 1] = "label[0.5,2.1;" .. F("開新遊戲") .. "]"
		fs[#fs + 1] = "button[0.5,2.5;5,0.9;go_random;" .. F("隨機地圖") .. "]"
		fs[#fs + 1] = "button[0.5,3.6;5,0.9;go_template;" .. F("自範本建立地圖") .. "]"
		fs[#fs + 1] = "button[0.5,4.7;5,0.9;go_custom;" .. F("自訂地圖") .. "]"
		fs[#fs + 1] = "button[0.5,6.4;5,0.9;back;" .. F("返回") .. "]"
		local list = saves()
		fs[#fs + 1] = "label[6.2,2.1;" .. F("既有存檔") .. "]"
		local items = {}
		for _, sv in ipairs(list) do items[#items + 1] = F(("%s　（%s）"):format(sv.title, sv.kind)) end
		if #items == 0 then items[1] = F("（還沒有存檔）") end
		local sel = state.sel and list[state.sel] and state.sel or 0
		local host = list[sel] and (list[sel].mode == "class" or state.open_net)
		fs[#fs + 1] = ("textlist[6.2,2.5;7.3,%g;saves;%s;%d;false]"):format(host and 2.1 or 3.7, table.concat(items, ","), sel)
		local sv = list[sel]
		if sv then
			local y = 7.0
			if sv.mode ~= "class" then
				-- 開放連線：名稱、密碼、埠、合作／競爭排兩列
				fs[#fs + 1] = ("checkbox[6.2,%g;open_net;%s;%s]"):format(host and 4.85 or 6.45, F("開放連線"), tostring(state.open_net == true))
				if host then
					fs[#fs + 1] = ("field[6.2,5.6;3.6,0.8;host_name;%s;%s]"):format(F("你的名稱"), F(core.settings:get("name") or ""))
					fs[#fs + 1] = ("pwdfield[9.9,5.6;3.6,0.8;host_pass;%s]"):format(F("密碼"))
					fs[#fs + 1] = ("field[6.2,6.8;3.6,0.8;host_port;%s;%s]"):format(F("埠"), F(core.settings:get("port") or "30000"))
					local items = {}
					for _, m in ipairs(NET_MODES) do items[#items + 1] = F(m[2]) end
					fs[#fs + 1] = ("dropdown[9.9,6.8;3.6,0.8;net_mode;%s;%d;true]"):format(table.concat(items, ","), state.net_mode or 1)
					y = 7.8
				end
			elseif host then
				fs[#fs + 1] = ("field[6.2,5.6;3.6,0.8;host_name;%s;%s]"):format(F(sv.mode == "class" and "你的名稱（老師）" or "你的名稱"), F(core.settings:get("name") or ""))
				fs[#fs + 1] = ("pwdfield[9.9,5.6;3.6,0.8;host_pass;%s]"):format(F("密碼"))
				fs[#fs + 1] = ("field[6.2,6.8;3.6,0.8;host_port;%s;%s]"):format(F("埠"), F(core.settings:get("port") or "30000"))
				fs[#fs + 1] = ("button[9.9,6.8;3.6,0.8;open_dir;%s]"):format(F("打開存檔資料夾"))
				y = 7.8
			end
			fs[#fs + 1] = ("button[6.2,%g;3.6,0.9;continue;%s]"):format(y, F(sv.mode == "class" and "開伺服器上課" or state.open_net and "開放連線開始" or "繼續遊戲"))
			fs[#fs + 1] = ("button[9.9,%g;3.6,0.9;delete;%s]"):format(y, F(state.confirm and "確定刪除" or "刪除"))
			if state.confirm then
				fs[#fs + 1] = ("label[6.2,%g;%s]"):format(y + 1.2, F("「" .. sv.title .. "」會永久刪掉，再按一次確定"))
			end
		end
	elseif state.page == "new_random" or state.page == "new_template" or state.page == "new_custom" then
		local m
		if state.page == "new_random" then m = random_map()
		elseif state.page == "new_custom" then m = custom_map()
		else m = templates()[state.tpl or 0] end
		local y
		if state.page == "new_template" then
			-- 範本清單（左）＋選中的範本說明（右），跟「既有存檔」一樣用清單選；按兩下直接建立
			local tl = templates()
			local sel = tl[state.tpl or 0] and state.tpl or 1
			state.tpl = sel
			fs[#fs + 1] = "label[0.5,2.1;" .. F("選一個範本") .. "]"
			local items = {}
			for _, t in ipairs(tl) do items[#items + 1] = F(t.title) end
			fs[#fs + 1] = ("textlist[0.5,2.5;7.5,6.6;tpls;%s;%d;false]"):format(table.concat(items, ","), sel)
			local t = tl[sel]
			if t then
				fs[#fs + 1] = ("label[8.6,2.1;%s]"):format(F(t.title))
				fs[#fs + 1] = ("box[8.6,2.5;12.9,2.9;#00000060]")
				fs[#fs + 1] = ("textarea[8.8,2.6;12.6,2.7;;;%s]"):format(F(table.concat(wrap_cjk(t.description, 12.4 * 2.4), "\n")))
				local ny = net_fields(fs, 8.6, 5.5, 12.9)
				ny = math.max(ny + 0.3, 7.6)
				fs[#fs + 1] = ("field[8.6,%g;6.6,0.8;new_title;%s;%s]"):format(ny, F("存檔名稱"), F(state.new_title or ""))
				fs[#fs + 1] = "field_close_on_enter[new_title;false]"
				fs[#fs + 1] = ("button[15.4,%g;3.0,0.8;create;%s]"):format(ny, F("建立並開始"))
				fs[#fs + 1] = ("button[18.5,%g;3.0,0.8;back_main;%s]"):format(ny, F("返回"))
			else
				fs[#fs + 1] = ("button[18.5,7.4;3.0,0.8;back_main;%s]"):format(F("返回"))
			end
		elseif m then
			fs[#fs + 1] = ("label[0.5,2.1;%s]"):format(F(state.page == "new_random" and "隨機地圖" or state.page == "new_custom" and "自訂地圖" or m.title))
			local dl = wrap_cjk(m.description, 21 * 2.4)
			fs[#fs + 1] = ("textarea[0.5,2.4;21,%g;;;%s]"):format(#dl * 0.42 + 0.3, F(table.concat(dl, "\n")))
			y = 2.4 + #dl * 0.42 + 0.9
			local function dd(x, name, label, opts, idx, col)
				local t = {}
				for _, o in ipairs(opts) do t[#t + 1] = F(o[col or 2]) end
				fs[#fs + 1] = ("label[%g,%g;%s]"):format(x, y, F(label))
				fs[#fs + 1] = ("dropdown[%g,%g;5.0,0.7;%s;%s;%d;true]"):format(x + 1.2, y - 0.35, name, table.concat(t, ","), idx)
			end
			if m.random or m.custom then
				fs[#fs + 1] = ("label[0.5,%g;%s]"):format(y, F("礦種"))
				local x = 1.9
				for i, o in ipairs(GEN_ORE) do
					fs[#fs + 1] = ("checkbox[%g,%g;g_ore_%d;%s;%s]"):format(x, y, i, F(o[2]), tostring(gen.ores[i] == true))
					x = x + 1.4 + 0.45 * #o[2] / 3      -- 中文字一個 3 bytes
				end
			end
			if m.random or m.custom then y = y + 0.9 end
			if m.custom then
				-- 地質選項：大類標題（按一下展開／收起），底下是細項
				fs[#fs + 1] = "scrollbaroptions[min=0;max=100;smallstep=1;largestep=10]"
				local function slider(sl)
					fs[#fs + 1] = ("label[1.0,%g;%s]"):format(y, F(sl[2]))
					fs[#fs + 1] = ("scrollbar[5.0,%g;10.5,0.45;horizontal;g_%s;%d]"):format(y - 0.22, sl[1], gen[sl[1]])
					fs[#fs + 1] = ("label[15.9,%g;%s]"):format(y, F(("%d　%s"):format(gen[sl[1]], sl[3](gen[sl[1]]))))
					y = y + 0.75
				end
				-- 頁籤：選中的那一頁底色不同；選中的礦沒勾了就回到地形
				local sel = state.gen_tab or "terrain"
				local x = 0.5
				for _, c in ipairs(GEN_CATS) do
					if c.key == sel and not cat_shown(c) then sel = "terrain" end
				end
				for _, c in ipairs(GEN_CATS) do
					if cat_shown(c) then
						if c.key == sel then fs[#fs + 1] = ("style[g_tab_%s;bgcolor=#3a6ea5;textcolor=#ffffff]"):format(c.key) end
						fs[#fs + 1] = ("button[%g,%g;3.2,0.7;g_tab_%s;%s]"):format(x, y - 0.35, c.key, F(c.label))
						x = x + 3.3
					end
				end
				y = y + 0.9
				local y_end = y + GEN_TAB_H
				for _, c in ipairs(GEN_CATS) do
					if c.key == sel then
						if c.drop == "terrain" then dd(1.0, "g_terrain", "地形", GEN_TERRAIN, gen.terrain); y = y + 0.9
						elseif c.drop == "strata" then dd(1.0, "g_strata", "地層", GEN_STRATA, gen.strata, strata_col()); y = y + 0.9 end
						for _, sl in ipairs(GEN_SLIDERS) do if sl.cat == c.key then slider(sl) end end
					end
				end
				y = y_end
				fs[#fs + 1] = ("field[0.5,%g;10.3,0.8;g_seed;%s;%s]"):format(y + 0.4, F("種子"), F(gen.seed))
				fs[#fs + 1] = "field_close_on_enter[g_seed;false]"
				fs[#fs + 1] = ("button[11.2,%g;10.3,0.8;g_random;%s]"):format(y + 0.4, F("全部隨機"))
				y = y + 1.6
			end
			fs[#fs + 1] = ("field[0.5,%g;10.3,0.8;new_title;%s;%s]"):format(y + 0.4, F("存檔名稱"), F(state.new_title or ""))
			fs[#fs + 1] = "field_close_on_enter[new_title;false]"
			y = y + 1.4
			if m.mode == "class" then y = host_fields(fs, y)
			else y = net_fields(fs, 0.5, y - 0.2, 21) + 0.2 end
			fs[#fs + 1] = ("button[0.5,%g;10.3,0.9;create;%s]"):format(y, F(m.mode == "class" and "建立並開伺服器" or "建立並開始"))
			fs[#fs + 1] = ("button[11.2,%g;10.3,0.9;%s;%s]"):format(y, "back_main", F("返回"))
		end
	elseif state.page == "join" then
		fs[#fs + 1] = "label[0.5,2.1;" .. F("加入連線：輸入老師給的位址和你的帳號密碼") .. "]"
		fs[#fs + 1] = ("field[0.5,3.0;8.5,0.8;j_addr;%s;%s]"):format(F("位址（IP）"), F(core.settings:get("address") or ""))
		fs[#fs + 1] = ("field[9.3,3.0;4.2,0.8;j_port;%s;%s]"):format(F("埠"), F(core.settings:get("remote_port") or "30000"))
		fs[#fs + 1] = ("field[0.5,4.4;6.4,0.8;j_name;%s;%s]"):format(F("帳號"), F(core.settings:get("name") or ""))
		local saved = core.settings:get(pass_key(core.settings:get("address") or "", core.settings:get("name") or ""))
		fs[#fs + 1] = ("pwdfield[7.1,4.4;6.4,0.8;j_pass;%s]"):format(F(saved and saved ~= "" and "密碼（已記住：空白就用記住的）" or "密碼"))
		fs[#fs + 1] = ("checkbox[0.5,5.5;remember;%s;%s]"):format(F("記住密碼（明碼存在這台電腦，公用電腦不要勾）"), tostring(remember()))
		fs[#fs + 1] = "button[0.5,6.2;6.4,0.9;connect;" .. F("連線") .. "]"
		fs[#fs + 1] = "button[7.1,6.2;6.4,0.9;back;" .. F("返回") .. "]"
	else
		state.page = "settings"
		fs[#fs + 1] = "label[1,2.4;" .. F(("音量 %d%%"):format(vol())) .. "]"
		fs[#fs + 1] = "scrollbaroptions[min=0;max=100;smallstep=5;largestep=10]"
		fs[#fs + 1] = ("scrollbar[3,2.15;9,0.5;horizontal;vol;%d]"):format(vol())
		fs[#fs + 1] = ("checkbox[1,3.4;fullscreen;%s;%s]"):format(F("全螢幕（重開後生效）"),
			tostring(core.settings:get_bool("fullscreen") or false))
		fs[#fs + 1] = "label[1,4.4;" .. F("按鍵設定：進遊戲後按 Esc →「設定」") .. "]"
		fs[#fs + 1] = "button[3.8,5.8;6.4,0.9;back;" .. F("返回") .. "]"
	end
	if state.msg then
		fs[#fs + 1] = ("textarea[0.5,%g;%g,1.4;;;%s]"):format(PH - 1.6, PW - 1, F(state.msg))
	end
	return table.concat(fs)
end

local function refresh() core.update_formspec(formspec()) end

core.button_handler = function(fields)
	if fields.quit then core.close(); return true end
	if fields.new_title then state.new_title = fields.new_title end
	-- 自訂煤礦的選項（每次送出都記下來，種子欄位也是）
	if fields.g_seed then gen.seed = fields.g_seed end
	for i in ipairs(GEN_ORE) do
		local v = fields["g_ore_" .. i]
		if v then
			gen.ores[i] = v == "true"
			if #chosen() == 0 then gen.ores[i] = true end      -- 至少一種
		end
	end
	if fields.g_strata then gen.strata = tonumber(fields.g_strata) or gen.strata end
	if fields.g_terrain then gen.terrain = tonumber(fields.g_terrain) or gen.terrain end
	for _, sl in ipairs(GEN_SLIDERS) do
		local v = fields["g_" .. sl[1]]
		if v then
			local e = core.explode_scrollbar_event(v)
			if e.type == "CHG" then gen[sl[1]] = e.value end
		end
	end
	if fields.g_random then gen_randomize() end
	for _, c in ipairs(GEN_CATS) do
		if fields["g_tab_" .. c.key] then state.gen_tab = c.key end
	end
	if fields.tpls then
		local e = core.explode_textlist_event(fields.tpls)
		if (e.type == "CHG" or e.type == "DCL") and templates()[e.index] then
			state.tpl, state.msg = e.index, nil
			if e.type == "DCL" then fields.create = true end
		end
	end
	if fields.open_net then state.open_net = fields.open_net == "true" end
	if fields.net_mode then state.net_mode = tonumber(fields.net_mode) or state.net_mode end
	if fields.saves then
		local e = core.explode_textlist_event(fields.saves)
		if e.type == "CHG" or e.type == "DCL" then
			state.sel, state.confirm, state.msg = e.index, false, nil
			local sv = saves()[e.index]
			if e.type == "DCL" and sv and sv.mode ~= "class" and not state.open_net then start_world(sv, fields) end
		end
	end
	if fields.go_random then state.page, state.new_title, state.msg = "new_random", "", nil
	elseif fields.go_template then state.page, state.tpl, state.new_title, state.msg = "new_template", nil, "", nil
	elseif fields.go_custom then state.page, state.new_title, state.msg = "new_custom", "", nil
	elseif fields.back_main then state.page, state.msg = "main", nil
	elseif fields.back_tpl then state.tpl, state.msg = nil, nil
	elseif fields.create then
		local m = state.page == "new_random" and random_map() or state.page == "new_custom" and custom_map()
			or state.page == "new_template" and templates()[state.tpl or 0]
		if m then
			local kind = state.page == "new_random" and "隨機地圖" or state.page == "new_custom" and "自訂地圖" or m.title
			if (m.random or m.custom) and not only("coal") then
				local t = {}
				for _, o in ipairs(chosen()) do t[#t + 1] = o[3] end
				kind = table.concat(t, "＋") .. kind
			end
			local sv, err = create_save(m, state.new_title, kind)
			if sv then
				state.page, state.sel, state.msg = "main", nil, nil
				for i, x in ipairs(saves()) do if x.folder == sv.folder then state.sel = i end end
				start_world(sv, fields)
			else state.msg = err end
		end
	elseif fields.delete then
		local sv = saves()[state.sel or 0]
		if sv then
			if not state.confirm then state.confirm = true
			else
				state.confirm = false
				for k = #sv.group, 1, -1 do                 -- 相連的世界一起刪（刪一個，後面的編號會變，每次重找）
					local idx = world_index(sv.group[k])
					if idx then core.delete_world(idx) end
				end
				state.sel, state.msg = nil, "已刪除「" .. sv.title .. "」"
			end
		end
	end
	if fields.play then
		state.page, state.confirm, state.msg, state.sel = "main", false, nil, nil
	elseif fields.help then
		state.page, state.msg = "help", nil
	elseif fields.back then
		state.page, state.confirm, state.msg = "title", false, nil
	elseif fields.join_page then
		state.page, state.msg = "join", nil
	elseif fields.settings then
		state.page, state.msg = "settings", nil
	elseif fields.connect or (fields.key_enter and state.page == "join") then
		join(fields)
	elseif fields.continue then
		state.confirm = false
		start_world(saves()[state.sel or 0], fields)
	elseif fields.open_dir then
		local sv = saves()[state.sel or 0]
		if sv then core.open_dir(sv.path) end
	elseif fields.vol then
		local e = core.explode_scrollbar_event(fields.vol)
		if e.type == "CHG" then core.settings:set("sound_volume", tostring(e.value / 100)) end
	elseif fields.remember then
		core.settings:set("standalone_remember", fields.remember)
		if fields.remember == "false" then
			core.settings:remove(pass_key(core.settings:get("address") or "", core.settings:get("name") or ""))
		end
	elseif fields.fullscreen then
		core.settings:set("fullscreen", fields.fullscreen)
	end
	refresh()
	return true
end

core.event_handler = function(event)
	if event == "MenuQuit" then
		if state.page:find("^new_") then state.page, state.confirm = "main", false; refresh()
		elseif state.page ~= "title" then state.page, state.confirm = "title", false; refresh()
		else core.close() end
	end
end

-- 畫面：背景用遊戲的 menu/background.png，不要雲
core.set_clouds(false)
core.set_topleft_text("")
do
	local g = game_info()
	if g then
		local bg = g.path .. DS .. "menu" .. DS .. "background.png"
		local f = io.open(bg, "rb")
		if f then f:close(); core.set_background("background", bg, true, 256) end
	end
end
refresh()

-- 相連地圖（mods/rockmech/link.lua）：遊戲裡開到地圖邊緣的路底，寫了 link_travel.txt（要去哪張）、link_cargo.txt（背包、車）
-- 就關掉回到這裡 → 找同一組裡那張地圖的世界（第一次去就從範本建一個，記 home）→ 貨搬過去成 link_arrive.txt → 直接開
local function link_travel()
	for _, w in ipairs(core.get_worlds()) do
		if w.gameid == GAME then
			local tf = w.path .. DS .. "link_travel.txt"
			local f = io.open(tf, "r")
			local txt = f and f:read("*a")
			if f then f:close() end
			if txt and txt:find("%S") then
				local o = io.open(tf, "w")                -- 清掉：只換一次
				if o then o:close() end
				local to = txt:match("to%s*=%s*([%w_]+)")
				local home = Settings(w.path .. DS .. "georocker.conf"):get("home") or w.name
				local _, hw = world_index(home)
				local m = to and map_by_id(to)
				if not (hw and m) then state.msg = "找不到要去的地圖：" .. tostring(to); return end
				local hc = Settings(hw.path .. DS .. "georocker.conf")
				local target = hc:get("map") == to and hw or nil
				for _, x in ipairs(core.get_worlds()) do
					if not target and x.gameid == GAME and Settings(x.path .. DS .. "georocker.conf"):get("home") == home
							and Settings(x.path .. DS .. "georocker.conf"):get("map") == to then
						target = x
					end
				end
				if not target then
					local sv, err = create_save(m, unique_title((hc:get("title") or home) .. "・" .. m.title), m.title)
					if not sv then state.msg = err; return end
					local nc = Settings(sv.path .. DS .. "georocker.conf")
					nc:set("home", home)
					nc:write()
					local _, tw = world_index(sv.folder)
					target = tw
				end
				if not target then return end
				copy_file(w.path .. DS .. "link_cargo.txt", target.path .. DS .. "link_arrive.txt")
				local o2 = io.open(w.path .. DS .. "link_cargo.txt", "w")
				if o2 then o2:close() end
				hc:set("current", target.name)
				hc:write()
				gamedata.errormessage, state.msg, state.open_net = nil, nil, false
				state.page = "main"
				start_world({index = world_index(target.name), folder = target.name, path = target.path, mode = "solo"}, nil)
				return true
			end
		end
	end
end
local travelled = link_travel()

-- 測試用：設定 standalone_autotest = <地圖 id> → 開起來就對那張地圖按「新遊戲」（make_package 的檢查用，玩家不會設）
local auto = core.settings:get("standalone_autotest")
if auto and auto ~= "" and not gamedata.autotested and not travelled then
	gamedata.autotested = true
	for _, m in ipairs(maps()) do
		if m.id == auto then
			local sv, err = create_save(m, "autotest " .. m.id, m.title)
			if not sv then core.log("error", "[standalone] " .. err)
			else start_world(sv, {host_name = core.settings:get("name") or "teacher", host_pass = "", host_port = core.settings:get("port") or "30010"}) end
		end
	end
end
