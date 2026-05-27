--[[
    SN2PowerTweaks — Battery / Charger / Generator multipliers for Subnautica 2

    Version : 1.0.0
    Author  : MorlachAU
    License : MIT (see LICENSE)

    Three independent multipliers, all configurable in-game via SN2ModSettings:
      - Battery / power cell capacity (MaxEnergyLevel)
      - Battery terminal charge rate  (ChargeRate)
      - Base output of all power generators — solar, thermal, bio, hydro

    Implementation note: each multiplier is applied through a common parent
    class, so every Blueprint subclass is covered with one FindAllOf per
    category. Class paths verified from a UE4SS CXX header dump:
      /Script/UWEEquipment.UWEBattery
      /Script/UWEPower.UWEPowerTerminal
      /Script/UWEPower.UWEPowerGeneratorComponent
]]

local ConfigManager = require("ConfigManager")

local MOD_INFO = {
    name = "SN2PowerTweaks",
    display = "Power Tweaks",
    version = "1.0.0",
    -- After publishing, uncomment and fill these in so SN2ModSettings shows
    -- "View on Nexus" / "View on GitHub" buttons next to the mod:
    -- github   = "MorlachAU/SN2PowerTweaks",
    -- nexus_id = "XXX",  -- the digits in your Nexus mod URL
}

local SETTINGS = {
    { key = "Debug", title = "Enable Debug Logging",
      description = "Write each apply step to UE4SS.log for troubleshooting.",
      type = "toggle", default = false },

    { key = "BatteryEnabled", title = "Boost Battery Capacity",
      description = "Multiply MaxEnergyLevel on every battery and power cell (Basic, Advanced, PowerCell, PowerCellV2).",
      type = "toggle", default = true },
    { key = "BatteryMultiplier", title = "Battery Capacity Multiplier (x)",
      description = "1x = vanilla. Applies to both held batteries and ones in chargers / equipment.",
      type = "slider", default = 2, min = 1, max = 10, step = 1, format = "integer", enabled_by = "BatteryEnabled" },

    { key = "ChargerEnabled", title = "Boost Charger Speed",
      description = "Multiply how fast battery/powercell terminals charge their stored batteries.",
      type = "toggle", default = true },
    { key = "ChargerMultiplier", title = "Charger Speed Multiplier (x)",
      description = "1x = vanilla, 10x = ten times the charging rate.",
      type = "slider", default = 2, min = 1, max = 10, step = 1, format = "integer", enabled_by = "ChargerEnabled" },

    { key = "PowerGenEnabled", title = "Boost Power Generators",
      description = "Multiply output of solar panels, thermal plants, bioreactors and hydro turbines. Sunlight/temperature scaling still applies on top.",
      type = "toggle", default = true },
    { key = "PowerGenMultiplier", title = "Power Generation Multiplier (x)",
      description = "1x = vanilla, 10x = ten times the base power output.",
      type = "slider", default = 2, min = 1, max = 10, step = 1, format = "integer", enabled_by = "PowerGenEnabled" }
}

-- Hook up the SN2ModSettings UI
local ConfigLib = ConfigManager.Setup(MOD_INFO, SETTINGS)
ConfigLib:WriteManifest()

-- Live config (mirrors SETTINGS defaults)
local Config = {
    Debug = false,
    BatteryEnabled = true,  BatteryMultiplier  = 2,
    ChargerEnabled = true,  ChargerMultiplier  = 2,
    PowerGenEnabled = true, PowerGenMultiplier = 2
}

-- Per-object base value tracking. We snapshot the un-multiplied value on first sight,
-- so changing the slider later still computes from the true base (not the multiplied current).
local BaseBatteryMax  = {}  -- full-name -> base MaxEnergyLevel
local BaseChargerRate = {}  -- full-name -> base ChargeRate
local BaseGenPower    = {}  -- full-name -> base BasePowerGeneration

local function dbg(msg)
    if Config.Debug then print("[SN2PowerTweaks] " .. tostring(msg)) end
end

local function safeName(obj)
    local ok, name = pcall(function() return obj:GetFullName() end)
    if ok and name then return name end
    return tostring(obj)
end

-- ---- Per-object appliers ----

local function applyToBattery(battery)
    if not battery or not battery:IsValid() then return end
    if not Config.BatteryEnabled then return end

    local k = safeName(battery)
    local mult = Config.BatteryMultiplier
    local currentMax = battery.MaxEnergyLevel

    if not BaseBatteryMax[k] then
        BaseBatteryMax[k] = currentMax
        dbg("Battery first seen [" .. k .. "] baseMax=" .. tostring(currentMax))
    end

    local targetMax = BaseBatteryMax[k] * mult
    if math.abs(currentMax - targetMax) > 0.01 then
        -- Preserve charge ratio so a half-full battery stays half-full at the new cap
        local ratio = 1.0
        if currentMax > 0 then ratio = battery.EnergyLevel / currentMax end
        battery.MaxEnergyLevel = targetMax
        battery:SetEnergyLevel(targetMax * ratio)
    end
end

local function applyToCharger(charger)
    if not charger or not charger:IsValid() then return end
    if not Config.ChargerEnabled then return end

    local k = safeName(charger)
    local mult = Config.ChargerMultiplier

    if not BaseChargerRate[k] then
        BaseChargerRate[k] = charger.ChargeRate
        dbg("Charger first seen [" .. k .. "] baseRate=" .. tostring(charger.ChargeRate))
    end

    charger.ChargeRate = BaseChargerRate[k] * mult
end

local function applyToGenerator(gen)
    if not gen or not gen:IsValid() then return end
    if not Config.PowerGenEnabled then return end

    local k = safeName(gen)
    local mult = Config.PowerGenMultiplier

    if not BaseGenPower[k] then
        BaseGenPower[k] = gen.BasePowerGeneration
        dbg("Generator first seen [" .. k .. "] basePower=" .. tostring(gen.BasePowerGeneration))
    end

    -- Use the proper UFUNCTION setter — it triggers OnRep_BasePowerGeneration
    -- and the OnBasePowerGenerationChanged delegate so downstream UI updates.
    gen:SetPowerGeneration(BaseGenPower[k] * mult)
end

-- ---- Bulk apply across every live instance ----

local function applyAll()
    dbg("applyAll() running")

    local batteries = FindAllOf("UWEBattery")
    if batteries then
        for _, b in pairs(batteries) do applyToBattery(b) end
    end

    local chargers = FindAllOf("UWEPowerTerminal")
    if chargers then
        for _, c in pairs(chargers) do applyToCharger(c) end
    end

    local generators = FindAllOf("UWEPowerGeneratorComponent")
    if generators then
        for _, g in pairs(generators) do applyToGenerator(g) end
    end
end

-- ---- Spawn hooks: apply immediately to newly created instances ----
-- Delay 100ms after spawn so the game has finished initialising the object.

NotifyOnNewObject("/Script/UWEEquipment.UWEBattery", function(obj)
    ExecuteWithDelay(100, function() applyToBattery(obj) end)
end)

NotifyOnNewObject("/Script/UWEPower.UWEPowerTerminal", function(obj)
    ExecuteWithDelay(100, function() applyToCharger(obj) end)
end)

NotifyOnNewObject("/Script/UWEPower.UWEPowerGeneratorComponent", function(obj)
    ExecuteWithDelay(100, function() applyToGenerator(obj) end)
end)

-- ---- Periodic config check + initial sweep ----

-- First sweep ~3s after Lua start, once the level has loaded enough actors.
ExecuteWithDelay(3000, applyAll)

-- Re-apply when the user moves a slider in SN2ModSettings.
LoopAsync(1000, function()
    if ConfigLib:UpdateConfig(Config) then
        dbg("Config changed → re-applying all multipliers")
        applyAll()
    end
end)

print("[SN2PowerTweaks] v" .. MOD_INFO.version .. " loaded")
