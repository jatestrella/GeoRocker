-- rockmech/assay.lua
-- 碎石的成分（化驗值）：存在方塊的 metadata，跟著碎石走（掉落、搬運、混合、出售）。
-- 原地的岩石不存：含量看 param2（礦石岩性的品位）或地質公式，挖下來變成碎石的那一刻才寫進 metadata。
--
-- 兩條並行的規則（使用者 2026-11-15）：
--   成分（體積）：這格由哪幾種碎石組成、各佔多少體積 → 方塊種類、外觀（param2）、名稱
--   元素（含量）：銅、煤、碳酸鈣（礦的含量）、鐵、金、有害雜質 → 價值、選礦
-- 成分 c 是一個表：
--   c.g：礦石碎石是礦的含量（刻度跟以前的 param2 一樣 0..255，× 礦的單位：銅 metal.scale、煤和大理岩 1）；
--        其他混合碎石（崩積土……）是第一種成分的體積比例
--   c.w：礦石碎石裡礦石那種碎石的體積比例（0..255）= param2（外觀）。舊存檔沒有 w：當 100 %（礦石碎石），含量就是原本的品位
--   其他鍵：fe、au、harm（化學成分）、v:<成分>（三種以上成分的體積表）
--
-- 岩石組成（體積表）：c["v:<成分>"] = 體積比例（總和 1；成分是 mix.lua 的成分：碎石 base 或 "ore:<礦種>"）。
--   只有混了三種以上成分才記（兩種的話 方塊種類＋param2 就是完整的比例，跟原本一樣）；
--   方塊的種類和外觀照體積最大的兩種（mix.compose），其餘的比例留在表裡不會被併掉。
--
-- 規則：
--   讀：assay.get(pos, node) —— 碎石讀 metadata（沒有就用 param2）；礦石岩石用 rubble_p2；其他是 0
--   寫：assay.place(pos, base, k, c[, swap]) 放好方塊並寫 metadata；VoxelManip 寫完後對每格呼叫 assay.set
--   檢查：/rockmech_assay [半徑] 找出 metadata 不見或跟 param2 對不上的碎石（漏改的路徑）

local A = {}
rockmech.assay = A

local KEY = "rm_assay"
A.KEY = KEY

-- 這種碎石要不要記成分（混合碎石：礦石＋廢石、崩積土……，param2 是第一種成分的比例）
function A.tracked(name)
	local b = rockmech.rubble_base[name]
	return b ~= nil and rockmech.mix_of[b] ~= nil
end

function A.new(g) return {g = g or 0} end
-- 礦石碎石（礦石＋廢石那種混合碎石）的礦種；單位：param2 刻度 255 等於多少含量
local function ore_of(base) return base and rockmech.ore_of_rubble and rockmech.ore_of_rubble[base] or nil end
local function unit(ore) return ore and ore.metal and ore.metal.scale or 1 end
A.ore_of = ore_of
-- 礦石碎石沒有體積比例 w（舊存檔、只傳品位數字的呼叫端）：當 100 % 礦石。直接改 c，回傳 c
function A.norm(c, base)
	if ore_of(base) and type(c) == "table" and c.w == nil then c.w = 255 end
	return c
end
local VP = "v:"                    -- 體積表的鍵前綴
A.VP = VP
local function is_v(k) return type(k) == "string" and k:sub(1, 2) == VP end
A.is_v = is_v
function A.has_v(c)
	if type(c) ~= "table" then return false end
	for k in pairs(c) do if is_v(k) then return true end end
	return false
end
-- 除了主成分 g 還有別的（體積表或化學成分）：一般碎石也要記 metadata
function A.rich(c)
	if type(c) ~= "table" then return false end
	for k in pairs(c) do if k ~= "g" then return true end end
	return false
end
-- 呼叫端傳的「品位」可以是數字（param2）或成分表：統一成表／取主成分的數字
function A.c(x)
	if type(x) == "table" then return x end
	return {g = x or 0}
end
function A.g(x)
	if type(x) == "table" then return x.g or 0 end
	return x or 0
end
-- 副產品（g 以外的鍵）的累加器：acc[k] += w × c[k]
function A.extras_add(acc, c, w)
	if type(c) ~= "table" then return acc end
	for k, v in pairs(c) do
		if k ~= "g" then
			acc = acc or {}
			acc[k] = (acc[k] or 0) + w * v
		end
	end
	return acc
end
function A.copy(c)
	local t = {}
	for k, v in pairs(c or {}) do t[k] = v end
	if t.g == nil then t.g = 0 end
	return t
end
-- 成分 → param2（外觀）：礦石碎石是體積比例 w，其他是 g
function A.p2(c)
	local x = c and (c.w or c.g) or 0
	return math.max(0, math.min(255, math.floor(x + 0.5)))
end

-- 文字格式："g=123;au=0.6"（鍵照字母排，同樣的成分一定是同樣的字串）
function A.encode(c)
	local keys = {}
	for k in pairs(c) do keys[#keys + 1] = k end
	table.sort(keys)
	local parts = {}
	for _, k in ipairs(keys) do parts[#parts + 1] = k .. "=" .. ("%.6g"):format(c[k]) end
	return table.concat(parts, ";")
end
function A.decode(s)
	if not s or s == "" then return nil end
	local c = {}
	for k, v in s:gmatch("([^=;]+)=([^;]+)") do c[k] = tonumber(v) end
	if c.g == nil then return nil end
	return c
end

-- 礦石岩性的方塊（原地的礦石：沒有 metadata；被搬動過的礦石岩塊，例如翻滾落石停下來，才有）
local function ore_rock(name)
	local lith = rockmech.lith_of_node[name]
	return lith ~= nil and lith.ore ~= nil
end
-- 有化學成分的岩性（褐鐵礦）：原地的成分照地質公式算（stress.gossan_chem），挖下來寫進碎石的 metadata
local function chem_lith(name)
	local lith = rockmech.lith_of_node[name]
	return lith and lith.chem and lith or nil
end
function A.chem_at(lith, pos)
	local B = rockmech.stress.body_at and rockmech.stress.body_at(rockmech.cfg, pos.x, pos.y, pos.z)
	if lith.name == "gossan" and B and rockmech.stress.gossan_chem then
		local fe, au, harm = rockmech.stress.gossan_chem(B, pos.x, pos.y, pos.z)
		return {fe = fe, au = au, harm = harm}
	end
end
function A.carries(name) return A.tracked(name) or ore_rock(name) or chem_lith(name) ~= nil end

-- 某格的成分。node 可省（自己讀）
function A.get(pos, node)
	node = node or core.get_node(pos)
	if A.tracked(node.name) then
		local base = rockmech.rubble_base[node.name]
		local c = A.decode(core.get_meta(pos):get_string(KEY))
		if c then return A.norm(c, base) end
		return A.norm(A.new(node.param2), base)         -- 舊世界、還沒改到的路徑：照 param2
	end
	if rockmech.rubble_level[node.name] then             -- 一般碎石：混了三種以上成分才有 metadata
		return A.decode(core.get_meta(pos):get_string(KEY)) or A.new(0)
	end
	if ore_rock(node.name) then
		local c = A.decode(core.get_meta(pos):get_string(KEY)) or A.new(rockmech.rubble_p2(node))
		if c.w == nil then c.w = 255 end                -- 礦石岩塊碎了就是 100 % 的礦石碎石
		return c
	end
	local cl = chem_lith(node.name)
	if cl then                                           -- 褐鐵礦：搬動過的有 metadata，原地的照地質公式
		local c = A.decode(core.get_meta(pos):get_string(KEY))
		if c then return c end
		c = A.chem_at(cl, pos) or {}
		c.g = rockmech.rubble_p2(node)
		return c
	end
	return A.new(rockmech.rubble_p2(node))              -- 岩石破碎：礦石的品位（其他岩石是 0）
end

-- 方塊已經放好（name），寫上成分；不需要記的就清掉（換成別的方塊時 swap_node 會留下舊的 metadata）。
-- 原地的礦石不寫（成分看 param2）；被搬動過的礦石岩塊才寫
function A.set(pos, name, c)
	local meta = core.get_meta(pos)
	if type(c) == "table" then A.norm(c, rockmech.rubble_base[name]) end
	if A.carries(name) or (rockmech.rubble_level[name] and A.rich(c)) then
		meta:set_string(KEY, A.encode(c))
		meta:mark_as_private(KEY)
	elseif meta:get_string(KEY) ~= "" then
		meta:set_string(KEY, "")
	end
end

-- 放 k 級 base 碎石、成分 c（swap = true 用 swap_node，不觸發 on_construct／on_destruct）。
-- k ≤ 0 移除那格。回傳放下的方塊名稱或 nil
function A.place(pos, base, k, c, swap)
	c = A.copy(A.c(c))
	if ore_of(base) then A.norm(c, base) else c.w = nil end
	local p2 = A.p2(c)
	local name = rockmech.rubble_with_level(base, k, p2)
	if not name then
		core.remove_node(pos)
		return nil
	end
	if swap then core.swap_node(pos, {name = name, param2 = p2}) else core.set_node(pos, {name = name, param2 = p2}) end
	A.set(pos, name, c)
	return name
end

-- 岩石（pos 的 node）破碎 → 滿格碎石名稱, 成分。成分要在移除岩石之前讀（被搬動過的礦石岩塊有 metadata）
function A.break_rock(pos, node)
	local c = A.get(pos, node)
	if rockmech.rock_gone then rockmech.rock_gone(pos) end   -- 貼在岩面上的鑽孔跟著消失（下一 tick 看，drilling.lua）
	return rockmech.rubble_with_level(rockmech.rubble_for(node.name), rockmech.RUBBLE_LEVELS, A.p2(c)), c
end
-- 從 metadata 的表（after_dig_node 的 oldmetadata、掉落方塊的 self.meta）和 node 取成分
-- pos（可省）：原來的位置，原地的褐鐵礦照地質公式算化學成分
function A.from_metatable(mt, node, pos)
	local c = A.decode(mt and mt.fields and mt.fields[KEY])
	if c then
		if ore_rock(node.name) and c.w == nil then c.w = 255 end
		return A.norm(c, rockmech.rubble_base[node.name])
	end
	local cl = pos and chem_lith(node.name)
	if cl then
		c = A.chem_at(cl, pos) or {}
		c.g = rockmech.rubble_p2(node)
		return c
	end
	if A.tracked(node.name) then return A.norm(A.new(node.param2), rockmech.rubble_base[node.name]) end
	if rockmech.rubble_level[node.name] then return A.new(0) end
	local c = A.new(rockmech.rubble_p2(node))
	if ore_rock(node.name) then c.w = 255 end
	return c
end

-- 副產品（g 以外的鍵；含量是「每單位碎石體積」的，所以混合照體積加權）：x1 是 k1 份、x2 是 k2 份 → 混合後
function A.extras_mix(x1, k1, x2, k2)
	if k1 + k2 <= 0 then return nil end
	local out
	for _, pair in ipairs({{x1, k1}, {x2, k2}}) do
		local x, k = pair[1], pair[2]
		if type(x) == "table" then
			for key, v in pairs(x) do
				if key ~= "g" and not is_v(key) then
					out = out or {}
					out[key] = (out[key] or 0) + k * v
				end
			end
		end
	end
	if out then for key, v in pairs(out) do out[key] = v / (k1 + k2) end end
	return out
end
-- 只取副產品（g 以外）；沒有回傳 nil
function A.extras(c)
	if type(c) ~= "table" then return nil end
	local out
	for k, v in pairs(c) do if k ~= "g" then out = out or {}; out[k] = v end end
	return out
end
-- 主成分 g 加上副產品 x → 成分表
function A.with(g, x)
	local c = {g = g or 0}
	if x then for k, v in pairs(x) do c[k] = v end end
	return c
end

-- base 的 k 份、成分 c（數字或表）拆成各成分的體積，加進 into：有體積表照表，沒有照 base＋param2（mix.parts）
function A.vol(base, c, k, into)
	into = into or {}
	if A.has_v(c) then
		for key, v in pairs(c) do
			if is_v(key) then local n = key:sub(3); into[n] = (into[n] or 0) + k * v end
		end
	elseif base then
		local f = ore_of(base) and (type(c) == "table" and c.w or 255) or A.g(c)      -- 礦石碎石：體積比例 w
		rockmech.mix.parts(rockmech.mix_ctx, base, k, f, into)
	end
	return into
end
-- 質量：含量（品位、化學成分）是質量比，混合時照質量加權；體積比例（w、體積表）照體積加權。
-- 碎石的孔隙率都一樣，所以每單位體積碎石的質量 ∝ 各成分的顆粒單位重 γs（只有比值有意義）：
--   岩石、礦石：岩性的 γ（煤 14、大理岩 27…）；沒有岩性的用下表（精礦是硫化物，比重約 4.1）
local GAMMA_S = {cu_conc = 41, cu_tail = 27}
local GAMMA_COMP, GAMMA_CFG          -- 成分 → γs（第一次用到才建）
local function gamma_comp(comp)
	if not GAMMA_COMP or GAMMA_CFG ~= rockmech.cfg then
		GAMMA_CFG = rockmech.cfg
		local L = rockmech.cfg and rockmech.cfg.lithologies or {}
		GAMMA_COMP = {}
		if rockmech.RUBBLE_GRANITE then GAMMA_COMP[rockmech.RUBBLE_GRANITE] = L.granite and L.granite.gamma or 25 end
		if rockmech.RUBBLE_SOIL then GAMMA_COMP[rockmech.RUBBLE_SOIL] = 26.5 end          -- 土粒比重 2.65
		if rockmech.RUBBLE_DEBRIS then GAMMA_COMP[rockmech.RUBBLE_DEBRIS] = 24 end        -- 混凝土
		for key, ore in pairs(rockmech.cfg and rockmech.cfg.ores or {}) do
			GAMMA_COMP["ore:" .. key] = GAMMA_S[key] or (ore.lith and L[ore.lith] and L[ore.lith].gamma) or 25
		end
	end
	return GAMMA_COMP[comp] or 25
end
A.gamma_comp = gamma_comp
-- 一單位體積的 base 碎石（成分 c）的相對質量 = Σ 體積比例 × γs
function A.rho(base, c)
	local v = A.vol(base, c, 1, {})
	local m, t = 0, 0
	for comp, x in pairs(v) do m, t = m + x * gamma_comp(comp), t + x end
	return t > 0 and m / t or 25
end
-- 含量類的鍵（照質量加權）：g 以外、不是體積比例 w、不是體積表、不是累加器的 m／mg
local function mass_key(k) return k ~= "g" and k ~= "w" and k ~= "m" and k ~= "mg" and not is_v(k) end
A.mass_key = mass_key

-- 體積表 → 方塊種類, param2, 成分數（同族金屬礦合併後；compose 會改表，所以用複本）
local function compose(v)
	local t = {}
	for n, x in pairs(v) do t[n] = x end
	local b, p = rockmech.mix.compose(rockmech.mix_ctx, t)
	local cnt, tot = 0, 0
	for _, x in pairs(t) do if x > 1e-9 then cnt = cnt + 1; tot = tot + x end end
	-- 三種以上：外觀上 a 的像素照 a 真正的比例（不把畫不出來的成分算到 a 頭上）。
	-- 礦石＋廢石那種本來就是礦石的真正比例（其餘併進廢石），不用改
	local m = b and rockmech.mix_of[b]
	if cnt > 2 and m and not m.ore and (t[m.a] or 0) > 0 then
		p = math.max(1, math.min(254, math.floor(255 * t[m.a] / tot + 0.5)))
	end
	return b, p, cnt
end
A.compose = compose
-- 把體積表 v（總量 w）寫進成分 c
local function put_v(c, v, w)
	for n, x in pairs(v) do if x > 1e-9 * w then c[VP .. n] = x / w end end
end

-- 兩份碎石合併（b1 的 k1 級成分 c1，加 b2 的 k2 級成分 c2）→ 碎石種類, 成分。
-- 各成分的體積相加；方塊照最大的兩種（mix.lua 的規則，param2 四捨五入；兩種成分時跟原本完全一樣），
-- 三種以上時完整的體積表記在成分裡。副產品照體積加權
-- 礦的含量：同一族（同一種礦，或同一種金屬的原礦、精礦、尾礦）換成絕對含量照體積加權，再換回結果那種礦的刻度
function A.merge(b1, k1, c1, b2, k2, c2)
	local v = A.vol(b2, c2, k2, A.vol(b1, c1, k1, {}))
	local b, p, cnt = compose(v)
	b = b or b1
	-- 質量：含量照質量加權（各份的體積 × 每單位體積的質量）
	local m1, m2 = k1 * A.rho(b1, c1), k2 * A.rho(b2, c2)
	local x = A.extras_mix(c1, m1, c2, m2)
	if x then for k in pairs(x) do if not mass_key(k) then x[k] = nil end end end
	local ore = ore_of(b)
	local c
	if ore then
		local abs = 0
		for _, it in ipairs({{b1, m1, c1}, {b2, m2, c2}}) do
			local o = ore_of(it[1])
			if o and (o == ore or (o.metal and ore.metal and o.metal.family == ore.metal.family)) then
				abs = abs + it[2] * A.g(it[3]) / 255 * unit(o)
			end
		end
		abs = abs / math.max(1e-9, m1 + m2)
		-- 含量超過這種礦的刻度（例如精礦倒進原礦）：換成同一族裝得下的那種（刻度最小的）
		if ore.metal and abs > unit(ore) + 1e-12 then
			local fit
			for _, o in pairs(rockmech.cfg and rockmech.cfg.ores or {}) do
				if o.metal and o.metal.family == ore.metal.family and o.rubble and unit(o) >= abs
						and (not fit or unit(o) < unit(fit)) then fit = o end
			end
			if fit then ore, b = fit, fit.rubble end
		end
		c = A.with(math.max(0, math.min(255, abs / unit(ore) * 255)), x)
		c.w = p
	else
		c = A.with(p, x)
		c.w = nil
	end
	if cnt > 2 then put_v(c, v, k1 + k2) end
	return b, c
end
-- 體積表只剩兩種以下成分：拿掉（方塊種類＋param2 就夠了）
function A.slim(c)
	if not A.has_v(c) then return c end
	local cnt = 0
	for k, v in pairs(c) do if is_v(k) and v > 1e-9 then cnt = cnt + 1 end end
	if cnt <= 2 then for k in pairs(c) do if is_v(k) then c[k] = nil end end end
	return c
end
-- 同一種碎石的累加器（車斗）：acc 裡已經有 lv0 級（主成分總和 q0），再放 lv 級成分 c。
-- 有一方帶體積表時，另一方照 base＋param2 展開，加權才對
-- 質量：acc.m = Σ 級數 × 每單位體積的質量、acc.mg = Σ 質量 × 主成分；含量類的鍵也是 Σ 質量 × 含量。
-- 舊的累加器（沒有 m，全部照體積記的）先換算一次
function A.acc_put(acc, base, lv0, q0, c, lv)
	local ore = ore_of(base)
	if ore then c = A.norm(A.copy(A.c(c)), base) end     -- 礦石碎石的體積比例 w 一起累加（沒有的當 100 %）
	if lv0 > 0 and not (acc and acc.m) then
		acc = acc or {}
		if ore and acc.w == nil then acc.w = 255 * lv0 end
		local c0 = {g = q0 / lv0}
		for k, v in pairs(acc) do c0[k] = v / lv0 end
		local r0 = A.rho(base, c0)
		for k, v in pairs(acc) do if mass_key(k) then acc[k] = v * r0 end end
		acc.m, acc.mg = lv0 * r0, q0 * r0
	end
	local r = A.rho(base, c)
	acc = acc or {}
	acc.m = (acc.m or 0) + lv * r
	acc.mg = (acc.mg or 0) + lv * r * A.g(c)
	local cv, av = A.has_v(c), A.has_v(acc)
	if cv and not av and lv0 > 0 then
		acc = acc or {}
		for n, x in pairs(A.vol(base, q0 / lv0, lv0, {})) do acc[VP .. n] = (acc[VP .. n] or 0) + x end
		av = true
	end
	if av and not cv then
		for n, x in pairs(A.vol(base, c, lv, {})) do acc[VP .. n] = (acc[VP .. n] or 0) + x end
	end
	if type(c) == "table" then
		for k, v in pairs(c) do
			if k ~= "g" then acc[k] = (acc[k] or 0) + (mass_key(k) and lv * r or lv) * v end
		end
	end
	return acc
end
-- 累加器（總量 lv 級）→ 平均成分（g 以外的鍵：含量類 ÷ 質量、體積類 ÷ 級數）, 照質量平均的主成分
function A.acc_comp(acc, lv)
	local c = {}
	if not acc or not lv or lv <= 0 then return c, nil end
	local m = acc.m
	for k, v in pairs(acc) do
		if k ~= "m" and k ~= "mg" then
			c[k] = (mass_key(k) and m and m > 0) and v / m or v / lv
		end
	end
	return c, (m and m > 0 and acc.mg) and acc.mg / m or nil
end

-- 料倉（排矸站、裝車站、推土機鏟刀前）同一種碎石的一份：v = {lv = 級數, q = Σ 級數 × 主成分, a = 其他成分的累加器}
function A.bin_put(v, base, t, c)
	local lv0, q0 = v.lv or 0, v.q or 0
	v.lv = lv0 + t
	v.q = q0 + t * (rockmech.mix_of[base] and A.g(c) or 0)
	v.a = A.acc_put(v.a, base, lv0, q0, c, t)
	-- 礦的含量照質量平均：q 換成 級數 × 質量平均的含量（用 q 的地方都不用改）
	if ore_of(base) and v.a and v.a.m and v.a.m > 0 then v.q = v.lv * v.a.mg / v.a.m end
	return v
end
-- 平均成分（主成分：礦石碎石是照質量平均的含量；其他照舊四捨五入成 param2 的刻度）
function A.bin_comp(v, base)
	local lv = v.lv or 0
	local x, g = A.acc_comp(v.a, lv)
	local c = A.new(lv > 0 and math.floor((v.q or 0) / lv + 0.5) or 0)
	if ore_of(base) and g then c.g = g end
	for k, y in pairs(x) do c[k] = y end
	A.slim(c)
	if A.has_v(c) then
		local _, p = compose(A.vol(nil, c, 1, {}))
		if ore_of(base) then c.w = p else c.g = p end
	end
	return c
end
-- 拿走 k 級（平均成分不變）
function A.bin_take(v, k)
	local lv = v.lv or 0
	if lv <= 0 then return v end
	local f = math.max(0, (lv - k) / lv)
	v.lv, v.q = lv - k, (v.q or 0) * f
	if v.a then v.a = f > 0 and A.acc_scale(v.a, f) or nil end
	return v
end

-- 累加器（車斗、輸送帶、料倉）：acc = Σ 量 × 成分
function A.acc_add(acc, c, w)
	acc = acc or {}
	for k, v in pairs(c or {g = 0}) do acc[k] = (acc[k] or 0) + w * v end
	return acc
end
-- 累加器 → 平均成分（總量 w）。g 照舊四捨五入成整數（跟 param2 一樣的刻度）
function A.acc_avg(acc, w)
	if not acc or not w or w <= 0 then return A.new(0) end
	local c = {}
	for k, v in pairs(acc) do c[k] = v / w end
	c.g = math.floor((c.g or 0) + 0.5)
	return c
end
-- 累加器只留下 f（0..1）的量
function A.acc_scale(acc, f)
	if not acc then return nil end
	if f <= 0 then return nil end
	for k, v in pairs(acc) do acc[k] = v * f end
	return acc
end

-- 顯示用：三種以上成分的比例（大的在前）。礦石成分顯示品位
function A.parts_text(c)
	local list = {}
	for k, v in pairs(c) do if is_v(k) and v > 0.005 then list[#list + 1] = {k:sub(3), v} end end
	table.sort(list, function(a, b) return a[2] > b[2] end)
	local out = {}
	for _, it in ipairs(list) do
		local ore = it[1]:match("^ore:(.+)$")
		ore = ore and rockmech.cfg.ores[ore]
		if ore then out[#out + 1] = rockmech.ore_text(ore, it[2])
		else out[#out + 1] = ("%s %.0f%%"):format(rockmech.comp_label[it[1]] or it[1], it[2] * 100) end
	end
	return table.concat(out, "　")
end
-- 顯示用：化學成分（鐵 %、金 g/t、有害雜質 %）；沒有回傳 nil
function A.chem_text(c)
	local E = rockmech.cfg.elements
	if not (E and type(c) == "table") then return nil end
	local out = {}
	for _, k in ipairs(rockmech.cfg.element_order) do
		local v = c[k]
		if v and v > 0 then
			local label = rockmech.S(E[k].label)
			if k == "au" then out[#out + 1] = ("%s %.2f g/t"):format(label, v * 1e6)
			else out[#out + 1] = ("%s %.1f%%"):format(label, v * 100) end
		end
	end
	return #out > 0 and table.concat(out, "　") or nil
end

-- 檢查：範圍內要記成分的碎石，metadata 不見或跟 param2 對不上的格數
function A.scan(minp, maxp, limit)
	local missing, mismatch, total, where, multi = 0, 0, 0, {}, 0
	local list = core.find_nodes_in_area(minp, maxp, {"group:rockmech_rubble"})
	for _, p in ipairs(list) do
		local n = core.get_node(p)
		local mc = A.decode(core.get_meta(p):get_string(KEY))
		if A.has_v(mc) then                  -- 三種以上成分：方塊要是體積表最大的兩種
			multi = multi + 1
			local b, p2 = compose(A.vol(nil, mc, 1, {}))
			if b ~= rockmech.rubble_base[n.name] or (rockmech.mix_of[b] and p2 ~= n.param2) then
				mismatch = mismatch + 1
				if #where < (limit or 5) then where[#where + 1] = ("%s %s≠%s"):format(core.pos_to_string(p), tostring(b), tostring(rockmech.rubble_base[n.name])) end
			end
		elseif A.tracked(n.name) then
			total = total + 1
			local c = A.decode(core.get_meta(p):get_string(KEY))
			if not c then
				missing = missing + 1
				if #where < (limit or 5) then where[#where + 1] = core.pos_to_string(p) .. " 沒有" end
			elseif A.p2(c) ~= n.param2 then
				mismatch = mismatch + 1
				if #where < (limit or 5) then where[#where + 1] = ("%s %d≠%d"):format(core.pos_to_string(p), A.p2(c), n.param2) end
			end
		end
	end
	return total, missing, mismatch, where, multi
end

core.register_chatcommand("rockmech_assay", {
	params = "[radius]",
	privs = {rockmech = true},
	description = "Check that ore rubble nearby carries its assay metadata (debug)",
	func = function(name, param)
		local player = core.get_player_by_name(name)
		if not player then return false end
		local r = math.max(1, math.min(48, tonumber(param) or 16))
		local p = vector.round(player:get_pos())
		local total, missing, mismatch, where, multi = A.scan(vector.subtract(p, r), vector.add(p, r))
		return true, ("assay: %d ore rubble, %d missing, %d mismatch, %d with 3+ parts %s"):format(total, missing, mismatch, multi, table.concat(where, ", "))
	end,
})

return A
