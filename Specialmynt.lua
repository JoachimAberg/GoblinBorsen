-- GoblinBörsen: specialmekanik för mynten från version 1.8
--
--   DBL  Bloodsail Doubloon : stiger medan någon i gänget är i Booty Bay eller Ratchet
--   LNN  LinenCoin          : stablecoin, ger 1 % ränta per dygn (även offline)
--   HRTH HearthToken        : stiger varje gång någon använder sin hearthstone
--   SOUL Spirit Healer Shard: stiger varje gång någon i gänget dör
--   THOR Thorium Bar        : stiger när gänget minar högnivåmalm
--   MOON Moonwell           : rör sig mest på natten (sköts av motorn i Engine.lua)

local ADDON, ns = ...
local G

-- Effekterna avtar ju mer BalmeBoiz gör samma sak (se GATHER_CURVES i GoblinBorsen.lua)
local LNN_RATE_PER_DAY = 0.01     -- 1 % ränta per dygn

-- Hearthstone (och shamanens Astral Recall, det räknas också)
local HEARTH_SPELLS = { [8690] = true, [556] = true }

-- Hamnarna på flera språk
local PORTS = {
    ["Booty Bay"] = "Booty Bay", ["Beutebucht"] = "Booty Bay", ["Baie-du-Butin"] = "Booty Bay",
    ["Bahía del Botín"] = "Booty Bay",
    ["Ratchet"] = "Ratchet", ["Ratschet"] = "Ratchet", ["Cabestan"] = "Ratchet", ["Trinquete"] = "Ratchet",
}

-- Högnivåmalm: mithril, truesilver, thorium, dark iron, guld och tunga stenar
local HIGH_ORE = {
    [3858] = true, [7911] = true, [10620] = true, [11370] = true, [2776] = true,
    [12365] = true, [7912] = true,
}

local function IsSecret(v) return issecretvalue and v ~= nil and issecretvalue(v) end

local function IsHighOre(itemID)
    if HIGH_ORE[itemID] then return true end
    -- Nya malmer i WoW: Forever: titta på föremålsnivån
    local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if getInfo then
        local _, _, _, level = getInfo(itemID)
        if level and level >= 40 then return true end
    end
    return false
end

---------------------------------------------------------------------
-- LinenCoin: ränta varje minut, också när marknaden räknas ikapp
---------------------------------------------------------------------
ns.On("OnTick", function(c)
    if not G or c.id ~= "LNN" then return end
    local h = G.W().holdings.LNN
    if h and h.amount > 0 then h.amount = h.amount * (1 + LNN_RATE_PER_DAY / 1440) end
end)

---------------------------------------------------------------------
-- Thorium Bar: högnivåmalm
---------------------------------------------------------------------
local thorCount, thorApplied = 0, 0
ns.On("OnGather", function(act, itemID, qty)
    if act == "mining" and IsHighOre(itemID) then
        local applied = G.GatherImpact("thor", qty)
        thorCount = thorCount + qty
        thorApplied = thorApplied + (applied.THOR or 0)
    end
end)

---------------------------------------------------------------------
-- Händelser: död, hearthstone, hamnar
---------------------------------------------------------------------
local inPort
local function CurrentPort()
    for _, text in ipairs({ GetSubZoneText and GetSubZoneText() or "", GetMinimapZoneText and GetMinimapZoneText() or "",
        GetZoneText and GetZoneText() or "" }) do
        if not IsSecret(text) and PORTS[text] then return PORTS[text] end
    end
end

-- En död räknas bara en gång: spelet kan skicka PLAYER_DEAD flera gånger för
-- samma död (t.ex. när anden släpps). Nästa död räknas först när du levt igen.
local deathCounted = false
local lastDeath, lastHearth = 0, 0

local frame = CreateFrame("Frame")
frame:SetScript("OnEvent", function(_, event, unit, _, spellID)
    if event == "PLAYER_ALIVE" or event == "PLAYER_UNGHOST" then
        -- PLAYER_ALIVE kommer också när anden släpps, så kolla att vi verkligen lever
        if not (UnitIsDeadOrGhost and UnitIsDeadOrGhost("player")) then deathCounted = false end
        return
    end
    if not G or G.Syncing() then return end
    if event == "PLAYER_DEAD" then
        if deathCounted or GetTime() - lastDeath < 30 then return end
        deathCounted, lastDeath = true, GetTime()
        local d = G.GatherImpact("death", 1).SOUL or 0
        G.RecordTrade("DEATH", "SOUL", 0, nil, d)
        G.Print("Du dog. Spirit Healer Shard steg med " .. G.FormatPct(d) .. ". Någon i BalmeBoiz tjänar på det...", "own")
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        if unit ~= "player" or IsSecret(spellID) or not HEARTH_SPELLS[spellID] then return end
        if GetTime() - lastHearth < 10 then return end
        lastHearth = GetTime()
        local d = G.GatherImpact("hearth", 1).HRTH or 0
        G.RecordTrade("HEARTH", "HRTH", 0, nil, d)
    end
end)

ns.On("OnLogin", function()
    G = ns.G
    frame:RegisterEvent("PLAYER_DEAD")
    frame:RegisterEvent("PLAYER_ALIVE")
    frame:RegisterEvent("PLAYER_UNGHOST")
    deathCounted = UnitIsDeadOrGhost and UnitIsDeadOrGhost("player") or false -- loggade in död: räkna inte igen
    frame:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")

    -- Varje minut: är vi i en hamn? Och lägg ut thoriummalm i flödet ibland.
    local minutes = 0
    C_Timer.NewTicker(60, function()
        if G.Syncing() then return end
        local port = CurrentPort()
        if port then
            G.GatherImpact("port", 1)
            if inPort ~= port then G.RecordTrade("PORT", port, 0) end
        end
        inPort = port
        minutes = minutes + 1
        if minutes % 2 == 0 and thorCount > 0 then
            G.RecordTrade("THORORE", "THOR", thorCount, nil, thorApplied)
            thorCount, thorApplied = 0, 0
        end
    end)
end)

---------------------------------------------------------------------
-- Flödet
---------------------------------------------------------------------
ns.On("FeedText", function(e, who)
    if e.kind == "DEATH" then
        return "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_8:12|t " .. who .. " dog! SOUL "
            .. G.FormatPct(e.pct or 0) .. " (vila i frid)"
    elseif e.kind == "HEARTH" then
        return who .. " hearthade hem: HRTH " .. G.FormatPct(e.pct or 0)
    elseif e.kind == "PORT" then
        return who .. " har lagt till i " .. (e.coin or "hamn") .. ". DBL stiger så länge hen är kvar"
    elseif e.kind == "THORORE" then
        return who .. " bröt " .. e.kr .. " högnivåmalm: THOR " .. G.FormatPct(e.pct or 0)
    end
end)
