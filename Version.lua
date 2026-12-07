-- GoblinBörsen: versionskoll
--
-- Varnar om någon i gänget kör en annan version eller nyckel, eftersom ni då
-- inte ser samma börs.

local ADDON, ns = ...
local warned = {}

local function Short(name)
    return name and name ~= "" and name or "Någon"
end

-- Meddelanden från en annan nyckel eller motorversion
ns.On("OnForeign", function(f, sender, why)
    local G = ns.G
    if not G then return end
    local kind, name = f[1], f[5]
    local version = (kind == "S" and f[9]) or (kind == "H" and f[6]) or nil
    local key = sender or name or "?"
    if warned[key] then return end
    warned[key] = true
    G.Print(string.format("|cffff8800Varning:|r %s kör %s%s. Ni ser INTE samma börs! Du kör version %s. "
        .. "Se till att alla har samma zip-fil.",
        Short(name),
        why == "proto" and "en helt annan version av GoblinBörsen" or "en annan nyckel eller version",
        version and version ~= "" and (" (" .. version .. ")") or "",
        G.ADDON_VERSION))
end)

-- Samma marknad men annan addonversion: marknaden stämmer, men tipsa om uppdatering
ns.On("OnMessage", function(kind, f, sender, guid, name)
    local G = ns.G
    if not G then return end
    local version = (kind == "S" and f[9]) or (kind == "H" and f[6]) or nil
    if not version or version == "" or version == G.ADDON_VERSION then return end
    local key = "v:" .. (guid or "?")
    if warned[key] then return end
    warned[key] = true
    G.Print(string.format("%s kör version %s och du kör %s. Marknaden är densamma, men den som har "
        .. "den äldre versionen saknar nya funktioner.", Short(name), version, G.ADDON_VERSION))
end)
