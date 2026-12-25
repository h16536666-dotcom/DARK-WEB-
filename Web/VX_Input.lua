--[[
    VX_Input.lua — Unified Input (Keyboard WASD/Arrows/LeftShift + Gamepad + Mobile VehicleControls)
    Version: 3.1.0
]]

local VX = _G.VX
if not VX or not VX.Framework then
    error("[VX_Input] Requires VX_Kernel")
end

local Players          = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local Player           = Players.LocalPlayer

local Module = VX.Framework.Module.new({
    Name = "Input",
    Dependencies = { "Core", "Authority", "VehicleState" },
    Version = "3.1.0",
})

local GAMEPAD_DEADZONE = 0.12

function Module:Construct()
    -- Mobile UI button state
    self._uiAccel = false
    self._uiBrake = false
    self._uiLeft  = false
    self._uiRight = false

    -- Keyboard state
    self._kbAccel     = false
    self._kbBrake     = false
    self._kbLeft      = false
    self._kbRight     = false
    self._kbHandbrake = false

    -- Gamepad state
    self._gpAccel     = 0
    self._gpBrake     = 0
    self._gpSteer     = 0
    self._gpHandbrake = false

    -- Toggles & tracking
    self._clutch        = false
    self._active        = false
    self._lastThrottle  = 0
    self._lastSteer     = 0
    self._lastHandbrake = false

    self._globalConns = {}
    self._uiConns     = {}
    self._pcConns     = {}
end

function Module:Init(deps)
    self.core      = deps.Core
    self.authority = deps.Authority
    self.state     = deps.VehicleState
end

function Module:Start()
    _G.VX.Input = self
    self:_registerDiagnostics()

    table.insert(self._globalConns, _G.VX.bus:on("vehicle.stateChanged", function(evt)
        if not evt then return end
        if evt.to == "Ready" or evt.to == "Idle" then
            self:_activate()
        elseif evt.to == "Exiting" or evt.to == "Disabled" then
            self:_deactivate()
        end
    end))

    if self.authority and self.authority:getHandle() then
        self:_activate()
    end
end

function Module:Stop()
    self:_deactivate()
    for _, c in ipairs(self._globalConns) do
        if typeof(c) == "RBXScriptConnection" then
            c:Disconnect()
        elseif type(c) == "table" and c.Disconnect then
            c:Disconnect()
        end
    end
    self._globalConns = {}
    if _G.VX.Input == self then
        _G.VX.Input = nil
    end
end

function Module:heartbeat()
    return true
end

function Module:_registerDiagnostics()
    local D = _G.VX.diagnostics
    if not D then return end
    pcall(function()
        D.register("input.throttle", {
            fn = function() return { value = string.format("%.2f", self:getRawThrottle()), unit = "", status = "normal" } end,
            category = "Input",
        }, "Input")
        D.register("input.steer", {
            fn = function() return { value = string.format("%.2f", self:getRawSteer()), unit = "", status = "normal" } end,
            category = "Input",
        }, "Input")
        D.register("input.clutch", {
            fn = function() return { value = self._clutch and "OPEN" or "CLOSED", unit = "", status = self._clutch and "warn" or "normal" } end,
            category = "Input",
        }, "Input")
        D.register("input.handbrake", {
            fn = function() return { value = self:isHandbrakeHeld() and "ON" or "OFF", unit = "", status = self:isHandbrakeHeld() and "warn" or "normal" } end,
            category = "Input",
        }, "Input")
    end)
end

-- ==================== STATE RESET & ACTIVATE ====================

function Module:_clearAllInputs()
    self._uiAccel = false
    self._uiBrake = false
    self._uiLeft  = false
    self._uiRight = false

    self._kbAccel     = false
    self._kbBrake     = false
    self._kbLeft      = false
    self._kbRight     = false
    self._kbHandbrake = false

    self._gpAccel     = 0
    self._gpBrake     = 0
    self._gpSteer     = 0
    self._gpHandbrake = false

    self._clutch        = false
    self._lastThrottle  = 0
    self._lastSteer     = 0
    self._lastHandbrake = false
end

function Module:_clearKeyboard()
    self._kbAccel     = false
    self._kbBrake     = false
    self._kbLeft      = false
    self._kbRight     = false
    self._kbHandbrake = false
    self:_emitChanges()
end

function Module:_activate()
    if self._active then return end
    self._active = true
    self:_clearAllInputs()
    self:_bindPCInputs()
    task.spawn(function()
        self:_hookMobileControls()
    end)
end

function Module:_deactivate()
    if not self._active then return end
    self._active = false
    self:_unbindPCInputs()
    self:_unhookMobileControls()
    self:_clearAllInputs()
end

function Module:_emitChanges()
    local thr = self:getRawThrottle()
    if math.abs(thr - self._lastThrottle) > 0.01 then
        self._lastThrottle = thr
        if thr >= 0 then
            _G.VX.bus:emit("input.throttle", { value = thr })
        else
            _G.VX.bus:emit("input.brake", { value = math.abs(thr) })
        end
    end

    local str = self:getRawSteer()
    if math.abs(str - self._lastSteer) > 0.01 then
        self._lastSteer = str
        _G.VX.bus:emit("input.steer", { value = str })
    end

    local hb = self:isHandbrakeHeld()
    if hb ~= self._lastHandbrake then
        self._lastHandbrake = hb
        _G.VX.bus:emit("input.handbrake", { active = hb })
    end
end

-- ==================== PC KEYBOARD & GAMEPAD INPUTS ====================

function Module:_bindPCInputs()
    self:_unbindPCInputs()

    local function syncKeyboardFromKey(kc, isDown)
        if kc == Enum.KeyCode.W or kc == Enum.KeyCode.Up then
            self._kbAccel = isDown or UserInputService:IsKeyDown(Enum.KeyCode.W) or UserInputService:IsKeyDown(Enum.KeyCode.Up)
        elseif kc == Enum.KeyCode.S or kc == Enum.KeyCode.Down then
            self._kbBrake = isDown or UserInputService:IsKeyDown(Enum.KeyCode.S) or UserInputService:IsKeyDown(Enum.KeyCode.Down)
        elseif kc == Enum.KeyCode.A or kc == Enum.KeyCode.Left then
            self._kbLeft = isDown or UserInputService:IsKeyDown(Enum.KeyCode.A) or UserInputService:IsKeyDown(Enum.KeyCode.Left)
        elseif kc == Enum.KeyCode.D or kc == Enum.KeyCode.Right then
            self._kbRight = isDown or UserInputService:IsKeyDown(Enum.KeyCode.D) or UserInputService:IsKeyDown(Enum.KeyCode.Right)
        elseif kc == Enum.KeyCode.LeftShift then
            self._kbHandbrake = isDown or UserInputService:IsKeyDown(Enum.KeyCode.LeftShift)
        end
    end

    table.insert(self._pcConns, UserInputService.InputBegan:Connect(function(input, gp)
        if not self._active then return end
        if input.UserInputType == Enum.UserInputType.Keyboard then
            if gp or UserInputService:GetFocusedTextBox() then return end
            syncKeyboardFromKey(input.KeyCode, true)
            self:_emitChanges()
        elseif input.UserInputType == Enum.UserInputType.Gamepad1 then
            if input.KeyCode == Enum.KeyCode.ButtonB then
                self._gpHandbrake = true
                self:_emitChanges()
            elseif input.KeyCode == Enum.KeyCode.ButtonR2 then
                self._gpAccel = math.clamp(input.Position.Z, 0, 1)
                self:_emitChanges()
            elseif input.KeyCode == Enum.KeyCode.ButtonL2 then
                self._gpBrake = math.clamp(input.Position.Z, 0, 1)
                self:_emitChanges()
            end
        end
    end))

    table.insert(self._pcConns, UserInputService.InputChanged:Connect(function(input)
        if not self._active then return end
        if input.UserInputType == Enum.UserInputType.Gamepad1 then
            if input.KeyCode == Enum.KeyCode.Thumbstick1 then
                local x = input.Position.X
                if math.abs(x) > GAMEPAD_DEADZONE then
                    self._gpSteer = math.sign(x) * math.clamp((math.abs(x) - GAMEPAD_DEADZONE) / (1 - GAMEPAD_DEADZONE), 0, 1)
                else
                    self._gpSteer = 0
                end
                self:_emitChanges()
            elseif input.KeyCode == Enum.KeyCode.ButtonR2 then
                self._gpAccel = math.clamp(input.Position.Z, 0, 1)
                self:_emitChanges()
            elseif input.KeyCode == Enum.KeyCode.ButtonL2 then
                self._gpBrake = math.clamp(input.Position.Z, 0, 1)
                self:_emitChanges()
            end
        end
    end))

    table.insert(self._pcConns, UserInputService.InputEnded:Connect(function(input)
        if not self._active then return end
        if input.UserInputType == Enum.UserInputType.Keyboard then
            syncKeyboardFromKey(input.KeyCode, false)
            self:_emitChanges()
        elseif input.UserInputType == Enum.UserInputType.Gamepad1 then
            if input.KeyCode == Enum.KeyCode.ButtonB then
                self._gpHandbrake = false
                self:_emitChanges()
            elseif input.KeyCode == Enum.KeyCode.ButtonR2 then
                self._gpAccel = 0
                self:_emitChanges()
            elseif input.KeyCode == Enum.KeyCode.ButtonL2 then
                self._gpBrake = 0
                self:_emitChanges()
            end
        end
    end))

    table.insert(self._pcConns, UserInputService.TextBoxFocused:Connect(function()
        self:_clearKeyboard()
    end))

    table.insert(self._pcConns, UserInputService.WindowFocusReleased:Connect(function()
        self:_clearKeyboard()
    end))
end

function Module:_unbindPCInputs()
    for _, c in ipairs(self._pcConns) do
        if typeof(c) == "RBXScriptConnection" then
            c:Disconnect()
        end
    end
    self._pcConns = {}
end

-- ==================== OPTIONAL MOBILE UI BUTTON HOOKS ====================

function Module:_hookMobileControls()
    self:_unhookMobileControls()
    if not self._active then return end

    local pg = Player and Player:FindFirstChild("PlayerGui")
    local handler = pg and pg:FindFirstChild("MainGUIHandler")
    local vc = handler and handler:FindFirstChild("VehicleControls")
    local ctrls = vc and vc:FindFirstChild("Controls")
    if not ctrls then return end

    local function bindHold(btn, onChange)
        if not btn or not btn:IsA("GuiObject") then return end
        table.insert(self._uiConns, btn.InputBegan:Connect(function(inp)
            if inp.UserInputType == Enum.UserInputType.Touch or inp.UserInputType == Enum.UserInputType.MouseButton1 then
                onChange(true)
                self:_emitChanges()
            end
        end))
        table.insert(self._uiConns, btn.InputEnded:Connect(function(inp)
            if inp.UserInputType == Enum.UserInputType.Touch or inp.UserInputType == Enum.UserInputType.MouseButton1 then
                onChange(false)
                self:_emitChanges()
            end
        end))
    end

    local pedals = ctrls:FindFirstChild("Pedals")
    if pedals then
        local accelBtn = pedals:FindFirstChild("Accelerator")
        local brakeBtn = pedals:FindFirstChild("Brake")
        bindHold(accelBtn, function(v) self._uiAccel = v end)
        bindHold(brakeBtn, function(v) self._uiBrake = v end)
    end

    local steering = ctrls:FindFirstChild("Steering")
    if steering then
        local leftBtn = steering:FindFirstChild("Left")
        local rightBtn = steering:FindFirstChild("Right")
        bindHold(leftBtn, function(v) self._uiLeft = v end)
        bindHold(rightBtn, function(v) self._uiRight = v end)
    end

    for _, exitName in ipairs({ "Exit", "Exit2" }) do
        local exitBtn = ctrls:FindFirstChild(exitName, true)
        if exitBtn and exitBtn:IsA("GuiObject") then
            table.insert(self._uiConns, exitBtn.InputBegan:Connect(function(inp)
                if inp.UserInputType == Enum.UserInputType.Touch or inp.UserInputType == Enum.UserInputType.MouseButton1 then
                    self:_clearAllInputs()
                    _G.VX.bus:emit("input.exit", {})
                end
            end))
        end
    end
end

function Module:_unhookMobileControls()
    for _, c in ipairs(self._uiConns) do
        if typeof(c) == "RBXScriptConnection" then
            c:Disconnect()
        end
    end
    self._uiConns = {}
end

-- ==================== PUBLIC API ====================

function Module:toggleClutch()
    self._clutch = not self._clutch
    _G.VX.bus:emit("input.clutch", { active = self._clutch })
    return self._clutch
end

function Module:isAccelHeld()
    if UserInputService:GetFocusedTextBox() then
        return self._uiAccel or (self._gpAccel > 0.1)
    end
    return self._kbAccel or self._uiAccel or (self._gpAccel > 0.1)
end

function Module:isBrakeHeld()
    if UserInputService:GetFocusedTextBox() then
        return self._uiBrake or (self._gpBrake > 0.1)
    end
    return self._kbBrake or self._uiBrake or (self._gpBrake > 0.1)
end

function Module:isClutchHeld()
    return self._clutch == true
end

function Module:isBothPedalsHeld()
    return self:isAccelHeld() and self:isBrakeHeld()
end

function Module:isHandbrakeHeld()
    if UserInputService:GetFocusedTextBox() then
        return self._gpHandbrake == true
    end
    return self._kbHandbrake or self._gpHandbrake
end

function Module:getRawThrottle()
    if self._clutch then return 0 end

    local accelAmt = (self._kbAccel or self._uiAccel) and 1 or self._gpAccel
    local brakeAmt = (self._kbBrake or self._uiBrake) and 1 or self._gpBrake

    if accelAmt > 0.05 and brakeAmt > 0.05 then
        return 0
    end

    if accelAmt > 0.05 then
        return math.clamp(accelAmt, 0, 1)
    end

    if brakeAmt > 0.05 then
        local brkPower = (self.core and self.core.settings and self.core.settings.brakingPower) or 0.75
        return -math.clamp(brakeAmt, 0, 1) * brkPower
    end

    return 0
end

function Module:getRawSteer()
    local kbSteer = 0
    if not UserInputService:GetFocusedTextBox() then
        if self._kbLeft then kbSteer = kbSteer - 1 end
        if self._kbRight then kbSteer = kbSteer + 1 end
    end

    local uiSteer = 0
    if self._uiLeft then uiSteer = uiSteer - 1 end
    if self._uiRight then uiSteer = uiSteer + 1 end

    local combined = kbSteer + uiSteer + self._gpSteer
    return math.clamp(combined, -1, 1)
end

return Module
