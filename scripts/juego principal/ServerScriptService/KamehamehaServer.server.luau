--[[
====================================================
Kamehameha / KamehamehaServer.server.lua  (Script)
====================================================
Servidor de combate. Todo lo que importa se decide aquí:

  KI          : cada jugador tiene ki (atributo "Ki" del Player). Las
                habilidades lo gastan; se recarga solo (lento) o
                manteniendo la tecla de cargar (rápido).
  Kamehameha  : RequestFire / ReleaseFire  -> StartCharge / FireBeam
  Genki Dama  : GenkiPress  / GenkiRelease -> GenkiCharge / GenkiThrow
  Ráfaga      : KiBlast                    -> KiBlastFx
  Teletransp. : Teleport                   -> TeleportFx
  Vuelo       : FlyToggle     (atributo "Flying" del personaje)
  Super Saiyan: Transform     (atributo "SSJ" del personaje)
  Choque      : dos Kamehameha enfrentados -> ClashStart / ClashUpdate / ClashEnd
                (los jugadores machacan con ClashMash)
  Mapa        : las explosiones rompen las piezas con la etiqueta
                "Destructible" (reaparecen) y dejan cráteres.

Además: límite de frecuencia en los remotes, cancelación de la carga si el
jugador se desplaza, y aviso a todos (CancelCharge) cuando una carga se corta.
Los NPC usan estas mismas habilidades a través de AbilityApi.
]]

local Players             = game:GetService("Players")
local ReplicatedStorage   = game:GetService("ReplicatedStorage")
local ServerScriptService = game:GetService("ServerScriptService")
local CollectionService   = game:GetService("CollectionService")
local TweenService        = game:GetService("TweenService")

local CFG = require(ReplicatedStorage:WaitForChild("KamehamehaConfig"))
local Api = require(ServerScriptService:WaitForChild("AbilityApi"))
local Skills = require(ReplicatedStorage:WaitForChild("SkillsConfig"))
local PlayerData = require(ServerScriptService:WaitForChild("PlayerData")) -- desbloqueos y equipo (guardado)

-- ═════ Remotes (se crean si no existen) ═════
local remotes = ReplicatedStorage:FindFirstChild("KamehamehaRemotes")
if not remotes then
	remotes = Instance.new("Folder")
	remotes.Name = "KamehamehaRemotes"
	remotes.Parent = ReplicatedStorage
end
local function getRemote(name)
	local r = remotes:FindFirstChild(name)
	if not r then
		r = Instance.new("RemoteEvent")
		r.Name = name
		r.Parent = remotes
	end
	return r
end
local requestFire     = getRemote("RequestFire")
local releaseFire     = getRemote("ReleaseFire")
local startCharge     = getRemote("StartCharge")
local fireBeam        = getRemote("FireBeam")
local genkiPress      = getRemote("GenkiPress")
local genkiRelease    = getRemote("GenkiRelease")
local genkiCharge     = getRemote("GenkiCharge")
local genkiThrow      = getRemote("GenkiThrow")
local denied          = getRemote("Denied")
local chargeCancelled = getRemote("CancelCharge") -- servidor -> todos: la carga de este personaje se canceló
local notice          = getRemote("Notice")       -- servidor -> jugador: aviso corto ("noki", ...)
local kiChargeEvt     = getRemote("KiCharge")     -- jugador -> servidor: (true/false) cargar ki
local kiBlastEvt      = getRemote("KiBlast")
local kiBlastFx       = getRemote("KiBlastFx")
local teleportEvt     = getRemote("Teleport")
local teleportFx      = getRemote("TeleportFx")
local flyToggle       = getRemote("FlyToggle")
local transformEvt    = getRemote("Transform")
local auraEvt         = getRemote("AuraVisible")   -- jugador -> servidor: (true = ocultar) el aura de la transformación
local clashStart      = getRemote("ClashStart")
local clashUpdate     = getRemote("ClashUpdate")
local clashEnd        = getRemote("ClashEnd")
local clashMash       = getRemote("ClashMash")     -- jugador -> servidor: (nil) machacar, ("surge") respuesta al ¡AHORA!
local spendStat       = getRemote("SpendStat")     -- jugador -> servidor: (estadística, puntos) o ("reset")
local damageNumber    = getRemote("DamageNumber")
local ffPress         = getRemote("FinalFlashPress")
local ffRelease       = getRemote("FinalFlashRelease")
local ffCharge        = getRemote("FinalFlashCharge")
local ffFire          = getRemote("FinalFlashFire")
local swordEvt        = getRemote("SpiritSword")
local swordFx         = getRemote("SpiritSwordFx")
local potentialEvt    = getRemote("Potential")
local setLoadoutEvt   = getRemote("SetLoadout")       -- jugador -> servidor: equipo deseado {[ranura] = id}
local skillDataEvt    = getRemote("SkillData")        -- servidor -> jugador: {unlocked, equipped}
local requestSkillData = getRemote("RequestSkillData") -- jugador -> servidor: pide sus datos al entrar
local controlsEvt     = getRemote("UpdateControls")   -- jugador -> servidor: (controles, preferencias) para guardar
local variantEvt      = getRemote("UseVariant")       -- jugador -> servidor: (idVariante, mirada) combo reconocido
local useSkillEvt     = getRemote("UseSkill")         -- jugador -> servidor: (id, mirada) técnica genérica (SkillsConfig kind)
local skillFx         = getRemote("SkillFx")          -- servidor -> todos: (personaje, id, origen, destino, extra)
local meleeEvt        = getRemote("Melee")            -- jugador -> servidor: (mirada) golpe básico
local lockEvt         = getRemote("LockTarget")       -- jugador -> servidor: (personaje o nil) a quién tiene fijado
local guardEvt        = getRemote("Guard")            -- jugador -> servidor: (true/false) guardia

-- modo de carga del servidor -> id de la habilidad en el catálogo
local MODE_SKILL = {kamehameha = "kamehameha", genkidama = "genkidama", finalflash = "final_flash"}

-- ═════ Estado por jugador ═════
local state = {} -- [player] = {charging, mode, startT, token, char, diedConn, kiCharging, cd = {...}, last = {...}}

local function getState(plr)
	local s = state[plr]
	if not s then
		s = {charging = false, mode = nil, startT = 0, token = 0, kiCharging = false, cd = {}, last = {}}
		state[plr] = s
	end
	return s
end

local function getCharacter(plr)
	local char = plr.Character
	if not char then return nil end
	local hum = char:FindFirstChildOfClass("Humanoid")
	local root = char:FindFirstChild("HumanoidRootPart")
	if not hum or hum.Health <= 0 or not root then return nil end
	return char, hum, root
end

local function isAlive(char)
	local hum = char and char.Parent and char:FindFirstChildOfClass("Humanoid")
	return hum ~= nil and hum.Health > 0
end

-- Anti-spam: true si este remote se llamó hace menos de minGap segundos (se ignora la llamada)
local function throttled(plr, key, minGap)
	local s = getState(plr)
	local now = os.clock()
	if now - (s.last[key] or 0) < minGap then return true end
	s.last[key] = now
	return false
end

-- ═════ KI ═════
local function getKi(plr) return plr:GetAttribute("Ki") or CFG.KI_MAX end
local Razas = require(game:GetService("ReplicatedStorage"):WaitForChild("RazasStats")) -- ventajas y desventajas de raza
local function kiMax(plr) return plr:GetAttribute("KiMax") or CFG.KI_MAX end
local function setKi(plr, v)
	if plr:GetAttribute("Dios") then v = kiMax(plr) end -- /dios: el ki no baja
	plr:SetAttribute("Ki", math.floor(math.clamp(v, 0, kiMax(plr)) * 10 + 0.5) / 10)
end
local function spendKi(plr, amount) -- false si no alcanza (los NPC no gastan)
	if not plr then return true end
	local ki = getKi(plr)
	if ki < amount then return false end
	setKi(plr, ki - amount)
	return true
end
local function setFlag(char, name, on) -- atributos del personaje que ven todos los clientes
	if char and char.Parent then char:SetAttribute(name, on and true or nil) end
end
local function dmgMult(char, melee) -- melee: cuenta la Fuerza; si no, el Poder de ki
	if not char then return 1 end
	local m = 1
	local owner = Players:GetPlayerFromCharacter(char)
	local stat = 1
	if owner then
		local st = PlayerData.statsTotal(owner)
		local rz = Razas.de(owner)
		stat = (melee and Skills.meleeMult(st) or Skills.kiPowerMult(st)) * (melee and rz.golpe or rz.poder)
		local h = char:FindFirstChildOfClass("Humanoid")
		if h and h.Health < h.MaxHealth * 0.35 then stat = stat * rz.zenkai end
	end
	if char:GetAttribute("SSJ") then
		m = Skills.formInfo(char:GetAttribute("Form") or "ssj", CFG).damage
	elseif char:GetAttribute("Kaioken") then
		m = CFG.KAIOKEN_DAMAGE_MULT or 1.35
	end
	if char:GetAttribute("Potential") then m = m * (CFG.POTENTIAL_DAMAGE_MULT or 1.2) end -- se suma a la transformación
	return m * stat
end

-- ═════ Progreso: experiencia por daño hecho y maestría por uso ═════
local pendingXp, dirtyData = {}, {}

-- Todo el daño a humanoides pasa por aquí: aplica el daño y apunta la experiencia del atacante
local interruptCharge = function() end -- se define más abajo (corta la carga de un jugador)

-- Aplica el daño, apunta quién lo hizo y, si un NPC cae, reparte su experiencia
local SaibamanNPC = require(ServerScriptService:WaitForChild("SaibamanNPC"))
local damageBy = setmetatable({}, {__mode = "k"}) -- [Humanoid] = {[jugador] = daño}
local function dealDamage(attackerChar, hum, amount)
	local before = hum.Health
	local vOwner = hum.Parent and Players:GetPlayerFromCharacter(hum.Parent)
	if vOwner then amount = amount * Razas.de(vOwner).defensa end
	hum:TakeDamage(amount)
	local dealt = before - math.max(hum.Health, 0) -- lo que de verdad quitó
	if dealt <= 0 then return end
	local plr = attackerChar and Players:GetPlayerFromCharacter(attackerChar)
	local by = damageBy[hum]
	if plr and attackerChar ~= hum.Parent then
		if not by then by = {} damageBy[hum] = by end
		by[plr] = (by[plr] or 0) + dealt
		SaibamanNPC.onDamage(hum, attackerChar)
		pendingXp[plr] = (pendingXp[plr] or 0) + dealt * Skills.XP_PER_DAMAGE
	end
	local reward = hum.Parent and hum.Parent:GetAttribute("XpKill")
	if hum.Health <= 0 and before > 0 and reward and by then
		damageBy[hum] = nil
		local total = 0
		for _, d in pairs(by) do total = total + d end
		for p, d in pairs(by) do
			if p.Parent then
				local xp = math.max(1, math.floor(reward * d / total + 0.5))
				pendingXp[p] = (pendingXp[p] or 0) + xp
				notice:FireClient(p, "kill", hum.DisplayName, xp)
			end
		end
	end
end

local function hurt(attackerChar, hum, amount)
	-- Contraataque: si la víctima está en su ventana, anula el golpe y lo devuelve
	local victim = hum.Parent
	if victim and victim:GetAttribute("Countering") and attackerChar and attackerChar ~= victim then
		victim:SetAttribute("Countering", nil)
		local c = Skills.skills.counter
		local aHum = attackerChar:FindFirstChildOfClass("Humanoid")
		if aHum and aHum.Health > 0 then
			dealDamage(victim, aHum, c.damage)
			aHum.PlatformStand = true
			task.delay(c.stun, function() if aHum.Parent then aHum.PlatformStand = false end end)
			interruptCharge(attackerChar)
			local vp, ap = victim:GetPivot().Position, attackerChar:GetPivot().Position
			skillFx:FireAllClients(victim, "counter_hit", vp, ap)
		end
		return
	end
	if victim and victim:GetAttribute("Guarding") then
		local vPlr = Players:GetPlayerFromCharacter(victim)
		local vs = vPlr and getState(vPlr)
		local vp = victim:GetPivot().Position
		local ap = attackerChar and attackerChar:GetPivot().Position or (vp + victim:GetPivot().LookVector * 4)
		-- bloqueo perfecto: te cubriste justo antes del golpe
		local perfect = vs and vs.guardPerfect and attackerChar and attackerChar ~= victim and os.clock() - (vs.guardT or 0) <= Skills.guard.perfect
		if vs and os.clock() - (vs.guardFx or 0) > 0.12 then
			vs.guardFx = os.clock()
			skillFx:FireAllClients(victim, perfect and "guard_perfect" or "guard_hit", vp, ap)
		end
		if perfect then
			local aHum = attackerChar:FindFirstChildOfClass("Humanoid")
			-- solo si pegó de cerca: a quien dispara de lejos no lo aturde
			if aHum and aHum.Health > 0 and (ap - vp).Magnitude < 14 and not attackerChar:GetAttribute("Flying") then
				aHum.PlatformStand = true
				task.delay(Skills.guard.perfectStun, function()
					if aHum.Parent and not attackerChar:GetAttribute("Flying") then aHum.PlatformStand = false end
				end)
				interruptCharge(attackerChar)
			end
			return
		end
		amount = amount * Skills.guard.damageTaken
	end
	dealDamage(attackerChar, hum, amount)
end

local function useSkill(plr, id, points)
	if not plr then return end
	if PlayerData.addMastery(plr, id, points or 1) then
		notice:FireClient(plr, "mastery", id, PlayerData.masteryLevel(plr, id))
	end
	dirtyData[plr] = dirtyData[plr] or "progress"
end

-- multiplicadores de maestría (los NPC no tienen): coste de ki y enfriamiento
local function km(plr, id) return plr and Skills.kiMult(PlayerData.masteryLevel(plr, id)) or 1 end
local function cm(plr, id) return plr and Skills.cooldownMult(PlayerData.masteryLevel(plr, id)) or 1 end

-- Envía los datos al cliente. full = false: solo progreso (no pisa un cambio de equipo en curso)
local function sendData(plr, full)
	local p = PlayerData.payload(plr)
	-- con los gráficos al máximo también llega lo que se ve a lo lejos, no solo lo cercano
	if full then pcall(function() plr.FrustumStreaming = p.prefs.graficos == "maximo" and Enum.FrustumStreamingMode.Automatic or Enum.FrustumStreamingMode.Default end) end
	if not full then p.equipped, p.controls, p.prefs = nil, nil, nil end
	skillDataEvt:FireClient(plr, p)
end

-- Vida y ki máximos según las estadísticas. fill: recién aparecido, todo lleno.
local function applyStats(plr, fill)
	local st = PlayerData.statsTotal(plr)
	plr:SetAttribute("KiMax", math.floor(Skills.maxKi(st, CFG.KI_MAX) * Razas.de(plr).ki + 0.5))
	setKi(plr, fill and kiMax(plr) or getKi(plr))
	local hum = plr.Character and plr.Character:FindFirstChildOfClass("Humanoid")
	if hum and hum.Health > 0 then
		local old, new = hum.MaxHealth, math.floor(Skills.maxHealth(st) * Razas.de(plr).vida + 0.5)
		hum.MaxHealth = new
		hum.Health = fill and new or math.clamp(hum.Health + math.max(new - old, 0), 1, new)
	end
end

spendStat.OnServerEvent:Connect(function(plr, id, n)
	if throttled(plr, "stat", 0.05) or type(id) ~= "string" then return end
	if id == "reset" then
		PlayerData.resetStats(plr)
	elseif PlayerData.addStat(plr, id, tonumber(n) or 1) <= 0 then
		return
	end
	applyStats(plr)
	sendData(plr, false)
end)

-- PersonajeServer avisa por aquí cuando cambia de ranura o se borra el progreso
local recargar = Instance.new("BindableEvent")
recargar.Name = "RecargarDatos"
recargar.Event:Connect(function(plr)
	if not (plr and plr.Parent) then return end
	pendingXp[plr], dirtyData[plr] = nil, nil
	applyStats(plr, true)
	sendData(plr, true)
end)
recargar.Parent = game:GetService("ServerScriptService")

-- Otros scripts del servidor dan experiencia por aquí (p. ej. el deseo del dragón)
local grantXp = Instance.new("BindableEvent")
grantXp.Name = "DarExperiencia"
grantXp.Event:Connect(function(plr, amount)
	if plr and plr.Parent and tonumber(amount) and amount > 0 then pendingXp[plr] = (pendingXp[plr] or 0) + amount end
end)
grantXp.Parent = game:GetService("ServerScriptService")

-- AdminComandos pide por aquí lo que toca al progreso y al ki (él ya comprobó el permiso)
local admin = Instance.new("BindableFunction")
admin.Name = "AccionAdmin"
admin.OnInvoke = function(plr, accion, valor)
	if not (plr and plr.Parent) then return false end
	if accion == "curar" then
		local _, hum = getCharacter(plr)
		if not hum then return false end
		hum.Health = hum.MaxHealth
		setKi(plr, kiMax(plr))
		return true
	elseif accion == "ki" then
		setKi(plr, kiMax(plr))
		return true
	elseif accion == "nivel" then
		return PlayerData.level(plr)
	elseif accion == "xp" or accion == "ponernivel" then
		if not PlayerData.waitLoaded(plr) then return false end
		local cur = PlayerData.payload(plr).xp
		local diff = accion == "xp" and valor or Skills.xpForLevel(valor) - cur
		if diff > 0 then
			local up, new = PlayerData.addXp(plr, diff)
			if up then
				notice:FireClient(plr, "levelup", PlayerData.level(plr), new, Skills.pointsFree(PlayerData.stats(plr), PlayerData.level(plr)))
				local forma = PlayerData.despertarForma(plr, new)
				if forma then notice:FireClient(plr, "despertar", forma) end
			end
		elseif diff < 0 then
			PlayerData.devSetXp(plr, cur + diff)
		end
		applyStats(plr)
		sendData(plr, true)
		return true, PlayerData.level(plr)
	elseif accion == "desbloquear" then
		if not PlayerData.waitLoaded(plr) then return false end
		for id in pairs(Skills.skills) do
			if valor == "todo" or valor == id then PlayerData.unlock(plr, id) end
		end
		sendData(plr, true)
		return true
	end
	return false
end
admin.Parent = game:GetService("ServerScriptService")

task.spawn(function()
	while true do
		task.wait(1)
		for plr, xp in pairs(pendingXp) do
			pendingXp[plr] = nil
			xp = xp * Razas.de(plr).xp
			if plr.Parent then
				local up, new = PlayerData.addXp(plr, xp)
				dirtyData[plr] = dirtyData[plr] or "progress"
				if up then
					applyStats(plr) -- cada pocos niveles suben todas las estadísticas
					dirtyData[plr] = "full" -- al subir de nivel puede cambiar el equipo (auto-equipar)
					notice:FireClient(plr, "levelup", PlayerData.level(plr), new, Skills.pointsFree(PlayerData.stats(plr), PlayerData.level(plr)))
					-- transformación nueva: su cliente lanza la escena en cuanto esté libre (si no llega a verla, sale la primera vez que la use)
					local forma = PlayerData.despertarForma(plr, new)
					if forma then notice:FireClient(plr, "despertar", forma) end
				end
			end
		end
		for plr, kind in pairs(dirtyData) do
			dirtyData[plr] = nil
			if plr.Parent then sendData(plr, kind == "full") end
		end
	end
end)

-- ═════ Pruebas (SOLO en Studio): plr:SetAttribute("Dev", comando) desde la barra de comandos ═════
--   "xp 500"            da experiencia
--   "mastery kiblast 6" da puntos de maestría a una técnica
--   "dump"              escribe los datos reales del jugador (JSON) en el atributo "DevOut"
--   "hit 20"            te hace 20 de daño (para probar la guardia y la barrera)
--   "reset"             borra tu progreso, equipo y controles guardados
--   "setxp 6040"        fija la experiencia total
--   "olvidar"           vuelve a mostrar la escena de cada transformación
--   "roundtrip"         guarda y vuelve a cargar en memoria (mismo código que DataStore) y compara
local function hookDev(plr)
	if not game:GetService("RunService"):IsStudio() then return end
	plr:GetAttributeChangedSignal("Dev"):Connect(function()
		local cmd = plr:GetAttribute("Dev")
		if type(cmd) ~= "string" or cmd == "" then return end
		local a, b, c = cmd:match("^(%S+)%s*(%S*)%s*(%S*)")
		if a == "xp" then
			pendingXp[plr] = (pendingXp[plr] or 0) + (tonumber(b) or 0)
		elseif a == "mastery" and Skills.skills[b] then
			useSkill(plr, b, (tonumber(c) or 1) / (Skills.skills[b].masteryGain or 1))
		elseif a == "setxp" then
			PlayerData.devSetXp(plr, tonumber(b) or 0)
			applyStats(plr)
			sendData(plr, false)
		elseif a == "olvidar" then
			PlayerData.devForgetForms(plr)
		elseif a == "despertar" and Skills.isTransformation(b) then -- como si la acabara de desbloquear
			local forma = PlayerData.despertarForma(plr, {b})
			dirtyData[plr] = "full"
			if forma then notice:FireClient(plr, "despertar", forma) end
		elseif a == "roundtrip" then
			local ok, size, where = PlayerData.roundTrip(plr)
			plr:SetAttribute("DevOut", (ok and "IGUAL" or ("DISTINTO en " .. tostring(where))) .. " · " .. size .. " bytes")
		elseif a == "hitfrom" then -- daño que viene de un atacante (para probar el contraataque): usa el NPC más cercano
			local hum = plr.Character and plr.Character:FindFirstChildOfClass("Humanoid")
			local near, best
			for _, h in ipairs(workspace:GetDescendants()) do
				if h:IsA("Humanoid") and h.Parent ~= plr.Character and h.Parent:FindFirstChild("HumanoidRootPart") then
					local d = (h.Parent.HumanoidRootPart.Position - plr.Character:GetPivot().Position).Magnitude
					if not best or d < best then near, best = h.Parent, d end
				end
			end
			if hum and near then hurt(near, hum, tonumber(b) or 10) end
		elseif a == "hitoncounter" then -- espera (10 s) a que abras la ventana de contraataque y te golpea desde el NPC más cercano
			local char = plr.Character
			local hum = char and char:FindFirstChildOfClass("Humanoid")
			local near, best
			for _, h in ipairs(workspace:GetDescendants()) do
				if h:IsA("Humanoid") and h.Parent ~= char and h.Parent:FindFirstChild("HumanoidRootPart") then
					local d = (h.Parent.HumanoidRootPart.Position - char:GetPivot().Position).Magnitude
					if not best or d < best then near, best = h.Parent, d end
				end
			end
			task.spawn(function()
				local t0 = os.clock()
				while os.clock() - t0 < 10 and not char:GetAttribute("Countering") do task.wait() end
				if hum and near and char:GetAttribute("Countering") then
					local before = near:FindFirstChildOfClass("Humanoid").Health
					hurt(near, hum, tonumber(b) or 20)
					plr:SetAttribute("DevOut", string.format("contraataque: mi vida %.0f, atacante %.0f -> %.0f", hum.Health, before, near:FindFirstChildOfClass("Humanoid").Health))
				else
					plr:SetAttribute("DevOut", "no se abrió la ventana de contraataque")
				end
			end)
		elseif a == "reset" then -- deja tus datos guardados como los de un jugador nuevo
			PlayerData.reset(plr)
			applyStats(plr)
			sendData(plr, true)
		elseif a == "interruptme" then -- lo mismo que hace la técnica Interrupción al golpear a un jugador
			local was = getState(plr).charging
			interruptCharge(plr.Character)
			plr:SetAttribute("DevOut", "cargando antes=" .. tostring(was) .. " después=" .. tostring(getState(plr).charging))
		elseif a == "hit" then -- daño de prueba al propio jugador (para comprobar guardia y barrera)
			local hum = plr.Character and plr.Character:FindFirstChildOfClass("Humanoid")
			if hum then hurt(nil, hum, tonumber(b) or 10) end
		elseif a == "dump" then
			plr:SetAttribute("DevOut", game:GetService("HttpService"):JSONEncode(PlayerData.payload(plr)))
		end
		plr:SetAttribute("Dev", "")
	end)
end

local function onPlayer(plr)
	hookDev(plr)
	plr:SetAttribute("Ki", CFG.KI_MAX)
	local function onChar(char)
		local s = getState(plr)
		s.kiCharging, s.introUntil = false, 0
		char:SetAttribute("SinAura", s.sinAura)
		plr:SetAttribute("Ki", kiMax(plr))
		char:WaitForChild("Humanoid", 10)
		PlayerData.waitLoaded(plr)
		if plr.Character == char then applyStats(plr, true) end
	end
	plr.CharacterAdded:Connect(onChar)
	plr:GetAttributeChangedSignal("Raza"):Connect(function() applyStats(plr, true) end)
	if plr.Character then task.spawn(onChar, plr.Character) end
end
for _, plr in ipairs(Players:GetPlayers()) do onPlayer(plr) end
Players.PlayerAdded:Connect(onPlayer)

-- Regeneración / gasto continuo de ki
task.spawn(function()
	local last = os.clock()
	while true do
		task.wait(0.2)
		local now = os.clock()
		local dt = now - last
		last = now
		for _, plr in ipairs(Players:GetPlayers()) do
			local s = getState(plr)
			local char = plr.Character
			if isAlive(char) then
				local ssj, kaioken, flying = char:GetAttribute("SSJ") == true, char:GetAttribute("Kaioken") == true, char:GetAttribute("Flying") == true
				local rate = 0
				local intro = os.clock() < (s.introUntil or 0) -- en la escena de transformación la forma no gasta
				local rz = Razas.de(plr)
				if rz.regen > 0 then
					local h = char:FindFirstChildOfClass("Humanoid")
					if h and h.Health < h.MaxHealth then h.Health = math.min(h.MaxHealth, h.Health + h.MaxHealth * rz.regen * dt) end
				end
				local big = rz.recarga * kiMax(plr) / CFG.KI_MAX -- con más ki máximo se recarga en el mismo tiempo
				if s.kiCharging and not s.charging then
					rate = CFG.KI_REGEN_CHARGE * big
				elseif not ssj and not kaioken and not flying and not s.charging then
					rate = CFG.KI_REGEN_PASSIVE * big
				end
				if ssj and not intro then rate = rate - Skills.formInfo(char:GetAttribute("Form") or "ssj", CFG).kiPerSec end
				if kaioken and not intro then -- el Kaioken gasta ki y además desgasta el cuerpo (nunca mata: deja 5 de vida)
					rate = rate - (CFG.KAIOKEN_KI_PER_SEC or 2)
					local hum = char:FindFirstChildOfClass("Humanoid")
					if hum and hum.Health > 5 then
						hum.Health = math.max(5, hum.Health - (CFG.KAIOKEN_HP_PER_SEC or 1.5) * dt)
					end
				end
				if flying then rate = rate - CFG.FLY_KI_PER_SEC * rz.vuelo end
				if char:GetAttribute("Potential") then rate = rate + (CFG.POTENTIAL_KI_REGEN or 6) end
				local ki = getKi(plr)
				if rate ~= 0 then
					ki = math.clamp(ki + rate * dt, 0, kiMax(plr))
					setKi(plr, ki)
				end
				if ki <= 0 then -- sin ki se acaban las transformaciones y el vuelo
					if ssj then setFlag(char, "SSJ", false) char:SetAttribute("Form", nil) end
					if kaioken then setFlag(char, "Kaioken", false) end
					if flying then setFlag(char, "Flying", false) end
				end
			end
		end
	end
end)

-- Cierra la carga en curso (sea porque disparó o porque se canceló)
local function endCharge(s)
	s.charging = false
	s.mode = nil
	s.token = s.token + 1
	if s.diedConn then
		s.diedConn:Disconnect()
		s.diedConn = nil
	end
end

-- Cancela la carga: avisa al jugador y a los demás clientes para que limpien los efectos
local function abortCharge(plr, reason)
	local s = state[plr]
	if not s or not s.charging then return end
	local char = s.char
	endCharge(s)
	if plr.Parent then denied:FireClient(plr, reason) end
	if char then chargeCancelled:FireAllClients(char) end
end

interruptCharge = function(model)
	local p = Players:GetPlayerFromCharacter(model)
	if p then abortCharge(p, "moved") end
end

-- Dirección de disparo sin objetivo fijado: la del cliente (hasta ±75° arriba o abajo).
-- No se compara con el giro del cuerpo: el giro llega al servidor más tarde que el disparo,
-- y comparándolos el ataque salía recto en vez de hacia donde se apuntaba.
local function aimDirection(root, clientLook)
	local fwd = root.CFrame.LookVector
	if typeof(clientLook) ~= "Vector3" or clientLook.Magnitude < 0.5 or clientLook.Magnitude ~= clientLook.Magnitude then
		return fwd
	end
	local dir = clientLook.Unit
	local pitch = math.deg(math.asin(math.clamp(dir.Y, -1, 1)))
	if math.abs(pitch) > 75 then return fwd end
	return dir
end

-- ═════ Objetivo fijado ═════
-- El cliente dice a quién fija; aquí se comprueba y cada ataque apunta solo, desde el punto del que sale.
local LOCK_RANGE = 330
lockEvt.OnServerEvent:Connect(function(plr, model)
	local s = getState(plr)
	local ok = typeof(model) == "Instance" and model:IsA("Model") and model ~= plr.Character
		and (Players:GetPlayerFromCharacter(model) ~= nil or model.Parent == workspace:FindFirstChild("NPCs"))
	s.lock = ok and model or nil
end)
local function lockedRoot(plr, root)
	local m = getState(plr).lock
	if not m or not m:IsDescendantOf(workspace) then return nil end
	local hum, r = m:FindFirstChildOfClass("Humanoid"), m:FindFirstChild("HumanoidRootPart")
	if not hum or not r or hum.Health <= 0 or (r.Position - root.Position).Magnitude > LOCK_RANGE then return nil end
	return r
end
-- h: altura (sobre el centro del cuerpo) de la que sale el ataque; speed: si viaja, se adelanta a donde estará el rival.
-- Devuelve la dirección y, si hay objetivo fijado, el punto al que va.
local function aimAt(plr, root, clientLook, h, speed)
	local r = lockedRoot(plr, root)
	if not r then return aimDirection(root, clientLook) end
	local from, at = root.Position + Vector3.new(0, h or 0, 0), r.Position
	if speed then
		local v = r.AssemblyLinearVelocity
		for _ = 1, 2 do
			local lead = v * Vector3.new(1, 0.5, 1) * ((at - from).Magnitude / speed)
			if lead.Magnitude > 20 then lead = lead.Unit * 20 end
			at = r.Position + lead
		end
	end
	local d = at - from
	if d.Magnitude < 1 then return aimDirection(root, clientLook) end
	return d.Unit, at
end
-- la mano queda a un lado: se corrige para que el tiro pase justo por el punto
local function retarget(origin, dir, at)
	local d = at and at - origin
	return d and d.Magnitude > 0.5 and d.Unit:Dot(dir) > 0.5 and d.Unit or dir
end

-- ═════ Destrucción del mapa ═════
-- Toda pieza con la etiqueta "Destructible" se guarda como plantilla; al romperse
-- sale despedida, se desvanece y reaparece a los CFG.DESTRUCT_RESPAWN segundos.
local templates = {} -- [part] = {clone, parent}
local function registerDestructible(part)
	if templates[part] or not part:IsA("BasePart") then return end
	templates[part] = {clone = part:Clone(), parent = part.Parent}
end
for _, p in ipairs(CollectionService:GetTagged("Destructible")) do registerDestructible(p) end
CollectionService:GetInstanceAddedSignal("Destructible"):Connect(registerDestructible)

local function fadeAndDestroy(part, t)
	if not part.Parent then return end
	TweenService:Create(part, TweenInfo.new(t), {Transparency = 1}):Play()
	task.delay(t, function() part:Destroy() end)
end

local function breakPart(part, hitPos, radius, knock, gentle)
	local info = templates[part]
	if not info then return end
	templates[part] = nil
	CollectionService:RemoveTag(part, "Destructible")
	part.Anchored = false
	part.CanQuery = false -- los haces ya no chocan con los escombros
	local off = part.Position - hitPos
	local d = off.Magnitude
	local dirOut = d > 0.1 and off.Unit or Vector3.yAxis
	local speed = gentle and 6 or math.max(knock or 0, 45) * (1 - 0.5 * math.clamp(d / radius, 0, 1)) -- gentle: solo se desploma
	part.AssemblyLinearVelocity = (dirOut + Vector3.new(0, 0.7, 0)).Unit * speed
	part.AssemblyAngularVelocity = Vector3.new(math.random() - 0.5, math.random() - 0.5, math.random() - 0.5) * 12
	pcall(function() part:SetNetworkOwner(nil) end)
	task.delay(5 + math.random() * 2, function() fadeAndDestroy(part, 1) end)

	task.delay(CFG.DESTRUCT_RESPAWN, function()
		local parent = info.parent
		if not (parent and parent.Parent) then return end
		local c = info.clone
		local target = c.Transparency
		c.Parent = parent
		registerDestructible(c) -- se registra con su transparencia real, antes del fundido
		c.Transparency = 1
		TweenService:Create(c, TweenInfo.new(1.2), {Transparency = target}):Play()
	end)
end

local function destroyAt(hitPos, radius, knock)
	local tagged = CollectionService:GetTagged("Destructible")
	if #tagged == 0 then return end
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = tagged
	local broken = {}
	for _, part in ipairs(workspace:GetPartBoundsInRadius(hitPos, radius * 0.85, params)) do
		if templates[part] then
			broken[#broken + 1] = {part.Parent, part.Position, math.max(part.Size.X, part.Size.Z)}
			breakPart(part, hitPos, radius, knock)
		end
	end
	-- lo que quedó sin apoyo justo encima también se viene abajo (pilares, muros)
	local i = 1
	while i <= #broken do
		local parent, pos, width = broken[i][1], broken[i][2], broken[i][3]
		if parent and parent.Parent then
			for _, sib in ipairs(parent:GetChildren()) do
				if templates[sib] and sib.Position.Y > pos.Y + 1 then
					local flat = Vector3.new(sib.Position.X - pos.X, 0, sib.Position.Z - pos.Z).Magnitude
					if flat < width * 0.7 then
						broken[#broken + 1] = {parent, sib.Position, math.max(sib.Size.X, sib.Size.Z)}
						breakPart(sib, sib.Position - Vector3.new(0, 3, 0), radius, 0, true)
					end
				end
			end
		end
		i = i + 1
	end
end

-- Cráter: disco quemado + anillo de escombros que duran CFG.CRATER_LIFETIME segundos
local fxFolder = workspace:FindFirstChild("Efectos")
if not fxFolder then
	fxFolder = Instance.new("Folder")
	fxFolder.Name = "Efectos"
	fxFolder.Parent = workspace
end

local function fxPart(props)
	local p = Instance.new("Part")
	p.Anchored, p.CanCollide, p.CanQuery, p.CanTouch, p.CastShadow = true, false, false, false, false
	p.Material = Enum.Material.Slate
	for k, v in pairs(props) do p[k] = v end
	return p
end

local function makeCrater(hitPos, radius)
	local exclude = {fxFolder}
	for _, plr in ipairs(Players:GetPlayers()) do
		if plr.Character then exclude[#exclude + 1] = plr.Character end
	end
	local npcs = workspace:FindFirstChild("NPCs")
	if npcs then exclude[#exclude + 1] = npcs end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = exclude
	params.RespectCanCollide = true
	local res = workspace:Raycast(hitPos + Vector3.new(0, 3, 0), Vector3.new(0, -(radius * 0.5 + 6), 0), params)
	if not res or res.Normal.Y < 0.7 or not res.Instance.Anchored or res.Material == Enum.Material.Water or res.Instance.Name == "Mar" then return end

	local r = radius * 0.7
	local ground = res.Position
	-- si cerca hay un borde o agua, el cráter se encoge hasta caber
	for _, f in ipairs({1, 0.75, 0.55, 0.38, 0.25}) do
		local ok = 0
		for i = 1, 8 do
			local a = i * math.pi / 4
			local h = workspace:Raycast(ground + Vector3.new(math.cos(a) * r * f * 1.1, 6, math.sin(a) * r * f * 1.1), Vector3.new(0, -8.5, 0), params)
			if h and h.Material ~= Enum.Material.Water then ok += 1 end
		end
		if ok >= 7 or f == 0.25 then r *= f break end
	end
	local model = Instance.new("Model")
	model.Name = "Crater"
	local y = 0.05 + math.random() * 0.05
	-- quemadura y grietas dibujadas, pegadas al suelo; piedras de verdad del color del terreno
	local lado = res.Normal:Cross(math.abs(res.Normal.Z) < 0.9 and Vector3.zAxis or Vector3.xAxis).Unit
	local function mark(tex, size, lift, color)
		local p = fxPart({Size = Vector3.new(size, 0.05, size), Transparency = 1,
			CFrame = CFrame.fromMatrix(ground + res.Normal * (y + lift), lado, res.Normal) * CFrame.Angles(0, math.random() * 6.28, 0)}) -- acostada sobre la cuesta
		local d = Instance.new("Decal")
		d.Face, d.Texture, d.Color3, d.Transparency = Enum.NormalId.Top, tex, color, 0.35
		d.Parent = p
		p.Parent = model
	end
	mark(CFG.TEX.SCORCH, r * 2, 0, Color3.fromRGB(58, 47, 42))
	mark(CFG.TEX.CRACKS, r * 2, 0.04, Color3.fromRGB(34, 27, 24))
	local earth = Color3.fromRGB(110, 100, 90)
	if res.Instance:IsA("Terrain") then
		if res.Material ~= Enum.Material.Water and res.Material ~= Enum.Material.Grass then earth = workspace.Terrain:GetMaterialColor(res.Material) end
	else
		earth = res.Instance.Color
	end
	local eh, es, ev = earth:ToHSV()
	if ev > 0.5 then earth = Color3.fromHSV(eh, math.max(es, 0.12), 0.42) end -- sobre el empedrado claro las piedras parecían de papel
	local rockT = game:GetService("ReplicatedStorage"):FindFirstChild("RocaFX")
	local n = math.clamp(math.floor(r / 2.2), 6, 18)
	for i = 1, n do
		local ang = (i / n) * math.pi * 2 + math.random() * 0.4
		local rr = r * (0.82 + math.random() * 0.25)
		local s = 0.8 + math.random() * (0.6 + r * 0.1)
		-- cada piedra se apoya en el suelo que tiene debajo: en cuestas quedaban flotando
		local pie = workspace:Raycast(ground + Vector3.new(math.cos(ang) * rr, 8, math.sin(ang) * rr), Vector3.new(0, -24, 0), params)
		if not pie or pie.Material == Enum.Material.Water then continue end
		local rock = rockT and rockT:Clone() or fxPart({})
		rock.Anchored, rock.CanCollide, rock.CanQuery, rock.CanTouch, rock.CastShadow = true, false, false, false, false
		for k, v in pairs({Size = Vector3.new(s, s * (0.5 + math.random() * 0.5), s * (0.7 + math.random() * 0.6)),
			Color = earth:Lerp(Color3.new(0, 0, 0), 0.15 + math.random() * 0.3),
			CFrame = CFrame.new(pie.Position + Vector3.new(0, s * 0.1, 0))
				* CFrame.Angles(math.random() * 6, math.random() * 6, math.random() * 6)}) do rock[k] = v end
		rock.Parent = model
	end
	model.Parent = fxFolder
	task.delay(CFG.CRATER_LIFETIME, function()
		for _, p in ipairs(model:GetDescendants()) do
			if p:IsA("BasePart") or p:IsA("Decal") then TweenService:Create(p, TweenInfo.new(2), {Transparency = 1}):Play() end
		end
		task.delay(2.1, function() model:Destroy() end)
	end)
end

-- ═════ Explosión: daño con caída por distancia + empuje + destrucción + cráter ═════
local function applyDamage(char, hitPos, damage, radius, knock, small)
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = {char, fxFolder}

	local hit = {}
	local pushed = {}
	for _, part in ipairs(workspace:GetPartBoundsInRadius(hitPos, radius, params)) do
		-- empuje: todo lo que no esté anclado sale despedido desde el centro
		if knock and knock > 0 then
			local aRoot = part.AssemblyRootPart
			if aRoot and not aRoot.Anchored and not pushed[aRoot] then
				pushed[aRoot] = true
				local off = aRoot.Position - hitPos
				local d = off.Magnitude
				local dirOut = d > 0.1 and off.Unit or Vector3.yAxis
				local fall = 1 - 0.6 * math.clamp(d / radius, 0, 1)
				aRoot.AssemblyLinearVelocity = (dirOut + Vector3.new(0, 0.6, 0)).Unit * knock * fall
			end
		end

		local model = part:FindFirstAncestorOfClass("Model")
		local hum = model and model:FindFirstChildOfClass("Humanoid")
		if hum and hum.Health > 0 and not hit[hum] then
			hit[hum] = true
			local root = model:FindFirstChild("HumanoidRootPart") or part
			local dist = (root.Position - hitPos).Magnitude
			local falloff = 1 - 0.6 * math.clamp(dist / radius, 0, 1)
			hurt(char, hum, damage * falloff)
		end
	end

	destroyAt(hitPos, radius, knock)
	if not small then makeCrater(hitPos, radius) end
end

local function castRay(char, origin, dir, length)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = {char, fxFolder}
	local result = workspace:Raycast(origin, dir * length, params)
	return (result and result.Position or (origin + dir * length)), result ~= nil
end

-- ═════ Kamehameha: haz, daño continuo y choque de haces ═════
local activeBeams = {} -- registros de haces en curso
local clashes = {}

local function removeBeam(rec)
	local i = table.find(activeBeams, rec)
	if i then table.remove(activeBeams, i) end
end

-- Mientras dura el haz, daña por ticks a quien esté DENTRO de él
local BEAM_TICK = 0.25
local function beamDamage(rec, dur)
	local origin, hitPos = rec.origin, rec.hitPos
	local seg = hitPos - origin
	local len = seg.Magnitude
	if len < 1 then return end
	local dir = seg.Unit
	local radius = CFG.beamHitRadius(rec.power) * (rec.char:GetAttribute("KiEscala") or 1)
	local perTick = CFG.beamDps(rec.power) * BEAM_TICK * rec.mult

	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = {rec.char, fxFolder}
	local boxCF = CFrame.lookAt(origin, hitPos) * CFrame.new(0, 0, -len / 2)
	local boxSize = Vector3.new(radius * 2, radius * 2, len)

	task.spawn(function()
		local t = 0.3 -- el haz tarda ~0.3 s en llegar al objetivo
		task.wait(t)
		while t < dur - 0.3 and not rec.cancelled and rec.char.Parent do -- y se disipa al final
			local hit = {}
			for _, part in ipairs(workspace:GetPartBoundsInBox(boxCF, boxSize, params)) do
				local model = part:FindFirstAncestorOfClass("Model")
				local hum = model and model:FindFirstChildOfClass("Humanoid")
				if hum and hum.Health > 0 and not hit[hum] then
					-- distancia real al eje del haz (la caja sobra en las esquinas)
					local rel = part.Position - origin
					local along = math.clamp(rel:Dot(dir), 0, len)
					if (rel - dir * along).Magnitude <= radius + part.Size.Magnitude / 2 then
						hit[hum] = true
						hurt(rec.char, hum, perTick)
					end
				end
			end
			task.wait(BEAM_TICK)
			t = t + BEAM_TICK
		end
	end)
end

-- ¿Hay otro Kamehameha viniendo de frente? (direcciones opuestas y alineadas)
local function findClashPartner(rec)
	for _, b in ipairs(activeBeams) do
		if not b.cancelled and not b.clash and b.char ~= rec.char and b.endT - os.clock() > (b.margen or 0.4)
			and isAlive(b.char) and rec.dir:Dot(b.dir) < -0.7 then
			local sep = b.origin - rec.origin
			local along = sep:Dot(rec.dir)
			local perp = (sep - rec.dir * along).Magnitude
			if along > 8 and along < (rec.largo or CFG.beamLengthFor(rec.power)) + (b.largo or CFG.beamLengthFor(b.power)) and perp < CFG.CLASH_ALIGN then
				return b
			end
		end
	end
	return nil
end

-- Un acierto en el ¡AHORA!: empujón fuerte hacia el rival. Responder antes de tiempo hace perder el siguiente aviso.
local function clashSurge(c, rec)
	if os.clock() <= c.openUntil + 0.2 then
		if c.used[rec] then return end
		c.used[rec] = true
		c.t = math.clamp(c.t + ((rec == c.a) and 1 or -1) * CFG.CLASH_SURGE_PUSH * c.tension, 0, 1)
		clashUpdate:FireAllClients(c.a.char, c.t, "surge", rec.char)
	elseif not c.early[rec] then
		c.early[rec] = true
		clashUpdate:FireAllClients(c.a.char, c.t, "early", rec.char)
	end
end

-- Forcejeo: el punto de choque se mueve entre los dos lanzadores (t: 0 = junto a `a`, 1 = junto a `b`).
-- Cada pulsación empuja hacia el rival. Gana quien lleva el punto hasta el otro, o quien va
-- ganando cuando se acaba el tiempo. El perdedor recibe la explosión.
local function startClash(a, b)
	b.cancelled = true -- su haz normal (daño por ticks y explosión final) queda anulado
	a.clash, b.clash = true, true
	removeBeam(b)
	local c = {a = a, b = b, t = math.clamp(0.5 + 0.3 * (a.power - b.power), 0.25, 0.75), mash = {[a] = 0, [b] = 0},
		used = {}, early = {}, openUntil = 0, tension = 1}
	table.insert(clashes, c)
	clashStart:FireAllClients(a.char, b.char, a.origin, b.origin, c.t, CFG.CLASH_DURATION, a.power, b.power, a.id or "kamehameha", b.id or "kamehameha")

	task.spawn(function()
		local t0 = os.clock()
		local winner
		local function npcMash(rec) -- los NPC "machacan" a un ritmo fijo
			if rec.plr then return 0 end
			return (math.random() < CFG.CLASH_NPC_RATE * 0.1) and 1 or 0
		end
		local function gap() return CFG.CLASH_SURGE_GAP[1] + math.random() * (CFG.CLASH_SURGE_GAP[2] - CFG.CLASH_SURGE_GAP[1]) end
		local nextSurge = t0 + gap()
		while true do
			task.wait(0.1)
			c.tension = 1 + CFG.CLASH_TENSION * math.clamp((os.clock() - t0) / CFG.CLASH_DURATION, 0, 1)
			if os.clock() >= nextSurge then
				nextSurge = os.clock() + CFG.CLASH_SURGE_TIME + gap()
				c.openUntil = os.clock() + CFG.CLASH_SURGE_TIME
				c.used, c.early = {[a] = c.early[a], [b] = c.early[b]}, {} -- quien se adelantó pierde este aviso
				clashUpdate:FireAllClients(a.char, c.t, "open", CFG.CLASH_SURGE_TIME)
				for _, rec in ipairs({a, b}) do
					if not rec.plr and math.random() < CFG.CLASH_NPC_SURGE then
						task.delay(0.25 + math.random() * 0.4, function() if not c.over then clashSurge(c, rec) end end)
					end
				end
			end
			local aAlive, bAlive = isAlive(a.char), isAlive(b.char)
			if not aAlive or not bAlive then
				winner = bAlive and b or a
				break
			end
			local ma = math.min(c.mash[a], 2) + npcMash(a)
			local mb = math.min(c.mash[b], 2) + npcMash(b)
			c.mash[a], c.mash[b] = 0, 0
			c.t = math.clamp(c.t + (ma - mb) * CFG.CLASH_MASH_PUSH * c.tension
				+ math.clamp(a.power * a.mult - b.power * b.mult, -1.5, 1.5) * CFG.CLASH_POWER_PUSH, 0, 1)
			clashUpdate:FireAllClients(a.char, c.t)
			if c.t >= 0.94 then winner = a break end
			if c.t <= 0.06 then winner = b break end
			if os.clock() - t0 > CFG.CLASH_DURATION then
				winner = (c.t >= 0.5) and a or b
				break
			end
		end
		c.over = true
		local i = table.find(clashes, c)
		if i then table.remove(clashes, i) end
		local loser = (winner == a) and b or a
		clashEnd:FireAllClients(a.char, b.char, winner.char, loser.origin)
		task.wait(0.8) -- el haz ganador barre hasta el perdedor (lo mismo que tarda en verse: Clash.BARRIDO)
		local k = CFG.impactScale(1)
		applyDamage(winner.char, loser.origin, CFG.damageFor(1) * CFG.CLASH_DAMAGE_MULT * winner.mult,
			(CFG.IMP_RADIUS or 26) * k, (CFG.KNOCKBACK or 0) * k)
		for _, rec in ipairs({a, b}) do
			rec.done = true
			if rec.plr and state[rec.plr] then
				local cd = state[rec.plr].cd
				if not rec.id then cd.kamehameha = os.clock() + CFG.cooldownAfter(rec.power) * cm(rec.plr, "kamehameha")
				elseif rec.id == "final_flash" then cd.finalflash = os.clock() + CFG.FF_COOLDOWN * cm(rec.plr, "final_flash") end
			end
		end
	end)
end

-- Lanza el haz de `char` (jugador o NPC). Devuelve el registro (rec.done = true cuando terminó).
local function launchKame(char, plr, root, dir, power)
	local dur = CFG.beamDuration(power)
	local origin = root.Position + Vector3.new(0, 0.6, 0) + dir * 2
	local rec = {char = char, plr = plr, origin = origin, dir = dir, power = power, mult = dmgMult(char),
		endT = os.clock() + dur, cancelled = false, done = false}

	local other = findClashPartner(rec)
	if other then
		startClash(rec, other)
		return rec
	end

	local hitPos = castRay(char, origin, dir, CFG.beamLengthFor(power))
	rec.hitPos = hitPos
	table.insert(activeBeams, rec)
	fireBeam:FireAllClients(char, origin, hitPos, power)
	if Api.beamFired then task.spawn(Api.beamFired, char, origin, dir, power) end -- aviso a los NPC
	beamDamage(rec, dur)

	task.delay(dur, function()
		removeBeam(rec)
		if rec.cancelled then return end -- acabó en choque: lo resuelve startClash
		rec.done = true
		if char.Parent then
			local k = CFG.impactScale(power)
			applyDamage(char, hitPos, CFG.damageFor(power) * rec.mult, (CFG.IMP_RADIUS or 26) * k, (CFG.KNOCKBACK or 0) * k)
		end
	end)
	return rec
end

clashMash.OnServerEvent:Connect(function(plr, kind)
	local surge = (kind == "surge")
	if throttled(plr, surge and "surge" or "mash", surge and 0.15 or 0.07) then return end
	for _, c in ipairs(clashes) do
		if surge then
			local rec = (c.a.plr == plr and c.a) or (c.b.plr == plr and c.b)
			if rec then clashSurge(c, rec) return end
			continue
		end
		if c.a.plr == plr then c.mash[c.a] = c.mash[c.a] + 1 return end
		if c.b.plr == plr then c.mash[c.b] = c.mash[c.b] + 1 return end
	end
end)

-- ═════ Genki Dama ═════
local function launchGenki(char, root, dir, power, at)
	local mult = dmgMult(char)
	local sphereR = CFG.genkiSphereRadius(power)
	local origin = root.Position + Vector3.new(0, 3.2 + sphereR, 0)
	local range = CFG.GENKI_RANGE * (0.5 + 0.5 * power)
	local reach = at and (at - origin).Magnitude or math.huge
	local hitPos, didHit = castRay(char, origin, dir, math.min(range, reach))
	if not didHit then
		-- no chocó con nada: si hay suelo debajo, que caiga ahí en vez de estallar en el aire
		local below, hitGround = castRay(char, hitPos, Vector3.new(0, -1, 0), reach <= range and 8 or sphereR + 20)
		if hitGround then hitPos = below end
	end
	local travel = math.max((hitPos - origin).Magnitude / CFG.GENKI_SPEED, 0.8)
	genkiThrow:FireAllClients(char, origin, hitPos, power, travel)
	task.delay(travel, function()
		if char.Parent then
			applyDamage(char, hitPos, CFG.genkiDamage(power) * mult, CFG.genkiRadius(power), (CFG.GENKI_KNOCKBACK or 0) * (0.3 + 0.7 * power))
		end
	end)
	return travel
end

-- ═════ Ráfaga de ki ═════
local function launchKiBlast(char, root, dir, side, at)
	local origin = root.Position + Vector3.new(0, 0.8, 0) + dir * 2.2 + root.CFrame.RightVector * (side * 1.1)
	dir = retarget(origin, dir, at)
	local hitPos = castRay(char, origin, dir, at and math.min(CFG.KIBLAST_RANGE, (at - origin).Magnitude) or CFG.KIBLAST_RANGE)
	local travel = math.max((hitPos - origin).Magnitude / CFG.KIBLAST_SPEED, 0.05)
	local mult = dmgMult(char)
	kiBlastFx:FireAllClients(char, origin, hitPos, travel)
	task.delay(travel, function()
		if char.Parent then
			applyDamage(char, hitPos, CFG.KIBLAST_DAMAGE * mult, CFG.KIBLAST_RADIUS, CFG.KIBLAST_KNOCK, true)
		end
	end)
end

-- ═════ Final Flash: haz dorado enorme (daño continuo dentro del haz + explosión final) ═════
local function launchFinalFlash(char, root, dir, power, plr)
	local mult = dmgMult(char)
	local dur = CFG.FF_DURATION
	local origin = root.Position + Vector3.new(0, 0.6, 0) + dir * 2.5
	local rec = {id = "final_flash", char = char, plr = plr, origin = origin, dir = dir, power = power, mult = mult, largo = CFG.FF_LENGTH * (0.6 + 0.4 * power),
		endT = os.clock() + dur, cancelled = false, done = false}
	local rival = findClashPartner(rec)
	if rival then startClash(rec, rival) return end
	local hitPos = castRay(char, origin, dir, rec.largo)
	table.insert(activeBeams, rec)
	ffFire:FireAllClients(char, origin, hitPos, power, dur)
	if Api.beamFired then task.spawn(Api.beamFired, char, origin, dir, power) end

	local seg = hitPos - origin
	local len = seg.Magnitude
	if len > 1 then
		local axis = seg.Unit
		local radius = CFG.FF_HIT_RADIUS
		local params = OverlapParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.FilterDescendantsInstances = {char, fxFolder}
		local boxCF = CFrame.lookAt(origin, hitPos) * CFrame.new(0, 0, -len / 2)
		local boxSize = Vector3.new(radius * 2, radius * 2, len)
		task.spawn(function()
			local t = 0.25
			task.wait(t)
			while t < dur - 0.2 and char.Parent and not rec.cancelled do
				local hit = {}
				for _, part in ipairs(workspace:GetPartBoundsInBox(boxCF, boxSize, params)) do
					local model = part:FindFirstAncestorOfClass("Model")
					local hum = model and model:FindFirstChildOfClass("Humanoid")
					if hum and hum.Health > 0 and not hit[hum] then
						local rel = part.Position - origin
						local along = math.clamp(rel:Dot(axis), 0, len)
						if (rel - axis * along).Magnitude <= radius + part.Size.Magnitude / 2 then
							hit[hum] = true
							hurt(char, hum, CFG.FF_DPS * power * mult * 0.25)
						end
					end
				end
				task.wait(0.25)
				t = t + 0.25
			end
		end)
	end

	task.delay(dur, function()
		removeBeam(rec)
		if char.Parent and not rec.cancelled then
			applyDamage(char, hitPos, CFG.FF_DAMAGE * power * mult, CFG.FF_RADIUS * (0.5 + 0.5 * power), CFG.FF_KNOCKBACK * power)
		end
	end)
end

-- ═════ Disparo (según la habilidad que se estaba cargando) ═════
local function fire(plr, clientLook)
	local s = getState(plr)
	if not s.charging then return end
	local mode = s.mode
	endCharge(s)

	local char, hum, root = getCharacter(plr)
	if not char then
		denied:FireClient(plr, "invalid")
		return
	end

	local elapsed = os.clock() - s.startT
	-- la Genki Dama sale de encima de la cabeza; los rayos, de las manos
	local dir, at
	if mode == "genkidama" then
		dir, at = aimAt(plr, root, clientLook, 3.2 + CFG.genkiSphereRadius(CFG.genkiPower(elapsed)), CFG.GENKI_SPEED)
	else
		dir = aimAt(plr, root, clientLook, 0.6)
	end

	if mode == "kamehameha" then
		local power = CFG.powerFromCharge(elapsed)
		setKi(plr, getKi(plr) - CFG.kiCostKame(power) * km(plr, "kamehameha"))
		s.cd.kamehameha = os.clock() + (CFG.beamDuration(power) + CFG.cooldownAfter(power)) * cm(plr, "kamehameha")
		useSkill(plr, "kamehameha")
		launchKame(char, plr, root, dir, power)

	elseif mode == "finalflash" then
		local power = CFG.ffPower(elapsed)
		setKi(plr, getKi(plr) - CFG.kiCostFF(power) * km(plr, "final_flash"))
		s.cd.finalflash = os.clock() + (CFG.FF_DURATION + CFG.FF_COOLDOWN) * cm(plr, "final_flash")
		useSkill(plr, "final_flash")
		launchFinalFlash(char, root, dir, power, plr)

	elseif mode == "genkidama" then
		local power = CFG.genkiPower(elapsed)
		setKi(plr, getKi(plr) - CFG.kiCostGenki(power) * km(plr, "genkidama"))
		useSkill(plr, "genkidama")
		local travel = launchGenki(char, root, dir, power, at)
		s.cd.genkidama = os.clock() + (travel + CFG.genkiCooldown(power)) * cm(plr, "genkidama")
	end
end

-- ═════ Empezar a cargar ═════
local function begin(plr, mode, startRemote, chargeTime, maxHold, minKi)
	local s = getState(plr)
	if not PlayerData.isEquipped(plr, MODE_SKILL[mode] or mode) then -- solo se usa lo que está equipado
		denied:FireClient(plr, "notequipped")
		return
	end
	local char, hum, root = getCharacter(plr)
	if not char or s.charging or os.clock() < (s.cd[mode] or 0) then
		denied:FireClient(plr, "cooldown")
		return
	end
	if getKi(plr) < minKi then
		denied:FireClient(plr, "noki")
		return
	end

	s.kiCharging = false
	setFlag(char, "KiCharging", false)
	setFlag(char, "Guarding", false) -- no se puede cargar guardando

	s.charging = true
	s.mode = mode
	s.startT = os.clock()
	s.token = s.token + 1
	s.char = char
	local myToken = s.token

	startRemote:FireAllClients(char)

	-- si mantiene de más, dispara solo al máximo
	task.delay(chargeTime + maxHold, function()
		if s.charging and s.token == myToken then
			fire(plr, nil)
		end
	end)

	-- si muere cargando, se cancela (endCharge desconecta esto cuando la carga termina bien)
	s.diedConn = hum.Died:Once(function()
		if s.token == myToken and s.charging then
			abortCharge(plr, "died")
		end
	end)

	-- quien carga debe quedarse quieto: si se desplaza (exploit, o lo empujó una
	-- explosión), la carga se cancela. Solo cuenta el movimiento horizontal.
	local startPos = root.Position
	local tolerance = CFG.CHARGE_MOVE_TOLERANCE or 8
	task.spawn(function()
		while s.charging and s.token == myToken do
			task.wait(0.25)
			if not (s.charging and s.token == myToken) or not root.Parent then break end
			local d = root.Position - startPos
			if Vector3.new(d.X, 0, d.Z).Magnitude > tolerance then
				abortCharge(plr, "moved")
				break
			end
		end
	end)
end

-- ═════ Soltar ═════
local function release(plr, mode, minHold, clientLook)
	local s = getState(plr)
	if not s.charging or s.mode ~= mode then return end

	local held = os.clock() - s.startT
	if held < minHold then
		-- soltó muy rápido: esperamos lo mínimo para que se vea la animación
		local myToken = s.token
		task.delay(minHold - held, function()
			if s.charging and s.token == myToken then
				fire(plr, clientLook)
			end
		end)
	else
		fire(plr, clientLook)
	end
end

requestFire.OnServerEvent:Connect(function(plr)
	if throttled(plr, "press", 0.2) then return end
	begin(plr, "kamehameha", startCharge, CFG.CHARGE_TIME, CFG.MAX_HOLD or 1.5, CFG.KI_KAME_MIN)
end)
releaseFire.OnServerEvent:Connect(function(plr, look)
	if throttled(plr, "release", 0.1) then return end
	release(plr, "kamehameha", CFG.MIN_HOLD or 0.35, look)
end)

genkiPress.OnServerEvent:Connect(function(plr)
	if throttled(plr, "press", 0.2) then return end
	begin(plr, "genkidama", genkiCharge, CFG.GENKI_CHARGE_TIME, CFG.GENKI_MAX_HOLD or 2, CFG.KI_GENKI_MIN)
end)
genkiRelease.OnServerEvent:Connect(function(plr, look)
	if throttled(plr, "release", 0.1) then return end
	release(plr, "genkidama", CFG.GENKI_MIN_HOLD or 1.5, look)
end)

-- ═════ Cargar ki (mantener) ═════
kiChargeEvt.OnServerEvent:Connect(function(plr, on)
	local s = getState(plr)
	local char = getCharacter(plr)
	local active = (on == true) and char ~= nil and not s.charging
	s.kiCharging = active
	setFlag(plr.Character, "KiCharging", active)
end)

-- ═════ Ráfaga de ki ═════
kiBlastEvt.OnServerEvent:Connect(function(plr, look)
	if throttled(plr, "blast", CFG.KIBLAST_INTERVAL * 0.85) then return end
	local s = getState(plr)
	local char, hum, root = getCharacter(plr)
	if not char or s.charging or s.kiCharging then return end
	if not PlayerData.isEquipped(plr, "kiblast") then return end
	if not spendKi(plr, CFG.KIBLAST_COST * km(plr, "kiblast")) then
		notice:FireClient(plr, "noki")
		return
	end
	s.blastSide = -(s.blastSide or 1) -- alterna mano derecha / izquierda
	local dir, at = aimAt(plr, root, look, 0.8, CFG.KIBLAST_SPEED)
	launchKiBlast(char, root, dir, s.blastSide, at)
	useSkill(plr, "kiblast")
end)

-- ═════ Teletransporte corto ═════
teleportEvt.OnServerEvent:Connect(function(plr, look, kind)
	if throttled(plr, "tp", 0.2) then return end
	local s = getState(plr)
	local char, hum, root = getCharacter(plr)
	if not char or s.charging then return end
	local after = (kind == "afterimage") -- Imagen Residual: esquiva hacia atrás, breve invulnerabilidad
	local cdKey = after and "afterimage" or "teleport"
	local tpId = after and "afterimage" or "instant_transmission"
	if not PlayerData.isEquipped(plr, tpId) then return end
	if os.clock() < (s.cd[cdKey] or 0) then return end
	if not spendKi(plr, (after and CFG.AFTERIMAGE_COST or CFG.TELEPORT_COST) * km(plr, tpId)) then
		notice:FireClient(plr, "noki")
		return
	end

	local dir = root.CFrame.LookVector
	if after then
		dir = -dir
	elseif typeof(look) == "Vector3" and look.Magnitude > 0.5 and look.Magnitude == look.Magnitude then
		dir = look.Unit
	end
	if after or not char:GetAttribute("Flying") then -- en el suelo, solo en horizontal
		dir = Vector3.new(dir.X, 0, dir.Z)
		dir = dir.Magnitude > 0.1 and dir.Unit or root.CFrame.LookVector
	end
	local maxDist = after and CFG.AFTERIMAGE_DIST or CFG.TELEPORT_DIST
	local from = root.Position
	local hit, didHit = castRay(char, from, dir, maxDist + 2)
	local dist = didHit and math.max((hit - from).Magnitude - 3, 0) or maxDist
	local to = from + dir * dist
	char:PivotTo(char:GetPivot() + (to - from))
	s.cd[cdKey] = os.clock() + (after and CFG.AFTERIMAGE_COOLDOWN or CFG.TELEPORT_COOLDOWN) * cm(plr, tpId)
	if after then s.lastAfterimage = os.clock() end -- para la secuencia "Estocada fantasma"
	useSkill(plr, tpId)
	if after then
		local ff = Instance.new("ForceField")
		ff.Visible = false
		ff.Parent = char
		task.delay(CFG.AFTERIMAGE_IFRAMES, function() ff:Destroy() end)
	end
	teleportFx:FireAllClients(char, from, to, after and "afterimage" or nil)
end)

-- ═════ Vuelo y transformación (interruptores) ═════
flyToggle.OnServerEvent:Connect(function(plr, on)
	if throttled(plr, "fly", 0.25) then return end
	local char = getCharacter(plr)
	if not char then return end
	if on == true then
		if getKi(plr) < CFG.FLY_MIN_KI then notice:FireClient(plr, "noki") return end
		setFlag(char, "Flying", true)
	else
		setFlag(char, "Flying", false)
	end
end)

-- Atributo "SinAura": todos dejan de ver su aura. Dura lo que dure esta transformación: al volver a transformarse sale otra vez.
auraEvt.OnServerEvent:Connect(function(plr, ocultar)
	if throttled(plr, "aura", 0.2) then return end
	local char = getCharacter(plr)
	if not char then return end
	local s = getState(plr)
	s.sinAura = ocultar == true or nil
	char:SetAttribute("SinAura", s.sinAura)
end)

transformEvt.OnServerEvent:Connect(function(plr, on, form, escena)
	if on == true and throttled(plr, "ssj", 0.35) then return end
	local char = getCharacter(plr)
	if not char then return end
	if on == true then
		if type(form) ~= "string" or not Skills.isTransformation(form) then form = "ssj" end
		if PlayerData.equipped(plr)[Skills.TRANSFORM_SLOT] ~= form then -- solo la transformación equipada
			notice:FireClient(plr, "notequipped")
			return
		end
		-- la primera vez que se usa una forma sale siempre la escena, diga lo que diga la tecla o el ajuste
		local primera = not PlayerData.formSeen(plr, form)
		if primera then
			setKi(plr, kiMax(plr))
		elseif getKi(plr) < Skills.formInfo(form, CFG).minKi then notice:FireClient(plr, "noki") return end
		-- mantener la tecla = escena completa (la ven todos); un toque = al instante
		escena = escena == true or primera
		local s = getState(plr)
		-- durante la escena la forma no gasta ki, como mucho una vez por minuto para que no sirva de truco
		local gratis = escena and (primera or os.clock() > (s.sigIntro or 0))
		s.introUntil = gratis and os.clock() + ((form == "kaioken") and 1 or 22) or 0
		if gratis then s.sigIntro = os.clock() + 60 end
		if primera then
			PlayerData.firstForm(plr, form)
			-- no la eligió él y no se puede mover: mientras dura, nadie le hace daño
			local ff = Instance.new("ForceField")
			ff.Name, ff.Visible, ff.Parent = "ProtegeDespertar", false, char
			task.delay((form == "kaioken") and 3 or 22, function() ff:Destroy() end)
		end
		s.sinAura = nil -- cada transformación empieza con su aura encendida
		char:SetAttribute("SinAura", nil)
		setFlag(char, "FormIntro", escena) -- antes que "SSJ" / "Kaioken": el cliente lo lee al activarse
		if form == "kaioken" then
			setFlag(char, "SSJ", false)
			char:SetAttribute("Form", nil)
			setFlag(char, "Kaioken", true)
		else
			setFlag(char, "Kaioken", false)
			char:SetAttribute("Form", form) -- antes que "SSJ": el cliente lee la forma al activarse
			setFlag(char, "SSJ", true)
		end
		useSkill(plr, form)
	else
		getState(plr).introUntil = 0
		getState(plr).sinAura = nil
		char:SetAttribute("SinAura", nil)
		local ff = char:FindFirstChild("ProtegeDespertar")
		if ff then ff:Destroy() end
		setFlag(char, "SSJ", false)
		setFlag(char, "Kaioken", false)
		char:SetAttribute("Form", nil)
	end
end)

-- ═════ Final Flash (cargar / soltar) ═════
ffPress.OnServerEvent:Connect(function(plr)
	if throttled(plr, "press", 0.2) then return end
	begin(plr, "finalflash", ffCharge, CFG.FF_CHARGE_TIME, CFG.FF_MAX_HOLD, CFG.FF_KI_MIN)
end)
ffRelease.OnServerEvent:Connect(function(plr, look)
	if throttled(plr, "release", 0.1) then return end
	release(plr, "finalflash", CFG.FF_MIN_HOLD, look)
end)

-- ═════ Espada de Ki: estocada que atraviesa a todos los que estén en línea y los aturde ═════
local function swordStrike(char, root, dir, dmgMul)
	local origin = root.Position + Vector3.new(0, 0.5, 0) + dir * 1.5
	local len, width = CFG.SWORD_LENGTH, CFG.SWORD_WIDTH
	local mult = dmgMult(char, true) * (dmgMul or 1)
	swordFx:FireAllClients(char, origin, dir, len)

	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = {char, fxFolder}
	local hit = {}
	for _, part in ipairs(workspace:GetPartBoundsInBox(CFrame.lookAt(origin, origin + dir) * CFrame.new(0, 0, -len / 2), Vector3.new(width, width, len), params)) do
		local model = part:FindFirstAncestorOfClass("Model")
		local vHum = model and model:FindFirstChildOfClass("Humanoid")
		if vHum and vHum.Health > 0 and not hit[vHum] then
			hit[vHum] = true
			hurt(char, vHum, CFG.SWORD_DAMAGE * mult)
			local vRoot = model:FindFirstChild("HumanoidRootPart")
			if vRoot and not vRoot.Anchored then
				vRoot.AssemblyLinearVelocity = dir * 30 + Vector3.new(0, 14, 0)
			end
			vHum.PlatformStand = true -- aturdido un momento
			task.delay(CFG.SWORD_STUN, function()
				if vHum.Parent then vHum.PlatformStand = false end
			end)
		end
	end
end

swordEvt.OnServerEvent:Connect(function(plr, look)
	if throttled(plr, "sword", 0.3) then return end
	local s = getState(plr)
	local char, hum, root = getCharacter(plr)
	if not char or s.charging or os.clock() < (s.cd.sword or 0) then return end
	if not PlayerData.isEquipped(plr, "spirit_sword") then return end
	if not spendKi(plr, CFG.SWORD_COST * km(plr, "spirit_sword")) then
		notice:FireClient(plr, "noki")
		return
	end
	s.cd.sword = os.clock() + CFG.SWORD_COOLDOWN * cm(plr, "spirit_sword")
	swordStrike(char, root, (aimAt(plr, root, look, 0.5)))
	useSkill(plr, "spirit_sword")
end)

-- ═════ Potencial Desatado: mejora temporal (daño y regeneración de ki) ═════
potentialEvt.OnServerEvent:Connect(function(plr)
	if throttled(plr, "potential", 0.5) then return end
	local s = getState(plr)
	local char = getCharacter(plr)
	if not char or os.clock() < (s.cd.potential or 0) then return end
	if not PlayerData.isEquipped(plr, "potential_unleashed") then return end
	s.cd.potential = os.clock() + (CFG.POTENTIAL_DURATION + CFG.POTENTIAL_COOLDOWN) * cm(plr, "potential_unleashed")
	useSkill(plr, "potential_unleashed")
	setFlag(char, "Potential", true)
	task.delay(CFG.POTENTIAL_DURATION, function() setFlag(char, "Potential", false) end)
end)

-- ═════ Técnicas genéricas: su comportamiento sale de SkillsConfig.skills[id] (kind + números) ═════
-- Daña a todos los humanoides en un cilindro de `a` a `b`
local function lineDamage(char, a, b, radius, damage, knock, onHit)
	local seg = b - a
	local len = seg.Magnitude
	if len < 0.5 then return end
	local dir = seg.Unit
	local params = OverlapParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = {char, fxFolder}
	local hit = {}
	for _, part in ipairs(workspace:GetPartBoundsInBox(CFrame.lookAt(a, b) * CFrame.new(0, 0, -len / 2), Vector3.new(radius * 2, radius * 2, len), params)) do
		local model = part:FindFirstAncestorOfClass("Model")
		local hum = model and model:FindFirstChildOfClass("Humanoid")
		if hum and hum.Health > 0 and not hit[hum] then
			hit[hum] = true
			hurt(char, hum, damage)
			local r = model:FindFirstChild("HumanoidRootPart")
			if knock and r and not r.Anchored then r.AssemblyLinearVelocity = dir * knock + Vector3.new(0, knock * 0.4, 0) end
			if onHit then onHit(model, hum, r) end
		end
	end
end

-- Mueve al personaje en línea recta hasta `dist` studs sin atravesar paredes. Devuelve origen y destino.
-- libre: también en vertical (embestida contra un objetivo fijado que está en el aire)
local function moveAlong(char, root, dir, dist, libre)
	if not libre and not char:GetAttribute("Flying") then
		dir = Vector3.new(dir.X, 0, dir.Z)
		dir = dir.Magnitude > 0.1 and dir.Unit or root.CFrame.LookVector
	end
	local from = root.Position
	local hit, didHit = castRay(char, from, dir, dist + 2)
	local d = didHit and math.max((hit - from).Magnitude - 3, 0) or dist
	local to = from + dir * d
	char:PivotTo(char:GetPivot() + (to - from))
	return from, to
end

useSkillEvt.OnServerEvent:Connect(function(plr, id, look)
	if type(id) ~= "string" then return end
	local sk = Skills.skills[id]
	if not sk or not sk.kind or throttled(plr, "skill", 0.15) then return end
	local s = getState(plr)
	local char, hum, root = getCharacter(plr)
	if not char or s.charging or s.kiCharging or char:GetAttribute("Guarding") then return end
	if not PlayerData.isEquipped(plr, id) then notice:FireClient(plr, "notequipped") return end
	if os.clock() < (s.cd[id] or 0) then return end
	if sk.airOnly and hum.FloorMaterial ~= Enum.Material.Air and not char:GetAttribute("Flying") then notice:FireClient(plr, "needair") return end
	if sk.healthCost and hum.Health < 15 then notice:FireClient(plr, "lowhealth") return end
	if not spendKi(plr, sk.ki * km(plr, id)) then notice:FireClient(plr, "noki") return end
	s.cd[id] = os.clock() + sk.cooldown * cm(plr, id)
	local HEIGHT = {beam = 0.6, blast = 0.8, strike = 0.4}
	local dir, at
	if sk.kind == "dash" then dir = aimDirection(root, look) -- el impulso va hacia donde te mueves
	else dir, at = aimAt(plr, root, look, HEIGHT[sk.kind], sk.speed) end
	local mult = dmgMult(char, sk.kind == "strike" or sk.kind == "rush") -- cuerpo a cuerpo: Fuerza

	if sk.kind == "beam" then
		local origin = root.Position + Vector3.new(0, 0.6, 0) + dir * 2
		-- también choca con otros rayos. Es corto: se le da casi un segundo para que el rival pueda responderle
		local rec = {id = id, char = char, plr = plr, origin = origin, dir = dir, power = ({galick_gun = 0.75, masenko = 0.6, death_beam = 0.45})[id] or 0.6, mult = mult,
			largo = sk.range, margen = 0, endT = os.clock() + 0.9, cancelled = false, done = false}
		local rival = findClashPartner(rec)
		if rival then startClash(rec, rival) return end
		table.insert(activeBeams, rec)
		task.delay(0.9, removeBeam, rec)
		local hitPos = sk.pierce and (origin + dir * sk.range) or castRay(char, origin, dir, sk.range)
		skillFx:FireAllClients(char, id, origin, hitPos)
		if Api.beamFired then task.spawn(Api.beamFired, char, origin, dir, rec.power) end
		task.delay(0.12, function()
			if not char.Parent or rec.cancelled then return end
			lineDamage(char, origin, hitPos, sk.radius, sk.damage * mult)
			if not sk.pierce then applyDamage(char, hitPos, sk.damage * mult * 0.5, sk.radius * 2.5, 30, true) end
		end)

	elseif sk.kind == "blast" then
		local origin = root.Position + Vector3.new(0, 0.8, 0) + dir * 2.5
		dir = retarget(origin, dir, at)
		local hitPos = castRay(char, origin, dir, at and math.min(sk.range, (at - origin).Magnitude) or sk.range)
		local travel = math.max((hitPos - origin).Magnitude / sk.speed, 0.1)
		skillFx:FireAllClients(char, id, origin, hitPos, travel)
		task.delay(travel, function()
			if char.Parent then applyDamage(char, hitPos, sk.damage * mult, sk.radius, sk.knock) end
		end)

	elseif sk.kind == "rush" then
		local from, to = moveAlong(char, root, dir, sk.range, at ~= nil and dir.Y > 0.15)
		skillFx:FireAllClients(char, id, from, to)
		if (to - from).Magnitude < 0.1 then to = from + dir * 0.5 end
		lineDamage(char, from, to + (to - from).Unit * 3, sk.radius, sk.damage * mult, sk.knock)

	elseif sk.kind == "dash" then
		local from, to = moveAlong(char, root, dir, sk.range)
		skillFx:FireAllClients(char, id, from, to)

	elseif sk.kind == "strike" then
		local flat = Vector3.new(dir.X, (at or char:GetAttribute("Flying")) and dir.Y or 0, dir.Z)
		flat = flat.Magnitude > 0.1 and flat.Unit or root.CFrame.LookVector
		local hits = sk.hits or 1
		for i = 1, hits do
			task.delay((i - 1) * 0.14, function()
				if not char.Parent or not root.Parent then return end
				local origin = root.Position + Vector3.new(0, 0.4, 0)
				skillFx:FireAllClients(char, id, origin, origin + flat * sk.range, i)
				lineDamage(char, origin, origin + flat * sk.range, sk.width / 2, sk.damage * mult, nil, function(model, vHum, vRoot)
					if vRoot and not vRoot.Anchored and (sk.launch or sk.throw) then
						vRoot.AssemblyLinearVelocity = Vector3.new(0, sk.launch or 0, 0) + flat * (sk.throw or 0)
					end
					if sk.stun then
						vHum.PlatformStand = true
						task.delay(sk.stun, function() if vHum.Parent then vHum.PlatformStand = false end end)
					end
					if sk.interrupt then interruptCharge(model) end
				end)
			end)
		end

	elseif sk.kind == "counter" then
		char:SetAttribute("Countering", true)
		skillFx:FireAllClients(char, id, root.Position, root.Position, sk.duration)
		task.delay(sk.duration, function()
			if char.Parent then char:SetAttribute("Countering", nil) end
		end)

	elseif sk.kind == "regen" then
		skillFx:FireAllClients(char, id, root.Position, root.Position, sk.duration)
		task.spawn(function()
			local ticks = math.floor(sk.duration / 0.25)
			for _ = 1, ticks do
				task.wait(0.25)
				if not hum.Parent or hum.Health <= 0 then break end
				hum.Health = math.min(hum.MaxHealth, hum.Health + sk.heal / ticks)
			end
		end)

	elseif sk.kind == "slowfall" then
		char:SetAttribute("SlowFall", true)
		skillFx:FireAllClients(char, id, root.Position, root.Position, sk.duration)
		task.delay(sk.duration, function()
			if char.Parent then char:SetAttribute("SlowFall", nil) end
		end)

	elseif sk.kind == "nova" then
		hum.Health = math.max(1, hum.Health * (1 - (sk.healthCost or 0))) -- consume parte de tu vida
		skillFx:FireAllClients(char, id, root.Position, root.Position, sk.radius)
		applyDamage(char, root.Position, sk.damage * mult, sk.radius, sk.knock)

	elseif sk.kind == "barrier" then
		local ff = Instance.new("ForceField")
		ff.Visible = false
		ff.Parent = char
		task.delay(sk.duration, function() ff:Destroy() end)
		skillFx:FireAllClients(char, id, root.Position, root.Position, sk.duration)
	end
	useSkill(plr, id)
end)

-- ═════ Combate físico básico: golpe (cadena de 5) y guardia ═════
-- El más cercano al alcance del puño y más o menos delante: el golpe va hacia él aunque la cámara no apunte justo
local function meleeTarget(char, root, dir, range)
	local best, bestD
	local function consider(model)
		if not model or model == char then return end
		local hum, r = model:FindFirstChildOfClass("Humanoid"), model:FindFirstChild("HumanoidRootPart")
		if not hum or not r or hum.Health <= 0 then return end
		local off = r.Position - root.Position
		local d = off.Magnitude
		if d > range or (bestD and d >= bestD) then return end
		if d < 3 or off.Unit:Dot(dir) > 0.2 then best, bestD = r, d end
	end
	for _, p in ipairs(Players:GetPlayers()) do consider(p.Character) end
	local npcs = workspace:FindFirstChild("NPCs")
	if npcs then
		for _, m in ipairs(npcs:GetChildren()) do consider(m) end
	end
	return best
end

-- n = 1..#damage (cadena) o #damage + 1 (golpe cargado)
local function meleeStrike(plr, char, look, n)
	local M = Skills.melee
	local root = char:FindFirstChild("HumanoidRootPart")
	if not root or not isAlive(char) then return end
	local last = #M.damage
	local dir = root.CFrame.LookVector
	if typeof(look) == "Vector3" and look.Magnitude > 0.5 and look.Magnitude < 2 then dir = look.Unit end
	local origin = root.Position + Vector3.new(0, 0.4, 0)
	local target = lockedRoot(plr, root) -- el fijado manda si está al alcance
	if not target or (target.Position - root.Position).Magnitude > M.range + 2 then target = meleeTarget(char, root, dir, M.range + 2) end
	if target and (target.Position - origin).Magnitude > 0.5 then dir = (target.Position - origin).Unit end
	local flat = Vector3.new(dir.X, 0, dir.Z)
	flat = flat.Magnitude > 0.05 and flat.Unit or root.CFrame.LookVector
	local vel = flat * M.push
	if n == last - 1 then vel = flat * 5 + Vector3.new(0, M.launch, 0)
	elseif n == last then vel = dir * M.knock + Vector3.new(0, M.knock * 0.25, 0)
	elseif n > last then vel = dir * M.chargedKnock + Vector3.new(0, M.chargedKnock * 0.25, 0) end
	lineDamage(char, origin - dir * 1.5, origin + dir * M.range, M.width / 2, (M.damage[n] or M.charged) * dmgMult(char, true), nil, function(model, vHum, vRoot)
		if not vRoot then return end
		local guarded = model:GetAttribute("Guarding") == true
		local v = guarded and flat * 14 or vel
		local isNpc = Players:GetPlayerFromCharacter(model) == nil
		if isNpc and not vRoot.Anchored then -- a un jugador lo empuja su propio cliente (él controla su cuerpo)
			if n >= last and not guarded and vHum.Health > 0 then
				vHum.PlatformStand = true
				task.delay(0.8, function() if vHum.Parent then vHum.PlatformStand = false end end)
			end
			vRoot.AssemblyLinearVelocity = v
		end
		if n >= last and not guarded then interruptCharge(model) end
		skillFx:FireAllClients(char, "melee_hit", origin, vRoot.Position, {n = n, guard = guarded, victim = model, vel = v})
	end)
end

meleeEvt.OnServerEvent:Connect(function(plr, look, phase)
	local M = Skills.melee
	local s = getState(plr)
	local char, hum, root = getCharacter(plr)
	if not char or s.charging or s.kiCharging or char:GetAttribute("Guarding") then return end
	local now = os.clock()

	if phase == "up" then -- soltó el ataque: si lo mantuvo lo suficiente (medido aquí), golpe cargado
		local down = s.meleeDown
		s.meleeDown = nil
		if down and now - down >= M.chargeTime and not throttled(plr, "meleeUp", 0.2) then
			local n = #M.damage + 1
			skillFx:FireAllClients(char, "melee", root.Position, root.Position, n)
			task.delay(M.windup, meleeStrike, plr, char, look, n)
			s.meleeN, s.meleeT = #M.damage, now -- como un remate: después, pausa y cadena nueva
		end
		return
	end

	if (s.meleeN or 0) >= #M.damage and now - (s.meleeT or 0) < M.recover * 0.85 then return end
	if throttled(plr, "melee", M.interval * 0.85) then return end
	s.meleeDown = now
	s.meleeN = (now - (s.meleeT or 0) <= M.comboWindow) and ((s.meleeN or 0) % #M.damage + 1) or 1
	s.meleeT = now
	local n = s.meleeN
	skillFx:FireAllClients(char, "melee", root.Position, root.Position, n)
	task.delay(M.windup, meleeStrike, plr, char, look, n)
end)

guardEvt.OnServerEvent:Connect(function(plr, on)
	if throttled(plr, "guard", 0.05) then return end
	local s = getState(plr)
	local char = getCharacter(plr)
	if not char then return end
	local guard = on == true and not s.charging and not s.kiCharging
	if guard and not char:GetAttribute("Guarding") then
		s.guardT = os.clock()
		s.guardPerfect = s.guardT - (s.guardOff or 0) > 0.6 -- machacar la guardia no da bloqueos perfectos
	elseif not guard then
		s.guardOff = os.clock()
	end
	setFlag(char, "Guarding", guard)
end)

-- ═════ Combos: variantes de técnicas (el cliente reconoce la combinación, el servidor decide) ═════
local function nearestTarget(char, root, dir, range)
	local best, bestD
	local function consider(model)
		if model == char then return end
		local hum = model:FindFirstChildOfClass("Humanoid")
		local r = model:FindFirstChild("HumanoidRootPart")
		if hum and hum.Health > 0 and r then
			local off = r.Position - root.Position
			local d = off.Magnitude
			if d > 3 and d <= range and off.Unit:Dot(dir) > 0.5 and (not bestD or d < bestD) then
				best, bestD = r, d
			end
		end
	end
	for _, p in ipairs(Players:GetPlayers()) do
		if p.Character then consider(p.Character) end
	end
	local npcs = workspace:FindFirstChild("NPCs")
	if npcs then
		for _, h in ipairs(npcs:GetDescendants()) do
			if h:IsA("Humanoid") and h.Parent then consider(h.Parent) end
		end
	end
	return best
end

variantEvt.OnServerEvent:Connect(function(plr, vid, look)
	if type(vid) ~= "string" then return end
	local v = Skills.variants[vid]
	if not v or throttled(plr, "variant", 0.25) then return end
	local s = getState(plr)
	local char, hum, root = getCharacter(plr)
	local function fail(reason) notice:FireClient(plr, "variantfail", vid, reason) end
	if not char or s.charging or s.kiCharging then fail("busy") return end
	if not PlayerData.isEquipped(plr, v.base) or PlayerData.masteryLevel(plr, v.base) < v.mastery then fail("locked") return end
	if os.clock() < (s.cd[vid] or 0) then fail("cooldown") return end
	if getKi(plr) < v.ki then fail("noki") return end
	local dir, at = aimAt(plr, root, look, vid == "kiblast_spread" and 0.8 or 0.6, vid == "kiblast_spread" and CFG.KIBLAST_SPEED or nil)

	if vid == "kiblast_spread" then
		for i = -2, 2 do
			launchKiBlast(char, root, CFrame.Angles(0, math.rad(i * 9), 0) * dir, i * 0.5, i == 0 and at or nil)
		end

	elseif vid == "kame_quick" then
		if os.clock() < (s.cd.kamehameha or 0) then fail("cooldown") return end
		s.cd.kamehameha = os.clock() + (CFG.beamDuration(v.power) + CFG.cooldownAfter(v.power)) * cm(plr, "kamehameha")
		launchKame(char, plr, root, dir, v.power)

	elseif vid == "teleport_strike" then
		local flat = Vector3.new(dir.X, 0, dir.Z)
		flat = flat.Magnitude > 0.1 and flat.Unit or root.CFrame.LookVector
		local target = lockedRoot(plr, root)
		if not target or (target.Position - root.Position).Magnitude > v.range then target = nearestTarget(char, root, flat, v.range) end
		if not target then fail("notarget") return end
		local back = -target.CFrame.LookVector
		back = Vector3.new(back.X, 0, back.Z)
		back = back.Magnitude > 0.1 and back.Unit or -flat
		local from = root.Position
		-- 5 studs a su espalda, sin atravesar paredes
		local hitPos, didHit = castRay(target.Parent, target.Position, back, 5)
		local dist = didHit and math.max((hitPos - target.Position).Magnitude - 2, 1) or 5
		local to = target.Position + back * dist
		char:PivotTo(CFrame.lookAt(to, Vector3.new(target.Position.X, to.Y, target.Position.Z)))
		teleportFx:FireAllClients(char, from, to, nil)

	elseif vid == "phantom_strike" then
		if os.clock() - (s.lastAfterimage or -99) > Skills.SEQUENCE_WINDOW + 0.4 then fail("sequence") return end
		if os.clock() < (s.cd.sword or 0) then fail("cooldown") return end
		s.cd.sword = os.clock() + CFG.SWORD_COOLDOWN * cm(plr, "spirit_sword")
		swordStrike(char, root, dir, v.damageMult)
	end

	setKi(plr, getKi(plr) - v.ki)
	s.cd[vid] = os.clock() + v.cooldown
	useSkill(plr, v.base)
end)

-- ═════ Controles y preferencias del HUD: solo se guardan (ya limpios) ═════
controlsEvt.OnServerEvent:Connect(function(plr, rawControls, rawPrefs)
	if throttled(plr, "controls", 0.25) then return end
	PlayerData.setControls(plr, rawControls, rawPrefs)
	pcall(function() plr.FrustumStreaming = PlayerData.payload(plr).prefs.graficos == "maximo" and Enum.FrustumStreamingMode.Automatic or Enum.FrustumStreamingMode.Default end)
end)

-- ═════ Equipamiento: el cliente pide un equipo, el servidor lo limpia y lo guarda ═════
setLoadoutEvt.OnServerEvent:Connect(function(plr, raw)
	if throttled(plr, "loadout", 0.05) or getState(plr).charging then
		sendData(plr, true) -- rechazado: el cliente vuelve al equipo real
		return
	end
	local _, same = PlayerData.setLoadout(plr, raw)
	if not same then sendData(plr, true) end -- pidió algo inválido: se corrige
end)

requestSkillData.OnServerEvent:Connect(function(plr)
	if throttled(plr, "skilldata", 1) then return end
	PlayerData.waitLoaded(plr)
	if plr.Parent then sendData(plr, true) end
end)

Players.PlayerRemoving:Connect(function(plr)
	abortCharge(plr, "left")
	state[plr] = nil
end)

-- ═════ API para NPC (ver AbilityApi) ═════
local npcSide = {}
function Api.kiBlast(char, dir)
	local root = char:FindFirstChild("HumanoidRootPart")
	if not root or not isAlive(char) or dir.Magnitude < 0.1 then return end
	npcSide[char] = -(npcSide[char] or 1)
	launchKiBlast(char, root, dir.Unit, npcSide[char])
end

-- Carga hasta `chargeSeconds` y lanza hacia getDir() (se pide al disparar). Si fireEarly()
-- devuelve true, dispara ya con lo que lleve cargado. Espera a que el haz (o el choque) termine.
function Api.kame(char, chargeSeconds, getDir, fireEarly)
	local root = char:FindFirstChild("HumanoidRootPart")
	if not root or not isAlive(char) then return false end
	startCharge:FireAllClients(char)
	local t0 = os.clock()
	while os.clock() - t0 < chargeSeconds do
		task.wait(0.1)
		if not isAlive(char) then
			chargeCancelled:FireAllClients(char)
			return false
		end
		if fireEarly and os.clock() - t0 > 0.5 and fireEarly() then break end
	end
	local dir = getDir()
	if not dir or dir.Magnitude < 0.1 then
		chargeCancelled:FireAllClients(char)
		return false
	end
	local rec = launchKame(char, nil, root, dir.Unit, CFG.powerFromCharge(os.clock() - t0))
	local waited = 0
	while not rec.done and char.Parent and waited < 15 do
		task.wait(0.1)
		waited = waited + 0.1
	end
	return true
end

Api.hurt = hurt -- (atacante, Humanoid, daño): respeta guardia y contraataque

function Api.damageNumber(pos, amount)
	damageNumber:FireAllClients(pos, amount)
end

Api.ready = true

print("[Kamehameha] Servidor listo: ki, Kamehameha, Genki Dama, ráfaga, teletransporte, vuelo, SSJ y choque de haces")
