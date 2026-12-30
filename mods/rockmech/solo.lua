-- rockmech/solo.lua
-- 單機版的權限、開發者電腦的時鐘（原本在 team.lua）

local cfg = rockmech.cfg
if not cfg.career then return end

-- 單機版（rockmech_solo）：引擎在單機時會給玩家幾乎所有權限（含 server，等於老師），這裡只留基本的
-- 開發者開關：minetest.conf 寫 rockmech_dev = true 的電腦照樣有全部權限（/god 測試用；安裝包不寫）
-- 開發者電腦關掉日夜（minetest.conf 的 time_speed = 0）：時間停在中午，不會剛好停在晚上
if core.settings:get_bool("rockmech_dev", false) and tonumber(core.settings:get("time_speed") or "") == 0 then
	core.after(0, function() core.set_timeofday(0.5) end)
end
-- 地圖設定 rockmech_daynight = false（試驗場這類地圖）：一直是中午。不改 time_speed（那是整台電腦的設定，會存回
-- minetest.conf、別張地圖也跟著停），每秒把時間拉回中午
local dn = (rockmech.get_setting or function(k) return core.settings:get(k) end)("rockmech_daynight")
if dn == "false" or dn == false then
	local t = 0
	core.register_globalstep(function(dtime)
		t = t + dtime
		if t < 1 then return end
		t = 0
		core.set_timeofday(0.5)
	end)
end
-- 走路速度：單機版比引擎預設（4 m/s）快一點，5 m/s（地圖大、要走的路長）。career.lua、link.lua 放開定身時也用這個
rockmech.walk_speed = cfg.solo and 1.25 or 1
if rockmech.walk_speed ~= 1 then
	core.register_on_joinplayer(function(player)
		local name = player:get_player_name()
		core.after(0, function()      -- 等別的 joinplayer 做完（新世界生成小鎮時 career.lua 會先把玩家定住，速度 0 就不動）
			local p = core.get_player_by_name(name)
			if p and p:get_physics_override().speed == 1 then p:set_physics_override({speed = rockmech.walk_speed}) end
		end)
	end)
end
local SOLO_PRIVS = {interact = true, shout = true}
if cfg.solo and not core.settings:get_bool("rockmech_dev", false) then
	core.register_on_mods_loaded(function()
		if not core.is_singleplayer() then return end
		for priv, def in pairs(core.registered_privileges) do
			if not SOLO_PRIVS[priv] then def.give_to_singleplayer = false end
		end
	end)
end
if cfg.solo then
	core.register_on_joinplayer(function(player)
		local n = player:get_player_name()
		core.log("action", ("[rockmech] solo: %s privs = %s"):format(n, core.privs_to_string(core.get_player_privs(n))))
	end)
end
