-- GoblinBörsen: nya funktioner slås på vid säsongsstart
--
-- En ny version kan släppas när som helst under veckan utan att ändra något
-- mitt i säsongen. Funktionen ligger vilande tills dess säsong börjar
-- (måndag 00:00 UTC = 01:00 svensk tid) och slås då på för alla samtidigt.
--
-- Så här gör du:
--   1. Lägg till funktionen nedan med den säsong den ska börja gälla.
--   2. I koden: if ns.FeatureOn("namn") then ... end
--      Nytt mynt: sätt feature = "namn" på myntet i Engine.lua, mer behövs inte.
--      Ändrade kursregler i Engine.lua (E.Step): fråga per tick, så att gamla
--      tick räknas med de gamla reglerna:
--          if ns.FeatureOn("namn", t * E.TICK) then ... end
--   3. Ta bort kollen (och raden här) när funktionen varit på en tid, om du vill.
--
-- I dev-versionen är alla funktioner på direkt (DEV_ALL_ON), så att de går att testa.

local ADDON, ns = ...

-- Säsong 1 började 2026-11-30, säsong 2 2026-12-07, säsong 3 2026-12-14 osv.
-- /borsen säsong visar vilken säsong det är nu.
ns.FEATURES = {
    -- exempel = { season = 3, text = "Nytt mynt: ExempelCoin" },
}

local DEV_ALL_ON = true

local function Now()
    local t = GetServerTime and GetServerTime() or 0
    return t > 0 and t or time()
end

local warned = {}

-- Är funktionen id på? at = tidpunkt i sekunder (standard: nu)
function ns.FeatureOn(id, at)
    local f = ns.FEATURES[id]
    if not f then
        if not warned[id] then
            warned[id] = true
            DEFAULT_CHAT_FRAME:AddMessage("|cffff4444GoblinBörsen-fel:|r okänd funktion '" .. tostring(id) .. "' (saknas i Funktioner.lua)")
        end
        return false
    end
    if ns.IS_DEV and DEV_ALL_ON then return true end
    return ns.Engine.Season(at or Now()) >= f.season
end

-- Plockar bort mynt vars funktion inte är på än. Körs vid inloggning, innan
-- marknaden laddas. Ett mynt som slås på räknas fram från marknadens födelse
-- (som alla nya mynt), så alla får samma kurs oavsett när de loggar in.
function ns.ApplyCoinFeatures()
    local E = ns.Engine
    wipe(E.COINS)
    wipe(E.BY_ID)
    for _, c in ipairs(E.ALL_COINS) do
        if not c.feature or ns.FeatureOn(c.feature) then
            E.COINS[#E.COINS + 1] = c
            c.index = #E.COINS
            E.BY_ID[c.id] = c
        end
    end
end

-- Berätta vad som är nytt när en säsong börjar (anropas från Sasong.lua)
function ns.AnnounceFeatures(season)
    local G, E = ns.G, ns.Engine
    local needReload = false
    for id, f in pairs(ns.FEATURES) do
        if f.season == season then
            G.Print("|cff33ff33Nytt den här säsongen:|r " .. (f.text or id))
            for _, c in ipairs(E.ALL_COINS) do
                if c.feature == id and not E.BY_ID[c.id] then needReload = true end
            end
        end
    end
    if needReload then G.Print("Skriv |cffffd100/reload|r för att få med de nya mynten.") end
end
