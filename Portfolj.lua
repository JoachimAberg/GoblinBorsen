-- GoblinBörsen: portföljöversikt
--
-- Alla dina positioner på ett ställe: innehav (long) och shorts, med värde,
-- snittpris och resultat. Klicka på en rad för att välja myntet.

local ADDON, ns = ...
local G
local panel
local rows = {}
local MAX_ROWS = 8

local COLS = { -- x-position för varje kolumn
    coin = 14, kind = 76, amount = 136, avg = 226, price = 306, value = 386, result = 466,
}

local function Positions()
    local W = G.W()
    local list = {}
    for _, c in ipairs(G.COINS) do
        local price = G.Price(c.id)
        local h = W.holdings[c.id]
        if h and h.amount > 0 then
            local value = h.amount * price
            list[#list + 1] = {
                coin = c.id, name = c.name, kind = "long", amount = h.amount, price = price,
                avg = h.cost > 0 and h.cost / h.amount or nil, value = value,
                pl = value - h.cost, pct = h.cost > 0 and (value - h.cost) / h.cost or nil, cost = h.cost,
            }
        end
        local sh = W.shorts[c.id]
        if sh then
            local equity = sh.collateral + sh.amount * (sh.entry - price)
            local liq = sh.entry + (sh.collateral - G.LIQ_LEVEL * sh.margin) / sh.amount
            list[#list + 1] = {
                coin = c.id, name = c.name, kind = "short", amount = sh.amount, price = price, avg = sh.entry,
                value = math.max(equity, 0), pl = equity - sh.margin, pct = (equity - sh.margin) / sh.margin,
                liq = liq, margin = sh.margin,
            }
        end
    end
    table.sort(list, function(a, b) return a.value > b.value end)
    return list
end

local function CountActive()
    local W = G.W()
    local orders = W.orders and #W.orders or 0
    local bets = 0
    for _ in pairs(W.bets or {}) do bets = bets + 1 end
    return orders, bets
end

local function Cell(row, key, template, justify)
    local fs = row:CreateFontString(nil, "OVERLAY", template or "GameFontHighlightSmall")
    fs:SetPoint("LEFT", COLS[key] - 14, 0)
    fs:SetWidth(78)
    fs:SetJustifyH(justify or "LEFT")
    fs:SetWordWrap(false)
    row[key] = fs
    return fs
end

local function CreatePanel()
    local ui = G.UI()
    local ok, f = pcall(CreateFrame, "Frame", "GoblinBorsenPortfolio", ui, "BasicFrameTemplateWithInset")
    if not ok or not f then
        f = CreateFrame("Frame", "GoblinBorsenPortfolio", ui, "BackdropTemplate")
        f:SetBackdrop({
            bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            tile = true, tileSize = 32, edgeSize = 32,
            insets = { left = 8, right = 8, top = 8, bottom = 8 },
        })
    end
    panel = f
    f:SetSize(640, 268)
    f:SetPoint("TOPLEFT", ui, "BOTTOMLEFT", 0, 2)
    local title = f.TitleText or f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    if not f.TitleText then title:SetPoint("TOP", 0, -6) end
    title:SetText("Min portfölj")

    -- Rubriker
    local headers = { coin = "Mynt", kind = "Typ", amount = "Antal", avg = "Snittpris", price = "Kurs nu",
        value = "Värde", result = "Resultat" }
    for key, text in pairs(headers) do
        local fs = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        fs:SetPoint("TOPLEFT", COLS[key], -30)
        fs:SetText(text)
    end

    for i = 1, MAX_ROWS do
        local row = CreateFrame("Button", nil, f)
        row:SetSize(612, 20)
        row:SetPoint("TOPLEFT", 14, -46 - (i - 1) * 21)
        local bg = row:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(1, 1, 1, i % 2 == 0 and 0.05 or 0.02)
        row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")

        Cell(row, "coin", "GameFontNormalSmall")
        Cell(row, "kind")
        Cell(row, "amount")
        Cell(row, "avg")
        Cell(row, "price")
        Cell(row, "value")
        local res = Cell(row, "result")
        res:SetWidth(92)

        row.btn = G.MakeButton(row, "Sälj allt", 64, function()
            if not row.pos then return end
            if row.pos.kind == "long" then G.SellAll(row.pos.coin) else G.CloseShort(row.pos.coin) end
        end)
        row.btn:SetHeight(18)
        row.btn:SetPoint("RIGHT", -2, 0)

        row:SetScript("OnClick", function() if row.pos then G.SetSelected(row.pos.coin) end end)
        row:SetScript("OnEnter", function(self)
            local p = self.pos
            if not p then return end
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine(p.name .. " (" .. p.coin .. ")")
            if p.kind == "long" then
                GameTooltip:AddDoubleLine("Inköpt för", G.FormatKR(p.cost), 1, 1, 1, 1, 1, 1)
                if not p.avg then
                    GameTooltip:AddLine("Minade/belöningsmynt, kostade inget.", 0.7, 0.7, 0.7)
                end
            else
                GameTooltip:AddDoubleLine("Insats", G.FormatKR(p.margin), 1, 1, 1, 1, 1, 1)
                GameTooltip:AddDoubleLine("Ränta", G.FormatRate(G.ShortRate(p.coin)), 1, 1, 1, 1, 1, 1)
                GameTooltip:AddDoubleLine("Likvideras vid", G.FormatPrice(p.liq), 1, 1, 1, 1, 0.4, 0.4)
                local dist = (p.liq - p.price) / p.price
                GameTooltip:AddDoubleLine("Avstånd till likvidering", string.format("%.1f %%", dist * 100),
                    1, 1, 1, dist < 0.2 and 1 or 0.6, dist < 0.2 and 0.3 or 1, 0.3)
            end
            GameTooltip:AddLine("Klicka för att visa myntet.", 0.6, 0.6, 0.6)
            GameTooltip:Show()
        end)
        row:SetScript("OnLeave", GameTooltip_Hide)
        rows[i] = row
    end

    f.empty = f:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    f.empty:SetPoint("TOP", 0, -90)
    f.empty:SetText("Du har inga positioner. Köp eller shorta något!")

    f.more = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.more:SetPoint("BOTTOMRIGHT", -16, 34)

    f.summary = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    f.summary:SetPoint("BOTTOMLEFT", 16, 32)
    f.summary2 = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.summary2:SetPoint("BOTTOMLEFT", 16, 14)

    if f.CloseButton then f.CloseButton:SetScript("OnClick", function() f:Hide() end) end
    f:SetScript("OnShow", function() G.RefreshUI() end)
    f:Hide()
end

local function Color(v)
    return v >= 0 and "|cff33ff33+" or "|cffff4444"
end

ns.On("OnRefresh", function()
    if not panel or not panel:IsShown() then return end
    local list = Positions()
    local unrealized, invested = 0, 0
    for _, p in ipairs(list) do
        unrealized = unrealized + p.pl
        invested = invested + (p.kind == "long" and p.cost or p.margin)
    end

    for i, row in ipairs(rows) do
        local p = list[i]
        row.pos = p
        if p then
            local sel = p.coin == G.Selected()
            row.coin:SetText((sel and "|cffffffff" or "") .. p.coin .. (sel and "|r" or ""))
            if p.kind == "long" then
                row.kind:SetText("|cff33ff33Long|r")
                row.btn:SetText("Sälj allt")
            else
                local danger = (p.liq - p.price) / p.price < 0.2
                row.kind:SetText("|cffff4444Short|r" .. (danger and " |cffff8800(!)|r" or ""))
                row.btn:SetText("Stäng")
            end
            row.amount:SetText(G.FormatAmount(p.amount))
            row.avg:SetText(p.avg and G.FormatPrice(p.avg) or "|cff888888gratis|r")
            row.price:SetText(G.FormatPrice(p.price))
            row.value:SetText(G.FormatKR(p.value))
            row.result:SetText(Color(p.pl) .. G.FormatKR(p.pl) .. "|r" .. (p.pct and (" " .. G.FormatPct(p.pct)) or ""))
            row:Show()
        else
            row:Hide()
        end
    end
    panel.empty:SetShown(#list == 0)
    panel.more:SetText(#list > MAX_ROWS and ("+ " .. (#list - MAX_ROWS) .. " till") or "")

    local W = G.W()
    local total = G.TotalValue()
    panel.summary:SetText(string.format("Totalt: |cffffffff%s|r  %s sedan start    Orealiserat: %s%s|r",
        G.FormatKR(total), G.FormatPct((total - W.start) / W.start), Color(unrealized), G.FormatKR(unrealized)))
    local orders, bets = CountActive()
    panel.summary2:SetText(string.format("Kassa: %s   ·   Investerat: %s   ·   Aktiva ordrar: %d   ·   Vad igång: %d",
        G.FormatKR(W.cash), G.FormatKR(invested), orders, bets))
end)

ns.Actions.TogglePortfolio = function()
    if not panel then CreatePanel() end
    local show = not panel:IsShown()
    if show then
        if ns.Actions.HideOrders then ns.Actions.HideOrders() end
        if ns.Actions.HideBets then ns.Actions.HideBets() end
    end
    panel:SetShown(show)
end
ns.Actions.HidePortfolio = function() if panel then panel:Hide() end end

ns.On("OnLogin", function() G = ns.G end)

ns.On("OnSlash", function(cmd)
    if cmd == "portfölj" or cmd == "portfolj" or cmd == "p" then
        local ui = G.UI()
        if not ui or not ui:IsShown() then SlashCmdList["GOBLINBORSEN"]("") end
        ns.Actions.TogglePortfolio()
        return true
    end
end)
