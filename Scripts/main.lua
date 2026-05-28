--[[
    SN2PowerTweaks — Battery / Charger / Generator multipliers for Subnautica 2

    Version : 1.0.2
    Author  : MorlachAU
    License : MIT (see LICENSE)

    Three independent multipliers, all configurable in-game via SN2ModSettings:
      - Battery / power cell capacity   (UWEItemType.TunableData map)
      - Battery terminal charge rate    (AUWEPowerTerminal.ChargeRate)
      - Base output of all power generators — solar, thermal, bio, hydro

    Battery capacity is stored in each item's UWEItemType.TunableData map
    (TMap<FGameplayTag, float>) under the MaxEnergyLevel / EnergyLevel tags.
    We edit those map entries directly — the same data the Better Batteries
    .pak mod changes — so newly-crafted batteries (and the tools/vehicles
    they're loaded into) carry the boosted capacity. ItemTypes load lazily,
    so we re-apply periodically to catch each type as it comes into memory.

    NOTE: batteries already in a save keep their original capacity (it was
    baked when they were created). Craft fresh ones to get the boost.

    Verified objects/paths (UE4SS dumps):
      /Game/Data/ItemType/DA_BasicBattery_ItemType (+Advanced/PowerCell/PowerCellV2)
      /Script/UWEInventory.UWEItemType:TunableData
      /Script/UWEPower.UWEPowerTerminal:ChargeRate
      /Script/UWEPower.UWEPowerGeneratorComponent:BasePowerGeneration
]]

local ConfigManager = require("ConfigManager")

local MOD_INFO = {
    name = "SN2PowerTweaks",
    display = "Power Tweaks",
    version = "1.0.2",
    github   = "MorlachAU/SN2PowerTweaks",
    nexus_id = "320",
}

local SETTINGS = {
    { key = "Debug", title = "Enable Debug Logging",
      description = "Write each apply step to UE4SS.log for troubleshooting.",
      type = "toggle", default = false },

    { key = "BatteryEnabled", title = "Boost Battery Capacity",
      description = "Multiply max charge on every battery and power cell (Basic, Advanced, PowerCell, PowerCellV2). Affects newly-crafted batteries.",
      type = "toggle", default = true },
    { key = "BatteryMultiplier", title = "Battery Capacity Multiplier (x)",
      description = "1x = vanilla. Newly-crafted batteries hold this many times the energy.",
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

local ConfigLib = ConfigManager.Setup(MOD_INFO, SETTINGS)
ConfigLib:WriteManifest()

local Config = {
    Debug = false,
    BatteryEnabled = true,  BatteryMultiplier  = 2,
    ChargerEnabled = true,  ChargerMultiplier  = 2,
    PowerGenEnabled = true, PowerGenMultiplier = 2
}

local function dbg(msg)
    if Config.Debug then print("[SN2PowerTweaks] " .. tostring(msg)) end
end

local function safeName(obj)
    local ok, name = pcall(function() return obj:GetFullName() end)
    if ok and name then return name end
    return tostring(obj)
end

-- =====================================================================
-- BATTERY CAPACITY — edit the ItemType TunableData map
-- =====================================================================

local TAG_MAXENERGY = "ItemType.TunableData.MaxEnergyLevel"
local TAG_ENERGY    = "ItemType.TunableData.EnergyLevel"

local BATTERY_ITEMTYPES = {
    "/Game/Data/ItemType/DA_BasicBattery_ItemType.DA_BasicBattery_ItemType",
    "/Game/Data/ItemType/DA_AdvancedBattery_ItemType.DA_AdvancedBattery_ItemType",
    "/Game/Data/ItemType/DA_PowerCell_ItemType.DA_PowerCell_ItemType",
    "/Game/Data/ItemType/DA_PowerCellV2_ItemType.DA_PowerCellV2_ItemType",
}

-- "path|tag" -> vanilla base value (snapshotted once), so slider changes
-- always recompute from the true base and never compound.
local BatteryBase = {}

local function applyBatteryCapacity()
    if not Config.BatteryEnabled then return end
    local mult = Config.BatteryMultiplier

    for _, path in ipairs(BATTERY_ITEMTYPES) do
        local it = StaticFindObject(path)          -- only finds loaded assets
        if it and it:IsValid() then
            pcall(function()
                local map = it.TunableData
                if not map then return end
                map:ForEach(function(k, v)
                    local okT, tag = pcall(function() return k:get().TagName:ToString() end)
                    if okT and (tag == TAG_MAXENERGY or tag == TAG_ENERGY) then
                        local bkey = path .. "|" .. tag
                        local firstTime = (BatteryBase[bkey] == nil)
                        if firstTime then BatteryBase[bkey] = v:get() end
                        v:set(BatteryBase[bkey] * mult)
                        if firstTime then
                            dbg("Boosted " .. (path:match("DA_[%w]+") or path) .. " " .. tag ..
                                " " .. tostring(BatteryBase[bkey]) .. " -> " .. tostring(BatteryBase[bkey] * mult))
                        end
                    end
                end)
            end)
        end
    end
end

-- =====================================================================
-- CHARGERS + GENERATORS — runtime instance modification
-- =====================================================================

local BaseChargerRate = {}
local BaseGenPower    = {}

local function applyToCharger(charger)
    if not charger or not charger:IsValid() then return end
    if not Config.ChargerEnabled then return end
    local k = safeName(charger)
    if not BaseChargerRate[k] then BaseChargerRate[k] = charger.ChargeRate end
    charger.ChargeRate = BaseChargerRate[k] * Config.ChargerMultiplier
end

local function applyToGenerator(gen)
    if not gen or not gen:IsValid() then return end
    if not Config.PowerGenEnabled then return end
    local k = safeName(gen)
    if not BaseGenPower[k] then BaseGenPower[k] = gen.BasePowerGeneration end
    gen:SetPowerGeneration(BaseGenPower[k] * Config.PowerGenMultiplier)
end

local function applyChargersAndGenerators()
    local chargers = FindAllOf("UWEPowerTerminal")
    if chargers then for _, c in pairs(chargers) do applyToCharger(c) end end
    local generators = FindAllOf("UWEPowerGeneratorComponent")
    if generators then for _, g in pairs(generators) do applyToGenerator(g) end end
end

NotifyOnNewObject("/Script/UWEPower.UWEPowerTerminal", function(obj)
    ExecuteWithDelay(100, function() applyToCharger(obj) end)
end)
NotifyOnNewObject("/Script/UWEPower.UWEPowerGeneratorComponent", function(obj)
    ExecuteWithDelay(100, function() applyToGenerator(obj) end)
end)

-- =====================================================================
-- BOOTSTRAP
-- =====================================================================

ExecuteWithDelay(3000, function()
    applyBatteryCapacity()
    applyChargersAndGenerators()
end)

-- 1 Hz loop: react to slider changes immediately; every ~3s re-apply battery
-- capacity so lazily-loaded ItemTypes get boosted as they enter memory.
local tick = 0
LoopAsync(1000, function()
    if ConfigLib:UpdateConfig(Config) then
        dbg("Config changed -> re-applying")
        applyBatteryCapacity()
        applyChargersAndGenerators()
    else
        tick = tick + 1
        if tick >= 3 then
            tick = 0
            applyBatteryCapacity()
        end
    end
end)

print("[SN2PowerTweaks] v" .. MOD_INFO.version .. " loaded")
