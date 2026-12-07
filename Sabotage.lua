-- GoblinBörsen: smutsiga trick
--
-- Sprid FUD: ett falskt rykte hamnar i allas nyhetslista, precis som en riktig
--   nyhet, och kursen faller. 25 % risk att du blir avslöjad efter 5-10 minuter:
--   då står ditt namn i flödet och kursen studsar upp igen.
--
-- Hyr Defias: ett anonymt sabotage som slår till om 5-15 minuter och får kursen
--   att rasa. 25 % risk att Defias tar pengarna och försvinner.
--
-- Fulspel ska vara ett dyrt hasardspel, inte en pengamaskin:
--   * Priset följer skadan: en andel av vad RESTEN av BalmeBoiz har i myntet.
--   * Priset dubblas för varje gång du använder samma trick under säsongen.
--   * Har du en short i myntet riskerar du en utredning för insiderhandel:
--     shorten stängs och du får böter på 20 % av insatsen.
-- Båda har dessutom avtagande effekt per mynt.

local ADDON, ns = ...
local G

local FUD = { base = 1000, share = 0.06, cooldown = 30 * 60, investigate = 0.5 }
local DEFIAS = { base = 2500, share = 0.12, cooldown = 60 * 60, investigate = 0.4 }
local FUD_BUST_CHANCE, DEFIAS_FAIL_CHANCE = 0.25, 0.25
local FINE = 0.20             -- böter: 20 % av shortens insats
local CONFIRM_SECONDS = 4

-- Vad resten av BalmeBoiz har i myntet just nu (enligt topplistan)
local function OthersHoldings(coin)
    local DB, me = G.DB(), G.MyGuid()
    local season = G.E.Season(GetServerTime())
    local total = 0
    for guid, b in pairs(DB.board) do
        if guid ~= me and (b.season or season) == season and b.holdings then
            local v = b.holdings[coin]
            if v and v > 0 then total = total + v end
        end
    end
    return total
end

-- Pris: andel av skadan (minst grundpriset), dubblat för varje användning i säsongen
local function Cost(trick, coin, used)
    return math.floor(math.max(trick.base, trick.share * OthersHoldings(coin)) * 2 ^ (used or 0) + 0.5)
end

-- Har du en short i myntet när attacken slår till: utredning efter 2-5 minuter
local function MaybeInvestigate(coin, chance, why)
    local W = G.W()
    local sh = W.shorts[coin]
    if not sh or math.random() >= chance then return end
    W.investigation = { coin = coin, margin = sh.margin, why = why, at = GetServerTime() + math.random(120, 300) }
end

local DEFIAS_HEADLINES = {
    "Defias-brödraskapet har slagit till mot %s! Kassaskåpen är tomma.",
    "Inbrott hos %s: Defias har stulit privata nycklar!",
    "Röda bandanas sågs utanför %s-kontoret i natt. Nu är allt borta.",
}

local function IsSecret(v) return issecretvalue and v ~= nil and issecretvalue(v) end

-- Dubbelklick för att bekräfta, så att man inte råkar spendera pengar
local lastClick = {}
local function Confirmed(action, text)
    local now = GetTime()
    if lastClick[action] and now - lastClick[action] < CONFIRM_SECONDS then
        lastClick[action] = nil
        return true
    end
    lastClick[action] = now
    G.Print(text .. " |cffffd100Klicka igen inom " .. CONFIRM_SECONDS .. " sekunder för att bekräfta.|r")
    return false
end

local function Cooldown(last, length)
    if last and GetServerTime() - last < length then
        return math.ceil((length - (GetServerTime() - last)) / 60)
    end
end

local function ShowFakeNews(coin, text)
    -- Ser ut exakt som en riktig nyhet
    G.AddNews(text, "dump", coin)
    local DB = G.DB()
    if DB.newsInChat ~= false then G.Print("|cffff6644" .. text .. "|r") end
    local h = G.W().holdings[coin]
    if h and h.amount > 0 then G.Alert(text) end
end

---------------------------------------------------------------------
-- FUD
---------------------------------------------------------------------
local function SpreadFUD()
    if G.Syncing() then G.Print("Vänta tills marknaden är synkad.") return end
    local W = G.W()
    local coin = G.Selected()
    local c = G.BY_ID[coin]
    local wait = Cooldown(W.lastFud, FUD.cooldown)
    if wait then G.Print("Folk är fortfarande misstänksamma. Vänta " .. wait .. " minuter innan nästa FUD.") return end
    local cost = Cost(FUD, coin, W.fudCount)
    if W.cash < cost then G.Print("FUD om " .. coin .. " kostar " .. G.FormatKR(cost) .. " just nu.") return end
    local warn = W.shorts[coin] and " |cffff8800Du har en short i " .. coin .. ": risk för utredning om insiderhandel!|r" or ""
    if not Confirmed("fud", "Sprida FUD om " .. c.name .. " för " .. G.FormatKR(cost) .. "?" .. warn) then return end

    W.cash = W.cash - cost
    W.lastFud = GetServerTime()
    W.fudCount = (W.fudCount or 0) + 1
    local list = G.E.HEADLINES.dump
    local idx = math.random(#list)
    local text = list[idx]:format(c.name)
    local d = G.GatherImpact("fud_" .. coin, 1)[coin] or 0
    G.Broadcast(table.concat({ G.Header("FN"), coin, idx }, G.SEP))
    G.AddNews(text, "dump", coin)
    G.Print(string.format("Du spred FUD: \"%s\" %s %s", text, coin, G.FormatPct(d)))
    if math.random() < FUD_BUST_CHANCE then
        W.fudBust = { coin = coin, at = GetServerTime() + math.random(300, 600), d = d }
    end
    MaybeInvestigate(coin, FUD.investigate, "FUD")
    G.RefreshUI()
end

---------------------------------------------------------------------
-- Defias
---------------------------------------------------------------------
local function HireDefias()
    if G.Syncing() then G.Print("Vänta tills marknaden är synkad.") return end
    local W = G.W()
    local coin = G.Selected()
    local c = G.BY_ID[coin]
    if W.defias then G.Print("Defias jobbar redan på ett uppdrag åt dig.") return end
    local wait = Cooldown(W.lastDefias, DEFIAS.cooldown)
    if wait then G.Print("Defias tar inga nya uppdrag från dig på " .. wait .. " minuter.") return end
    local cost = Cost(DEFIAS, coin, W.defiasCount)
    if W.cash < cost then G.Print("Defias vill ha " .. G.FormatKR(cost) .. " för ett jobb mot " .. coin .. ".") return end
    local warn = W.shorts[coin] and " |cffff8800Du har en short i " .. coin .. ": risk för utredning om insiderhandel!|r" or ""
    if not Confirmed("defias", "Hyra Defias mot " .. c.name .. " för " .. G.FormatKR(cost) .. "?" .. warn) then return end

    W.cash = W.cash - cost
    W.lastDefias = GetServerTime()
    W.defiasCount = (W.defiasCount or 0) + 1
    W.defias = { coin = coin, at = GetServerTime() + math.random(300, 900), ok = math.random() >= DEFIAS_FAIL_CHANCE }
    G.Print("Du hyrde Defias. De slår till mot " .. c.name .. " inom 15 minuter... om de håller vad de lovar.")
    G.RefreshUI()
end

local function DefiasStrike()
    local W = G.W()
    local job = W.defias
    W.defias = nil
    local c = G.BY_ID[job.coin]
    if not c then return end
    if not job.ok then
        G.Print("|cffff4444Defias tog dina pengar och försvann. Typiskt.|r")
        return
    end
    local d = G.GatherImpact("defias_" .. job.coin, 1)[job.coin] or 0
    local idx = math.random(#DEFIAS_HEADLINES)
    local text = DEFIAS_HEADLINES[idx]:format(c.name)
    G.Broadcast(table.concat({ G.Header("DF"), job.coin, idx, math.floor(d * 1000000 - 0.5) }, G.SEP))
    G.AddNews(text, "dump", job.coin)
    G.AddFeed({ t = time(), name = "Okänd", kind = "DEFIAS", coin = job.coin, kr = 0, pct = d }, false)
    G.Print(string.format("|cff33ff33Defias slog till!|r %s %s. Ingen vet att det var du.", job.coin, G.FormatPct(d)))
    MaybeInvestigate(job.coin, DEFIAS.investigate, "Defias")
end

---------------------------------------------------------------------
-- Tidsstyrda händelser (sparas, så de överlever utloggning)
---------------------------------------------------------------------
ns.On("OnSecond", function()
    if not G or G.Syncing() then return end
    local W = G.W()
    local now = GetServerTime()
    if W.defias and now >= W.defias.at then DefiasStrike() end
    if W.investigation and now >= W.investigation.at then
        local inv = W.investigation
        W.investigation = nil
        local prefix = "|cffff4444Utredning:|r "
        if W.shorts[inv.coin] then G.CoverAt(inv.coin, G.Price(inv.coin), nil, prefix) end
        local fine = math.min(math.floor(inv.margin * FINE + 0.5), math.max(W.cash, 0))
        W.cash = W.cash - fine
        G.RecordTrade("BUSTED", inv.coin, fine)
        G.Alert("Du åkte fast för insiderhandel! Böter: " .. G.FormatKR(fine))
        G.Sound("RAID_WARNING")
        G.Print(string.format("|cffff4444Stormwinds finansinspektion har utrett dig för insiderhandel i %s (%s)!|r "
            .. "Shorten är stängd och du får böter på %s.", inv.coin, inv.why, G.FormatKR(fine)))
        G.RefreshUI()
    end
    if W.fudBust and now >= W.fudBust.at then
        local bust = W.fudBust
        W.fudBust = nil
        local rebound = -(bust.d or 0) * 1.2
        G.LocalImpact(bust.coin, rebound)
        G.RecordTrade("FUDBUST", bust.coin, 0, nil, rebound)
        G.Print("|cffff4444Du blev avslöjad!|r Alla vet nu att du spred FUD om " .. bust.coin .. ". Kursen studsar tillbaka.")
        G.RefreshUI()
    end
end)

---------------------------------------------------------------------
-- Meddelanden från andra
---------------------------------------------------------------------
ns.On("OnMessage", function(kind, f)
    if not G then return end
    if kind == "FN" then
        local coin, idx = f[6], tonumber(f[7])
        local c = G.BY_ID[coin or ""]
        local list = G.E.HEADLINES.dump
        if c and idx and list[idx] then ShowFakeNews(coin, list[idx]:format(c.name)) end
    elseif kind == "DF" then
        local coin, idx, ppm = f[6], tonumber(f[7]), tonumber(f[8])
        local c = G.BY_ID[coin or ""]
        if not c or not idx or not DEFIAS_HEADLINES[idx] then return end
        ShowFakeNews(coin, DEFIAS_HEADLINES[idx]:format(c.name))
        G.AddFeed({ t = time(), name = "Okänd", kind = "DEFIAS", coin = coin, kr = 0, pct = (ppm or 0) / 1000000 }, true)
    end
end)

ns.On("FeedText", function(e, who)
    if e.kind == "FUDBUST" then
        return string.format("%s ertappades med att sprida FUD om %s! Kursen studsar tillbaka (%s)",
            who, e.coin, G.FormatPct(e.pct or 0))
    elseif e.kind == "BUSTED" then
        return string.format("|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_8:12|t %s åkte fast för insiderhandel i %s! "
            .. "Böter: %s", who, e.coin, G.FormatKR(e.kr))
    elseif e.kind == "DEFIAS" then
        return string.format("|cffff4444Defias slog till mot %s!|r (%s) Vem beställde det...?", e.coin, G.FormatPct(e.pct or 0))
    end
end)

ns.Actions.FUD = function() SpreadFUD() end
ns.Actions.Defias = function() HireDefias() end

ns.On("OnLogin", function()
    G = ns.G
    for _, c in ipairs(G.COINS) do
        G.RegisterCurve("fud_" .. c.id, c.id, { k = -0.065, unit = 1, cap = 0.20 })
        G.RegisterCurve("defias_" .. c.id, c.id, { k = -0.12, unit = 1, cap = 0.25 })
    end
end)

ns.On("OnSlash", function(cmd)
    if cmd == "fud" then SpreadFUD() return true end
    if cmd == "defias" then HireDefias() return true end
end)
