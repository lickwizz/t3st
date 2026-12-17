-- delta_bloxstrike_panel.lua
-- Адаптированный под Delta Luau-скрипт для BloxStrike
-- Все зависящие от сборки пути/имена вынесены в Config.Resolver и не заявлены как проверенные.

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Lighting = game:GetService("Lighting")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local CoreGui = game:GetService("CoreGui")

local LocalPlayer = Players.LocalPlayer
local Camera = Workspace.CurrentCamera

local function resolveExecFn(name)
    local env = (type(getgenv) == "function" and getgenv()) or getfenv()
    local fn = rawget(env, name)
    if fn == nil then
        fn = rawget(getfenv(), name)
    end
    return fn
end

local fnGetHui = resolveExecFn("gethui")
local fnHookMetamethod = resolveExecFn("hookmetamethod")
local fnGetNamecallMethod = resolveExecFn("getnamecallmethod")
local fnCheckCaller = resolveExecFn("checkcaller")
local fnGetGc = resolveExecFn("getgc")
local fnMouse1Click = resolveExecFn("mouse1click")
local fnSetFpsCap = resolveExecFn("setfpscap")
local fnSetHiddenProperty = resolveExecFn("sethiddenproperty")
local drawingApi = resolveExecFn("Drawing")

local State = {
    MenuOpen = true,
    FpsBoost = false,
    EspEnabled = false,
    AimbotEnabled = false,
    SilentAimEnabled = false,
    FovRadius = 140,
    ShowFov = true,
    TriggerbotEnabled = false,
    WallshotEnabled = false,
    NoRecoilEnabled = false,
    InfAmmoEnabled = false,
    ThirdPersonEnabled = false,
    ThirdPersonDistance = 8,
    SpinbotEnabled = false,
    SpinSpeed = 25,
    AimPart = "Head",
    AimKey = Enum.UserInputType.MouseButton2,
    TriggerKey = Enum.KeyCode.T,
    TriggerHoldActive = false,
    SpinYaw = 0,
    Unloaded = false,
}

-- Единственный блок зависящих от сборки значений/эвристик.
-- Статус: НЕ ПРОВЕРЕНО на текущей сборке BloxStrike.
local Config = {
    Resolver = {
        PlayersFolderPath = nil, -- Не проверено на сборке
        EnemyTeamAttribute = nil, -- Не проверено на сборке
        WeaponConfigModule = nil, -- Не проверено на сборке
        RecoilMultipliers = { "Recoil", "KickBack", "CameraShake", "Spread" }, -- Эвристика, не проверено
        AmmoKeys = { "Ammo", "CurrentAmmo", "Clip", "Magazine" }, -- Эвристика, не проверено
        ShootRemoteName = nil, -- Не проверено на сборке
    },
    Limits = {
        MaxEspObjects = 32,
        MaxWallshotDistance = 1000,
        MinFov = 20,
        MaxFov = 600,
        MaxGcScan = 4000,
    },
}

local function isFiniteNumber(n)
    return type(n) == "number" and n == n and n > -math.huge and n < math.huge
end

local function isValidVector3(v)
    return typeof(v) == "Vector3"
        and isFiniteNumber(v.X)
        and isFiniteNumber(v.Y)
        and isFiniteNumber(v.Z)
        and v.Magnitude < 1e6
end

local function resolveUiParent()
    if type(fnGetHui) == "function" then
        local ok, hui = pcall(fnGetHui)
        if ok and typeof(hui) == "Instance" then
            return hui
        end
    end
    local okCore, testGui = pcall(function()
        local f = Instance.new("Folder")
        f.Name = "DeltaUiProbe"
        f.Parent = CoreGui
        f:Destroy()
        return CoreGui
    end)
    if okCore and testGui then
        return CoreGui
    end
    return LocalPlayer:WaitForChild("PlayerGui")
end

local function refreshCamera()
    if Workspace.CurrentCamera then
        Camera = Workspace.CurrentCamera
    end
end

local function isEnemy(player)
    if not player or player == LocalPlayer then
        return false
    end
    if LocalPlayer.Team and player.Team then
        return player.Team ~= LocalPlayer.Team
    end
    return true
end

local function getCharacterRootAndHead(player)
    local char = player and player.Character
    if not char then
        return nil, nil, nil
    end
    local humanoid = char:FindFirstChildOfClass("Humanoid")
    local root = char:FindFirstChild("HumanoidRootPart")
    local head = char:FindFirstChild("Head")
    if not humanoid or humanoid.Health <= 0 or not root or not head then
        return nil, nil, nil
    end
    if not isValidVector3(root.Position) or not isValidVector3(head.Position) then
        return nil, nil, nil
    end
    return char, root, head
end

-- Диагностика среды Delta и поиск ориентиров BloxStrike в консоль
local function scanBloxStrikeHints()
    print("[SwAp/Delta] --- API & Environment Probe (unverified build snapshot) ---")
    local probes = {
        { "gethui", fnGetHui },
        { "hookmetamethod", fnHookMetamethod },
        { "getnamecallmethod", fnGetNamecallMethod },
        { "checkcaller", fnCheckCaller },
        { "getgc", fnGetGc },
        { "mouse1click", fnMouse1Click },
        { "setfpscap", fnSetFpsCap },
        { "sethiddenproperty", fnSetHiddenProperty },
        { "Drawing", drawingApi },
    }
    for _, item in ipairs(probes) do
        print(string.format("[SwAp/Delta] API %-18s = %s", item[1], type(item[2])))
    end

    local wsChildren = {}
    for _, child in ipairs(Workspace:GetChildren()) do
        table.insert(wsChildren, child.Name .. ":" .. child.ClassName)
    end
    print("[SwAp/Delta] Workspace children (" .. #wsChildren .. "): " .. table.concat(wsChildren, ", "))

    local remoteNames = {}
    for _, inst in ipairs(ReplicatedStorage:GetDescendants()) do
        if inst:IsA("RemoteEvent") or inst:IsA("RemoteFunction") then
            table.insert(remoteNames, inst:GetFullName() .. " (" .. inst.ClassName .. ")")
            if #remoteNames >= 25 then
                break
            end
        end
    end
    print("[SwAp/Delta] Remotes sample (" .. #remoteNames .. "): " .. table.concat(remoteNames, " | "))

    if type(fnGetGc) == "function" then
        local ok, gc = pcall(fnGetGc, true)
        if ok and type(gc) == "table" then
            local matchedTables = 0
            local limit = math.min(#gc, Config.Limits.MaxGcScan)
            for i = 1, limit do
                local obj = gc[i]
                if type(obj) == "table" then
                    local hits = {}
                    for _, k in ipairs(Config.Resolver.RecoilMultipliers) do
                        if rawget(obj, k) ~= nil then
                            table.insert(hits, k)
                        end
                    end
                    for _, k in ipairs(Config.Resolver.AmmoKeys) do
                        if rawget(obj, k) ~= nil then
                            table.insert(hits, k)
                        end
                    end
                    if #hits > 0 then
                        matchedTables += 1
                        if matchedTables <= 12 then
                            print("[SwAp/Delta] GC table hit #" .. matchedTables .. " keys: " .. table.concat(hits, ", "))
                        end
                    end
                end
            end
            print("[SwAp/Delta] GC scan finished (scanned " .. limit .. " objs, hits=" .. matchedTables .. ")")
        end
    end
end

-- 1. FPS BOOST
local savedLighting = nil
local savedTerrainDecoration = nil
local fpsCache = {}

local function applyFpsBoost(enabled)
    if enabled then
        if not savedLighting then
            savedLighting = {
                GlobalShadows = Lighting.GlobalShadows,
                Brightness = Lighting.Brightness,
                EnvironmentDiffuseScale = Lighting.EnvironmentDiffuseScale,
                EnvironmentSpecularScale = Lighting.EnvironmentSpecularScale,
            }
        end
        pcall(function()
            Lighting.GlobalShadows = false
            Lighting.EnvironmentDiffuseScale = 0
            Lighting.EnvironmentSpecularScale = 0
        end)

        for _, obj in ipairs(Lighting:GetChildren()) do
            if obj:IsA("PostEffect") or obj:IsA("Atmosphere") then
                fpsCache[obj] = obj.Enabled
                pcall(function()
                    obj.Enabled = false
                end)
            end
        end

        local terrain = Workspace:FindFirstChildOfClass("Terrain")
        if terrain and type(fnSetHiddenProperty) == "function" then
            pcall(function()
                savedTerrainDecoration = terrain.Decoration
                fnSetHiddenProperty(terrain, "Decoration", false)
            end)
        end

        if type(fnSetFpsCap) == "function" then
            pcall(fnSetFpsCap, 240)
        end
    else
        if savedLighting then
            pcall(function()
                Lighting.GlobalShadows = savedLighting.GlobalShadows
                Lighting.EnvironmentDiffuseScale = savedLighting.EnvironmentDiffuseScale
                Lighting.EnvironmentSpecularScale = savedLighting.EnvironmentSpecularScale
            end)
        end
        for obj, prev in pairs(fpsCache) do
            if obj and obj.Parent then
                pcall(function()
                    obj.Enabled = prev
                end)
            end
        end
        table.clear(fpsCache)

        local terrain = Workspace:FindFirstChildOfClass("Terrain")
        if terrain and savedTerrainDecoration ~= nil and type(fnSetHiddenProperty) == "function" then
            pcall(function()
                fnSetHiddenProperty(terrain, "Decoration", savedTerrainDecoration)
            end)
        end
    end
end

-- 2. ESP (Drawing API)
local hasDrawing = (type(drawingApi) == "table" and type(drawingApi.new) == "function")
local espPool = {}

local function createEspEntry()
    if not hasDrawing then
        return nil
    end
    local okBox, box = pcall(drawingApi.new, "Square")
    local okLabel, label = pcall(drawingApi.new, "Text")
    if not okBox or not okLabel or not box or not label then
        return nil
    end
    box.Visible = false
    box.Thickness = 1.5
    box.Filled = false
    box.Color = Color3.fromRGB(255, 70, 70)

    label.Visible = false
    label.Size = 14
    label.Center = true
    label.Outline = true
    label.Color = Color3.fromRGB(255, 255, 255)

    return { box = box, label = label }
end

local function hideEspEntry(entry)
    if not entry then
        return
    end
    pcall(function()
        if entry.box then entry.box.Visible = false end
        if entry.label then entry.label.Visible = false end
    end)
end

local function destroyEspEntry(entry)
    if not entry then
        return
    end
    pcall(function()
        if entry.box then entry.box:Remove() end
        if entry.label then entry.label:Remove() end
    end)
end

local function clearAllEsp()
    for _, entry in pairs(espPool) do
        hideEspEntry(entry)
    end
end

local function removeAllEsp()
    for plr, entry in pairs(espPool) do
        destroyEspEntry(entry)
        espPool[plr] = nil
    end
end

local function updateEsp()
    if not hasDrawing or not State.EspEnabled or State.Unloaded then
        clearAllEsp()
        return
    end
    refreshCamera()
    if not Camera then
        clearAllEsp()
        return
    end

    local activePlayers = {}
    for _, plr in ipairs(Players:GetPlayers()) do
        if isEnemy(plr) then
            table.insert(activePlayers, plr)
            if #activePlayers >= Config.Limits.MaxEspObjects then
                break
            end
        end
    end

    for plr, entry in pairs(espPool) do
        if plr.Parent ~= Players or not State.EspEnabled then
            destroyEspEntry(entry)
            espPool[plr] = nil
        end
    end

    for _, plr in ipairs(activePlayers) do
        espPool[plr] = espPool[plr] or createEspEntry()
        local entry = espPool[plr]
        local _, root, head = getCharacterRootAndHead(plr)
        if not entry or not root or not head then
            hideEspEntry(entry)
        else
            local topPos, topOnScreen = Camera:WorldToViewportPoint(head.Position + Vector3.new(0, 0.6, 0))
            local botPos, botOnScreen = Camera:WorldToViewportPoint(root.Position - Vector3.new(0, 3, 0))

            if topOnScreen and botOnScreen and topPos.Z > 0 and botPos.Z > 0 then
                local height = math.max(8, math.abs(botPos.Y - topPos.Y))
                local width = math.max(6, height * 0.55)
                local centerX = (topPos.X + botPos.X) * 0.5

                pcall(function()
                    entry.box.Size = Vector2.new(width, height)
                    entry.box.Position = Vector2.new(centerX - width * 0.5, topPos.Y)
                    entry.box.Visible = true

                    local dist = math.floor((root.Position - Camera.CFrame.Position).Magnitude)
                    entry.label.Text = string.format("%s [%dm]", plr.Name, dist)
                    entry.label.Position = Vector2.new(centerX, topPos.Y - 16)
                    entry.label.Visible = true
                end)
            else
                hideEspEntry(entry)
            end
        end
    end
end

-- FOV CIRCLE
local fovCircle = nil
if hasDrawing then
    local ok, c = pcall(drawingApi.new, "Circle")
    if ok and c then
        fovCircle = c
        fovCircle.Visible = false
        fovCircle.Thickness = 1.5
        fovCircle.NumSides = 64
        fovCircle.Filled = false
        fovCircle.Color = Color3.fromRGB(0, 220, 140)
    end
end

local function updateFovCircle()
    if not fovCircle or State.Unloaded then
        return
    end
    refreshCamera()
    local show = State.ShowFov and State.FovRadius > 0 and (State.AimbotEnabled or State.SilentAimEnabled)
    pcall(function()
        fovCircle.Visible = show
        if show and Camera then
            local vp = Camera.ViewportSize
            fovCircle.Position = Vector2.new(vp.X * 0.5, vp.Y * 0.5)
            fovCircle.Radius = State.FovRadius
        end
    end)
end

-- ПОИСК ЦЕЛИ В FOV (общий для Aimbot и Silent Aim)
local function getBestTargetInFov()
    refreshCamera()
    if not Camera then
        return nil
    end
    local vp = Camera.ViewportSize
    local screenCenter = Vector2.new(vp.X * 0.5, vp.Y * 0.5)
    local bestDist = State.FovRadius
    local bestPart = nil

    for _, plr in ipairs(Players:GetPlayers()) do
        if isEnemy(plr) then
            local char, _, head = getCharacterRootAndHead(plr)
            if char and head then
                local part = (State.AimPart == "HumanoidRootPart" and char:FindFirstChild("HumanoidRootPart")) or head
                if part and part:IsA("BasePart") and isValidVector3(part.Position) then
                    local screenPos, onScreen = Camera:WorldToViewportPoint(part.Position)
                    if onScreen and screenPos.Z > 0 then
                        local d = (Vector2.new(screenPos.X, screenPos.Y) - screenCenter).Magnitude
                        if d <= bestDist then
                            bestDist = d
                            bestPart = part
                        end
                    end
                end
            end
        end
    end

    return bestPart
end

-- 3 & 7. SILENT AIM + AIMBOT
local activeSilentTarget = nil

local function applyAimbot()
    if not State.AimbotEnabled or State.Unloaded then
        return
    end
    if not UserInputService:IsMouseButtonPressed(State.AimKey) then
        return
    end
    local targetPart = getBestTargetInFov()
    if not targetPart then
        return
    end
    refreshCamera()
    if not Camera then
        return
    end

    local currentCf = Camera.CFrame
    local desiredCf = CFrame.lookAt(currentCf.Position, targetPart.Position)
    Camera.CFrame = currentCf:Lerp(desiredCf, 0.35)
end

local function updateSilentAim()
    if not State.SilentAimEnabled or State.Unloaded then
        activeSilentTarget = nil
        return
    end
    activeSilentTarget = getBestTargetInFov()
end

if type(fnHookMetamethod) == "function" and type(fnGetNamecallMethod) == "function" then
    pcall(function()
        local oldNamecall
        oldNamecall = fnHookMetamethod(game, "__namecall", function(self, ...)
            if State.Unloaded then
                return oldNamecall(self, ...)
            end
            local isScriptCall = (type(fnCheckCaller) == "function") and fnCheckCaller()
            local method = fnGetNamecallMethod()
            if not isScriptCall and (method == "FireServer" or method == "InvokeServer") then
                if State.SilentAimEnabled and activeSilentTarget and isValidVector3(activeSilentTarget.Position) then
                    -- Не проверено на сборке: структура аргументов удалённого вызова выстрела в BloxStrike.
                    local args = { ... }
                    local modified = false
                    for i, v in ipairs(args) do
                        if typeof(v) == "Vector3" then
                            args[i] = activeSilentTarget.Position
                            modified = true
                        end
                    end
                    if modified then
                        return oldNamecall(self, unpack(args))
                    end
                end
            end
            return oldNamecall(self, ...)
        end)
    end)
end

-- 4. TRIGGERBOT
local lastTriggerTime = 0

local function updateTriggerbot()
    if not State.TriggerbotEnabled or not State.TriggerHoldActive or State.Unloaded then
        return
    end
    if os.clock() - lastTriggerTime < 0.08 then
        return
    end
    refreshCamera()
    if not Camera then
        return
    end

    local rayParams = RaycastParams.new()
    rayParams.FilterType = Enum.RaycastFilterType.Exclude
    rayParams.FilterDescendantsInstances = { LocalPlayer.Character }

    local origin = Camera.CFrame.Position
    local direction = Camera.CFrame.LookVector * 500
    local result = Workspace:Raycast(origin, direction, rayParams)

    if result and result.Instance then
        local model = result.Instance:FindFirstAncestorOfClass("Model")
        local hitPlayer = model and Players:GetPlayerFromCharacter(model)
        if hitPlayer and isEnemy(hitPlayer) then
            lastTriggerTime = os.clock()
            if type(fnMouse1Click) == "function" then
                pcall(fnMouse1Click)
            end
        end
    end
end

-- 5. WALLSHOT (локальный расчёт луча без препятствий; серверная валидация не проверена)
local function computeWallshotRay(origin, targetPos)
    if not State.WallshotEnabled or State.Unloaded then
        return nil
    end
    if not isValidVector3(origin) or not isValidVector3(targetPos) then
        return nil
    end
    local delta = targetPos - origin
    local dist = delta.Magnitude
    if dist <= 0 or dist > Config.Limits.MaxWallshotDistance then
        return nil
    end
    return Ray.new(origin, delta.Unit * dist)
end

-- 6 & 8. NO RECOIL & INFINITE AMMO (ограниченный скан GC по эвристическим ключам; не проверено на сборке)
local function scanAndPatchWeaponTables()
    if type(fnGetGc) ~= "function" or State.Unloaded then
        return
    end
    local ok, gcObjects = pcall(fnGetGc, true)
    if not ok or type(gcObjects) ~= "table" then
        return
    end

    local limit = math.min(#gcObjects, Config.Limits.MaxGcScan)
    for i = 1, limit do
        local obj = gcObjects[i]
        if type(obj) == "table" then
            if State.NoRecoilEnabled then
                for _, key in ipairs(Config.Resolver.RecoilMultipliers) do
                    local val = rawget(obj, key)
                    if type(val) == "number" and val ~= 0 then
                        pcall(rawset, obj, key, 0)
                    elseif typeof(val) == "Vector3" then
                        pcall(rawset, obj, key, Vector3.zero)
                    end
                end
            end

            if State.InfAmmoEnabled then
                for _, key in ipairs(Config.Resolver.AmmoKeys) do
                    local val = rawget(obj, key)
                    if type(val) == "number" and val >= 0 and val < 999 then
                        pcall(rawset, obj, key, 999)
                    end
                end
            end
        end
    end
end

-- 9. THIRD PERSON & SPINBOT
local function applyThirdPerson()
    if State.Unloaded then
        return
    end
    local char = LocalPlayer.Character
    local humanoid = char and char:FindFirstChildOfClass("Humanoid")
    if not humanoid then
        return
    end
    if State.ThirdPersonEnabled then
        pcall(function()
            LocalPlayer.CameraMode = Enum.CameraMode.Classic
        end)
        humanoid.CameraOffset = Vector3.new(0, 0, State.ThirdPersonDistance)
    else
        humanoid.CameraOffset = Vector3.zero
    end
end

local function applySpinbot(dt)
    if not State.SpinbotEnabled or State.Unloaded then
        return
    end
    local char = LocalPlayer.Character
    local humanoid = char and char:FindFirstChildOfClass("Humanoid")
    local root = char and char:FindFirstChild("HumanoidRootPart")
    if not humanoid or not root or humanoid.Health <= 0 then
        return
    end
    humanoid.AutoRotate = false
    State.SpinYaw = (State.SpinYaw + State.SpinSpeed * dt * 10) % 360
    local pos = root.Position
    if isValidVector3(pos) then
        root.CFrame = CFrame.new(pos) * CFrame.Angles(0, math.rad(State.SpinYaw), 0)
    end
end

-- UI PANEL (Delta-friendly parent: gethui -> CoreGui -> PlayerGui)
local screenGui = Instance.new("ScreenGui")
screenGui.Name = "SwApDeltaBloxStrikePanel"
screenGui.ResetOnSpawn = false
screenGui.Parent = resolveUiParent()

local mainFrame = Instance.new("Frame")
mainFrame.Size = UDim2.fromOffset(310, 420)
mainFrame.Position = UDim2.fromOffset(24, 80)
mainFrame.BackgroundColor3 = Color3.fromRGB(20, 22, 27)
mainFrame.BorderSizePixel = 0
mainFrame.Active = true
mainFrame.Draggable = true
mainFrame.Parent = screenGui

local titleLabel = Instance.new("TextLabel")
titleLabel.Size = UDim2.new(1, 0, 0, 32)
titleLabel.BackgroundColor3 = Color3.fromRGB(32, 36, 44)
titleLabel.TextColor3 = Color3.fromRGB(240, 244, 248)
titleLabel.Text = "SwAp | BloxStrike (Delta) [RightShift]"
titleLabel.Font = Enum.Font.Code
titleLabel.TextSize = 12
titleLabel.Parent = mainFrame

local listFrame = Instance.new("ScrollingFrame")
listFrame.Size = UDim2.new(1, -16, 1, -44)
listFrame.Position = UDim2.fromOffset(8, 38)
listFrame.BackgroundTransparency = 1
listFrame.CanvasSize = UDim2.fromOffset(0, 480)
listFrame.ScrollBarThickness = 4
listFrame.Parent = mainFrame

local layout = Instance.new("UIListLayout")
layout.Padding = UDim.new(0, 6)
layout.Parent = listFrame

local function addToggle(labelText, getter, setter)
    local btn = Instance.new("TextButton")
    btn.Size = UDim2.new(1, 0, 0, 28)
    btn.Font = Enum.Font.Code
    btn.TextSize = 12
    btn.TextColor3 = Color3.fromRGB(255, 255, 255)
    btn.Parent = listFrame

    local function refreshText()
        local active = getter()
        btn.Text = string.format("[%s] %s", active and "ON" or "OFF", labelText)
        btn.BackgroundColor3 = active and Color3.fromRGB(38, 110, 72) or Color3.fromRGB(45, 49, 58)
    end

    refreshText()
    btn.MouseButton1Click:Connect(function()
        setter(not getter())
        refreshText()
    end)
end

local scanBtn = Instance.new("TextButton")
scanBtn.Size = UDim2.new(1, 0, 0, 28)
scanBtn.Font = Enum.Font.Code
scanBtn.TextSize = 12
scanBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
scanBtn.BackgroundColor3 = Color3.fromRGB(58, 72, 110)
scanBtn.Text = "[RUN] Scan BloxStrike (Console)"
scanBtn.Parent = listFrame
scanBtn.MouseButton1Click:Connect(scanBloxStrikeHints)

addToggle("FPS Boost", function() return State.FpsBoost end, function(v)
    State.FpsBoost = v
    applyFpsBoost(v)
end)
addToggle("ESP", function() return State.EspEnabled end, function(v)
    State.EspEnabled = v
    if not v then clearAllEsp() end
end)
addToggle("Aimbot (RMB)", function() return State.AimbotEnabled end, function(v) State.AimbotEnabled = v end)
addToggle("Silent Aim", function() return State.SilentAimEnabled end, function(v) State.SilentAimEnabled = v end)
addToggle("Show FOV", function() return State.ShowFov end, function(v) State.ShowFov = v end)
addToggle("Triggerbot (Hold T)", function() return State.TriggerbotEnabled end, function(v) State.TriggerbotEnabled = v end)
addToggle("Wallshot Ray", function() return State.WallshotEnabled end, function(v) State.WallshotEnabled = v end)
addToggle("No Recoil (GC)", function() return State.NoRecoilEnabled end, function(v)
    State.NoRecoilEnabled = v
    if v then scanAndPatchWeaponTables() end
end)
addToggle("Inf Ammo (GC)", function() return State.InfAmmoEnabled end, function(v)
    State.InfAmmoEnabled = v
    if v then scanAndPatchWeaponTables() end
end)
addToggle("Third Person", function() return State.ThirdPersonEnabled end, function(v)
    State.ThirdPersonEnabled = v
    applyThirdPerson()
end)
addToggle("Spinbot", function() return State.SpinbotEnabled end, function(v)
    State.SpinbotEnabled = v
    if not v then
        local char = LocalPlayer.Character
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        if hum then hum.AutoRotate = true end
    end
end)

local connections = {}

local function cleanupAll()
    if State.Unloaded then
        return
    end
    State.Unloaded = true
    for _, conn in ipairs(connections) do
        pcall(function() conn:Disconnect() end)
    end
    table.clear(connections)

    local char = LocalPlayer and LocalPlayer.Character
    local humanoid = char and char:FindFirstChildOfClass("Humanoid")
    if humanoid then
        pcall(function()
            humanoid.CameraOffset = Vector3.zero
            humanoid.AutoRotate = true
        end)
    end
    if State.FpsBoost then
        applyFpsBoost(false)
    end
    removeAllEsp()
    if fovCircle then
        pcall(function() fovCircle:Remove() end)
        fovCircle = nil
    end
    if screenGui then
        pcall(function() screenGui:Destroy() end)
    end
end

table.insert(connections, UserInputService.InputBegan:Connect(function(input, gameProcessed)
    if State.Unloaded then
        return
    end
    if input.KeyCode == Enum.KeyCode.RightShift then
        State.MenuOpen = not State.MenuOpen
        mainFrame.Visible = State.MenuOpen
    elseif not gameProcessed and input.KeyCode == State.TriggerKey then
        State.TriggerHoldActive = true
    end
end))

table.insert(connections, UserInputService.InputEnded:Connect(function(input)
    if State.Unloaded then
        return
    end
    if input.KeyCode == State.TriggerKey then
        State.TriggerHoldActive = false
    end
end))

table.insert(connections, LocalPlayer.AncestryChanged:Connect(function(_, parent)
    if not parent then
        cleanupAll()
    end
end))

table.insert(connections, RunService.RenderStepped:Connect(function(dt)
    if State.Unloaded or not LocalPlayer or LocalPlayer.Parent ~= Players then
        return
    end
    updateFovCircle()
    updateEsp()
    updateSilentAim()
    applyAimbot()
    updateTriggerbot()
    applyThirdPerson()
    applySpinbot(dt)
    if State.NoRecoilEnabled or State.InfAmmoEnabled then
        scanAndPatchWeaponTables()
    end
end))
