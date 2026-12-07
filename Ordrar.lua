-- GoblinBörsen: ordrar (stop-loss, ta vinst) och kursvarningar
--
-- En order har ett mynt, ett pris och en åtgärd:
--   sell  = sälj hela innehavet
--   cover = stäng shorten
--   alert = bara varna
-- Om priset är lägre än dagens kurs när ordern läggs utlöses den när kursen
-- FALLER till priset, annars när den STIGER till priset. Ordrar kontrolleras
-- varje minut även medan du är utloggad (när marknaden räknas ikapp).

local ADDON, ns = ...
local G -- ns.G, sätts vid inloggning

local MAX_ORDERS = 12
local panel
local rows = {}
local chosenAction = "sell"

local ACTION_TEXT = {
    sell = "Sälj innehav",
    cover = "Stäng short",
    alert = "Bara varna",
}

local function Orders()
    local W = G.W()
    W.orders = W.orders or {}
    return W.orders
end

local function Describe(o)
    local dir = o.dir == "below" and "faller under" or "stiger över"
    if o.action == "sell" then
        return string.format("Sälj alla %s när kursen %s %s", o.coin, dir, G.FormatPrice(o.price))
    elseif o.action == "cover" then
        return string.format("Stäng short i %s när kursen %s %s", o.coin, dir, G.FormatPrice(o.price))
    end
    return string.format("Varna när %s %s %s", o.coin, dir, G.FormatPrice(o.price))
end

local function AddOrder(coin, action, price)
    local list = Orders()
    if #list >= MAX_ORDERS then
        G.Print("Du har redan " .. MAX_ORDERS .. " ordrar. Ta bort någon först.")
        return
    end
    local now = G.Price(coin)
    if not price or price <= 0 then G.Print("Skriv ett pris.") return end
    if math.abs(price - now) / now < 0.001 then
        G.Print("Priset är samma som kursen just nu. Välj ett pris över eller under.")
        return
    end
    local W = G.W()
    if action == "sell" and not (W.holdings[coin] and W.holdings[coin].amount > 0) then
        G.Print("Obs: du äger inga " .. coin .. " just nu. Ordern ligger kvar ifall du köper.")
    elseif action == "cover" and not W.shorts[coin] then
        G.Print("Obs: du har ingen short i " .. coin .. " just nu. Ordern ligger kvar ifall du shortar.")
    end
    local o = { coin = coin, action = action, price = price, dir = price < now and "below" or "above", created = time() }
    table.insert(list, o)
    G.Print("Order lagd: " .. Describe(o) .. ".", "own")
    G.RefreshUI()
end

local function RemoveOrder(index)
    local list = Orders()
    if list[index] then table.remove(list, index) end
    G.RefreshUI()
end

-- Utför en order. price = kursen när den utlöstes, when = tidpunkt, live = spelaren är inloggad
local function Trigger(o, price, when, live)
    local W = G.W()
    local prefix = "|cffffd100Order (" .. date("%H:%M", when) .. "):|r "
    if o.action == "sell" then
        if W.holdings[o.coin] and W.holdings[o.coin].amount > 0 then
            G.SellAt(o.coin, nil, price, when, prefix)
        else
            G.Print(prefix .. "ville sälja " .. o.coin .. " men du ägde inga.")
        end
    elseif o.action == "cover" then
        if W.shorts[o.coin] then
            G.CoverAt(o.coin, price, when, prefix)
        else
            G.Print(prefix .. "ville stänga short i " .. o.coin .. " men du hade ingen.")
        end
    else
        G.Print(prefix .. string.format("%s har %s %s (nu %s).", o.coin,
            o.dir == "below" and "fallit under" or "stigit över", G.FormatPrice(o.price), G.FormatPrice(price)))
    end
    if live then
        G.Alert(string.format("%s %s %s!", o.coin, o.dir == "below" and "under" or "över", G.FormatPrice(o.price)))
        G.Sound("RAID_WARNING")
    end
end

local function Check(coin, price, when, live)
    local list = Orders()
    local i = 1
    while i <= #list do
        local o = list[i]
        if o.coin == coin and ((o.dir == "below" and price <= o.price) or (o.dir == "above" and price >= o.price)) then
            table.remove(list, i)
            Trigger(o, price, when, live)
        else
            i = i + 1
        end
    end
end

-- Varje minut (också när marknaden räknas ikapp efter utloggning)
ns.On("OnTick", function(c, t, shown, engine, live)
    if not G then return end
    if #Orders() > 0 then Check(c.id, shown, t * G.TICK, live) end
end)

-- Varje sekund: fångar upp kursrörelser från gänget mellan minuterna
ns.On("OnSecond", function()
    if not G or #Orders() == 0 then return end
    local now = GetServerTime()
    for _, c in ipairs(G.COINS) do
        Check(c.id, G.Price(c.id), now, true)
    end
end)

---------------------------------------------------------------------
-- Panelen
---------------------------------------------------------------------
local function CreatePanel()
    local ui = G.UI()
    local ok, f = pcall(CreateFrame, "Frame", "GoblinBorsenOrders", ui, "BasicFrameTemplateWithInset")
    if not ok or not f then
        f = CreateFrame("Frame", "GoblinBorsenOrders", ui, "BackdropTemplate")
        f:SetBackdrop({
            bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            tile = true, tileSize = 32, edgeSize = 32,
            insets = { left = 8, right = 8, top = 8, bottom = 8 },
        })
    end
    panel = f
    f:SetSize(640, 190)
    f:SetPoint("TOPLEFT", ui, "BOTTOMLEFT", 0, 2)
    local title = f.TitleText or f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    if not f.TitleText then title:SetPoint("TOP", 0, -6) end
    title:SetText("Ordrar och varningar")

    -- Vänster: ny order
    f.header = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    f.header:SetPoint("TOPLEFT", 14, -32)

    local prev
    f.actionButtons = {}
    for _, key in ipairs({ "sell", "cover", "alert" }) do
        local b = G.MakeButton(f, ACTION_TEXT[key], 92, function()
            chosenAction = key
            G.RefreshUI()
        end)
        if prev then b:SetPoint("LEFT", prev, "RIGHT", 4, 0) else b:SetPoint("TOPLEFT", 14, -54) end
        f.actionButtons[key] = b
        prev = b
    end

    local label = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("TOPLEFT", 16, -88)
    label:SetText("Pris:")
    local input = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
    input:SetSize(100, 20)
    input:SetPoint("LEFT", label, "RIGHT", 10, 0)
    input:SetAutoFocus(false)
    input:SetMaxLetters(14)
    input:SetScript("OnEscapePressed", input.ClearFocus)
    input:SetScript("OnTextChanged", function() G.RefreshUI() end)
    f.input = input

    local add = G.MakeButton(f, "Lägg order", 100, function()
        local v = tonumber(((input:GetText() or ""):gsub(",", "."):gsub("%s", "")))
        input:ClearFocus()
        AddOrder(G.Selected(), chosenAction, v)
    end)
    add:SetPoint("LEFT", input, "RIGHT", 8, 0)
    input:SetScript("OnEnterPressed", function() add:Click() end)

    local quick = {}
    for i, pct in ipairs({ -20, -10, -5, 5, 10, 20 }) do
        local b = G.MakeButton(f, (pct > 0 and "+" or "") .. pct .. "%", 46, function()
            input:SetText(G.FormatPrice(G.Price(G.Selected()) * (1 + pct / 100)))
        end)
        b:SetHeight(20)
        if i == 1 then b:SetPoint("TOPLEFT", 14, -116) else b:SetPoint("LEFT", quick[i - 1], "RIGHT", 2, 0) end
        quick[i] = b
    end

    f.explain = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.explain:SetPoint("TOPLEFT", 16, -146)
    f.explain:SetWidth(290)
    f.explain:SetJustifyH("LEFT")

    -- Höger: aktiva ordrar
    local h2 = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    h2:SetPoint("TOPLEFT", 330, -32)
    h2:SetText("Aktiva ordrar")
    for i = 1, 6 do
        local row = CreateFrame("Frame", nil, f)
        row:SetSize(296, 20)
        row:SetPoint("TOPLEFT", 326, -50 - (i - 1) * 22)
        row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.text:SetPoint("LEFT", 4, 0)
        row.text:SetWidth(260)
        row.text:SetJustifyH("LEFT")
        row.text:SetWordWrap(false)
        row.del = G.MakeButton(row, "X", 24, function() RemoveOrder(row.index) end)
        row.del:SetHeight(18)
        row.del:SetPoint("RIGHT", -2, 0)
        rows[i] = row
    end
    f.more = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.more:SetPoint("TOPLEFT", 330, -184 + 22)

    if f.CloseButton then f.CloseButton:SetScript("OnClick", function() f:Hide() end) end
    f:SetScript("OnShow", function() G.RefreshUI() end)
    f:Hide()
end

ns.On("OnRefresh", function()
    if not panel or not panel:IsShown() then return end
    local coin = G.Selected()
    local now = G.Price(coin)
    panel.header:SetText("Ny order för " .. coin .. "  |cff888888(kurs nu " .. G.FormatPrice(now) .. ")|r")
    for key, b in pairs(panel.actionButtons) do
        if key == chosenAction then b:LockHighlight() else b:UnlockHighlight() end
    end

    local v = tonumber(((panel.input:GetText() or ""):gsub(",", "."):gsub("%s", "")))
    if v and v > 0 then
        local o = { coin = coin, action = chosenAction, price = v, dir = v < now and "below" or "above" }
        local kind = ""
        if chosenAction == "sell" then kind = v < now and " (stop-loss)" or " (ta vinst)"
        elseif chosenAction == "cover" then kind = v > now and " (stop-loss)" or " (ta vinst)" end
        panel.explain:SetText(Describe(o) .. kind .. ".")
    else
        panel.explain:SetText("|cff888888Välj åtgärd och skriv ett pris, eller använd snabbknapparna.|r")
    end

    local list = Orders()
    for i, row in ipairs(rows) do
        local o = list[i]
        if o then
            row.index = i
            row.text:SetText(Describe(o))
            row:Show()
        else
            row:Hide()
        end
    end
    if #list == 0 then
        rows[1]:Show()
        rows[1].text:SetText("|cff888888Inga ordrar.|r")
        rows[1].del:Hide()
    else
        rows[1].del:Show()
    end
    panel.more:SetText(#list > #rows and ("+ " .. (#list - #rows) .. " till") or "")
end)

ns.Actions.ToggleOrders = function()
    if not panel then CreatePanel() end
    local show = not panel:IsShown()
    if show and ns.Actions.HideBets then ns.Actions.HideBets() end
    if show and ns.Actions.HidePortfolio then ns.Actions.HidePortfolio() end
    panel:SetShown(show)
end
ns.Actions.HideOrders = function() if panel then panel:Hide() end end

ns.On("OnLogin", function()
    G = ns.G
    Orders()
end)

ns.On("OnSlash", function(cmd)
    if cmd == "ordrar" or cmd == "order" then
        local ui = G.UI()
        if not ui or not ui:IsShown() then SlashCmdList["GOBLINBORSEN"]("") end
        ns.Actions.ToggleOrders()
        return true
    end
end)
