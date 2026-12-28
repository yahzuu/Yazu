-- Linoria stand-in: records every control the feature builds.
Toggles, Options = {}, {}
BUILT = { toggles = {}, sliders = {}, dropdowns = {}, inputs = {}, labels = {}, pickers = {}, buttons = {} }
NOTIFIES = {}

local function mkToggle(id, info)
    local t = { Value = info and info.Default or false, Type = 'Toggle', _callbacks = {} }
    function t:OnChanged(fn) table.insert(self._callbacks, fn) end
    function t:SetValue(v)
        self.Value = v
        if info and info.Callback then info.Callback(v) end
        for _, fn in ipairs(self._callbacks) do fn(v) end
    end
    Toggles[id] = t
    BUILT.toggles[#BUILT.toggles + 1] = id
    if info and info.Callback and t.Value then info.Callback(t.Value) end
    return t
end

local label = {}
label.__index = label
function label:SetText(t) self.Text = t; BUILT.labels[#BUILT.labels + 1] = t; return self end
function label:AddColorPicker(id, info)
    Options[id] = { Value = (info and info.Default) or { R = 1, G = 1, B = 1 } }
    BUILT.pickers[#BUILT.pickers + 1] = id
    return self
end
function label:AddKeyPicker(id, info)
    Options[id] = { Value = 'None', GetState = function() return false end }
    return self
end

local Group = {}
Group.__index = Group
function Group:AddToggle(id, info) return mkToggle(id, info) end
function Group:AddSlider(id, info)
    Options[id] = { Value = info and info.Default or 0, Min = info and info.Min, Max = info and info.Max,
        SetValue = function(self2, v) self2.Value = v end, OnChanged = function() end }
    BUILT.sliders[#BUILT.sliders + 1] = id
    return Options[id]
end
function Group:AddDropdown(id, info)
    Options[id] = { Value = info and info.Default, Values = info and info.Values,
        SetValue = function(self2, v) self2.Value = v end, OnChanged = function() end,
        SetValues = function() end }
    BUILT.dropdowns[#BUILT.dropdowns + 1] = id
    return Options[id]
end
function Group:AddInput(id, info)
    Options[id] = { Value = (info and info.Default) or '', SetValue = function(self2, v) self2.Value = v end,
        OnChanged = function() end }
    BUILT.inputs[#BUILT.inputs + 1] = id
    return Options[id]
end
function Group:AddLabel(text, wrap)
    local l = setmetatable({ Text = text }, label)
    BUILT.labels[#BUILT.labels + 1] = text
    return l
end
function Group:AddButton(info)
    local text = tostring(info and (info.Text or info[1]))
    BUILT.labels[#BUILT.labels + 1] = 'button:' .. text
    BUILT.buttons[text] = (info and (info.Func or info[2])) or function() end
    return { AddButton = function(_, sub)
        local t2 = tostring(sub and (sub.Text or sub[1]))
        BUILT.buttons[t2] = (sub and (sub.Func or sub[2])) or function() end
        return {}
    end }
end
function Group:AddDivider() end
function Group:AddCheckbox(id, info) return mkToggle(id, info) end

local TabBox = {}
TabBox.__index = TabBox
function TabBox:AddTab() return setmetatable({}, Group) end

local Tab = {}
Tab.__index = Tab
function Tab:AddLeftGroupbox() return setmetatable({}, Group) end
function Tab:AddRightGroupbox() return setmetatable({}, Group) end
function Tab:AddLeftTabbox() return setmetatable({}, TabBox) end
function Tab:AddRightTabbox() return setmetatable({}, TabBox) end

Library = {
    Unloaded = false,
    Notify = function(_, text, dur) NOTIFIES[#NOTIFIES + 1] = tostring(text) end,
    OnUnload = function(_, fn) UNLOAD = fn end,
    AddToolTip = function() end,
}
Tabs = { bloodlines = setmetatable({}, Tab) }
State = {}
Services = {
    Players = game:GetService('Players'),
    RunService = game:GetService('RunService'),
    UserInputService = game:GetService('UserInputService'),
    ReplicatedStorage = game:GetService('ReplicatedStorage'),
    LocalPlayer = game:GetService('Players').LocalPlayer,
    Workspace = workspace,
    HttpService = game:GetService('HttpService'),
}
