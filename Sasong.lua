-- GoblinBörsen: säsonger
--
-- En säsong är en vecka (måndag 00:00 UTC, alltså 01:00 svensk tid). När den
-- tar slut sparas topplistan i en hall of fame, och alla börjar om med en ny
-- plånbok. Själva marknaden fortsätter som vanligt.

local ADDON, ns = ...
local G

local function Standings(season)
    local DB = G.DB()
    local list = {}
    for guid, b in pairs(DB.board) do
        if b.season == season then
            local start = (b.start and b.start > 0) and b.start or G.START_CASH
            list[#list + 1] = { name = b.name, total = b.total or 0, pct = ((b.total or 0) - start) / start, guid = guid }
        end
    end
    table.sort(list, function(a, b) return a.total > b.total end)
    return list
end

local function TimeLeft(seconds)
    local d = math.floor(seconds / 86400)
    local h = math.floor((seconds % 86400) / 3600)
    local m = math.floor((seconds % 3600) / 60)
    if d > 0 then return d .. " d " .. h .. " h" end
    if h > 0 then return h .. " h " .. m .. " min" end
    return m .. " min"
end

-- Avslutar plånbokens säsong och startar en ny
local function Rollover(current)
    local W, DB = G.W(), G.DB()
    local old = W.season

    -- Spara vår slutställning på topplistan innan vi nollställer
    local me = G.MyGuid()
    if me then
        DB.board[me] = DB.board[me] or {}
        local b = DB.board[me]
        b.name, b.total, b.start, b.season, b.updated = G.MyName(), G.TotalValue(), W.start, old, time()
    end

    -- Berätta för gänget hur det gick, så att deras hall of fame blir rätt
    G.Broadcast(table.concat({ G.Header("SF"), old, math.floor(G.TotalValue()), math.floor(W.start) }, G.SEP))

    DB.hof = DB.hof or {}
    local standings = Standings(old)
    DB.hof[old] = DB.hof[old] or { ended = G.E.SeasonEnd(old), results = standings }

    local place
    for i, r in ipairs(standings) do if r.guid == me then place = i end end
    G.Print(string.format("|cffffd100Säsong %d är slut!|r", old))
    if standings[1] then
        G.Print(string.format("  Vinnare: |cffffd100%s|r med %s (%s).", standings[1].name,
            G.FormatKR(standings[1].total), G.FormatPct(standings[1].pct)))
    end
    if place then G.Print(string.format("  Du kom på plats %d av %d.", place, #standings)) end

    local nw = G.NewWallet()
    nw.season = current
    nw.lastSeasonPlace = place
    G.SetWallet(nw)
    G.Print(string.format("Säsong %d har börjat. Du har %s. Lycka till!", current, G.FormatKR(G.START_CASH)))
    ns.AnnounceFeatures(current)
    G.AddFeed({ t = time(), name = "Börsen", kind = "SEASON", coin = "", kr = current }, false)
    G.SendStatus()
    G.RefreshUI()
end

local function Check()
    if not G or G.Syncing() then return end
    local W = G.W()
    local current = G.E.Season(GetServerTime())
    if not W.season then
        W.season = current
    elseif W.season < current then
        Rollover(current)
    end
end

ns.On("OnLogin", function() G = ns.G end)

-- Någon annans slutresultat för en säsong
ns.On("OnMessage", function(kind, f, sender, guid, name)
    if kind ~= "SF" or not G then return end
    local season, total, start = tonumber(f[6]), tonumber(f[7]), tonumber(f[8])
    if not season or not total then return end
    local DB = G.DB()
    local hof = DB.hof and DB.hof[season]
    if hof then
        -- Vi har redan avslutat säsongen: uppdatera resultatlistan
        local found
        for _, r in ipairs(hof.results) do
            if r.guid == guid then found = r end
        end
        if not found then
            found = { guid = guid }
            table.insert(hof.results, found)
        end
        start = (start and start > 0) and start or G.START_CASH
        found.name, found.total, found.pct = name, total, (total - start) / start
        table.sort(hof.results, function(a, b) return a.total > b.total end)
    else
        -- Vi har inte avslutat säsongen än: spara på topplistan så att det kommer med
        DB.board[guid] = DB.board[guid] or {}
        local b = DB.board[guid]
        b.name, b.total, b.start, b.season, b.updated = name, total, start, season, time()
    end
end)
ns.On("OnMarketReady", Check) -- efter att marknaden räknats ikapp (så att ordrar och vad hinner avgöras)

local lastCheck = 0
ns.On("OnSecond", function()
    if GetTime() - lastCheck < 10 then return end
    lastCheck = GetTime()
    Check()
end)

ns.On("FeedText", function(e)
    if e.kind == "SEASON" then
        return "|cffffd100Säsong " .. e.kr .. " har börjat! Alla börjar om med "
            .. G.FormatKR(G.START_CASH) .. ".|r"
    end
end)

-- Säsongsinfo i topplistepanelen
ns.On("OnRefresh", function()
    local social = G and G.Social()
    if not social or not social:IsShown() then return end
    if not social.seasonText then
        social.seasonText = social:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        social.seasonText:SetPoint("TOPRIGHT", -14, -32)
        social.hofText = social:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        social.hofText:SetPoint("BOTTOMRIGHT", -14, 12)
    end
    local now = GetServerTime()
    local season = G.E.Season(now)
    social.seasonText:SetText(string.format("Säsong %d · slutar om %s", season, TimeLeft(G.E.SeasonEnd(season) - now)))
    local DB = G.DB()
    local last = DB.hof and DB.hof[season - 1]
    if last and last.results and last.results[1] then
        social.hofText:SetText("Förra vinnaren: |cffffd100" .. last.results[1].name .. "|r")
    else
        social.hofText:SetText("")
    end
end)

ns.On("OnSlash", function(cmd)
    if cmd == "hof" or cmd == "säsong" or cmd == "sasong" then
        local DB = G.DB()
        local now = GetServerTime()
        local season = G.E.Season(now)
        G.Print(string.format("Säsong %d slutar om %s.", season, TimeLeft(G.E.SeasonEnd(season) - now)))
        local any = false
        for s = season - 1, 1, -1 do
            local h = DB.hof and DB.hof[s]
            if h and h.results and h.results[1] then
                any = true
                local r = h.results
                G.Print(string.format("  Säsong %d: 1. %s (%s)%s%s", s, r[1].name, G.FormatPct(r[1].pct),
                    r[2] and ("  2. " .. r[2].name) or "", r[3] and ("  3. " .. r[3].name) or ""))
            end
        end
        if not any then G.Print("  Ingen säsong har avslutats än.") end
        return true
    end
end)
