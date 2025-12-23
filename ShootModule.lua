local Shoot = {}
Shoot.__index = Shoot

local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Players = game:GetService("Players")

function Shoot.new(tool, settings, events)
	local self = setmetatable({}, Shoot)

	self.Tool = tool
	self.Settings = settings
	self.Events = events
	self.Player = Players.LocalPlayer
	self.Camera = workspace.CurrentCamera

	self.CurrentAmmo = settings.Ammo.MagazineSize
	self.ReserveAmmo = settings.Ammo.UseStoredAmmo and settings.Ammo.StoredAmmo or settings.Ammo.MagazineSize
	
	self.IsFiring = false
	self.IsReloading = false
	self.IsCheckingAmmo = false
	self.AmmoCheckActive = false
	self.LastFireTime = 0

	self.CurrentRecoilX = 0
	self.CurrentRecoilY = 0
	self.TargetRecoilX = 0
	self.TargetRecoilY = 0

	self.Tracks = {
		Idle = nil,
		Fire = nil,
		Reload = nil,
		CheckAmmo = nil,
		CheckAmmoIdle = nil,
		Equip = nil
	}
	self.AmmoBillboard = nil

	return self
end

function Shoot:LoadTrack(animator, name, id, looped)
	if not id or not animator then return end

	local strId = tostring(id)
	local finalId = strId

	if tonumber(strId) then
		finalId = "rbxassetid://" .. strId
	elseif not string.find(strId, "rbxassetid://") then
		finalId = "rbxassetid://" .. strId
	end
	
	if finalId == "rbxassetid://" then return end

	local anim = Instance.new("Animation")
	anim.AnimationId = finalId

	-- Obsługa błędów ładowania
	local success, track = pcall(function()
		return animator:LoadAnimation(anim)
	end)

	if success and track then
		if looped then track.Looped = true end
		self.Tracks[name] = track
	else
		warn("GunSystem: Failed to load animation [" .. name .. "] with ID: " .. finalId)
	end
end

function Shoot:ApplyRecoil(aimAlpha)
	if not self.Settings.Recoil.Enabled then return end

	local recoilReduction = self.Settings.Recoil.AimRecoilReduction or 0.5
	local aimRecoilMultiplier = 1 - (aimAlpha * recoilReduction)

	local verticalRecoil = math.random() *
		(self.Settings.Recoil.CameraKick.Vertical.Max - self.Settings.Recoil.CameraKick.Vertical.Min) +
		self.Settings.Recoil.CameraKick.Vertical.Min
	local horizontalRecoil = math.random() *
		(self.Settings.Recoil.CameraKick.Horizontal.Max - self.Settings.Recoil.CameraKick.Horizontal.Min) +
		self.Settings.Recoil.CameraKick.Horizontal.Min

	verticalRecoil *= aimRecoilMultiplier
	horizontalRecoil *= aimRecoilMultiplier

	self.TargetRecoilX += verticalRecoil
	self.TargetRecoilY += horizontalRecoil

	local start = tick()
	local conn
	conn = RunService.RenderStepped:Connect(function()
		if tick() - start > self.Settings.Recoil.CameraShake.Duration then
			conn:Disconnect()
			return
		end
		local aimShakeMultiplier = 1 - (aimAlpha * recoilReduction)
		local shake = Vector3.new(
			(math.random() - 0.5) * self.Settings.Recoil.CameraShake.Intensity * aimShakeMultiplier,
			(math.random() - 0.5) * self.Settings.Recoil.CameraShake.Intensity * aimShakeMultiplier,
			0
		)
		self.Camera.CFrame *= CFrame.new(shake)
	end)
end

function Shoot:UpdateRecoil(dt)
	if not self.Settings.Recoil.Enabled then return end

	local lerpSpeed = 15 * dt
	self.CurrentRecoilX = self.CurrentRecoilX + (self.TargetRecoilX - self.CurrentRecoilX) * lerpSpeed
	self.CurrentRecoilY = self.CurrentRecoilY + (self.TargetRecoilY - self.CurrentRecoilY) * lerpSpeed

	local recovery = self.Settings.Recoil.RecoverySpeed * dt
	self.TargetRecoilX = self.TargetRecoilX - (self.TargetRecoilX * recovery)
	self.TargetRecoilY = self.TargetRecoilY - (self.TargetRecoilY * recovery)

	if math.abs(self.TargetRecoilX) < 0.01 then self.TargetRecoilX = 0 end
	if math.abs(self.TargetRecoilY) < 0.01 then self.TargetRecoilY = 0 end
	if math.abs(self.CurrentRecoilX) < 0.01 then self.CurrentRecoilX = 0 end
	if math.abs(self.CurrentRecoilY) < 0.01 then self.CurrentRecoilY = 0 end

	if self.CurrentRecoilX ~= 0 or self.CurrentRecoilY ~= 0 then
		self.Camera.CFrame = self.Camera.CFrame * CFrame.Angles(math.rad(self.CurrentRecoilX), math.rad(self.CurrentRecoilY), 0)
	end
end

function Shoot:Reload()
	if self.IsReloading then return end
	if self.CurrentAmmo < self.Settings.Ammo.MagazineSize and (not self.Settings.Ammo.UseStoredAmmo or self.ReserveAmmo > 0) then
		self.IsReloading = true
		self.Events.ReloadEvent:FireServer()
		if self.Tracks.Reload and not self.Tracks.Reload.IsPlaying then self.Tracks.Reload:Play() end
	end
end

function Shoot:ToggleAmmoCheck(isEquipped)
	if self.Player.Character and self.Player.Character:FindFirstChild("HumanoidRootPart") and self.Player.Character.HumanoidRootPart.Velocity.Magnitude > 11 then return end
	if self.IsReloading or not isEquipped then return end
	if self.IsCheckingAmmo then return end

	if not self.AmmoCheckActive then
		self.AmmoCheckActive = true
		self.IsCheckingAmmo = true

		task.spawn(function()
			if self.Tracks.Idle and self.Tracks.Idle.IsPlaying then
				self.Tracks.Idle:Stop()
			end

			if self.Tracks.CheckAmmo then
				self.Tracks.CheckAmmo:Play()
				self.Tracks.CheckAmmo.Stopped:Wait()
			end

			if not isEquipped then
				self.IsCheckingAmmo = false
				self.AmmoCheckActive = false
				return
			end

			if self.Tracks.CheckAmmoIdle then
				self.Tracks.CheckAmmoIdle:Play()
			end

			local magPart = self.Tool:FindFirstChild("Mag")
			if magPart then
				local ammoGuiTemplate = ReplicatedStorage:FindFirstChild("Assets")
				if ammoGuiTemplate then
					ammoGuiTemplate = ammoGuiTemplate:FindFirstChild("Ammo")
					if ammoGuiTemplate and ammoGuiTemplate:IsA("BillboardGui") then
						self.AmmoBillboard = ammoGuiTemplate:Clone()
						self.AmmoBillboard.Parent = magPart
						local frame = self.AmmoBillboard:FindFirstChild("Frame")
						if frame then
							local ammoLabel = frame:FindFirstChild("Ammo")
							if ammoLabel and ammoLabel:IsA("TextLabel") then
								ammoLabel.Text = tostring(self.CurrentAmmo) .. "/" .. tostring(self.Settings.Ammo.MagazineSize)
							end
						end
					end
				end
			end
			self.IsCheckingAmmo = false
		end)
	else
		self.IsCheckingAmmo = true
		task.spawn(function()
			if self.AmmoBillboard then
				self.AmmoBillboard:Destroy()
				self.AmmoBillboard = nil
			end

			if self.Tracks.CheckAmmoIdle and self.Tracks.CheckAmmoIdle.IsPlaying then
				self.Tracks.CheckAmmoIdle:Stop()
			end

			if self.Tracks.CheckAmmo then
				self.Tracks.CheckAmmo:Play()
				self.Tracks.CheckAmmo.TimePosition = self.Tracks.CheckAmmo.Length
				self.Tracks.CheckAmmo:AdjustSpeed(-1)
				self.Tracks.CheckAmmo.Stopped:Wait()
				self.Tracks.CheckAmmo:Stop()
				self.Tracks.CheckAmmo:AdjustSpeed(1)
			end

			if not isEquipped then
				self.IsCheckingAmmo = false
				self.AmmoCheckActive = false
				return
			end

			if self.Tracks.Idle and not self.Tracks.Idle.IsPlaying then
				self.Tracks.Idle:Play()
			end

			self.AmmoCheckActive = false
			self.IsCheckingAmmo = false
		end)
	end
end

function Shoot:Cleanup()
	self.IsFiring = false
	self.IsReloading = false
	self.CurrentRecoilX = 0
	self.CurrentRecoilY = 0
	self.TargetRecoilX = 0
	self.TargetRecoilY = 0
	self.AmmoCheckActive = false
	self.IsCheckingAmmo = false

	if self.AmmoBillboard then
		self.AmmoBillboard:Destroy()
		self.AmmoBillboard = nil
	end

	for _, track in pairs(self.Tracks) do
		if track and track.IsPlaying then track:Stop() end
	end
end

return Shoot
