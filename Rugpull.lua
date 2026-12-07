-- GoblinBörsen: rug pulls och panikförsäljning
--
-- När din försäljning (eller short) trycker ner kursen mer än 5 % pekas den i
-- BalmeBoiz som har störst innehav kvar i myntet ut i flödet, och alla som
-- äger myntet får en stor varning. Varningen kommer efter försäljningen, så
-- det går inte att hinna före.
--
-- Faller kursen mer än 20 % av en enda affär får goblinerna panik och säljer
-- själva: kursen faller 3-6 % till.

local ADDON, ns = ...
local G

local RUG_THRESHOLD = 0.05
local PANIC_THRESHOLD = 0.20
local SKULL = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_8:12|t"

-- Den (förutom jag) som har störst innehav i myntet enligt topplistan
local function BiggestHolder(coin)
    local DB = G.DB()
    local me = G.MyGuid()
    local season = G.E.Season(GetServerTime())
    local best, bestValue
    for guid, b in pairs(DB.board) do
        if guid ~= me and (b.season or season) == season and b.holdings then
            local v = b.holdings[coin]
            if v and v > 0 and (not bestValue or v > bestValue) then best, bestValue = b, v end
        end
    end
    return best
end

ns.On("OnDump", function(coin, drop, when)
    if not G or not drop or drop < RUG_THRESHOLD then return end
    local victim = BiggestHolder(coin)
    if victim then
        G.RecordTrade("RUG", coin .. ":" .. (victim.name or "?"), 0, nil, -drop, when)
        G.Print(string.format("%s Du rug-pullade %s på %s (%s)!", SKULL, victim.name or "?", coin, G.FormatPct(-drop)))
    end
    if drop >= PANIC_THRESHOLD then
        local panic = 0.03 + math.random() * 0.03
        G.LocalImpact(coin, -panic, when)
        G.RecordTrade("PANIC", coin, 0, nil, -panic, when)
        G.Print(string.format("|cffff4444Din dump fick goblinerna att få panik!|r %s föll %s till.", coin, G.FormatPct(-panic)))
    end
end)

-- Larm till alla som äger myntet när någon annan dumpar
ns.On("OnMessage", function(kind, f, sender, guid, name)
    if kind ~= "T" or f[7] ~= "RUG" or not G then return end
    local coin, victim = (f[8] or ""):match("^([^:]+):(.*)$")
    if not coin then return end
    local pct = tonumber(f[11]) and tonumber(f[11]) / 1000 or 0
    local W = G.W()
    local h = W.holdings[coin]
    if victim == G.MyName() then
        G.Alert(string.format("%s %s RUG-PULLADE DIG på %s! %s", SKULL, name or "Någon", coin, G.FormatPct(pct)))
        G.Sound("RAID_WARNING")
    elseif h and h.amount > 0 then
        G.Alert(string.format("%s DUMPADE %s! %s", name or "Någon", coin, G.FormatPct(pct)))
        G.Sound("RAID_WARNING")
    end
end)

ns.On("FeedText", function(e, who)
    if e.kind == "RUG" then
        local coin, victim = (e.coin or ""):match("^([^:]+):(.*)$")
        if victim == G.MyName() then victim = "|cffff4444DIG|r" end
        return string.format("%s %s rug-pullade %s på %s (%s)", SKULL, who, victim or "?", coin or "?",
            G.FormatPct(e.pct or 0))
    elseif e.kind == "PANIC" then
        return string.format("|cffff4444Panik i %s!|r Goblinerna säljer allt i ren skräck (%s)", e.coin,
            G.FormatPct(e.pct or 0))
    end
end)

ns.On("OnLogin", function() G = ns.G end)
