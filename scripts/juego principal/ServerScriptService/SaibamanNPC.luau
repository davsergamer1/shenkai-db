-- Saibaman del campo de entrenamiento. La plantilla de arte se conserva a escala original.
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local Skills = require(ReplicatedStorage.SkillsConfig)
local Api = require(script.Parent.AbilityApi)
local Saibaman = {}
local targets = setmetatable({}, {__mode = "k"})
local HEIGHT = 3.4 -- ~1,2 m frente a los 5 studs de un adulto R6
local HALF = HEIGHT / 2
local FLAT = Vector3.new(1, 0, 1)
local function planar(v)
	return v * FLAT
end

-- Llamado por el servidor únicamente después de restar vida de verdad.
function Saibaman.onDamage(hum, character)
	if hum.Health > 0 and hum.Parent and hum.Parent:GetAttribute("EsSaibaman") then
		targets[hum] = character -- al reaparecer el jugador tendrá otro Character
	end
end

local function collider(m, name, size, pos, collide)
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.Transparency = 1
	p.CanCollide = collide
	p.CanTouch = false
	p.CFrame = CFrame.new(pos)
	p.Parent = m
	return p
end

local function weld(root, part)
	part.Massless = true
	local w = Instance.new("WeldConstraint")
	w.Part0, w.Part1 = root, part
	w.Parent = part
end

function Saibaman.prepare(m)
	local body = m.PrimaryPart
	m:ScaleTo(HEIGHT / body.Size.Y)
	m:SetAttribute("EsSaibaman", true)
	m.AnimationController:Destroy()
	m.AnimSaves:Destroy()
	m.InitialPoses:Destroy()
	body.Transparency = 1
	body.CFrame = CFrame.Angles(0, math.pi, 0)
	body.CanCollide, body.CanTouch, body.CanQuery = false, false, false
	local root = collider(m, "HumanoidRootPart", Vector3.new(1.6, 2, 1.45), Vector3.zero, true)
	root.RootPriority = 127
	local head = collider(m, "Head", Vector3.new(1.3, 1.18, 1.15), Vector3.new(0, 0.98, -0.39), false)
	weld(root, head)
	weld(root, body)
	m.PrimaryPart = root
	local hum = Instance.new("Humanoid")
	hum.RequiresNeck = false
	hum.AutomaticScalingEnabled = false
	hum.HipHeight = HALF - root.Size.Y / 2
	hum.Parent = m
	Instance.new("Animator", hum)
end

-- Giro físico: no reorientar el personaje de golpe al iniciar cada ataque.
local function steering(root)
	local attachment = Instance.new("Attachment")
	attachment.Name = "Direccion"
	attachment.Parent = root
	local turn = Instance.new("AlignOrientation")
	turn.Mode = Enum.OrientationAlignmentMode.OneAttachment
	turn.Attachment0 = attachment
	turn.CFrame = root.CFrame.Rotation
	turn.Responsiveness = 12
	turn.MaxAngularVelocity = 4.2
	turn.MaxTorque = 55000
	turn.Parent = root
	return turn
end

local function actions(m, hum, rng, turn)
	local tracks = {}
	for _, clip in m.Animaciones:GetChildren() do
		local track = hum.Animator:LoadAnimation(clip)
		track.Looped = clip:GetAttribute("Looped")
		track.Priority = Enum.AnimationPriority[clip:GetAttribute("Priority")]
		tracks[clip.Name] = track
	end
	tracks.Idle:Play(0.18, 1, rng:NextNumber(0.9, 1.14))
	TweenService:Create(m.Saibaman, TweenInfo.new(0.38), {Transparency = 0}):Play()
	hum.Died:Once(function()
		targets[hum] = nil
		turn.Enabled = false
		for _, t in tracks do t:Stop(0.15) end
		local root = m.HumanoidRootPart
		root.Anchored = true
		root.CanCollide, root.CanQuery, m.Head.CanQuery = false, false, false
		TweenService:Create(m.Saibaman, TweenInfo.new(0.55), {Transparency = 1}):Play()
	end)
	return tracks
end

-- Un solo ciclo de piernas. Al caminar se mezcla con el balanceo del reposo.
local function gait(track, speed)
	if speed < 0.7 then
		if track.IsPlaying then track:Stop(0.24) end
		return
	end
	local weight = math.clamp(0.32 + speed * 0.062, 0.45, 1)
	local rate = math.clamp(0.53 + speed * 0.103, 0.67, 2.15)
	if not track.IsPlaying then
		track:Play(0.23, weight, rate)
	else
		if math.abs(track.WeightTarget - weight) > 0.06 then track:AdjustWeight(weight, 0.16) end
		if math.abs(track.Speed - rate) > 0.05 then track:AdjustSpeed(rate) end
	end
end

function Saibaman.start(m, hum, root, home, leash)
	local rng = Random.new()
	local runSpeed = hum.WalkSpeed
	hum.AutoRotate = false
	local turn = steering(root)
	local tracks = actions(m, hum, rng, turn)
	local fx = ReplicatedStorage.KamehamehaRemotes.SkillFx
	local params = RaycastParams.new()
	params.FilterDescendantsInstances = {m}
	params.RespectCanCollide = true

	local function targetRoot()
		local char = targets[hum]
		if not char then return end
		local owner = Players:GetPlayerFromCharacter(char)
		local h = char:FindFirstChildOfClass("Humanoid")
		local p = char:FindFirstChild("HumanoidRootPart")
		if owner and owner.Character == char and char:IsDescendantOf(workspace)
			and h and h.Health > 0 and p and (p.Position - home).Magnitude <= leash
			and (root.Position - home).Magnitude <= leash then
			return p, h
		end
		targets[hum] = nil
	end

	-- Cambios de velocidad progresivos. La dirección de la mirada puede ser distinta
	-- a la de los pasos de recuperación, sin mover la raíz mediante CFrame.
	local velocity = Vector3.zero
	local function move(wanted, facing, dt)
		local change = wanted - velocity
		local step = (wanted.Magnitude < velocity.Magnitude and 46 or 32) * dt
		if change.Magnitude > step then change = change.Unit * step end
		velocity += change
		local speed = velocity.Magnitude
		hum.WalkSpeed = speed
		hum:Move(speed > 0.05 and velocity.Unit or Vector3.zero, false)
		if facing.Magnitude > 0.1 then
			turn.CFrame = CFrame.lookAt(Vector3.zero, facing)
		end
		gait(tracks.Carrera, math.min(speed, planar(root.AssemblyLinearVelocity).Magnitude))
	end

	local function clearStep(goal)
		local flat = planar(goal - root.Position)
		if workspace:Raycast(root.Position, flat, params) then return false end
		local hit = workspace:Raycast(root.Position + flat + Vector3.yAxis * 2, -Vector3.yAxis * 7, params)
		return hit and hit.Normal.Y > 0.7 and hit.Material ~= Enum.Material.Water
			and math.abs(hit.Position.Y - (root.Position.Y - HALF)) < 2.5
	end

	-- Mirar por delante del cuerpo, no solo desde su centro. Mantener el lado
	-- elegido al rodear una roca o un cactus para no oscilar de izquierda a derecha.
	local side, sideUntil = 1, 0
	local function avoid(wanted, facing, target, now)
		local speed = wanted.Magnitude
		if speed < 3.9 then return wanted, facing end
		local forward = wanted.Unit
		local distance = math.clamp(speed * 0.52, 3.5, 8)
		local function blocked(direction)
			local r = workspace:Spherecast(root.Position, 0.98, direction * distance, params)
			return r and not (target and r.Instance:IsDescendantOf(target.Parent))
		end
		if not blocked(forward) then return wanted, facing end
		local right = Vector3.new(-forward.Z, 0, forward.X)
		for _, angle in {0.75, 1.25, 1.75} do
			for _, sign in {side, -side} do
				if sign ~= side and now < sideUntil then continue end
				local heading = forward * math.cos(angle) + right * (sign * math.sin(angle))
				if not blocked(heading) and clearStep(root.Position + heading * distance) then
					side, sideUntil = sign, now + 0.8
					return heading * math.min(speed, 9), heading
				end
			end
		end
		return wanted * 0.3, facing
	end

	local goal, arrival, pace
	local pauseUntil = os.clock() + rng:NextNumber(0.6, 1.8)
	local gaze = planar(root.CFrame.LookVector)
	local function wander(now)
		local offset = planar(root.Position - home)
		if offset.Magnitude > 24 and goal ~= home then
			goal, pace, arrival = home, runSpeed * 0.78, now + 24
		end
		if not goal and now >= pauseUntil then
			for _ = 1, 6 do
				local angle = rng:NextNumber(-math.pi, math.pi)
				local spot = home + Vector3.new(math.cos(angle), 0, math.sin(angle)) * rng:NextNumber(6, 18)
				if planar(spot - root.Position).Magnitude > 7 and clearStep(spot) then
					goal, pace = spot, rng:NextNumber(4.1, 6.4)
					arrival = now + planar(spot - root.Position).Magnitude / pace + 2
					break
				end
			end
			pauseUntil = now + 1
		end
		if goal then
			local delta = planar(goal - root.Position)
			if delta.Magnitude > 0.85 and now < arrival then
				gaze = delta.Unit
				local alignment = math.clamp(root.CFrame.LookVector:Dot(gaze), 0.08, 1)
				return gaze * math.min(pace, delta.Magnitude * 2.7) * alignment, gaze
			end
			goal = nil
			pauseUntil = now + rng:NextNumber(1.3, 3.1)
			gaze = CFrame.Angles(0, rng:NextNumber(-0.8, 0.8), 0) * gaze
		end
		return Vector3.zero, gaze
	end

	local function hit(target, victim, reach, damage)
		local delta = target.Position - root.Position
		if delta.Magnitude > reach or delta:Dot(root.CFrame.LookVector) < -0.15 then return end
		local obstruction = workspace:Raycast(root.Position, delta, params)
		if obstruction and not obstruction.Instance:IsDescendantOf(target.Parent) then return end
		local before = victim.Health
		Api.hurt(m, victim, damage)
		if victim.Health < before then
			fx:FireAllClients(m, "melee_hit", root.Position, target.Position,
				{n = 1, guard = target.Parent:GetAttribute("Guarding"), victim = target.Parent, vel = Vector3.zero})
		end
	end

	local combo, ready, leapAt = 0, 0, 0
	local pending, opponent
	local sidestep = Vector3.zero
	local function attack(now, target, name, contact, reach, damage)
		local rate = rng:NextNumber(1.12, 1.23)
		tracks[name]:Play(0.15, 1, rate)
		pending = {target = target, at = now + contact / rate, reach = reach, damage = damage}
		ready = now + rng:NextNumber(1.55, 1.85)
		sidestep = Vector3.zero
	end
	local function fight(now, target, victim)
		local diff = target.Position - root.Position
		local flat = planar(diff)
		local dir = flat.Magnitude > 0.01 and flat.Unit or planar(root.CFrame.LookVector)
		local dist = diff.Magnitude
		if pending then
			if now >= pending.at then
				if pending.target == target then hit(target, victim, pending.reach, pending.damage) end
				pending = nil
				local side = Vector3.new(-dir.Z, 0, dir.X) * (rng:NextInteger(0, 1) == 0 and -1 or 1)
				sidestep = clearStep(root.Position + side * 3) and side or Vector3.zero
			end
			return dir * math.clamp((flat.Magnitude - 3.1) * 2.4, 0, 5), dir
		end
		if dist > 5.5 then
			if dist >= 10 and dist <= 18 and now >= leapAt and now >= ready then
				tracks.Salto:Play(0.16, 1, 1.6)
				leapAt, ready = now + 5, now + 0.87
			end
			return dir * math.clamp((flat.Magnitude - 3.4) * 2.7, 0, runSpeed), dir
		end
		if now >= ready and root.CFrame.LookVector:Dot(dir) > 0.68 then
			combo += 1
			if dist > 4.2 then
				attack(now, target, "Deslizamiento", 0.65, 6.1, Skills.melee.damage[3])
			elseif combo % 3 == 0 then
				attack(now, target, "Agarre", 0.8, 4.8, Skills.melee.damage[4])
			else
				attack(now, target, "Zarpazo", 0.54, 5, Skills.melee.damage[1])
			end
		end
		local recover = ready - now
		local lateral = recover > 0.25 and recover < 0.93 and sidestep * 3.7 or Vector3.zero
		return dir * math.clamp((flat.Magnitude - 3.5) * 3, -3, 4) + lateral, dir
	end

	task.spawn(function()
		while m.Parent and hum.Health > 0 do
			local dt = math.min(task.wait(0.05), 0.12)
			if not m.Parent or hum.Health <= 0 then break end
			turn.Enabled = not hum.PlatformStand
			if hum.PlatformStand then
				velocity, pending = Vector3.zero, nil
				hum:Move(Vector3.zero)
				gait(tracks.Carrera, 0)
				continue
			end
			local now = os.clock()
			local target, victim = targetRoot()
			if target ~= opponent then
				opponent, pending, combo = target, nil, 0
				sidestep = Vector3.zero
				goal, pauseUntil = nil, now + 0.65
			end
			local wanted, facing
			if target then
				wanted, facing = fight(now, target, victim)
			else
				wanted, facing = wander(now)
			end
			wanted, facing = avoid(wanted, facing, target, now)
			if hum.Health > 0 then move(wanted, facing, dt) end
		end
		targets[hum] = nil
	end)
end

return Saibaman
