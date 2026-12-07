-- GoblinBörsen: dungeons, bossar och guldinflation
--
-- * Varje minut som BalmeBoiz är inne i en dungeon trycks "dess" mynt ner.
-- * Varje boss som dör ger en extra smäll. Raider slår hårdare.
-- * Allt guld ni lootar trycker ner Goblincoin (goblins hatar inflation).
--
-- En grupp räknas EN gång: alla i gruppen använder samma nyckel för samma minut
-- och samma boss, så det blir inte fyra gånger så mycket för att ni är fyra.
-- Allt har avtagande effekt och tak, precis som insamlingen.

local ADDON, ns = ...
local G

-- id = instansens id från GetInstanceInfo() (samma på alla språk).
-- För de nya dungeonsen i WoW: Forever används det engelska namnet tills id:t är känt
-- (skriv /borsen dungeon inne i en dungeon för att se dess id).
local DUNGEONS = {
    -- Nya i WoW: Forever
    { names = { "Alcaz Prison" },      coin = "DBL",  why = "Defias och naga slåss om fängelset" },
    { names = { "Blackmaw Hold" },     coin = "FEL",  why = "ni rensar ut korruptionen" },
    { names = { "Shaper's Terrace" },  coin = "GNT",  why = "titanteknik gör gnomernas prylar omoderna" },
    { names = { "The Drowned City", "Drowned City" }, coin = "MRGL", why = "naga driver bort murlocsen" },
    -- Klassiska 50-60
    { ids = { 230 }, names = { "Blackrock Depths" }, coin = "THOR", why = "Dark Iron-dvärgarnas thorium hamnar på marknaden" },
    { ids = { 229 }, names = { "Blackrock Spire" },  coin = "THOR", why = "Dark Iron-dvärgarnas thorium hamnar på marknaden" },
    { ids = { 329 }, names = { "Stratholme" },       coin = "SOUL", why = "ni befriar själar" },
    { ids = { 289 }, names = { "Scholomance" },      coin = "SOUL", why = "ni befriar själar" },
    { ids = { 429 }, names = { "Dire Maul" },        coin = "MOON", why = "Highborne-magin läcker ut" },
    { ids = { 109 }, names = { "Sunken Temple", "The Temple of Atal'Hakkar" }, coin = "MRGL", why = "träsket rörs upp" },
    -- Lägre nivåer (för alts)
    { ids = { 36 },  names = { "The Deadmines", "Deadmines" }, coin = "DBL",  why = "ni plundrar piraterna" },
    { ids = { 90 },  names = { "Gnomeregan" },        coin = "GNT",  why = "troggs har tagit över" },
    { ids = { 48 },  names = { "Blackfathom Deeps" }, coin = "MRGL", why = "murlocsen jagas" },
    { ids = { 33 },  names = { "Shadowfang Keep" },   coin = "SOUL", why = "ni befriar själar" },
    -- Raider (slår hårdare)
    { names = { "Barrow Deeps" }, coin = "FEL", raid = true, why = "korruptionen under Blackmaw Hold slås tillbaka" },
    { names = { "Hyjal Summit" }, coin = "FEL", raid = true, why = "demonerna drivs tillbaka" },
    { ids = { 409 }, names = { "Molten Core" },    coin = "THOR", raid = true, why = "Ragnaros smedjor töms" },
    { ids = { 469 }, names = { "Blackwing Lair" }, coin = "THOR", raid = true, why = "Nefarians förråd plundras" },
    { ids = { 249 }, names = { "Onyxia's Lair" },  coin = "GBC",  raid = true, why = "drakskatten översvämmar marknaden" },
    { ids = { 309 }, names = { "Zul'Gurub" },      coin = "MOON", raid = true, why = "Hakkars blodmåne bleknar" },
    { ids = { 509, 531 }, names = { "Ruins of Ahn'Qiraj", "Temple of Ahn'Qiraj" }, coin = "WAX", raid = true, why = "insekterna äter upp ljusen" },
    { ids = { 533 }, names = { "Naxxramas" },      coin = "SOUL", raid = true, why = "tusentals själar befrias" },
}

local byId, byName = {}, {}
for _, d in ipairs(DUNGEONS) do
    for _, id in ipairs(d.ids or {}) do byId[id] = d end
    for _, n in ipairs(d.names or {}) do byName[n:lower()] = d end
end

local function IsSecret(v) return issecretvalue and v ~= nil and issecretvalue(v) end

local function Current()
    if not GetInstanceInfo then return end
    local name, itype, _, _, _, _, _, id = GetInstanceInfo()
    if itype ~= "party" and itype ~= "raid" then return end
    local d = (not IsSecret(id) and id and byId[id]) or nil
    if not d and name and not IsSecret(name) then d = byName[name:lower()] end
    if d then return d, (not IsSecret(name) and name) or (d.names and d.names[1]) or "en dungeon" end
end

local function Src(kind, coin) return kind .. "_" .. coin end

---------------------------------------------------------------------
-- Närvaro: varje minut i dungeonen
---------------------------------------------------------------------
local current
local function Tick()
    if not G or G.Syncing() then return end
    local d, name = Current()
    if d then
        local now = GetServerTime()
        local kind = d.raid and "rdng" or "dng"
        G.GatherImpact(Src(kind, d.coin), 1, now, kind .. "." .. d.coin .. "." .. math.floor(now / 60))
        if current ~= d then
            G.RecordTrade("DUNGEON", d.coin .. ":" .. name, 0)
        end
    end
    current = d
end

---------------------------------------------------------------------
-- Bossar
---------------------------------------------------------------------
local function Header(kind) return G.Header(kind) end

local function BossFeed(key, coin, boss, dungeon, d, who)
    local DB = G.DB()
    DB.bossSeen = DB.bossSeen or {}
    if DB.bossSeen[key] then return end
    DB.bossSeen[key] = time()
    G.AddFeed({ t = time(), name = who or "BalmeBoiz", kind = "BOSS", coin = coin .. ":" .. boss .. ":" .. dungeon,
        kr = 0, pct = d }, who ~= G.MyName())
end

local frame = CreateFrame("Frame")
frame:SetScript("OnEvent", function(_, event, ...)
    if not G or G.Syncing() then return end
    if event == "ENCOUNTER_END" then
        local encounterID, encounterName, _, _, success = ...
        if success ~= 1 or IsSecret(encounterID) then return end
        local d, dname = Current()
        if not d then return end
        local boss = (encounterName and not IsSecret(encounterName)) and encounterName or "en boss"
        local now = GetServerTime()
        -- Samma nyckel för hela gruppen: boss + kvart
        local key = "boss." .. tostring(encounterID) .. "." .. math.floor(now / 900)
        local kind = d.raid and "rboss" or "boss"
        local applied = G.GatherImpact(Src(kind, d.coin), 1, now, key)
        local eff = applied[d.coin]
        if eff then
            G.Broadcast(table.concat({ Header("BK"), key, d.coin, G.Clean(boss), G.Clean(dname),
                math.floor(eff * 1000000 + (eff >= 0 and 0.5 or -0.5)) }, G.SEP))
            BossFeed(key, d.coin, boss, dname, eff, G.MyName())
        end
    elseif event == "CHAT_MSG_MONEY" then
        ns.OnMoney(...)
    elseif event == "PLAYER_ENTERING_WORLD" then
        C_Timer.After(3, Tick)
    end
end)

-- Andras bosskills (för flödet; själva kurspåverkan kommer som vanligt)
ns.On("OnMessage", function(kind, f, sender, guid, name)
    if kind ~= "BK" or not G then return end
    local key, coin, boss, dungeon, ppm = f[6], f[7], f[8], f[9], tonumber(f[10])
    if key and coin and ppm then BossFeed(key, coin, boss or "en boss", dungeon or "en dungeon", ppm / 1000000, name) end
end)

---------------------------------------------------------------------
-- Guldinflation
---------------------------------------------------------------------
local moneyPatterns = {}
local goldSum, goldApplied = 0, 0

local function BuildMoneyPatterns()
    for _, entry in ipairs({ { GOLD_AMOUNT, 1 }, { SILVER_AMOUNT, 0.01 }, { COPPER_AMOUNT, 0.0001 } }) do
        local str, factor = entry[1], entry[2]
        if type(str) == "string" then
            moneyPatterns[#moneyPatterns + 1] = { str:gsub("%%d", "(%%d+)"), factor }
        end
    end
end

function ns.OnMoney(msg)
    if type(msg) ~= "string" or IsSecret(msg) then return end
    local gold = 0
    for _, p in ipairs(moneyPatterns) do
        local n = tonumber(msg:match(p[1]))
        if n then gold = gold + n * p[2] end
    end
    if gold <= 0 then return end
    local applied = G.GatherImpact("gold", gold)
    goldSum = goldSum + gold
    goldApplied = goldApplied + (applied.GBC or 0)
end

---------------------------------------------------------------------
-- Flödet
---------------------------------------------------------------------
ns.On("FeedText", function(e, who)
    if e.kind == "DUNGEON" then
        local coin, name = (e.coin or ""):match("^([^:]+):(.*)$")
        return string.format("%s gick in i %s. %s börjar falla", who, name or "en dungeon", coin or "?")
    elseif e.kind == "BOSS" then
        local coin, boss, dungeon = (e.coin or ""):match("^([^:]+):([^:]*):(.*)$")
        return string.format("|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_7:12|t %s fällde %s i %s: %s %s",
            who, boss or "en boss", dungeon or "?", coin or "?", G.FormatPct(e.pct or 0))
    elseif e.kind == "GOLD" then
        return string.format("%s lootade %d guld. Inflationen pressar GBC %s", who, e.kr, G.FormatPct(e.pct or 0))
    end
end)

ns.On("OnLogin", function()
    G = ns.G
    for _, d in ipairs(DUNGEONS) do
        if d.raid then
            G.RegisterCurve(Src("rdng", d.coin), d.coin, { k = -0.07, unit = 30, cap = 0.25 })
            G.RegisterCurve(Src("rboss", d.coin), d.coin, { k = -0.06, unit = 1, cap = 0.30 })
        else
            G.RegisterCurve(Src("dng", d.coin), d.coin, { k = -0.05, unit = 30, cap = 0.20 })
            G.RegisterCurve(Src("boss", d.coin), d.coin, { k = -0.04, unit = 1, cap = 0.25 })
        end
    end
    BuildMoneyPatterns()
    frame:RegisterEvent("ENCOUNTER_END")
    frame:RegisterEvent("CHAT_MSG_MONEY")
    frame:RegisterEvent("PLAYER_ENTERING_WORLD")
    C_Timer.NewTicker(60, Tick)
    -- Lägg ut guldet i flödet var 5:e minut
    C_Timer.NewTicker(300, function()
        if goldSum >= 1 then G.RecordTrade("GOLD", "GBC", goldSum, nil, goldApplied) end
        goldSum, goldApplied = 0, 0
    end)
    -- Städa bort gamla bossnycklar
    local DB = G.DB()
    for k, t in pairs(DB.bossSeen or {}) do if time() - t > 86400 then DB.bossSeen[k] = nil end end
end)

ns.On("OnSlash", function(cmd)
    if cmd ~= "dungeon" then return end
    if not GetInstanceInfo then G.Print("GetInstanceInfo finns inte.") return true end
    local name, itype, _, _, _, _, _, id = GetInstanceInfo()
    local d = Current()
    G.Print(string.format("Instans: %s (typ %s, id %s). %s", tostring(name), tostring(itype), tostring(id),
        d and ("Påverkar " .. d.coin .. ": " .. d.why .. ".") or "Ingen koppling till något mynt."))
    return true
end)
