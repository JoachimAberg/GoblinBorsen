-- GoblinBörsen: inställningar för chattmeddelanden, varningar och ljud

local ADDON, ns = ...
local G
local panel

local OPTIONS = {
    { key = "newsInChat",     label = "Nyheter i chatten",                  tip = "Pumpar, dumpar och rug pulls när de händer." },
    { key = "feedInChat",     label = "BalmeBoiz affärer i chatten",        tip = "När någon annan köper, säljer, samlar, dör eller slår vad." },
    { key = "ownInChat",      label = "Bekräftelser på mina egna affärer",  tip = "\"Köpte 10 GBC för 1 000 KR\" och liknande." },
    { key = "alertsOnScreen", label = "Stora varningar mitt på skärmen",    tip = "Till exempel när något händer med ett mynt du äger, eller en order utlöses." },
    { key = "sounds",         label = "Ljud",                               tip = "Myntljud vid affärer och varningsljud." },
}
local CHAT_KEYS = { "newsInChat", "feedInChat", "ownInChat" }

local function IsOn(key)
    return G.DB()[key] ~= false
end

local function Set(key, value)
    G.DB()[key] = value and true or false
end

local function ToggleAllChat()
    local anyOn = false
    for _, k in ipairs(CHAT_KEYS) do if IsOn(k) then anyOn = true end end
    for _, k in ipairs(CHAT_KEYS) do Set(k, not anyOn) end
    G.Print(anyOn and "Chattmeddelanden från börsen är avstängda (fel, likvideringar och vadresultat visas fortfarande)."
        or "Chattmeddelanden från börsen är påslagna igen.")
    if panel then panel:Refresh() end
end

local function CreatePanel()
    local ui = G.UI()
    local ok, f = pcall(CreateFrame, "Frame", "GoblinBorsenSettings", ui, "BasicFrameTemplateWithInset")
    if not ok or not f then
        f = CreateFrame("Frame", "GoblinBorsenSettings", ui, "BackdropTemplate")
        f:SetBackdrop({
            bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            tile = true, tileSize = 32, edgeSize = 32,
            insets = { left = 8, right = 8, top = 8, bottom = 8 },
        })
        local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", -4, -4)
    end
    panel = f
    f:SetSize(320, 270)
    f:SetPoint("CENTER", ui, "CENTER")
    f:SetFrameStrata("DIALOG")
    f:EnableMouse(true)
    local title = f.TitleText or f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    if not f.TitleText then title:SetPoint("TOP", 0, -6) end
    title:SetText("Inställningar")

    f.checks = {}
    for i, opt in ipairs(OPTIONS) do
        local okc, cb = pcall(CreateFrame, "CheckButton", nil, f, "UICheckButtonTemplate")
        if not okc or not cb then cb = CreateFrame("CheckButton", nil, f, "OptionsBaseCheckButtonTemplate") end
        cb:SetSize(26, 26)
        cb:SetPoint("TOPLEFT", 16, -32 - (i - 1) * 30)
        local label = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        label:SetPoint("LEFT", cb, "RIGHT", 4, 0)
        label:SetText(opt.label)
        cb:SetScript("OnClick", function(self)
            Set(opt.key, self:GetChecked())
            G.PlayClick()
        end)
        cb:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(opt.label)
            GameTooltip:AddLine(opt.tip, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        cb:SetScript("OnLeave", GameTooltip_Hide)
        f.checks[opt.key] = cb
    end

    local all = G.MakeButton(f, "Stäng av/på all chatt", 180, ToggleAllChat)
    all:SetPoint("TOPLEFT", 18, -190)

    local note = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    note:SetPoint("TOPLEFT", 18, -220)
    note:SetWidth(284)
    note:SetJustifyH("LEFT")
    note:SetText("Fel, likvideringar, ordrar som utlösts, vadresultat och säsongsslut visas alltid.")

    function f:Refresh()
        for key, cb in pairs(self.checks) do cb:SetChecked(IsOn(key)) end
    end
    f:SetScript("OnShow", f.Refresh)
    f:Hide()
end

ns.Actions.ToggleSettings = function()
    if not panel then CreatePanel() end
    panel:SetShown(not panel:IsShown())
end

ns.On("OnLogin", function()
    G = ns.G
    G.PlayClick = function()
        if PlaySound and SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON then
            PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON)
        end
    end
end)

ns.On("OnSlash", function(cmd)
    if cmd == "tyst" then
        ToggleAllChat()
        return true
    elseif cmd == "inställningar" or cmd == "installningar" or cmd == "inst" then
        local ui = G.UI()
        if not ui or not ui:IsShown() then SlashCmdList["GOBLINBORSEN"]("") end
        ns.Actions.ToggleSettings()
        return true
    end
end)
