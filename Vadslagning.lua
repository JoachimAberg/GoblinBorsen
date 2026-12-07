-- GoblinBörsen: vadslagning mellan spelare
--
-- Någon utmanar gänget: "Jag slår vad om 1 000 KR att GBC är över 105 kl 20:00".
-- Den första som antar matchar insatsen. Vid deadline vinner den som hade rätt
-- och får båda insatserna.
--
-- Vadet avgörs på börsens GRUNDKURS (utan gängets effekt). Grundkursen är
-- förutbestämd och exakt densamma för alla, så alla räknar fram samma vinnare,
-- även den som var offline vid deadline. (Tips: en insiderinfo från goblinen
-- handlar om grundkursen...)

local ADDON, ns = ...
local G

local MIN_STAKE = 100
local MAX_OPEN = 5
local HOURS = { 1, 3, 6, 24 }
local CONFIRM_TIMEOUT = 90 -- sekunder innan ett obekräftat antagande ger insatsen tillbaka

local panel
local rows = {}
local chosenDir, chosenHours = "over", 3
local counter = 0

local function Bets()
    local DB = G.DB()
    DB.bets = DB.bets or {}
    return DB.bets
end

-- Mina låsta insatser, per karaktär: id -> { role = "proposer"/"acceptor", stake, pendingSince }
local function Mine()
    local W = G.W()
    W.bets = W.bets or {}
    return W.bets
end

local function When(tick)
    local t = tick * G.TICK
    if date("%Y%m%d", t) == date("%Y%m%d", GetServerTime()) then return "kl " .. date("%H:%M", t) end
    return date("%d/%m kl %H:%M", t)
end

local function Dir(dir) return dir == "over" and "över" or "under" end

local function Describe(b)
    return string.format("%s %s %s %s", b.coin, Dir(b.dir), G.FormatPrice(b.price), When(b.deadline))
end

local function MyActiveCount()
    local n = 0
    for _ in pairs(Mine()) do n = n + 1 end
    return n
end

local function Send(kind, ...)
    local parts = { G.Header(kind) }
    for i = 1, select("#", ...) do parts[#parts + 1] = G.Clean(select(i, ...)) end
    return table.concat(parts, G.SEP)
end

---------------------------------------------------------------------
-- Skapa, anta och ta tillbaka
---------------------------------------------------------------------
local function Create(coin, dir, price, hours, stake)
    if G.Syncing() then G.Print("Vänta tills marknaden är synkad.") return end
    local W = G.W()
    stake = math.floor(stake or 0)
    if stake < MIN_STAKE then G.Print("Minsta insats är " .. G.FormatKR(MIN_STAKE) .. ".") return end
    if stake > W.cash then G.Print("Du har inte så mycket i kassan.") return end
    if not price or price <= 0 then G.Print("Skriv ett pris.") return end
    if MyActiveCount() >= MAX_OPEN then G.Print("Du har redan " .. MAX_OPEN .. " vad igång.") return end

    local deadline = G.LastTick() + hours * 60
    local season = G.E.Season(GetServerTime())
    local lastTickOfSeason = math.floor(G.E.SeasonEnd(season) / G.TICK) - 1
    if deadline > lastTickOfSeason then
        G.Print("Vadet måste avgöras innan säsongen tar slut (" .. When(lastTickOfSeason) .. "). Välj en kortare tid.")
        return
    end

    counter = counter + 1
    local id = G.MyGuid():sub(-6) .. "." .. time() .. "." .. counter
    local b = {
        id = id, coin = coin, dir = dir, price = price, deadline = deadline, stake = stake,
        proposer = G.MyGuid(), proposerName = G.MyName(), status = "open", created = time(),
    }
    Bets()[id] = b
    W.cash = W.cash - stake
    Mine()[id] = { role = "proposer", stake = stake }

    G.Broadcast(Send("BO", id, coin, dir, string.format("%.8g", price), deadline, stake))
    G.AddFeed({ t = time(), name = G.MyName(), mine = true, kind = "BET_OPEN", coin = coin, kr = stake,
        dir = dir, price = price, deadline = deadline }, false)
    G.Print(string.format("Du utmanade Boizen: %s om %s. Insatsen är låst tills vadet avgjorts.",
        Describe(b), G.FormatKR(stake)), "own")
    G.RefreshUI()
end

local function Accept(id)
    if G.Syncing() then G.Print("Vänta tills marknaden är synkad.") return end
    local b = Bets()[id]
    if not b or b.status ~= "open" then G.Print("Det vadet går inte att anta längre.") return end
    if b.proposer == G.MyGuid() then G.Print("Du kan inte anta ditt eget vad.") return end
    if G.LastTick() >= b.deadline - 1 then G.Print("För sent, vadet avgörs nu.") return end
    local W = G.W()
    if W.cash < b.stake then G.Print("Du behöver " .. G.FormatKR(b.stake) .. " i kassan.") return end
    if MyActiveCount() >= MAX_OPEN then G.Print("Du har redan " .. MAX_OPEN .. " vad igång.") return end

    W.cash = W.cash - b.stake
    Mine()[id] = { role = "acceptor", stake = b.stake, pendingSince = GetServerTime() }
    b.status, b.acceptor, b.acceptorName = "pending", G.MyGuid(), G.MyName()
    local msg = Send("BA", id)
    G.Broadcast(msg)
    if b.proposerTarget then G.Whisper(msg, b.proposerTarget) end
    G.Print(string.format("Du antog %ss vad: %s, att det INTE blir så. Väntar på bekräftelse...",
        b.proposerName or "?", Describe(b)), "own")
    G.RefreshUI()
end

local function Cancel(id)
    local b = Bets()[id]
    if not b or b.proposer ~= G.MyGuid() or b.status ~= "open" then
        G.Print("Bara öppna vad som ingen antagit kan tas tillbaka.")
        return
    end
    b.status = "cancelled"
    local m = Mine()[id]
    if m then G.W().cash = G.W().cash + m.stake; Mine()[id] = nil end
    G.Broadcast(Send("BX", id))
    G.AddFeed({ t = time(), name = G.MyName(), mine = true, kind = "BET_CANCEL", coin = b.coin, kr = b.stake }, false)
    G.Print("Vadet är tillbakadraget och insatsen tillbaka i kassan.")
    G.RefreshUI()
end

---------------------------------------------------------------------
-- Meddelanden
---------------------------------------------------------------------
local function Confirm(b, acceptor, acceptorName)
    if b.status == "active" and b.acceptor == acceptor then return end -- redan känt
    local wasActive = b.status == "active"
    b.status, b.acceptor, b.acceptorName = "active", acceptor, acceptorName
    local m = Mine()[b.id]
    if m and m.role == "acceptor" then
        if acceptor == G.MyGuid() then
            m.pendingSince = nil
            G.Print("Vadet är bekräftat: " .. Describe(b) .. ". Du vinner om det INTE blir så.")
        else
            G.W().cash = G.W().cash + m.stake
            Mine()[b.id] = nil
            G.Print((acceptorName or "Någon") .. " hann före dig. Din insats är tillbaka.")
        end
    end
    if not wasActive then
        G.AddFeed({ t = time(), name = acceptorName or "?", mine = acceptor == G.MyGuid(), kind = "BET_TAKEN",
            coin = b.coin, kr = b.stake, other = b.proposerName, dir = b.dir, price = b.price, deadline = b.deadline },
            acceptor ~= G.MyGuid())
    end
end

ns.On("OnMessage", function(kind, f, sender, guid, name)
    if not G then return end
    if kind == "BO" then
        local id = f[6]
        local deadline, stake, price = tonumber(f[10]), tonumber(f[11]), tonumber(f[9])
        if not id or not deadline or not stake or not price or not G.BY_ID[f[7]] then return end
        if Bets()[id] or deadline <= G.LastTick() then return end
        Bets()[id] = {
            id = id, coin = f[7], dir = f[8] == "under" and "under" or "over", price = price, deadline = deadline,
            stake = stake, proposer = guid, proposerName = name, proposerTarget = sender, status = "open",
            created = time(),
        }
        G.AddFeed({ t = time(), name = name, kind = "BET_OPEN", coin = f[7], kr = stake,
            dir = Bets()[id].dir, price = price, deadline = deadline }, true)
        G.RefreshUI()
    elseif kind == "BA" then
        local b = Bets()[f[6] or ""]
        if not b or b.proposer ~= G.MyGuid() then return end
        if b.status == "open" then
            Confirm(b, guid, name)
            G.Print("|cff33ff33" .. (name or "Någon") .. " antog ditt vad!|r " .. Describe(b))
            G.Sound("READY_CHECK")
        elseif b.status ~= "active" then
            return
        end
        -- Bekräfta (eller tala om vem som vann racet) till alla, och direkt till avsändaren
        local msg = Send("BC", b.id, b.acceptor, b.acceptorName)
        G.Broadcast(msg)
        if sender then G.Whisper(msg, sender) end
        G.RefreshUI()
    elseif kind == "BC" then
        local b = Bets()[f[6] or ""]
        if not b or b.status == "done" then return end
        Confirm(b, f[7], f[8])
        G.RefreshUI()
    elseif kind == "BX" then
        local b = Bets()[f[6] or ""]
        if not b or b.proposer ~= guid then return end
        b.status = "cancelled"
        local m = Mine()[b.id]
        if m then
            G.W().cash = G.W().cash + m.stake
            Mine()[b.id] = nil
            G.Print((name or "Någon") .. " drog tillbaka vadet. Din insats är tillbaka.")
        end
        G.AddFeed({ t = time(), name = name, kind = "BET_CANCEL", coin = b.coin, kr = b.stake }, false)
        G.RefreshUI()
    end
end)

-- Relansering: vad om myntet avbryts och insatserna betalas tillbaka
ns.On("OnRelaunch", function(coin, ver, ratio, live)
    if not G then return end
    for id, b in pairs(Bets()) do
        if b.coin == coin and (b.status == "open" or b.status == "pending" or b.status == "active") then
            b.status = "cancelled"
            local m = Mine()[id]
            if m then
                G.W().cash = G.W().cash + m.stake
                Mine()[id] = nil
                G.Print("Vadet om " .. coin .. " avbröts eftersom myntet relanserades. Insatsen är tillbaka.")
            end
        end
    end
end)

-- Den som loggar in får våra öppna vad
ns.On("OnHello", function(sender)
    if not G or not sender then return end
    for id, b in pairs(Bets()) do
        if b.proposer == G.MyGuid() and b.status == "open" then
            G.Whisper(Send("BO", id, b.coin, b.dir, string.format("%.8g", b.price), b.deadline, b.stake), sender)
        end
    end
end)

---------------------------------------------------------------------
-- Avgörande (varje minut, också offline)
---------------------------------------------------------------------
ns.On("OnTick", function(c, t, shown, engine, live)
    if not G then return end
    for id, b in pairs(Bets()) do
        if b.coin == c.id and b.deadline == t and b.status ~= "done" and b.status ~= "cancelled" then
            local m = Mine()[id]
            if b.status == "active" then
                local proposerWins = (b.dir == "over" and engine > b.price) or (b.dir == "under" and engine < b.price)
                b.status, b.final = "done", engine
                b.winner = proposerWins and b.proposer or b.acceptor
                local winnerName = proposerWins and b.proposerName or b.acceptorName
                local loserName = proposerWins and b.acceptorName or b.proposerName
                if m then
                    if b.winner == G.MyGuid() then
                        G.W().cash = G.W().cash + 2 * m.stake
                        G.Print(string.format("|cff33ff33Du vann vadet!|r %s blev %s. +%s",
                            b.coin, G.FormatPrice(engine), G.FormatKR(m.stake)))
                    else
                        G.Print(string.format("|cffff4444Du förlorade vadet.|r %s blev %s. -%s",
                            b.coin, G.FormatPrice(engine), G.FormatKR(m.stake)))
                    end
                    if live then G.Sound("RAID_WARNING") end
                    Mine()[id] = nil
                end
                G.AddFeed({ t = t * G.TICK, name = winnerName or "?", mine = b.winner == G.MyGuid(), kind = "BET_DONE",
                    coin = b.coin, kr = b.stake, other = loserName, dir = b.dir, price = b.price, final = engine,
                    deadline = b.deadline }, live)
            else
                -- Ingen antog (eller ingen bekräftelse): insatsen tillbaka
                b.status = "expired"
                if m then
                    G.W().cash = G.W().cash + m.stake
                    Mine()[id] = nil
                    G.Print("Ingen antog vadet " .. Describe(b) .. ". Insatsen är tillbaka.")
                end
            end
        end
    end
end)

-- Antagande som aldrig bekräftades
ns.On("OnSecond", function()
    if not G then return end
    local now = GetServerTime()
    for id, m in pairs(Mine()) do
        if m.role == "acceptor" and m.pendingSince and now - m.pendingSince > CONFIRM_TIMEOUT then
            G.W().cash = G.W().cash + m.stake
            Mine()[id] = nil
            local b = Bets()[id]
            if b and b.status == "pending" and b.acceptor == G.MyGuid() then
                b.status, b.acceptor, b.acceptorName = "open", nil, nil
            end
            G.Print("Fick ingen bekräftelse på vadet (är utmanaren offline?). Insatsen är tillbaka.")
            G.RefreshUI()
        end
    end
end)

---------------------------------------------------------------------
-- Flödet
---------------------------------------------------------------------
ns.On("FeedText", function(e, who)
    if e.kind == "BET_OPEN" then
        return string.format("%s slår vad om %s att %s är %s %s %s", who, G.FormatKR(e.kr), e.coin, Dir(e.dir),
            G.FormatPrice(e.price), When(e.deadline)) .. (e.mine and "" or " |cff888888(anta: /borsen anta)|r")
    elseif e.kind == "BET_TAKEN" then
        return string.format("%s antog %ss vad om %s: %s", who, e.other or "?", G.FormatKR(e.kr), e.coin)
    elseif e.kind == "BET_DONE" then
        return string.format("|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_1:12|t %s vann vadet mot %s: "
            .. "%s blev %s (gränsen var %s). +%s", who, e.other or "?", e.coin, G.FormatPrice(e.final or 0),
            G.FormatPrice(e.price or 0), G.FormatKR(e.kr))
    elseif e.kind == "BET_CANCEL" then
        return string.format("%s drog tillbaka sitt vad om %s", who, e.coin)
    end
end)

---------------------------------------------------------------------
-- Panelen
---------------------------------------------------------------------
local function SortedBets()
    local order = { open = 1, pending = 2, active = 3, done = 4, expired = 5, cancelled = 6 }
    local list = {}
    local cutoff = time() - 6 * 3600
    for _, b in pairs(Bets()) do
        if order[b.status] <= 3 or (b.created or 0) > cutoff then list[#list + 1] = b end
    end
    table.sort(list, function(a, b)
        if order[a.status] ~= order[b.status] then return order[a.status] < order[b.status] end
        return a.deadline < b.deadline
    end)
    return list
end

local function RowText(b)
    local base = string.format("%s: %s · %s", b.proposerName or "?", Describe(b), G.FormatKR(b.stake))
    if b.status == "open" then return base .. " |cff33ff33(öppet)|r"
    elseif b.status == "pending" then return base .. " |cffffd100(väntar...)|r"
    elseif b.status == "active" then return base .. " |cffffffffmot " .. (b.acceptorName or "?") .. "|r"
    elseif b.status == "done" then
        local winner = b.winner == b.proposer and b.proposerName or b.acceptorName
        return "|cff888888" .. base .. "|r  |cffffd100" .. (winner or "?") .. " vann|r"
    end
    return "|cff666666" .. base .. " (" .. (b.status == "expired" and "ingen antog" or "tillbakadraget") .. ")|r"
end

local function CreatePanel()
    local ui = G.UI()
    local ok, f = pcall(CreateFrame, "Frame", "GoblinBorsenBets", ui, "BasicFrameTemplateWithInset")
    if not ok or not f then
        f = CreateFrame("Frame", "GoblinBorsenBets", ui, "BackdropTemplate")
        f:SetBackdrop({
            bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            tile = true, tileSize = 32, edgeSize = 32,
            insets = { left = 8, right = 8, top = 8, bottom = 8 },
        })
    end
    panel = f
    f:SetSize(640, 200)
    f:SetPoint("TOPLEFT", ui, "BOTTOMLEFT", 0, 2)
    local title = f.TitleText or f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    if not f.TitleText then title:SetPoint("TOP", 0, -6) end
    title:SetText("Vadslagning")

    f.header = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    f.header:SetPoint("TOPLEFT", 14, -30)
    f.base = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.base:SetPoint("TOPLEFT", 14, -46)

    f.dirButtons = {}
    local over = G.MakeButton(f, "Över", 60, function() chosenDir = "over"; G.RefreshUI() end)
    over:SetPoint("TOPLEFT", 14, -62)
    local under = G.MakeButton(f, "Under", 60, function() chosenDir = "under"; G.RefreshUI() end)
    under:SetPoint("LEFT", over, "RIGHT", 4, 0)
    f.dirButtons.over, f.dirButtons.under = over, under

    local price = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
    price:SetSize(80, 20)
    price:SetPoint("LEFT", under, "RIGHT", 12, 0)
    price:SetAutoFocus(false)
    price:SetMaxLetters(14)
    price:SetScript("OnEscapePressed", price.ClearFocus)
    price:SetScript("OnEnterPressed", price.ClearFocus)
    price:SetScript("OnTextChanged", function() G.RefreshUI() end)
    f.price = price
    local pl = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    pl:SetPoint("BOTTOMLEFT", price, "TOPLEFT", -2, 1)
    pl:SetText("Pris")

    f.hourButtons = {}
    local prev
    for _, h in ipairs(HOURS) do
        local b = G.MakeButton(f, h .. " h", 44, function() chosenHours = h; G.RefreshUI() end)
        if prev then b:SetPoint("LEFT", prev, "RIGHT", 2, 0) else b:SetPoint("TOPLEFT", 14, -92) end
        f.hourButtons[h] = b
        prev = b
    end

    local stake = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
    stake:SetSize(80, 20)
    stake:SetPoint("TOPLEFT", 20, -124)
    stake:SetAutoFocus(false)
    stake:SetMaxLetters(10)
    stake:SetText("1000")
    stake:SetScript("OnEscapePressed", stake.ClearFocus)
    stake:SetScript("OnEnterPressed", stake.ClearFocus)
    stake:SetScript("OnTextChanged", function() G.RefreshUI() end)
    f.stake = stake
    local sl = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    sl:SetPoint("LEFT", stake, "RIGHT", 4, 0)
    sl:SetText("KR insats")

    local go = G.MakeButton(f, "Utmana Boizen", 120, function()
        price:ClearFocus(); stake:ClearFocus()
        local p = tonumber(((price:GetText() or ""):gsub(",", "."):gsub("%s", "")))
        local s = tonumber(((stake:GetText() or ""):gsub("%s", "")))
        Create(G.Selected(), chosenDir, p, chosenHours, s)
    end)
    go:SetPoint("LEFT", sl, "RIGHT", 10, 0)

    f.explain = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.explain:SetPoint("TOPLEFT", 16, -152)
    f.explain:SetWidth(300)
    f.explain:SetJustifyH("LEFT")

    local h2 = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    h2:SetPoint("TOPLEFT", 330, -30)
    h2:SetText("Vad i Boizen")
    for i = 1, 6 do
        local row = CreateFrame("Frame", nil, f)
        row:SetSize(300, 22)
        row:SetPoint("TOPLEFT", 326, -48 - (i - 1) * 24)
        row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.text:SetPoint("LEFT", 4, 0)
        row.text:SetWidth(232)
        row.text:SetJustifyH("LEFT")
        row.text:SetWordWrap(false)
        row.btn = G.MakeButton(row, "Anta", 60, function()
            if row.action == "accept" then Accept(row.id) elseif row.action == "cancel" then Cancel(row.id) end
        end)
        row.btn:SetHeight(20)
        row.btn:SetPoint("RIGHT", -2, 0)
        row:SetScript("OnEnter", function(self)
            if not self.full then return end
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine(self.full, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", GameTooltip_Hide)
        row:EnableMouse(true)
        rows[i] = row
    end

    if f.CloseButton then f.CloseButton:SetScript("OnClick", function() f:Hide() end) end
    f:SetScript("OnShow", function()
        f.price:SetText(G.FormatPrice(G.EnginePrice(G.Selected())))
        G.RefreshUI()
    end)
    f:Hide()
end

ns.On("OnRefresh", function()
    if not panel or not panel:IsShown() then return end
    local coin = G.Selected()
    local base = G.EnginePrice(coin)
    panel.header:SetText("Nytt vad om " .. coin)
    panel.base:SetText("Grundkurs nu: " .. G.FormatPrice(base) .. "  (vadet avgörs på grundkursen)")
    for k, b in pairs(panel.dirButtons) do if k == chosenDir then b:LockHighlight() else b:UnlockHighlight() end end
    for h, b in pairs(panel.hourButtons) do if h == chosenHours then b:LockHighlight() else b:UnlockHighlight() end end

    local p = tonumber(((panel.price:GetText() or ""):gsub(",", "."):gsub("%s", "")))
    local s = tonumber(((panel.stake:GetText() or ""):gsub("%s", "")))
    if p and s then
        panel.explain:SetText(string.format("Du vinner %s om %s är %s %s %s. Annars vinner den som antar.",
            G.FormatKR(s), coin, Dir(chosenDir), G.FormatPrice(p), When(G.LastTick() + chosenHours * 60)))
    else
        panel.explain:SetText("|cff888888Välj över/under, pris, tid och insats.|r")
    end

    local list = SortedBets()
    local me = G.MyGuid()
    for i, row in ipairs(rows) do
        local b = list[i]
        if b then
            row.id = b.id
            row.text:SetText(RowText(b))
            row.full = RowText(b)
            if b.status == "open" and b.proposer ~= me then
                row.action = "accept"; row.btn:SetText("Anta"); row.btn:Show()
            elseif b.status == "open" and b.proposer == me then
                row.action = "cancel"; row.btn:SetText("Ångra"); row.btn:Show()
            else
                row.action = nil; row.btn:Hide()
            end
            row:Show()
        elseif i == 1 then
            row.id, row.action, row.full = nil, nil, nil
            row.text:SetText("|cff888888Inga vad än. Utmana Boizen!|r")
            row.btn:Hide()
            row:Show()
        else
            row:Hide()
        end
    end
end)

ns.Actions.ToggleBets = function()
    if not panel then CreatePanel() end
    local show = not panel:IsShown()
    if show and ns.Actions.HideOrders then ns.Actions.HideOrders() end
    if show and ns.Actions.HidePortfolio then ns.Actions.HidePortfolio() end
    panel:SetShown(show)
end
ns.Actions.HideBets = function() if panel then panel:Hide() end end

ns.On("OnLogin", function()
    G = ns.G
    -- Städa bort gamla avgjorda vad
    local cutoff = time() - 2 * 86400
    for id, b in pairs(Bets()) do
        if (b.status == "done" or b.status == "cancelled" or b.status == "expired") and (b.created or 0) < cutoff then
            Bets()[id] = nil
        end
    end
end)

ns.On("OnSlash", function(cmd)
    if cmd == "vad" or cmd == "vadslagning" then
        local ui = G.UI()
        if not ui or not ui:IsShown() then SlashCmdList["GOBLINBORSEN"]("") end
        ns.Actions.ToggleBets()
        return true
    elseif cmd == "anta" then
        -- Anta det senaste öppna vadet från någon annan
        local best
        for _, b in pairs(Bets()) do
            if b.status == "open" and b.proposer ~= G.MyGuid() and (not best or b.created > best.created) then best = b end
        end
        if best then Accept(best.id) else G.Print("Det finns inga öppna vad att anta.") end
        return true
    end
end)
