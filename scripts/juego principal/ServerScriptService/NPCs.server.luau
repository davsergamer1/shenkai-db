--[[
====================================================
NPCs.server.lua  (Script, ServerScriptService)
====================================================
Algo contra qué pelear:

  MUÑECOS DE ENTRENAMIENTO  aparecen en cada marca "SpawnMuneco" de
      Workspace.Entrenamiento. Aguantan mucho, recuperan vida si los dejas
      en paz, vuelven a su sitio si salen volando y reaparecen al morir.

  SAIBAMAN  aparecen en cada marca "SpawnEnemigo". Son neutrales hasta que
      un jugador les quita vida. Solo persiguen y golpean al último atacante.

  SOLDADOS ESPACIALES  aparecen en cada marca "SpawnSoldado" (la nave del desierto
      del este). Más rápidos, ráfagas de 5 y se teletransportan cuando los golpeas.

  NÚMEROS DE DAÑO  para todo lo que tenga Humanoid (NPC y jugadores).

Mueve, borra o duplica las marcas en Studio para cambiar dónde aparecen.
Las plantillas están en ServerStorage.Plantillas (Saibaman, EnemigoCiborg, EnemigoGolem, EnemigoSamurai, EnemigoAndroide).
]]

local Players             = game:GetService("Players")
local ServerStorage       = game:GetService("ServerStorage")
local ServerScriptService = game:GetService("ServerScriptService")

local Ragdoll = require(ServerScriptService:WaitForChild("Ragdoll"))
local Api = require(ServerScriptService:WaitForChild("AbilityApi"))
while not Api.ready do task.wait(0.1) end
local Skills = require(game:GetService("ReplicatedStorage"):WaitForChild("SkillsConfig"))

-- Los jugadores con cuerpo R15 físico también caen sueltos al ser derrotados
local function watchPlayer(plr)
	local function onChar(char)
		local hum = char:WaitForChild("Humanoid", 10)
		if hum then hum.Died:Once(function() Ragdoll.fall(char, false) end) end
	end
	plr.CharacterAdded:Connect(onChar)
	if plr.Character then task.spawn(onChar, plr.Character) end
end
for _, p in ipairs(Players:GetPlayers()) do watchPlayer(p) end
Players.PlayerAdded:Connect(watchPlayer)

local teleportFx = game:GetService("ReplicatedStorage"):WaitForChild("KamehamehaRemotes"):WaitForChild("TeleportFx")
local templates = ServerStorage:WaitForChild("Plantillas")
local area = workspace:WaitForChild("Entrenamiento")

local npcFolder = workspace:FindFirstChild("NPCs")
if not npcFolder then
	npcFolder = Instance.new("Folder")
	npcFolder.Name = "NPCs"
	npcFolder.Parent = workspace
end

-- ═════ Ajustes ═════
local DUMMY_HEALTH   = 300
local DUMMY_RESPAWN  = 4
local ENEMY_HEALTH   = 180
local ENEMY_RESPAWN  = 8
local ENEMY_SPEED    = 15
local AGGRO_RANGE    = 120  -- a esta distancia te ven
local FIRE_RANGE     = 150  -- alcance máximo de su Kamehameha
local LEASH_RANGE    = 220  -- no se alejan más que esto de su marca
local ENEMY_COLOR    = Color3.fromRGB(116, 158, 62)
-- Ki de los NPC (atributo "Ki" del modelo; se ve al fijarlos). Los enemigos lo gastan de verdad.
local NPC_KI         = 100
local KI_REGEN       = 7    -- por segundo
local KI_BLAST       = 4    -- por bolita
local KI_KAME        = 35

-- Tipos de enemigo (el rival de la arena es el samurái)
local Saibaman = require(ServerScriptService:WaitForChild("SaibamanNPC"))
local SAIBAMAN = {name = "Saibaman", model = "Saibaman", health = ENEMY_HEALTH, speed = ENEMY_SPEED, ki = Color3.fromRGB(120, 235, 120), xp = Skills.XP_KILL.saibaman}
local CIBORG = {name = "Caballero cíborg", model = "EnemigoCiborg", health = 260, speed = 20, ki = Color3.fromRGB(90, 150, 255), burst = 5, blink = 6, xp = 240}
local GOLEM = {name = "Gólem del páramo", model = "EnemigoGolem", health = 480, speed = 11, ki = Color3.fromRGB(255, 110, 50), burst = 4, xp = 300}
local SAMURAI = {name = "Samurái errante", model = "EnemigoSamurai", health = ENEMY_HEALTH, speed = 17, ki = Color3.fromRGB(255, 80, 80), burst = 3} -- rival de la arena

-- ═════ Números de daño ═════
local function watchDamage(model, hum)
	local last = hum.Health
	hum.HealthChanged:Connect(function(h)
		local lost = last - h
		last = h
		if lost >= 0.5 then
			local head = model:FindFirstChild("Head") or model:FindFirstChild("HumanoidRootPart")
			if head then Api.damageNumber(head.Position, lost) end
		end
	end)
end

local function onPlayer(plr)
	local function onChar(char)
		local hum = char:WaitForChild("Humanoid", 8)
		if hum then watchDamage(char, hum) end
	end
	plr.CharacterAdded:Connect(onChar)
	if plr.Character then task.spawn(onChar, plr.Character) end
end
for _, plr in ipairs(Players:GetPlayers()) do onPlayer(plr) end
Players.PlayerAdded:Connect(onPlayer)

-- ═════ Armadura de los enemigos ═════
-- pieza de la plantilla -> {parte del cuerpo, colocación}
local ARMOR = {
	{"Peto",   "UpperTorso",    CFrame.new(0, 0.02, 0)},
	{"Cinto",  "LowerTorso",    CFrame.new(0, -0.25, 0)},
	{"Brazal", "LeftLowerArm",  CFrame.new(0, 0, 0)},
	{"Brazal", "RightLowerArm", CFrame.new(0, 0, 0)},
	{"Bota",   "LeftFoot",      CFrame.new(0, 0.56, 0.02), "LeftLowerLeg"}, -- se coloca por el pie, pero va unida a la pantorrilla
	{"Bota",   "RightFoot",     CFrame.new(0, 0.56, 0.02), "RightLowerLeg"},
}
local function dressEnemy(m, kind)
	local set = templates:FindFirstChild(kind.armor)
	if not set then return end
	-- extremidades algo más oscuras que el torso, para que el cuerpo no sea una mancha lisa
	for _, n in ipairs({"LeftUpperArm", "RightUpperArm"}) do
		local p = m:FindFirstChild(n)
		if p then p.Color = kind.limbs end
	end
	-- bajo la armadura lleva cuero: lo que asoma entre las piezas parece ropa
	for _, n in ipairs({"UpperTorso", "LowerTorso", "LeftUpperLeg", "RightUpperLeg"}) do
		local p = m:FindFirstChild(n)
		if p then p.Color = kind.cloth end
	end
	if kind.gloves then
		for _, n in ipairs({"LeftHand", "RightHand", "LeftLowerArm", "RightLowerArm"}) do
			local p = m:FindFirstChild(n)
			if p then p.Color = kind.gloves end
		end
	end
	for _, a in ipairs(ARMOR) do
		local src, body = set:FindFirstChild(a[1]), m:FindFirstChild(a[2])
		if src and body then
			local p = src:Clone()
			p.CFrame = body.CFrame * a[3] * CFrame.Angles(0, math.rad(src:GetAttribute("Yaw") or 0), 0)
			local w = Instance.new("WeldConstraint")
			local holder = a[4] and m:FindFirstChild(a[4]) or body
			w.Part0, w.Part1 = holder, p
			w.Parent = p
			p.Parent = m
			if a[1] == "Bota" then body.Transparency, holder.Transparency = 1, 1 end -- la bota las tapa enteras
		end
	end
end

-- ═════ Crear un NPC desde una plantilla ═════
local function build(templateName, name, health, pos, kind)
	local tint = kind and kind.tint
	local t = templates:FindFirstChild(templateName)
	if not t then return nil end
	local m = t:Clone()
	m.Name = name
	if kind == SAIBAMAN then Saibaman.prepare(m) end
	for _, d in ipairs(m:GetDescendants()) do
		if d:IsA("LuaSourceContainer") then d:Destroy() end -- el Animate de jugador no corre en un NPC
	end
	local hum = m:FindFirstChildOfClass("Humanoid")
	local root = m:FindFirstChild("HumanoidRootPart")
	if not hum or not root then m:Destroy() return nil end
	if tint then
		for _, d in ipairs(m:GetChildren()) do
			if d:IsA("Shirt") or d:IsA("Pants") or d:IsA("BodyColors") or d:IsA("Accessory") or d:IsA("ShirtGraphic") then d:Destroy() end
		end
		for _, d in ipairs(m:GetDescendants()) do
			if d:IsA("BasePart") then d.Color = tint end
		end
	end
	for _, d in ipairs(m:GetDescendants()) do
		if d:IsA("BasePart") then d.Anchored = false end
	end
	-- cabeza de criatura para los enemigos (tapa la cabeza lisa de la plantilla)
	local headTemplate = kind and kind.head and templates:FindFirstChild(kind.head)
	local head = m:FindFirstChild("Head")
	if headTemplate and head then
		local mask = headTemplate:Clone()
		mask.Name = "CabezaSaibaman" -- los retratos buscan este nombre
		mask.CFrame = head.CFrame * kind.headAt
		local w = Instance.new("WeldConstraint")
		w.Part0, w.Part1 = head, mask
		w.Parent = mask
		mask.Parent = m
		head.Transparency = 1
		for _, d in ipairs(head:GetChildren()) do
			if d:IsA("Decal") then d:Destroy() end
		end
	end
	if kind then if kind.armor then dressEnemy(m, kind) end m:SetAttribute("KiColor", kind.ki) end
	hum.DisplayName = name
	hum.BreakJointsOnDeath = false
	hum.Died:Once(function() Ragdoll.fall(m, true) end)
	hum.MaxHealth = health
	hum.Health = health
	m:SetAttribute("Ki", NPC_KI)
	local height = kind == SAIBAMAN and hum.HipHeight + root.Size.Y / 2 or 4
	local start = pos + Vector3.yAxis * height
	local forward = Vector3.new(-pos.X, 0, -pos.Z)
	m:PivotTo(CFrame.lookAt(start, start + (forward.Magnitude > 0.01 and forward.Unit or -Vector3.zAxis)))
	m.Parent = npcFolder
	pcall(function() root:SetNetworkOwner(nil) end) -- el servidor manda: así el empuje de las explosiones funciona
	m:SetAttribute("XpKill", (templateName == "EnemigoAndroide") and Skills.XP_KILL.muneco or kind and kind.xp or Skills.XP_KILL.saibaman) -- lo reparte KamehamehaServer al morir
	watchDamage(m, hum)
	return m, hum, root
end

-- ═════ Muñecos de entrenamiento ═════
local function spawnDummy(pad)
	local home = pad.Position
	local m, hum, root = build("EnemigoAndroide", "Androide de entrenamiento", DUMMY_HEALTH, home)
	if not m then return end
	do -- postura de reposo, para que no esté tieso
		local a = Instance.new("Animation")
		a.AnimationId = "rbxassetid://507766666"
		local ok, track = pcall(function() return (hum:FindFirstChildOfClass("Animator") or Instance.new("Animator", hum)):LoadAnimation(a) end)
		if ok and track then track.Looped = true track:Play() end
	end
	local lastHit = os.clock()
	local lastHealth = hum.Health
	hum.HealthChanged:Connect(function(h)
		if h < lastHealth then lastHit = os.clock() end
		lastHealth = h
	end)
	hum.Died:Once(function()
		task.wait(DUMMY_RESPAWN)
		m:Destroy()
		if pad.Parent then spawnDummy(pad) end
	end)
	task.spawn(function()
		while m.Parent and hum.Health > 0 do
			task.wait(1)
			if os.clock() - lastHit > 6 then
				if hum.Health < hum.MaxHealth then hum.Health = math.min(hum.MaxHealth, hum.Health + 40) end
				-- si una explosión lo mandó lejos (o lo tumbó), vuelve a su marca
				if (root.Position - home).Magnitude > 25 or root.Position.Y < -50 then
					root.AssemblyLinearVelocity = Vector3.zero
					m:PivotTo(CFrame.lookAt(home + Vector3.new(0, 4, 0), Vector3.new(0, home.Y + 4, 0)))
				end
			end
		end
	end)
end

-- ═════ Enemigos ═════
local chargingEnemies = {} -- [model] = {root, fireNow}

-- Un Kamehameha acaba de salir: si apunta a un enemigo que está cargando, este responde ya (-> choque)
Api.beamFired = function(char, origin, dir)
	for model, e in pairs(chargingEnemies) do
		if model ~= char and e.root.Parent then
			local sep = e.root.Position - origin
			local along = sep:Dot(dir)
			if along > 0 and (sep - dir * along).Magnitude < 14 then
				e.fireNow = true
			end
		end
	end
end

local function nearestPlayer(pos, range)
	local best, bestDist
	for _, plr in ipairs(Players:GetPlayers()) do
		local char = plr.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		local root = char and char:FindFirstChild("HumanoidRootPart")
		if hum and root and hum.Health > 0 then
			local d = (root.Position - pos).Magnitude
			if d < range and (not bestDist or d < bestDist) then best, bestDist = root, d end
		end
	end
	return best, bestDist
end

local function playAnimations(hum)
	local animator = hum:FindFirstChildOfClass("Animator") or Instance.new("Animator", hum)
	local function load(id)
		local a = Instance.new("Animation")
		a.AnimationId = "rbxassetid://" .. id
		local ok, track = pcall(function() return animator:LoadAnimation(a) end)
		return ok and track or nil
	end
	local idle, run = load(507766666), load(507767714)
	if idle then idle.Looped = true idle:Play() end
	if run then run.Looped = true end
	hum.Running:Connect(function(speed)
		if not run then return end
		if speed > 1 then
			if not run.IsPlaying then run:Play(0.2) end
		elseif run.IsPlaying then
			run:Stop(0.2)
		end
	end)
end

local function spawnEnemy(pad, once, kind) -- once: rival de arena, no reaparece
	local home = pad.Position
	local m, hum, root = build(kind.model, kind.name, kind.health, home, kind)
	if not m then return end
	hum.WalkSpeed = kind.speed
	hum.AutoRotate = true
	if kind == SAIBAMAN then
		Saibaman.start(m, hum, root, home, LEASH_RANGE)
		return m, hum
	end
	playAnimations(hum)

	hum.Died:Once(function()
		chargingEnemies[m] = nil
		if once then
			task.wait(3)
			m:Destroy()
			return
		end
		task.wait(ENEMY_RESPAWN)
		m:Destroy()
		if pad.Parent then spawnEnemy(pad, false, kind) end
	end)

	local function face(targetPos)
		local p = root.Position
		local flat = Vector3.new(targetPos.X - p.X, 0, targetPos.Z - p.Z)
		if flat.Magnitude > 0.5 then root.CFrame = CFrame.lookAt(p, p + flat) end
	end

	-- Teletransporte de los soldados: al recibir un golpe aparecen a un lado del jugador
	-- (un rayo pega varias veces seguidas: espera a que acabe, si no se libraría de casi todo el daño)
	local blinkAt, nextBlink, lastHealth = nil, 0, hum.Health
	hum.HealthChanged:Connect(function(h)
		if h < lastHealth and not blinkAt then blinkAt = os.clock() + 1.2 end
		lastHealth = h
	end)
	local function blink(target)
		local from = root.Position
		local flat = (from - target.Position) * Vector3.new(1, 0, 1)
		flat = flat.Magnitude > 1 and flat.Unit or Vector3.zAxis
		local turn = CFrame.Angles(0, math.rad(math.random(70, 130)) * (math.random() < 0.5 and 1 or -1), 0)
		local to = target.Position + turn * flat * 38
		local params = RaycastParams.new()
		params.FilterDescendantsInstances = {npcFolder, target.Parent}
		local hit = workspace:Raycast(Vector3.new(to.X, from.Y + 25, to.Z), Vector3.new(0, -60, 0), params)
		if not hit or math.abs(hit.Position.Y + 3 - from.Y) > 12 or hit.Material == Enum.Material.Water then return end -- sin suelo a su altura no salta
		to = hit.Position + Vector3.new(0, 3.2, 0)
		m:PivotTo(CFrame.lookAt(to, Vector3.new(target.Position.X, to.Y, target.Position.Z)))
		root.AssemblyLinearVelocity = Vector3.zero
		teleportFx:FireAllClients(m, from, to, nil)
		return true
	end

	local function ki() return m:GetAttribute("Ki") or 0 end
	local function addKi(v) m:SetAttribute("Ki", math.clamp(ki() + v, 0, NPC_KI)) end
	task.spawn(function()
		while m.Parent and hum.Health > 0 do
			task.wait(0.5)
			if ki() < NPC_KI and not chargingEnemies[m] then addKi(KI_REGEN * 0.5) end
		end
	end)

	task.spawn(function()
		local busy = false
		local nextBlast = os.clock() + 2
		local nextKame = os.clock() + 6 + math.random() * 4
		while m.Parent and hum.Health > 0 do
			task.wait(0.2)
			if busy then continue end
			local pos = root.Position
			local target, dist = nearestPlayer(pos, AGGRO_RANGE)
			if not target or (pos - home).Magnitude > LEASH_RANGE then
				if (pos - home).Magnitude > 8 then hum:MoveTo(home) end
				continue
			end
			local tpos = target.Position
			local now = os.clock()

			if kind.blink and blinkAt and now >= blinkAt then
				blinkAt = nil
				if now >= nextBlink and dist < 100 then
					nextBlink = now + kind.blink
					if blink(target) then task.wait(0.25) continue end
				end
			end

			-- Kamehameha: se planta, carga mirando al jugador y dispara
			if now >= nextKame and ki() >= KI_KAME and dist > 30 and dist < 150 then
				busy = true
				hum:MoveTo(pos)
				hum.WalkSpeed = 0
				hum.AutoRotate = false
				local e = {root = root, fireNow = false}
				chargingEnemies[m] = e
				local aiming = true
				task.spawn(function() -- mientras carga, sigue al jugador con la mirada
					while aiming and m.Parent and hum.Health > 0 do
						local t = nearestPlayer(root.Position, AGGRO_RANGE * 1.5)
						if t then face(t.Position) end
						task.wait(0.1)
					end
				end)
				Api.kame(m, 3 + math.random() * 1.5, function()
					aiming = false
					chargingEnemies[m] = nil
					local t = nearestPlayer(root.Position, FIRE_RANGE) -- si ya te has ido lejos, cancela el disparo
					if not t then return nil end
					face(t.Position)
					addKi(-KI_KAME)
					return t.Position - (root.Position + Vector3.new(0, 0.6, 0))
				end, function() return e.fireNow end)
				aiming = false
				chargingEnemies[m] = nil
				if hum.Health > 0 then
					hum.WalkSpeed = kind.speed
					hum.AutoRotate = true
				end
				nextKame = os.clock() + 12 + math.random() * 6
				nextBlast = os.clock() + 1.5
				busy = false
				continue
			end

			-- Ráfaga de 3 bolitas, con algo de imprecisión
			if now >= nextBlast and ki() >= KI_BLAST * kind.burst and dist < 140 then
				nextBlast = now + 1.6 + math.random() * 1.4
				busy = true
				hum:MoveTo(root.Position)
				for _ = 1, kind.burst do
					if hum.Health <= 0 or not target.Parent then break end
					face(target.Position)
					local dir = (target.Position - (root.Position + Vector3.new(0, 0.8, 0))).Unit
					local spread = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * 0.12
					Api.kiBlast(m, dir + spread)
					addKi(-KI_BLAST)
					task.wait(kind.burst > 3 and 0.17 or 0.28)
				end
				busy = false
				continue
			end

			-- Movimiento: se acerca si estás lejos, retrocede si estás encima
			if dist > 65 then
				hum:MoveTo(tpos)
			elseif dist < 28 then
				hum:MoveTo(pos - (tpos - pos).Unit * 14)
			else
				local side = Vector3.new(-(tpos - pos).Z, 0, (tpos - pos).X).Unit * ((math.floor(now / 3) % 2 == 0) and 10 or -10)
				hum:MoveTo(pos + side)
			end
		end
	end)
	return m, hum
end

-- Rival para la arena: aparece en `pos`, pelea hasta morir y no reaparece. Devuelve modelo y Humanoid.
function Api.spawnEnemyAt(pos)
	return spawnEnemy({Position = pos, Parent = workspace}, true, SAMURAI)
end

-- ═════ Arranque ═════

-- Cada marca conserva un único ciclo, incluso si se agrega durante la partida.
local sites = {}
local function addSite(pad)
	if not pad:IsA("BasePart") or pad.Name ~= "SpawnEnemigo" or sites[pad] then return end
	local site = {}
	sites[pad] = site
	pad.Transparency = 1
	local mark = pad:FindFirstChild("Marca")
	if mark then
		for _, d in mark:GetChildren() do
			if d:IsA("Decal") then d.Transparency = 1 end
		end
	end
	local function spawn()
		if sites[pad] ~= site or pad.Parent ~= area then return end
		local m, hum = spawnEnemy(pad, false, SAIBAMAN)
		if not m then return end
		site.model = m
		hum.Died:Once(function()
			local delayTime = tonumber(pad:GetAttribute("RespawnSeconds")) or ENEMY_RESPAWN
			task.delay(0.65, function()
				if m.Parent then m:Destroy() end
			end)
			task.delay(math.max(1, delayTime), spawn)
		end)
	end
	task.defer(spawn)
end
area.ChildAdded:Connect(addSite)
area.ChildRemoved:Connect(function(pad)
	local site = sites[pad]
	if not site then return end
	sites[pad] = nil
	if site.model then site.model:Destroy() end
end)

for _, pad in ipairs(area:GetChildren()) do
	if pad:IsA("BasePart") then
		if pad.Name == "SpawnMuneco" then
			task.spawn(spawnDummy, pad)
		elseif pad.Name == "SpawnEnemigo" then
			addSite(pad)
		elseif pad.Name == "SpawnSoldado" then
			task.spawn(spawnEnemy, pad, false, CIBORG)
		elseif pad.Name == "SpawnGolem" then
			task.spawn(spawnEnemy, pad, false, GOLEM)
		end
	end
end

print("[NPCs] Muñecos de entrenamiento y enemigos listos")
