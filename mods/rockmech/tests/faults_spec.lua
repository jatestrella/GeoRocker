dofile((debug.getinfo(1, "S").source:match("^@(.*[/\\])") or "./") .. "helper.lua")
local stress = load_module("stress")

describe("傾斜、有長度的斷層 strata_domain", function()
	local A, B = {name = "A"}, {name = "B"}
	-- 法線朝 +z；斷層在 y = 0 的 z = 0，往 +z 傾 45°（cot = 1），帶寬 10 m，只在沿走向 t ∈ [−50, 50]（兩頭漸窄）
	local F = {nx = 0, nz = 1, {d = 0, w = 10, cot = 1, sgn = 1, L = 100, c = 0}}
	local S = {faults = F, domains = {A, B}}
	local dom = stress.strata_domain

	it("斷層面往傾向移：越深越往 +z", function()
		assert.are.equal(A, dom(S, 0, -20, 0))
		assert.is_nil(dom(S, 0, 0, 0))            -- y = 0：斷層帶裡
		assert.is_nil(dom(S, 0, 20, -20))         -- 深 20 m：面移到 z = 20
		assert.are.equal(B, dom(S, 0, 20, 30))    -- 高 30 m：面移到 z = −30，z = 20 已經過了
	end)

	it("斷層帶只在一段裡，段外兩區直接接觸", function()
		assert.is_nil(dom(S, 10, 0, 0))
		assert.are.equal(A, dom(S, 80, -1, 0))   -- t = 80：沒有角礫岩
		assert.are.equal(B, dom(S, 80, 1, 0))
	end)

	it("沒給 y：照 y = 0", function()
		assert.is_nil(dom(S, 0, 2))
		assert.are.equal(B, dom(S, 0, 40))
	end)
end)
