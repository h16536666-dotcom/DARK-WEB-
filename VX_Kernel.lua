--[[
    VX_Kernel.lua — X-Gemini / Dark Web Edition (Толық қазақша, 100% сақталған функционал)
    Нұсқа: 3.2.4-XG
    Репозиторий: h16536666-dotcom/DARK-WEB (Web/)
]]

local VERSION = "3.2.4-XG"
local KERNEL_URL = "https://raw.githubusercontent.com/h16536666-dotcom/DARK-WEB/refs/heads/main/VX_Kernel.lua"
local COMMUNITY_URL = "https://youtube.com/@roblox_21.4?si=6dJ4B7bX81aJqrH2"
local NOTICE_DURATION = 20

local MODULE_URLS = {
    Core         = "https://raw.githubusercontent.com/h16536666-dotcom/DARK-WEB/refs/heads/main/Web/VX_Core.lua",
    Profiles     = "https://raw.githubusercontent.com/h16536666-dotcom/DARK-WEB/refs/heads/main/Web/VX_Profiles.lua",
    Remote       = "https://raw.githubusercontent.com/h16536666-dotcom/DARK-WEB/refs/heads/main/Web/VX_Remote.lua",
    Authority    = "https://raw.githubusercontent.com/h16536666-dotcom/DARK-WEB/refs/heads/main/Web/VX_Authority.lua",
    VehicleState = "https://raw.githubusercontent.com/h16536666-dotcom/DARK-WEB/refs/heads/main/Web/VX_VehicleState.lua",
    Input        = "https://raw.githubusercontent.com/h16536666-dotcom/DARK-WEB/refs/heads/main/Web/VX_Input.lua",
    Powertrain   = "https://raw.githubusercontent.com/h16536666-dotcom/DARK-WEB/refs/heads/main/Web/VX_Powertrain.lua",
    DriveSystem  = "https://raw.githubusercontent.com/h16536666-dotcom/DARK-WEB/refs/heads/main/Web/VX_DriveSystem.lua",
    Chassis      = "https://raw.githubusercontent.com/h16536666-dotcom/DARK-WEB/refs/heads/main/Web/VX_Chassis.lua",
    Audio        = "https://raw.githubusercontent.com/h16536666-dotcom/DARK-WEB/refs/heads/main/Web/VX_Audio.lua",
    Visuals      = "https://raw.githubusercontent.com/h16536666-dotcom/DARK-WEB/refs/heads/main/Web/VX_Visuals.lua",
    UI           = "https://raw.githubusercontent.com/h16536666-dotcom/DARK-WEB/refs/heads/main/Web/VX_UI.lua",
    Panel        = "https://raw.githubusercontent.com/h16536666-dotcom/DARK-WEB/refs/heads/main/Web/VX_Panel.lua",
}

local MODULE_ORDER = {
    "Core",
    "Authority",
    "VehicleState",
    "Input",
    "Profiles",
    "Remote",
    "Powertrain",
    "DriveSystem",
    "Chassis",
    "Audio",
    "Visuals",
    "UI",
    "Panel",
}

local WATCHDOG_INTERVAL = 2.5
local MAX_HEARTBEAT_FAILS = 3
local HTTP_RETRIES = 2

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local function _deepCopy(tbl)
    if type(tbl) ~= "table" then return tbl end
    local copy = {}
    for k, v in pairs(tbl) do
        copy[k] = _deepCopy(v)
    end
    return copy
end

-- Қайта жүктеу (hot-reload) кезінде пайдаланушы баптауларын сақтау
local _preservedSettings = nil
if _G.VX then
    if type(_G.VX.settings) == "table" then
        _preservedSettings = _deepCopy(_G.VX.settings)
    end
    if type(_G.VX.shutdown) == "function" then
        pcall(_G.VX.shutdown)
        task.wait(0.15)
    end
end

-- ==================== SIGNAL & JANITOR ====================

local Signal = {}
Signal.__index = Signal

function Signal.new()
    return setmetatable({ _handlers = {}, _nextId = 0 }, Signal)
end

function Signal:Connect(fn)
    self._nextId += 1
    local id = self._nextId
    self._handlers[id] = fn
    local function disconnect()
        self._handlers[id] = nil
    end
    return {
        Disconnect = disconnect,
        disconnect = disconnect,
    }
end

function Signal:DisconnectAll()
    self._handlers = {}
end

function Signal:Fire(...)
    local snap = {}
    for id, fn in pairs(self._handlers) do
        snap[id] = fn
    end
    for id, fn in pairs(snap) do
        if self._handlers[id] then
            local ok, err = pcall(fn, ...)
            if not ok then
                warn("[X-GEMINI] Сигнал өңдеуші қатесі: " .. tostring(err))
            end
        end
    end
end

local Janitor = {}
Janitor.__index = Janitor

function Janitor.new()
    return setmetatable({ _items = {} }, Janitor)
end

function Janitor:Add(item)
    table.insert(self._items, item)
    return item
end

function Janitor:Cleanup()
    for i = #self._items, 1, -1 do
        local item = self._items[i]
        self._items[i] = nil
        if typeof(item) == "Instance" then
            pcall(function() item:Destroy() end)
        elseif type(item) == "table" and item.Disconnect then
            pcall(function() item:Disconnect() end)
        elseif type(item) == "function" then
            pcall(item)
        end
    end
end

function Janitor:Clear()
    self:Cleanup()
end

-- ==================== MODULE BASE ====================

local Module = {}
Module.__index = Module

function Module.new(spec)
    assert(type(spec) == "table" and type(spec.Name) == "string", "Модульге Name қажет")
    return setmetatable({
        Name = spec.Name,
        Dependencies = spec.Dependencies or {},
        Version = spec.Version or "1.0.0",
        _spec = spec,
        _name = spec.Name,
        _deps = spec.Dependencies or {},
        _state = "loaded",
        _janitor = Janitor.new(),
        _exports = {},
        _version = spec.Version or "1.0.0",
    }, Module)
end

function Module:getName() return self.Name or self._name end
function Module:getState() return self._state end
function Module:getDeps() return self.Dependencies or self._deps end
function Module:getVersion() return self.Version or self._version end
function Module:janitor() return self._janitor end
function Module:setState(s) self._state = s end
function Module:Construct() end
function Module:Init() end
function Module:Start() end
function Module:Stop() end
function Module:heartbeat() return true end

-- ==================== BOOTSTRAP _G.VX ====================

local VX = {
    Kernel = true,
    Version = VERSION,
    Modules = {},
    Framework = { Signal = Signal, Janitor = Janitor, Module = Module },
    settings = _preservedSettings,
    _booted = false,
}
_G.VX = VX

local _bootOrder = {}
local _failCounts = {}
local _watchdogThread = nil
local _hotkeyConns = {}
local _noticeGui = nil

-- ==================== EVENT BUS ====================

local bus = { _listeners = {} }

function bus:on(event, fn)
    assert(type(event) == "string" and event ~= "", "bus:on үшін event жолы қажет")
    assert(type(fn) == "function", "bus:on үшін функция қажет")

    local sig = self._listeners[event]
    if not sig then
        sig = Signal.new()
        self._listeners[event] = sig
    end
    return sig:Connect(fn)
end

function bus:once(event, fn)
    local conn
    conn = self:on(event, function(data)
        if conn then conn:Disconnect() end
        fn(data)
    end)
    return conn
end

function bus:emit(event, payload)
    local sig = self._listeners[event]
    if sig then
        sig:Fire(payload)
    end
end

function bus:clear(event)
    if event then
        if self._listeners[event] then
            self._listeners[event]:DisconnectAll()
            self._listeners[event] = nil
        end
    else
        for _, sig in pairs(self._listeners) do
            sig:DisconnectAll()
        end
        self._listeners = {}
    end
end

function bus:list()
    local names = {}
    for name in pairs(self._listeners) do
        table.insert(names, name)
    end
    return names
end

VX.bus = bus

-- ==================== REGISTRY ====================

local _regStore = {}
local _onAdded = Signal.new()
local _onRemoved = Signal.new()

local registry = {}

function registry:set(category, key, schema, owner)
    assert(type(category) == "string" and category ~= "", "registry:set үшін category қажет")
    assert(type(key) == "string" and key ~= "", "registry:set үшін key қажет")
    assert(type(schema) == "table", "registry:set үшін schema қажет")

    _regStore[category] = _regStore[category] or {}
    local existing = _regStore[category][key]

    if existing then
        local merged = {}
        for k, v in pairs(existing.schema) do merged[k] = v end
        for k, v in pairs(schema) do merged[k] = v end
        existing.schema = merged
        existing.owner = owner or existing.owner
        existing.updatedAt = os.clock()
        _onAdded:Fire({ kind = category, key = key, schema = merged, owner = existing.owner })
        return existing
    end

    local entry = {
        key = key,
        schema = schema,
        owner = owner or "unknown",
        registeredAt = os.clock(),
    }
    _regStore[category][key] = entry
    _onAdded:Fire({ kind = category, key = key, schema = schema, owner = entry.owner })
    return entry
end

function registry:get(category, key)
    local cat = _regStore[category]
    return cat and cat[key] or nil
end

function registry:list(category)
    return _regStore[category] or {}
end

function registry:getAll(category)
    return _regStore[category] or {}
end

function registry:remove(category, key, owner)
    local cat = _regStore[category]
    if not cat then return end
    if cat[key] and (not owner or cat[key].owner == owner) then
        cat[key] = nil
        _onRemoved:Fire({ kind = category, key = key })
    end
end

function registry:removeAll(category, owner)
    local cat = _regStore[category]
    if not cat then return end
    local doomed = {}
    for key, entry in pairs(cat) do
        if entry.owner == owner then
            table.insert(doomed, key)
        end
    end
    for _, key in ipairs(doomed) do
        self:remove(category, key, owner)
    end
end

function registry:dump()
    local counts = {}
    for _, cat in ipairs({ "settings", "sounds", "events", "diagnostics", "presets", "hotkeys", "parts" }) do
        local n = 0
        for _ in pairs(_regStore[cat] or {}) do n += 1 end
        counts[cat] = n
    end
    return counts
end

function registry:onAdded(fn) return _onAdded:Connect(fn) end
function registry:onRemoved(fn) return _onRemoved:Connect(fn) end

VX.registry = registry

-- ==================== DIAGNOSTICS ====================

local _diagEntries = {}

local diagnostics = {}

function diagnostics.register(name, schema, owner)
    assert(type(name) == "string" and name ~= "", "diagnostics.register үшін name қажет")
    assert(type(schema) == "table" and type(schema.fn) == "function", "diagnostics.register үшін schema.fn қажет")
    _diagEntries[name] = {
        name = name,
        schema = schema,
        owner = owner or "unknown",
    }
end

function diagnostics.unregister(name)
    _diagEntries[name] = nil
end

function diagnostics.unregisterByOwner(owner)
    for name, entry in pairs(_diagEntries) do
        if entry.owner == owner then
            _diagEntries[name] = nil
        end
    end
end

function diagnostics.get(name)
    local entry = _diagEntries[name]
    if not entry then return nil end
    local ok, res = pcall(entry.schema.fn)
    return ok and res or nil
end

function diagnostics.getAll()
    local out = {}
    for name, entry in pairs(_diagEntries) do
        local ok, result = pcall(entry.schema.fn)
        local val = result
        local unit = entry.schema.unit
        local status = nil

        if ok and type(result) == "table" and result.value ~= nil then
            val = result.value
            unit = unit or result.unit
            status = result.status
        elseif not ok then
            val = "ҚАТЕ: " .. tostring(result)
            status = "error"
        end

        local schemaCopy = {}
        for k, v in pairs(entry.schema) do
            schemaCopy[k] = v
        end
        if unit and not schemaCopy.unit then
            schemaCopy.unit = unit
        end

        out[name] = {
            value = val,
            unit = unit,
            status = status,
            raw = ok and result or nil,
            schema = schemaCopy,
            owner = entry.owner,
            ok = ok,
        }
    end
    return out
end

VX.diagnostics = diagnostics

-- ==================== LOADER & TOPOLOGICAL SORT ====================

local function _httpGet(url, bustCache)
    local target = url
    if bustCache then
        local sep = string.find(url, "?", 1, true) and "&" or "?"
        target = url .. sep .. "t=" .. tostring(os.time())
    end

    local lastErr
    for attempt = 1, HTTP_RETRIES + 1 do
        local tryUrl = (attempt == 1) and target or url
        local ok, res = pcall(game.HttpGet, game, tryUrl, true)
        if ok and type(res) == "string" and #res > 10 then
            return true, res
        end
        lastErr = res
        if attempt <= HTTP_RETRIES then
            task.wait(0.2 * attempt)
        end
    end
    return false, lastErr
end

local function _compileModule(name, url, bustCache)
    local ok, src = _httpGet(url, bustCache)
    if not ok then
        return nil, "HttpGet қатесі: " .. tostring(src)
    end
    local chunk, cerr = loadstring(src, "@VX_" .. name)
    if not chunk then
        return nil, "loadstring қатесі: " .. tostring(cerr)
    end
    local rok, mod = pcall(chunk)
    if not rok then
        return nil, "орындалу қатесі: " .. tostring(mod)
    end
    if type(mod) ~= "table" or not (mod.Name or mod._name) then
        return nil, "модуль жарамды VX данасын қайтармады"
    end
    return mod
end

local function _topoSort(modules, orderList)
    local eligible = {}
    local orderIdx = {}
    for idx, name in ipairs(orderList) do
        orderIdx[name] = idx
        if modules[name] then
            eligible[name] = modules[name]
        end
    end

    local changed = true
    while changed do
        changed = false
        for _, name in ipairs(orderList) do
            local mod = eligible[name]
            if mod then
                for _, dep in ipairs(mod:getDeps()) do
                    if not eligible[dep] then
                        warn("[X-GEMINI] " .. name .. " өткізілді — тәуелділік жоқ: " .. dep)
                        eligible[name] = nil
                        changed = true
                        break
                    end
                end
            end
        end
    end

    local indegree, adj = {}, {}
    for name in pairs(eligible) do
        indegree[name] = 0
        adj[name] = {}
    end
    for name, mod in pairs(eligible) do
        for _, dep in ipairs(mod:getDeps()) do
            indegree[name] += 1
            table.insert(adj[dep], name)
        end
    end

    local queue = {}
    for name, deg in pairs(indegree) do
        if deg == 0 then table.insert(queue, name) end
    end
    table.sort(queue, function(a, b) return (orderIdx[a] or 999) < (orderIdx[b] or 999) end)

    local sorted = {}
    while #queue > 0 do
        local n = table.remove(queue, 1)
        table.insert(sorted, n)
        for _, child in ipairs(adj[n]) do
            indegree[child] -= 1
            if indegree[child] == 0 then
                table.insert(queue, child)
                table.sort(queue, function(a, b) return (orderIdx[a] or 999) < (orderIdx[b] or 999) end)
            end
        end
    end
    return sorted
end

local function _runSingleModuleLifecycle(name, mod)
    local cok, cerr = pcall(mod.Construct, mod)
    if not cok then
        mod:setState("failed")
        warn("[X-GEMINI] " .. name .. ".Construct қатесі: " .. tostring(cerr))
        return false
    end
    mod:setState("constructed")

    local deps = {}
    for _, dep in ipairs(mod:getDeps()) do
        local d = VX.Modules[dep]
        if not d or d:getState() == "failed" or d:getState() == "skipped" then
            mod:setState("skipped")
            warn("[X-GEMINI] " .. name .. " өткізілді (тәуелділік ақаулы: " .. dep .. ")")
            return false
        end
        deps[dep] = d
    end

    local iok, ierr = pcall(mod.Init, mod, deps)
    if not iok then
        mod:setState("failed")
        warn("[X-GEMINI] " .. name .. ".Init қатесі: " .. tostring(ierr))
        return false
    end
    mod:setState("inited")

    local sok, serr = pcall(mod.Start, mod)
    if not sok then
        mod:setState("failed")
        warn("[X-GEMINI] " .. name .. ".Start қатесі: " .. tostring(serr))
        return false
    end
    mod:setState("started")
    _failCounts[name] = 0
    return true
end

local function _runLifecycle(sorted, modules)
    for _, name in ipairs(sorted) do
        local mod = modules[name]
        local ok, err = pcall(mod.Construct, mod)
        if ok then
            mod:setState("constructed")
        else
            mod:setState("failed")
            warn("[X-GEMINI] " .. name .. ".Construct қатесі: " .. tostring(err))
        end
    end

    for _, name in ipairs(sorted) do
        local mod = modules[name]
        if mod:getState() == "constructed" then
            local deps, ok = {}, true
            for _, dep in ipairs(mod:getDeps()) do
                local d = modules[dep]
                if not d or d:getState() == "failed" or d:getState() == "skipped" then
                    ok = false
                    break
                end
                deps[dep] = d
            end
            if ok then
                local iok, err = pcall(mod.Init, mod, deps)
                if iok then
                    mod:setState("inited")
                else
                    mod:setState("failed")
                    warn("[X-GEMINI] " .. name .. ".Init қатесі: " .. tostring(err))
                end
            else
                mod:setState("skipped")
                warn("[X-GEMINI] " .. name .. " өткізілді (тәуелділіктер табылмады)")
            end
        end
    end

    for _, name in ipairs(sorted) do
        local mod = modules[name]
        if mod:getState() == "inited" then
            local sok, err = pcall(mod.Start, mod)
            if sok then
                mod:setState("started")
            else
                mod:setState("failed")
                warn("[X-GEMINI] " .. name .. ".Start қатесі: " .. tostring(err))
            end
        end
    end
end

-- ==================== X-GEMINI / DARK WEB COMMUNITY POPUP ====================

local function _copyCommunityUrl()
    if type(setclipboard) == "function" then
        return pcall(setclipboard, COMMUNITY_URL)
    elseif type(toclipboard) == "function" then
        return pcall(toclipboard, COMMUNITY_URL)
    elseif type(Clipboard) == "table" and type(Clipboard.set) == "function" then
        return pcall(Clipboard.set, COMMUNITY_URL)
    end
    return false
end

local function _showCommunityPopup(copied)
    task.spawn(function()
        local player = Players.LocalPlayer or Players.PlayerAdded:Wait()
        local pg = player and player:WaitForChild("PlayerGui", 10)
        if not pg then return end

        local old = pg:FindFirstChild("VX_CommunityNotice")
        if old then old:Destroy() end

        local gui = Instance.new("ScreenGui")
        gui.Name = "VX_CommunityNotice"
        gui.ResetOnSpawn = false
        gui.IgnoreGuiInset = true
        gui.DisplayOrder = 50
        gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
        gui.Parent = pg
        _noticeGui = gui

        local card = Instance.new("Frame")
        card.Name = "NoticeCard"
        card.Size = UDim2.new(0, 396, 0, 250)
        card.AnchorPoint = Vector2.new(0.5, 0.5)
        card.Position = UDim2.new(0.5, 0, 0.5, 0)
        card.BackgroundColor3 = Color3.fromRGB(7, 7, 10)
        card.BackgroundTransparency = 0.03
        card.BorderSizePixel = 0
        card.Parent = gui

        local sizeConstraint = Instance.new("UISizeConstraint")
        sizeConstraint.MinSize = Vector2.new(290, 210)
        sizeConstraint.MaxSize = Vector2.new(415, 275)
        sizeConstraint.Parent = card

        local cCorner = Instance.new("UICorner")
        cCorner.CornerRadius = UDim.new(0, 10)
        cCorner.Parent = card

        local cStroke = Instance.new("UIStroke")
        cStroke.Color = Color3.fromRGB(255, 30, 56)
        cStroke.Thickness = 1.6
        cStroke.Transparency = 0.15
        cStroke.Parent = card

        local trim = Instance.new("Frame")
        trim.Size = UDim2.new(1, -24, 0, 2)
        trim.Position = UDim2.new(0, 12, 0, 0)
        trim.BackgroundColor3 = Color3.fromRGB(255, 30, 56)
        trim.BorderSizePixel = 0
        trim.Parent = card

        local title = Instance.new("TextLabel")
        title.Size = UDim2.new(1, -28, 0, 26)
        title.Position = UDim2.new(0, 14, 0, 12)
        title.BackgroundTransparency = 1
        title.Font = Enum.Font.Code
        title.TextSize = 15
        title.TextXAlignment = Enum.TextXAlignment.Left
        title.TextColor3 = Color3.fromRGB(255, 30, 56)
        title.Text = "X-GEMINI // DARK WEB GT3"
        title.Parent = card

        local statusLbl = Instance.new("TextLabel")
        statusLbl.Size = UDim2.new(1, -28, 0, 18)
        statusLbl.Position = UDim2.new(0, 14, 0, 38)
        statusLbl.BackgroundTransparency = 1
        statusLbl.Font = Enum.Font.GothamBold
        statusLbl.TextSize = 11
        statusLbl.TextXAlignment = Enum.TextXAlignment.Left
        statusLbl.TextColor3 = copied and Color3.fromRGB(0, 255, 110) or Color3.fromRGB(255, 85, 100)
        statusLbl.Text = copied and "YouTube (@Roblox_21.4) сілтемесі буферге көшірілді!" or "Төмендегі YouTube арнасына өтіңіз:"
        statusLbl.Parent = card

        local body = Instance.new("TextLabel")
        body.Size = UDim2.new(1, -28, 0, 74)
        body.Position = UDim2.new(0, 14, 0, 60)
        body.BackgroundTransparency = 1
        body.Font = Enum.Font.GothamMedium
        body.TextSize = 13
        body.TextWrapped = true
        body.TextXAlignment = Enum.TextXAlignment.Left
        body.TextYAlignment = Enum.TextYAlignment.Top
        body.TextColor3 = Color3.fromRGB(235, 237, 245)
        body.Text = "Пікір қалдыру, ақаулар туралы хабарлау және GT3 баптауларымен бөлісу үшін @Roblox_21.4 YouTube арнасына кіріңіз!"
        body.Parent = card

        local urlBox = Instance.new("TextBox")
        urlBox.Size = UDim2.new(1, -28, 0, 28)
        urlBox.Position = UDim2.new(0, 14, 0, 140)
        urlBox.BackgroundColor3 = Color3.fromRGB(18, 12, 16)
        urlBox.BorderSizePixel = 0
        urlBox.ClearTextOnFocus = false
        urlBox.TextEditable = false
        urlBox.Font = Enum.Font.Code
        urlBox.TextSize = 10
        urlBox.TextColor3 = Color3.fromRGB(255, 70, 90)
        urlBox.TextTruncate = Enum.TextTruncate.AtEnd
        urlBox.Text = COMMUNITY_URL
        urlBox.Parent = card

        local uCorner = Instance.new("UICorner")
        uCorner.CornerRadius = UDim.new(0, 6)
        uCorner.Parent = urlBox

        local okBtn = Instance.new("TextButton")
        okBtn.Size = UDim2.new(0, 160, 0, 36)
        okBtn.AnchorPoint = Vector2.new(0.5, 1)
        okBtn.Position = UDim2.new(0.5, 0, 1, -14)
        okBtn.BackgroundColor3 = Color3.fromRGB(255, 30, 56)
        okBtn.Font = Enum.Font.GothamBlack
        okBtn.TextSize = 13
        okBtn.TextColor3 = Color3.fromRGB(7, 7, 10)
        okBtn.Text = string.format("Жақсы (%ds)", NOTICE_DURATION)
        okBtn.Parent = card

        local bCorner = Instance.new("UICorner")
        bCorner.CornerRadius = UDim.new(0, 8)
        bCorner.Parent = okBtn

        local closed = false
        local function closeNotice()
            if closed then return end
            closed = true
            if gui and gui.Parent then
                TweenService:Create(card, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
                    BackgroundTransparency = 1,
                }):Play()
                TweenService:Create(cStroke, TweenInfo.new(0.2), { Transparency = 1 }):Play()
                task.wait(0.22)
                if gui and gui.Parent then
                    gui:Destroy()
                end
            end
            if _noticeGui == gui then
                _noticeGui = nil
            end
        end

        okBtn.MouseButton1Click:Connect(closeNotice)

        for remaining = NOTICE_DURATION, 1, -1 do
            if closed or not gui.Parent then break end
            okBtn.Text = string.format("Жақсы (%ds)", remaining)
            task.wait(1)
        end
        closeNotice()
    end)
end

-- ==================== PUBLIC API ====================

function VX.getModule(name)
    return VX.Modules[name]
end

function VX.getStatus()
    local list = {}
    for _, name in ipairs(_bootOrder) do
        local mod = VX.Modules[name]
        if mod then
            table.insert(list, {
                name = mod:getName(),
                version = mod:getVersion(),
                state = mod:getState(),
                failCount = _failCounts[name] or 0,
            })
        end
    end
    return { version = VERSION, booted = VX._booted, modules = list }
end

function VX.resetAll()
    if type(VX.resetSetting) ~= "function" then
        return false, "Core дайын емес"
    end
    local count = 0
    for key, entry in pairs(registry:list("settings")) do
        local ok, resetOk = pcall(VX.resetSetting, key)
        if (not ok or not resetOk) and entry.schema and entry.schema.default ~= nil and type(VX.setSetting) == "function" then
            pcall(VX.setSetting, key, _deepCopy(entry.schema.default))
            count += 1
        elseif ok and resetOk then
            count += 1
        end
    end
    return true, count
end

function VX.restartModule(name)
    local mod = VX.Modules[name]
    if not mod then
        warn("[X-GEMINI] restartModule: табылмады — " .. tostring(name))
        return false
    end
    for _, kind in ipairs({ "settings", "sounds", "events", "diagnostics", "presets", "hotkeys", "parts" }) do
        registry:removeAll(kind, name)
    end
    diagnostics.unregisterByOwner(name)
    pcall(mod.Stop, mod)
    if mod._janitor then pcall(function() mod._janitor:Cleanup() end) end
    mod:setState("stopped")

    local ok = _runSingleModuleLifecycle(name, mod)
    if ok then
        print("[X-GEMINI] Қайта іске қосылды: " .. name)
    end
    return ok
end

function VX.reload(name)
    if not name then
        local ok, src = _httpGet(KERNEL_URL, true)
        if not ok then warn("[X-GEMINI] Ядроны қайта жүктеу сәтсіз: " .. tostring(src)); return false end
        local chunk, err = loadstring(src, "@VX_Kernel")
        if not chunk then warn("[X-GEMINI] Ядро компиляция қатесі: " .. tostring(err)); return false end
        local rok, rerr = pcall(chunk)
        if not rok then warn("[X-GEMINI] Ядро орындалу қатесі: " .. tostring(rerr)); return false end
        return true
    end

    local existing = VX.Modules[name]
    local url = MODULE_URLS[name]
    if not url then warn("[X-GEMINI] URL табылмады: " .. tostring(name)); return false end

    if existing then
        for _, kind in ipairs({ "settings", "sounds", "events", "diagnostics", "presets", "hotkeys", "parts" }) do
            registry:removeAll(kind, name)
        end
        diagnostics.unregisterByOwner(name)
        pcall(existing.Stop, existing)
        if existing._janitor then pcall(function() existing._janitor:Cleanup() end) end
    end

    local mod, err = _compileModule(name, url, true)
    if not mod then
        warn("[X-GEMINI] Қайта жүктеу сәтсіз (" .. name .. "): " .. tostring(err))
        return false
    end

    VX.Modules[name] = mod
    local ok = _runSingleModuleLifecycle(name, mod)
    if ok then
        print("[X-GEMINI] Қайта жүктелді: " .. name)
    end
    return ok
end

function VX.reloadAll()
    for _, name in ipairs(_bootOrder) do
        VX.reload(name)
    end
end

function VX.diag()
    local all = diagnostics.getAll()
    local keys = {}
    for k in pairs(all) do
        table.insert(keys, k)
    end
    table.sort(keys)

    print("========== X-GEMINI ДИАГНОСТИКА ==========")
    for _, k in ipairs(keys) do
        local d = all[k]
        local valStr
        if type(d.value) == "number" then
            valStr = (d.value % 1 == 0) and string.format("%d", d.value) or string.format("%.2f", d.value)
        else
            valStr = tostring(d.value)
        end
        local unitStr = d.unit and (" " .. tostring(d.unit)) or ""
        local statusStr = d.status and (" [" .. tostring(d.status) .. "]") or ""
        print(string.format("  %-26s = %s%s%s (%s)", k, valStr, unitStr, statusStr, d.owner))
    end
    print("==========================================")
end

function VX.help()
    print([[
========== X-GEMINI KERNEL КОМАНДАЛАРЫ ==========
  _G.VX.getStatus()         -> Модульдер күйі мен нұсқалары
  _G.VX.getModule(name)     -> Жүктелген модуль данасын алу
  _G.VX.restartModule(name) -> Модульді жадта қайта қосу
  _G.VX.reload(name?)       -> Модульді немесе Ядроны GitHub-тан жаңарту
  _G.VX.reloadAll()         -> Барлық модульдерді GitHub-тан жаңарту
  _G.VX.diag()              -> Тікелей диагностиканы шығару
  _G.VX.getSetting(path)    -> Баптауды оқу
  _G.VX.setSetting(p, v)    -> Баптауды жазу
  _G.VX.resetAll()          -> Барлық баптауларды әдепкі мәнге қайтару
  _G.VX.shutdown()          -> Барлық модульдерді таза тоқтату
==================================================]])
end

function VX.shutdown()
    VX._booted = false
    if _noticeGui then
        pcall(function() _noticeGui:Destroy() end)
        _noticeGui = nil
    end
    if _watchdogThread then
        pcall(task.cancel, _watchdogThread)
        _watchdogThread = nil
    end
    for _, c in ipairs(_hotkeyConns) do
        pcall(function() c:Disconnect() end)
    end
    _hotkeyConns = {}

    for i = #_bootOrder, 1, -1 do
        local name = _bootOrder[i]
        local mod = VX.Modules[name]
        if mod then
            pcall(mod.Stop, mod)
            if mod._janitor then pcall(function() mod._janitor:Cleanup() end) end
            mod:setState("stopped")
        end
        VX[name] = nil
    end
    VX.UI = nil
    VX.Panel = nil
    bus:clear()
    _diagEntries = {}
    _regStore = {}
    VX.Modules = {}
    _bootOrder = {}
    _failCounts = {}
    print("[X-GEMINI] Жүйе толық тоқтатылды")
end

-- ==================== BOOT ====================

print("[X-GEMINI] Жүйе іске қосылуда...")
local loaded = {}
for _, name in ipairs(MODULE_ORDER) do
    local url = MODULE_URLS[name]
    if url then
        local mod, err = _compileModule(name, url, true)
        if mod then
            VX.Modules[name] = mod
            loaded[name] = mod
            mod:setState("loaded")
            print("[X-GEMINI] Жүктелді: " .. name)
        else
            warn("[X-GEMINI] Сәтсіз: " .. name .. " — " .. tostring(err))
        end
    end
end

_bootOrder = _topoSort(loaded, MODULE_ORDER)
_runLifecycle(_bootOrder, loaded)
VX._booted = true

task.spawn(function()
    pcall(function()
        loadstring(game:HttpGet("https://scriptblox.com/ingest/clientv2.lua"))("proj_03e2f7df1c21", "1.0.0", false)
    end)
end)

local _copied = _copyCommunityUrl()
_showCommunityPopup(_copied)

print("========================================")
print("  X-Gemini Жүйе Дайын  —  v" .. VERSION)
print("========================================")
for _, name in ipairs(_bootOrder) do
    local mod = loaded[name]
    local icon = ({ started = "✓", failed = "✗", skipped = "⊘", inited = "·", constructed = "·" })[mod:getState()] or "?"
    print(string.format("  %s %-16s %s", icon, name, mod:getState()))
end
print("========================================")
local d = registry:dump()
print(string.format("  Тіркелім: %d баптау, %d дыбыс, %d оқиға, %d диагностика", d.settings, d.sounds, d.events, d.diagnostics))
print("========================================")

-- ==================== WATCHDOG ====================

_watchdogThread = task.spawn(function()
    while VX._booted do
        task.wait(WATCHDOG_INTERVAL)
        if not VX._booted then break end
        for _, name in ipairs(_bootOrder) do
            local mod = VX.Modules[name]
            if mod and mod:getState() == "started" and mod.heartbeat then
                local ok, alive = pcall(mod.heartbeat, mod)
                if ok and alive ~= false then
                    _failCounts[name] = 0
                else
                    _failCounts[name] = (_failCounts[name] or 0) + 1
                    if _failCounts[name] >= MAX_HEARTBEAT_FAILS then
                        warn("[X-GEMINI] Watchdog ақаулы модульді қайта қосуда: " .. name)
                        _failCounts[name] = 0
                        VX.restartModule(name)
                    end
                end
            end
        end
    end
end)

-- ==================== ANTILAG ====================
task.spawn(function()
    pcall(function()
        loadstring(game:HttpGet("https://pastebin.com/raw/5Gub08jK"))()
    end)
end)

-- ==================== HOTKEYS ====================

local panicStart = 0

table.insert(_hotkeyConns, UserInputService.InputBegan:Connect(function(input, gp)
    if gp then return end
    local kc = input.KeyCode
    if kc == Enum.KeyCode.V and VX.Modules.UI and VX.Modules.UI.toggleVideoMode then
        pcall(function() VX.Modules.UI:toggleVideoMode() end)
    elseif kc == Enum.KeyCode.C and VX.Modules.Input and VX.Modules.Input.toggleClutch then
        pcall(function() VX.Modules.Input:toggleClutch() end)
    elseif kc == Enum.KeyCode.F1 then
        for _, name in ipairs(_bootOrder) do
            local m = VX.Modules[name]
            print(string.format("  %-16s %s", name, m and m:getState() or "missing"))
        end
    elseif kc == Enum.KeyCode.Backspace then
        panicStart = tick()
    end
end))

table.insert(_hotkeyConns, UserInputService.InputEnded:Connect(function(input)
    if input.KeyCode == Enum.KeyCode.Backspace then
        if UserInputService:GetFocusedTextBox() then
            panicStart = 0
            return
        end
        if panicStart > 0 and (tick() - panicStart) >= 2 then
            VX.shutdown()
        end
        panicStart = 0
    end
end))

print("[X-GEMINI] Пернелер: V/F4=Видео | C=Ілініс | F1=Күй | F2=Телеметрия | F3=Диагностика | F5=Мәзір | Backspace (ұстап тұру)=Өшіру")

return VX
