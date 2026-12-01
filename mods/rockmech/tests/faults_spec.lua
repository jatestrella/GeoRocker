dofile((debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./") .. "helper.lua")
local stress = load_module("stress")

describe("傾斜、厚度漸變的斷層 strata_domain", function()
	local A, B = {name = "A"}, {name = "B"}
	-- 法線朝 +z；斷層在 y = 0 的 z = 0，往 +z 傾 45°（cot = 1），帶寬 10 m
	local F = {nx = 0, nz = 1, {d = 0, w = 10, cot = 1, sgn = 1}}
	local S = {faults = F, domains = {A, B}}
	local dom = stress.strata_domain

	it("斷層面往傾向移：越深越往 +z", function()
		assert.are.equal(A, dom(S, 0, -20, 0))
		assert.is_nil(dom(S, 0, 0, 0))            -- y = 0：斷層帶裡
		assert.is_nil(dom(S, 0, 20, -20))         -- 深 20 m：面移到 z = 20
		assert.are.equal(B, dom(S, 0, 20, 30))    -- 高 30 m：面移到 z = −30，z = 20 已經過了
	end)

	it("沒給 y：照 y = 0", function()
		assert.is_nil(dom(S, 0, 2))
		assert.are.equal(B, dom(S, 0, 40))
	end)

	it("厚度沿走向在最窄、最寬之間漸變，處處都有斷層帶", function()
		local G = {nx = 0, nz = 1, {d = 0, w = 6, w2 = 30, seed = 1}}
		local T = {faults = G, domains = {A, B}}
		local lo, hi, prev = math.huge, 0, nil
		for x = -1000, 1000, 2 do
			-- 量這一欄的帶寬（z 每 0.25 m）
			local n = 0
			for z = -20, 20, 0.25 do if dom(T, x, z) == nil then n = n + 1 end end
			local w = n * 0.25
			assert.is_true(w >= 5.5 and w <= 30.5)
			if prev then assert.is_true(math.abs(w - prev) <= 1.5) end   -- 漸變：每 2 m 變不到 1.5 m
			lo, hi, prev = math.min(lo, w), math.max(hi, w), w
			assert.are.equal(A, dom(T, x, -16))
			assert.are.equal(B, dom(T, x, 16))
		end
		assert.is_true(lo < 12 and hi > 24)
	end)
end)

describe("rockmech_faults 解析寬度 最窄~最寬", function()
	local config = load_module("config")
	it("寬度範圍、傾角換成水平寬", function()
		local set = {
			rockmech_strata = "shale:40,coal:8,shale:250", rockmech_strata_attitude = "10,0,0",
			rockmech_strata_2 = "schist:30,marble:20,schist:250", rockmech_strata_attitude_2 = "45,90,0",
			rockmech_faults = "0,100:10~20:60", rockmech_ores = "coal,marble",
		}
		local cfg, w = config.load(function(k) return set[k] end)
		assert.are.equal(0, #w)
		local f = cfg.strata.faults[1]
		assert.is_true(math.abs(f.w - 10 / math.sin(math.rad(60))) < 1e-6)
		assert.is_true(math.abs(f.w2 - 20 / math.sin(math.rad(60))) < 1e-6)
	end)
end)
