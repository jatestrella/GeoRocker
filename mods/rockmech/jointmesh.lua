-- rockmech/jointmesh.lua
-- 節理跡線網格（rockmech_jointtex_style = mesh）：
-- 不再為每種跡線組合註冊方塊變體，改成每個 16³ 區塊產生一個網格，把露出岩面上的
-- 節理跡線畫成細長的四邊形，以動態媒體送給客戶端，掛在一個實體上顯示。
-- 節理組數、每格跡線數都沒有上限；跡線與力學用的節理面一致（同 jointtex 的延續性判定）。
--
-- 也可在 plane 模式下開 rockmech_jointtex_mesh_overlay，疊一層紅色網格跡線檢查是否與貼圖重合。
--
-- 幾何：平面 m·P + o = L·k（P 為連續世界座標，格中心為整數）。露出的面（格 c 往 e 方向、
-- 鄰格不是實心）是邊長 1 的正方形；求平面與正方形四邊的交點 → 線段 → 沿面內垂直方向
-- 加寬成四邊形，並沿 e 往外偏移一點避免與方塊重疊閃爍。
-- 網格座標：10 單位 = 1 格（Luanti 的 mesh 慣例），原點在區塊的最小角格中心。

local cfg = rockmech.cfg
local jt = cfg.jointtex
local QE = jt.style == "q5e"                     -- 量化跡線：每格一個實體疊線段貼圖（見檔尾「量化跡線」）
local overlay = jt.mesh_overlay and (jt.style == "plane" or QE)
local MESH = jt.style == "mesh" or overlay       -- 要不要做區塊網格（mesh 模式、或檢查用的紅色疊層）
if not jt.enabled or not (MESH or QE) then return end

local joints, jtx = rockmech.joints, rockmech.jointtex
local api = {}
rockmech.jointmesh = api

local BS = 10
local XFLIP = -1   -- OBJ 載入時 X 會被反轉（右手 → 左手座標），預先反轉回來
local HW = jt.mesh_width / 2        -- 線寬的一半 (m)
local OFF = 0.004                   -- 往外偏移 (m)
local RANGE = jt.mesh_range          -- 玩家周圍幾個區塊（水平）
local ERANGE = math.max(RANGE, jt.mesh_range_engine or RANGE)   -- 玩家都用 GeoRocker 引擎時（不寫檔，可以畫遠一點）
local INLINE_MAX = 60000             -- 內嵌網格字串的上限（引擎的 mesh 屬性最多 65535 位元組），超過就照舊寫檔
local PER_STEP = 4                   -- 新進入範圍的區塊：每 0.5 s 最多建幾個
local PUSH_STEP = 64                 -- 補推給後來的玩家：每 0.5 s 最多幾個
local DIRTY_STEP = 8                 -- 地形改變的區塊：每 0.05 s 最多重建幾個（優先）
local DEBUG = jt.mesh_debug   -- 記錄改變到送達的延遲（rockmech_jointtex_mesh_debug）
local MIN_GAP = 0.2                  -- 同一區塊兩次重建的最短間隔 (s)：崩落過程中不一直重做
local ENT = "rockmech:jointmesh"
local TEX = overlay and "[fill:2x2:#ff2020" or ("[fill:2x2:" .. jt.line_color)

core.register_entity(ENT, {
	initial_properties = {
		visual = "mesh", mesh = "", textures = {TEX},
		physical = false, pointable = false, static_save = false,
		backface_culling = false, is_visible = false,
		collisionbox = {0, 0, 0, 0, 0, 0}, selectionbox = {0, 0, 0, 0, 0, 0},
		glow = overlay and 14 or 0, shaded = false,
	},
	on_step = function(self)
		if not self.rm_key then self.object:remove() end
	end,
})

local blocks = {}    -- key → {obj, dirty, serial, pending}
local media_dir = core.get_worldpath() .. DIR_DELIM .. "rockmech_jointmesh"
core.mkdir(media_dir)
-- 上次留下的暫存檔
for _, f in ipairs(core.get_dir_list(media_dir, false) or {}) do os.remove(media_dir .. DIR_DELIM .. f) end
local serial = 0
local function bkey(bx, by, bz) return bx .. "," .. by .. "," .. bz end

-- 會把岩面完全蓋住的鄰格：完整的不透明方塊（半格碎石、植物等蓋不住）
local solid_cid, rock_cid, lith_cid
local function build_cids()
	if solid_cid then return end
	solid_cid, rock_cid, lith_cid = {}, {}, {}
	for _, n in ipairs(rockmech.lith_nodes) do lith_cid[core.get_content_id(n)] = true end   -- 爆破裂紋：煤也畫
	for name, def in pairs(core.registered_nodes) do
		solid_cid[core.get_content_id(name)] = (def.drawtype == nil or def.drawtype == "normal")
			and def.walkable ~= false
	end
	for _, n in ipairs(rockmech.lith_nodes) do
		-- 煤層不帶節理（init.lua 的 get_joint_sets）：煤的方塊不畫節理線
		if not ((rockmech.lith_of_node[n] or {}).name == "coal" and not rockmech.cfg.coal_joints) then rock_cid[core.get_content_id(n)] = true end
	end
	solid_cid[core.get_content_id("ignore")] = true
end

-- 六個方向：{dx, dy, dz, 軸, 正負}
local DIRS = {{1, 0, 0, 1, 1}, {-1, 0, 0, 1, -1}, {0, 1, 0, 2, 1}, {0, -1, 0, 2, -1}, {0, 0, 1, 3, 1}, {0, 0, -1, 3, -1}}
local OTHER = {{2, 3}, {1, 3}, {1, 2}}   -- 每個軸的另外兩軸

-- 區塊 (bx,by,bz) 的網格（OBJ 文字）；沒有任何跡線回傳 nil
local function build_mesh(bx, by, bz)
	build_cids()
	local sets = rockmech.get_joint_sets()
	local minp = {x = bx * 16, y = by * 16, z = bz * 16}
	local maxp = {x = minp.x + 15, y = minp.y + 15, z = minp.z + 15}
	local vm = core.get_voxel_manip()
	local e1, e2 = vm:read_from_map(vector.subtract(minp, 1), vector.add(maxp, 1))
	local area = VoxelArea(e1, e2)
	local data = vm:get_data()
	vm:close()
	local verts, faces = {}, {}
	local nv = 0
	local qcells = {}             -- 量化模式：有跡線的格 "x,y,z" → {x, y, z, f = {[面] = {[線段] = true}}}
	local function vert(p)
		nv = nv + 1
		-- X 預先反轉（見 XFLIP）
		verts[nv] = ("v %.4f %.4f %.4f"):format(XFLIP * (p[1] - minp.x) * BS, (p[2] - minp.y) * BS, (p[3] - minp.z) * BS)
		return nv
	end
	local live = {}
	for i = 1, #sets do
		if (sets[i].persistence or 1) > 0 then live[#live + 1] = sets[i] end
	end
	local D = sets.dfn          -- 離散裂隙網路：跡線是圓盤和岩面的交線（dfn.face_traces）
	local info
	if D then live = {}; info = D:info_cache() end
	-- 一條跡線（面內座標 a → b）加寬成四邊形；量化模式另外記下這一格這一面的線段（di：面的序號，DIRS）
	local function quad(c, ax, sg, u, v, a, b, di)
		if QE and di then
			local k = c[1] .. "," .. c[2] .. "," .. c[3]
			local cell = qcells[k]
			if not cell then cell = {x = c[1], y = c[2], z = c[3], f = {}}; qcells[k] = cell end
			local id = api.q_segment(a, b)
			if id then
				cell.f[di] = cell.f[di] or {}
				cell.f[di][id] = true
			end
		end
		if not MESH then return end
		local function world(q)
			local p = {c[1], c[2], c[3]}
			p[ax] = p[ax] + 0.5 * sg + OFF * sg
			p[u] = p[u] + q[1]
			p[v] = p[v] + q[2]
			return p
		end
		local du, dv = b[1] - a[1], b[2] - a[2]
		local l = math.sqrt(du * du + dv * dv)
		if l > 1e-4 then
			local nu, nv_ = -dv / l * HW, du / l * HW
			local i1 = vert(world({a[1] + nu, a[2] + nv_}))
			local i2 = vert(world({b[1] + nu, b[2] + nv_}))
			local i3 = vert(world({b[1] - nu, b[2] - nv_}))
			local i4 = vert(world({a[1] - nu, a[2] - nv_}))
			faces[#faces + 1] = ("f %d/1 %d/1 %d/1 %d/1"):format(i1, i2, i3, i4)
		end
	end
	local damage_at = QE and rockmech.collapse and rockmech.collapse.damage_at_xyz
	for z = minp.z, maxp.z do for y = minp.y, maxp.y do
		local vi = area:index(minp.x, y, z)
		for x = minp.x, maxp.x do
			-- 爆破裂紋（量化模式）：被爆破擾動的岩石（D，blasting.lua）露出的面疊一張裂紋貼圖，D 越大越密
			local dmg = damage_at and lith_cid[data[vi]] and damage_at(x, y, z)
			local crack_lv = dmg and api.q_crack_level(dmg)
			if crack_lv then
				for di, d in ipairs(DIRS) do
					if not solid_cid[data[area:index(x + d[1], y + d[2], z + d[3])]] then
						local k = x .. "," .. y .. "," .. z
						local cell = qcells[k]
						if not cell then cell = {x = x, y = y, z = z, f = {}}; qcells[k] = cell end
						cell.f[di] = cell.f[di] or {}
						cell.f[di][api.q_crack(crack_lv, x, y, z, di)] = true
					end
				end
			end
			if rock_cid[data[vi]] then
				local c = {x, y, z}
				for di, d in ipairs(DIRS) do
					local nb = data[area:index(x + d[1], y + d[2], z + d[3])]
					if not solid_cid[nb] then
						local ax, sg = d[4], d[5]
						local u, v = OTHER[ax][1], OTHER[ax][2]
						if D then
							for _, t in ipairs(D:face_traces(x, y, z, ax, sg, info)) do
								quad(c, ax, sg, u, v, {t[1], t[2]}, {t[3], t[4]}, di)
							end
						end
						for _, js in ipairs(live) do
							local m = {js.mx, js.my, js.mz}
							if m[u] ~= 0 or m[v] ~= 0 then
								-- 四個角（u−v−, u+v−, u+v+, u−v+）的 m·P + o
								local fc = js.mx * x + js.my * y + js.mz * z + js.o + m[ax] * 0.5 * sg
								local corners = {{-0.5, -0.5}, {0.5, -0.5}, {0.5, 0.5}, {-0.5, 0.5}}
								local fv, lo, hi = {}, math.huge, -math.huge
								for ci, cc in ipairs(corners) do
									local f = fc + m[u] * cc[1] + m[v] * cc[2]
									fv[ci] = f
									if f < lo then lo = f end
									if f > hi then hi = f end
								end
								local L = js.L
								for k = math.floor(lo / L), math.ceil(hi / L) do
									local T = L * k
									if T > lo and T < hi and jtx.plane_present(joints, js, k, x, y, z) then
										local pts = {}
										for ci = 1, 4 do
											local cj = ci % 4 + 1
											local fa, fb = fv[ci] - T, fv[cj] - T
											if (fa < 0) ~= (fb < 0) then
												local t = fa / (fa - fb)
												local a, b = corners[ci], corners[cj]
												pts[#pts + 1] = {a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t}
											end
										end
										if #pts >= 2 then quad(c, ax, sg, u, v, pts[1], pts[2], di) end
									end
								end
							end
						end
					end
				end
			end
			vi = vi + 1
		end
	end end
	if #faces == 0 then return nil, 0, qcells end
	return table.concat(verts, "\n") .. "\nvt 0.5 0.5\n" .. table.concat(faces, "\n") .. "\n", #faces, qcells
end

local function remove_block(key)
	local b = blocks[key]
	if b and b.obj then
		local le = b.obj:get_luaentity()
		if le then le.rm_key = nil end
		b.obj:remove()
	end
	if b and b.q then for _, e in pairs(b.q) do e.obj:remove() end end
	blocks[key] = nil
end

-- 網格送達某位玩家：掛上（或更新）實體。每收到一位就再設一次，讓後收到的人也重新載入模型
local function show(b, key, name)
	if blocks[key] ~= b or b.pending ~= name then return end
	local pos = {x = b.bx * 16, y = b.by * 16, z = b.bz * 16}
	if not (b.obj and b.obj:get_pos()) then
		b.obj = core.add_entity(pos, ENT)
		if not b.obj then return end
		b.obj:get_luaentity().rm_key = key
	end
	b.obj:set_properties({mesh = name, is_visible = true})
	if DEBUG and b.dirty_at then
		core.log("action", ("[rockmech] 節理網格 %s：改變 → 送達 %.0f ms"):format(key,
			(core.get_us_time() - b.dirty_at) / 1000))
	end
	b.dirty_at = nil
end

local push_to             -- 下面定義
local function rebuild(bx, by, bz)
	local key = bkey(bx, by, bz)
	local b = blocks[key] or {}
	blocks[key] = b
	b.dirty = false
	b.bx, b.by, b.bz = bx, by, bz
	b.built = core.get_us_time()
	local obj_text, n, qcells = build_mesh(bx, by, bz)
	if QE then api.q_apply(b, key, qcells or {}) end
	if not MESH then return end
	if not obj_text then
		if b.obj then b.obj:remove(); b.obj = nil end
		b.path, b.pending = nil, nil
		return
	end
	-- 玩家都用 GeoRocker 引擎（等級 2）：網格壓縮後直接放進實體的 mesh 屬性（"grobj:" 開頭，引擎的 Client::getMesh 認得），
	-- 不寫檔、不用動態媒體，後來才進入範圍的玩家跟著實體一起收到
	if rockmech.all_engine(2) then
		local data = "grobj:" .. core.encode_base64(core.compress(obj_text, "deflate", 9))
		if #data <= INLINE_MAX then
			b.path, b.pending, b.sent = nil, nil, nil
			if not (b.obj and b.obj:get_pos()) then
				b.obj = core.add_entity({x = bx * 16, y = by * 16, z = bz * 16}, ENT)
				if not b.obj then return end
				b.obj:get_luaentity().rm_key = key
			end
			b.obj:set_properties({mesh = data, is_visible = true})
			if DEBUG and b.dirty_at then
				core.log("action", ("[rockmech] 節理網格 %s：改變 → 送出 %.0f ms（內嵌 %d 位元組）"):format(key,
					(core.get_us_time() - b.dirty_at) / 1000, #data))
			end
			b.dirty_at = nil
			return
		end
	end
	serial = serial + 1
	local name = ("rockmech_jm_%s_%d.obj"):format(key:gsub("-", "m"):gsub(",", "_"), serial)
	b.pending = name
	-- 只送給指定的玩家（to_player、非 ephemeral）：不會列進新玩家登入時要下載的清單。不帶 to_player 的話伺服器會一直記著，
	-- 新登入的人要全部下載，挖一整天累積超過 65535 個，新玩家讀取時用戶端直接當掉（Unsupported number of file requests）。
	-- 也不用 ephemeral：那要先把檔案複製到系統暫存資料夾，有的電腦會失敗（failed creating a copy of media file）。
	-- 非 ephemeral 的檔案伺服器執行期間不能刪，下次啟動時清掉。之後才走到這附近、或剛登入的人，由下面的 globalstep 補送
	local path = media_dir .. DIR_DELIM .. name
	local fh = io.open(path, "wb")
	if not fh then core.log("warning", "[rockmech] 節理網格無法寫入 " .. path); return end
	fh:write(obj_text)
	fh:close()
	b.path = path
	b.sent = {}
	for _, pl in ipairs(core.get_connected_players()) do push_to(b, key, pl:get_player_name()) end
end

api.rebuild = rebuild      -- 測試用

-- 送一位玩家（同一個檔案可以重複送給不同人）。送達就掛上網格
push_to = function(b, key, pname)
	if not (b.path and b.pending) or (b.sent and b.sent[pname]) then return true end
	local name = b.pending
	local ok = core.dynamic_add_media({filepath = b.path, filename = name, to_player = pname}, function()
		show(b, key, name)
	end)
	b.sent = b.sent or {}
	b.sent[pname] = true            -- 失敗也不重試（避免每 0.5 s 洗 log），下次重建再送
	if not ok then core.log("warning", "[rockmech] 節理網格無法加入媒體 " .. name) end
	return ok
end

-- 標記某位置所在的區塊（以及位在區塊邊界時的相鄰區塊）需要重建
function api.dirty(pos)
	local p = vector.round(pos)
	for dx = -1, 1 do for dy = -1, 1 do for dz = -1, 1 do
		local q = {x = p.x + dx, y = p.y + dy, z = p.z + dz}
		local b = blocks[bkey(math.floor(q.x / 16), math.floor(q.y / 16), math.floor(q.z / 16))]
		if b then
			b.dirty = true
			if DEBUG and not b.dirty_at then b.dirty_at = core.get_us_time() end
		end
	end end end
end
function api.dirty_box(a, b)
	for x = math.floor(a.x / 16) - 1, math.floor(b.x / 16) + 1 do
		for y = math.floor(a.y / 16) - 1, math.floor(b.y / 16) + 1 do
			for z = math.floor(a.z / 16) - 1, math.floor(b.z / 16) + 1 do
				local bl = blocks[bkey(x, y, z)]
				if bl then bl.dirty = true end
			end
		end
	end
end

-- 單格改變（挖掘、放置、物理移除／換成碎石）→ 標記
for _, fname in ipairs({"set_node", "swap_node", "remove_node", "add_node"}) do
	local orig = core[fname]
	core[fname] = function(pos, ...)
		local r = orig(pos, ...)
		if pos then api.dirty(pos) end
		return r
	end
end

-- 地形改變的區塊：每 0.05 s 優先重建（舊網格在新網格送達前仍會顯示，所以要快）
local dirty_timer = 0
core.register_globalstep(function(dtime)
	dirty_timer = dirty_timer + dtime
	if dirty_timer < 0.05 then return end
	dirty_timer = 0
	local now = core.get_us_time()
	local n = 0
	for _, b in pairs(blocks) do
		if b.dirty and b.bx and (now - (b.built or 0)) / 1e6 >= MIN_GAP then
			rebuild(b.bx, b.by, b.bz)
			n = n + 1
			if n >= DIRTY_STEP then break end
		end
	end
end)

-- 玩家附近的區塊：缺的建、遠的刪（每 0.5 s 最多 PER_STEP 個，由近到遠）
local timer = 0
core.register_globalstep(function(dtime)
	timer = timer + dtime
	if timer < 0.5 then return end
	timer = 0
	local want = {}
	local todo = {}
	local pushes = 0
	local R = rockmech.all_engine(2) and ERANGE or RANGE
	local VR = math.max(1, math.min(3, R - 1))
	for _, player in ipairs(core.get_connected_players()) do
		local pname = player:get_player_name()
		local pp = player:get_pos()
		local pb = {x = math.floor(pp.x / 16), y = math.floor(pp.y / 16), z = math.floor(pp.z / 16)}
		for bx = pb.x - R, pb.x + R do
			for by = pb.y - VR, pb.y + VR do
				for bz = pb.z - R, pb.z + R do
					local key = bkey(bx, by, bz)
					if not want[key] then
						want[key] = true
						local b = blocks[key]
						if not b then
							local d = (bx - pb.x) ^ 2 + (by - pb.y) ^ 2 + (bz - pb.z) ^ 2
							todo[#todo + 1] = {bx, by, bz, d}
						end
					end
					local b = blocks[key]
					if b and b.path and pushes < PUSH_STEP and not (b.sent and b.sent[pname]) then
						push_to(b, key, pname)
						pushes = pushes + 1
					end
				end
			end
		end
	end
	for key in pairs(blocks) do
		if not want[key] then remove_block(key) end
	end
	table.sort(todo, function(a, b) return a[4] < b[4] end)
	for i = 1, math.min(PER_STEP, #todo) do
		local t = todo[i]
		rebuild(t[1], t[2], t[3])
	end
end)

core.register_on_leaveplayer(function(player)
	if #core.get_connected_players() <= 1 then
		for key in pairs(blocks) do remove_block(key) end
		return
	end
	-- 離線後用戶端的暫時媒體就沒了，重新登入要再補推
	local pname = player:get_player_name()
	for _, b in pairs(blocks) do if b.sent then b.sent[pname] = nil end end
end)

api.build_mesh = build_mesh

---------------------------------------------------------------------------
-- 量化跡線（rockmech_jointtex_style = q5e）：不做動態網格，每一格露出、有跡線的岩石放一個實體（略大一點的立方體，
-- 靜態模型 models/rockmech_jointq_cube.obj，六面各一個材質），每一面的貼圖是線段小圖疊起來（a.png^b.png…）。
-- 量化：面的每條邊切 D = q_div 段，面上一圈 4D 個點（角 + 等分點）；跡線的兩端各自吸到最近的邊上的點。
-- 端點落在兩格（或兩面）共用的邊上時，兩邊算出來是同一點，所以跡線一定接得起來。DFN 圓盤的跡線在面內結束的話，
-- 那一端吸到最近的邊。節理組數不限（同一面幾條線就疊幾張），線段小圖只有 C(4D, 2) 張，啟動時產生一次
---------------------------------------------------------------------------
if QE then
	local D = jt.q_div
	local N = 4 * D
	-- 貼圖解析度：D 的倍數 + 1，等分點都落在整數像素上。16 像素的話中點在 7.5，
	-- 兩個面從邊的不同端數過來會一個捨成 7、一個 8，在交界差一個像素
	local R = D * math.ceil(16 / D) + 1
	-- 第 k 個點（0..N−1）的面內座標：邊 0：v = −½，u 由 −½ 到 ½；邊 1：u = ½；邊 2：v = ½，u 由 ½ 到 −½；邊 3：u = −½
	local function point(k)
		local e, i = math.floor(k / D), k % D
		local t = i / D
		if e == 0 then return -0.5 + t, -0.5
		elseif e == 1 then return 0.5, -0.5 + t
		elseif e == 2 then return 0.5 - t, 0.5
		else return -0.5, 0.5 - t end
	end
	-- 面內一點吸到最近的邊上最近的等分點 → 序號
	local function snap(a)
		local u, v = math.max(-0.5, math.min(0.5, a[1])), math.max(-0.5, math.min(0.5, a[2]))
		local d = {v + 0.5, 0.5 - u, 0.5 - v, u + 0.5}
		local e = 1
		for i = 2, 4 do if d[i] < d[e] then e = i end end
		local t = ({u + 0.5, v + 0.5, 0.5 - u, 0.5 - v})[e]
		return ((e - 1) * D + math.floor(t * D + 0.5)) % N
	end
	-- 點在哪幾條邊上（角在兩條）
	local function edges_of(k)
		local e, i = math.floor(k / D), k % D
		if i == 0 then return {e, (e + 3) % 4} end
		return {e}
	end
	local function same_edge(i, j)
		for _, a in ipairs(edges_of(i)) do for _, b in ipairs(edges_of(j)) do if a == b then return true end end end
		return false
	end
	local function seg_name(i, j) return ("rockmech_jq%d_%d_%d.png"):format(D, i, j) end
	-- 線段 → 名稱（貼圖檔名）；兩端吸到同一點、或整段貼在一條邊上就不畫
	function api.q_segment(a, b)
		local i, j = snap(a), snap(b)
		if i == j or same_edge(i, j) then return nil end
		if i > j then i, j = j, i end
		return seg_name(i, j)
	end

	-- 線段小圖：透明底、Bresenham 一像素寬的線。像素 (px, py)：px 由左到右是 u，py 由上到下是 −v（模型的 vt = (u+½, v+½)）
	local lr = tonumber(jt.line_color:sub(2, 3), 16)
	local lg = tonumber(jt.line_color:sub(4, 5), 16)
	local lb = tonumber(jt.line_color:sub(6, 7), 16)
	local dir = core.get_worldpath() .. DIR_DELIM .. "rockmech_jointq"
	core.mkdir(dir)
	local function px_of(k)
		local u, v = point(k)
		return math.floor((u + 0.5) * (R - 1) + 0.5), math.floor((0.5 - v) * (R - 1) + 0.5)      -- 都是整數
	end
	local n_png = 0
	for i = 0, N - 1 do
		for j = i + 1, N - 1 do
			if not same_edge(i, j) then
				local on = {}
				local x0, y0 = px_of(i)
				local x1, y1 = px_of(j)
				local dx, dy = math.abs(x1 - x0), -math.abs(y1 - y0)
				local sx, sy = x0 < x1 and 1 or -1, y0 < y1 and 1 or -1
				local err = dx + dy
				while true do
					on[y0 * R + x0] = true
					if x0 == x1 and y0 == y1 then break end
					local e2 = 2 * err
					if e2 >= dy then err = err + dy; x0 = x0 + sx end
					if e2 <= dx then err = err + dx; y0 = y0 + sy end
				end
				local px = {}
				for k = 0, R * R - 1 do
					px[k + 1] = on[k] and string.char(lr, lg, lb, jt.line_alpha) or "\0\0\0\0"
				end
				local name = seg_name(i, j)
				local path = dir .. DIR_DELIM .. name
				local fh = io.open(path, "wb")
				if fh then
					fh:write(core.encode_png(R, R, table.concat(px)))
					fh:close()
					core.dynamic_add_media({filepath = path})      -- 載入時不能給 callback
					n_png = n_png + 1
				end
			end
		end
	end
	core.log("action", ("[rockmech] 量化跡線：每邊 %d 點、%d 張線段貼圖"):format(D + 1, n_png))

	-- 爆破裂紋貼圖：D 0.0～1.0 每 0.1 一級（0 級 = 沒有裂紋，不畫），1～10 級各 3 種花樣，
	-- 透明底、跟節理跡線同色的細碎裂紋（短、彎、會分岔），級數越高越多條、越深。啟動時用固定的亂數種子畫一次
	local CRACK_VAR = 3
	function api.q_crack_level(dmg)
		local lv = math.min(10, math.floor(dmg * 10 + 0.5))
		return lv > 0 and lv or nil
	end
	function api.q_crack(lv, x, y, z, di)
		local h = (x * 73856093 + y * 19349663 + z * 83492791 + di * 2654435) % CRACK_VAR
		return ("rockmech_bdc%d_%d.png"):format(lv, h + 1)
	end
	local seed = 12345
	local function rnd(n)      -- 固定種子的 LCG：每次啟動畫出來一樣
		seed = (seed * 1103515245 + 12345) % 2147483648
		return math.floor(seed / 65536) % n         -- 用高位元（LCG 的低位元週期很短，會擠成一團）
	end
	local CR = 32               -- 裂紋貼圖解析度（比線段小圖細，裂紋才細碎）
	for lv = 1, 10 do
		for var = 1, CRACK_VAR do
			local on = {}
			for _ = 1, 1 + lv do                  -- 幾條裂紋：1 級 2 條 … 10 級 11 條
				local px, py = rnd(CR), rnd(CR)
				local ang = rnd(360) * math.pi / 180
				for _ = 1, 3 + rnd(3 + math.ceil(lv / 2)) do    -- 一條幾小段，每段 2～3 像素，方向一直小轉彎
					local len = 2 + rnd(2)
					for _ = 1, len do
						px, py = px + math.cos(ang), py + math.sin(ang)
						local ix, iy = math.floor(px + 0.5), math.floor(py + 0.5)
						if ix >= 0 and ix < CR and iy >= 0 and iy < CR then on[iy * CR + ix] = true end
					end
					ang = ang + (rnd(81) - 40) * math.pi / 180
					if rnd(6) == 0 then                   -- 偶爾分岔：短短一小枝
						local bx, by, ba = px, py, ang + (rnd(2) == 0 and 1 or -1) * (0.6 + rnd(50) / 100)
						for _ = 1, 2 + rnd(3) do
							bx, by = bx + math.cos(ba), by + math.sin(ba)
							local ix, iy = math.floor(bx + 0.5), math.floor(by + 0.5)
							if ix >= 0 and ix < CR and iy >= 0 and iy < CR then on[iy * CR + ix] = true end
						end
					end
				end
			end
			local px = {}
			local a = string.char(lr, lg, lb, math.floor(jt.line_alpha * (0.4 + 0.06 * lv)))
			for k = 0, CR * CR - 1 do px[k + 1] = on[k] and a or "\0\0\0\0" end
			local name = ("rockmech_bdc%d_%d.png"):format(lv, var)
			local path = dir .. DIR_DELIM .. name
			local fh = io.open(path, "wb")
			if fh then
				fh:write(core.encode_png(CR, CR, table.concat(px)))
				fh:close()
				core.dynamic_add_media({filepath = path})
			end
		end
	end

	local QENT = "rockmech:jointq"
	local BLANK = "blank.png"
	core.register_entity(QENT, {
		initial_properties = {
			visual = "mesh", mesh = "rockmech_jointq_cube.obj",
			textures = {BLANK, BLANK, BLANK, BLANK, BLANK, BLANK},
			use_texture_alpha = true, backface_culling = false,
			physical = false, pointable = false, static_save = false,
			collisionbox = {0, 0, 0, 0, 0, 0}, selectionbox = {0, 0, 0, 0, 0, 0},
			shaded = false,
		},
		on_step = function(self)
			if not self.rm_key then self.object:remove() end
		end,
	})
	-- 一格的六面貼圖
	local function textures_of(cell)
		local t = {}
		for di = 1, 6 do
			local f = cell.f[di]
			if f then
				local list = {}
				for name in pairs(f) do list[#list + 1] = name end
				table.sort(list)
				t[di] = table.concat(list, "^")
			else
				t[di] = BLANK
			end
		end
		return t, table.concat(t, "|")
	end
	-- 區塊重建後：多的實體刪掉、少的補上、貼圖變了才換
	function api.q_apply(b, key, qcells)
		b.q = b.q or {}
		local keep = {}
		for k, cell in pairs(qcells) do
			local tex, sig = textures_of(cell)
			if sig ~= "blank.png|blank.png|blank.png|blank.png|blank.png|blank.png" then
				keep[k] = true
				local e = b.q[k]
				if not (e and e.obj:get_pos()) then
					local obj = core.add_entity({x = cell.x, y = cell.y, z = cell.z}, QENT)
					if obj then
						obj:get_luaentity().rm_key = key
						obj:set_properties({textures = tex})
						b.q[k] = {obj = obj, sig = sig}
					end
				elseif e.sig ~= sig then
					e.obj:set_properties({textures = tex})
					e.sig = sig
				end
			end
		end
		for k, e in pairs(b.q) do
			if not keep[k] then e.obj:remove(); b.q[k] = nil end
		end
	end
	-- 檢查用：目前的實體數
	function api.q_count()
		local n = 0
		for _, b in pairs(blocks) do if b.q then for _ in pairs(b.q) do n = n + 1 end end end
		return n
	end
end
