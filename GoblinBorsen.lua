-- GoblinBörsen: en fiktiv kryptomarknad i Azeroth
--
-- Kommandon: /borsen           öppna/stäng börsen
--            /borsen minimap   visa/dölj minimapknappen
--            /borsen nyheter   slå på/av nyheter i chatten
--            /borsen reset     börja om med en ny plånbok
--            /borsen topplista visa/dölj topplistan och affärsflödet
--            /borsen flöde     slå på/av vännernas affärer i chatten
--            /borsen vän [Namn] lägg till en vän (ditt target om inget namn anges)
--            /borsen vänner    lista vänner
--            /borsen portfölj  visa alla dina positioner
--            /borsen tyst      stäng av/på alla chattmeddelanden från börsen
--            /borsen inställningar  öppna inställningarna

local ADDON, ns = ...
local E = ns.Engine
local COINS, BY_ID, TICK, HISTORY = E.COINS, E.BY_ID, E.TICK, E.HISTORY

local START_CASH = 10000
local FEE = 0.005              -- 0,5 % avgift per affär
local SHORT_RATE = 0.001       -- standardränta för shorts per timme (varje mynt har egen, se Engine.lua)
local SHORT_OPEN_FEE = 0.02    -- 2 % avgift när en short öppnas

-- Short-räntan för ett mynt, per timme
local function ShortRate(id)
    local c = E.BY_ID[id]
    return c and c.shortRate or SHORT_RATE
end

local function FormatRate(r)
    return (string.format("%.2f", r * 100):gsub("%.", ",")) .. " %/h"
end
local LIQ_LEVEL = 0.1          -- en short likvideras när bara 10 % av insatsen återstår
local IMPACT_WINDOW = 3 * 3600 -- gängets påverkan klingar av under 3 timmar
-- Affärers påverkan: växer med roten ur det totala flödet, så att stora affärer
-- inte flyttar kursen lika mycket per krona som små. Varje mynt har ett "djup"
-- (Engine.lua): stora stabila mynt är svårare att flytta än memecoins.
--   påverkan = 5 % * sqrt(flöde / (10 000 KR * djup))
local IMPACT_K = 0.05
local BASE_DEPTH = 10000
local SELL_FACTOR = 1.5        -- "trappan upp, hissen ner": försäljningar slår 1,5x hårdare
local GATHER_REWARD_KR = 3     -- belöning per insamlat föremål

-- Insamling och andra händelser påverkar kurserna med AVTAGANDE effekt,
-- räknat på BalmeBoiz samlade insamling de senaste 3 timmarna, och med ett tak:
--   effekt = k * sqrt(antal / unit), högst cap
-- Exempel mining -> GBC: 30 malm +9 %, 120 malm +18 %, 300 malm +28 %, sedan tak 30 %.
local GATHER_CURVES = {
    mining   = { GBC  = { k = 0.09,  unit = 30, cap = 0.30 }, WAX = { k = -0.06, unit = 30, cap = 0.20 } },
    herb     = { GNT  = { k = 0.09,  unit = 30, cap = 0.30 } },
    skinning = { FEL  = { k = 0.09,  unit = 30, cap = 0.30 } },
    fishing  = { MRGL = { k = 0.10,  unit = 20, cap = 0.30 } },
    thor     = { THOR = { k = 0.08,  unit = 20, cap = 0.30 } },  -- högnivåmalm
    death    = { SOUL = { k = 0.03,  unit = 1,  cap = 0.25 } },  -- 1 död +3 %, 4 döda +6 %
    hearth   = { HRTH = { k = 0.02,  unit = 1,  cap = 0.20 } },  -- 1 hearth +2 %, 4 +4 %
    port     = { DBL  = { k = 0.06,  unit = 30, cap = 0.30 } },  -- minuter i hamn: 30 min +6 %
    gold     = { GBC  = { k = -0.05, unit = 20, cap = 0.20 } },  -- lootat guld: 20 g -5 %, 80 g -10 %
}

-- Moduler (dungeons, FUD, Defias) kan lägga till egna källor
local function RegisterCurve(src, coin, spec)
    GATHER_CURVES[src] = GATHER_CURVES[src] or {}
    GATHER_CURVES[src][coin] = spec
end

local ACTIVITIES = {
    mining   = { verb = "bröt %d malm",            reward = "GBC" },
    herb     = { verb = "plockade %d örter",       reward = "GNT" },
    skinning = { verb = "flådde fram %d läder",    reward = "FEL" },
    fishing  = { verb = "fiskade upp %d fångster", reward = "MRGL" },
}
local MAX_NEWS = 20
local CATCHUP_BUDGET_MS = 8    -- hur länge per bildruta marknaden får räkna ikapp

local DB, W                    -- sparad marknad (konto) och plånbok (karaktär)
local states, hist = {}, {}
-- Lång historik för grafen: en punkt var 10:e minut i en vecka
local LONG_STEP = 10
local LONG_MAX = 7 * 24 * 6
local longHist, longTick = {}, nil
local lastTick
local syncing = true
local selected = "GBC"
local RefreshUI = function() end
local RecordTrade = function() end   -- definieras i multiplayer-delen

-- Krokar som modulerna (Ordrar, Säsonger, Insider, Vadslagning) kan haka i
local hooks = {}
ns.Actions = {}
function ns.On(name, fn)
    hooks[name] = hooks[name] or {}
    table.insert(hooks[name], fn)
end
local function RunHooks(name, ...)
    local list = hooks[name]
    if not list then return end
    for _, fn in ipairs(list) do
        local ok, a, b, c = pcall(fn, ...)
        if not ok then
            DEFAULT_CHAT_FRAME:AddMessage("|cffff4444GoblinBörsen-fel (" .. name .. "):|r " .. tostring(a))
        elseif a ~= nil then
            return a, b, c
        end
    end
end
local function Action(name, ...)
    if ns.Actions[name] then return ns.Actions[name](...) end
end
local RefreshSocial = function() end
local ToggleSocial = function() end

-- cat = "own" för bekräftelser på dina egna affärer (kan stängas av i inställningarna)
local function Print(msg, cat)
    if cat == "own" and DB and DB.ownInChat == false then return end
    DEFAULT_CHAT_FRAME:AddMessage("|cffffd100" .. ns.TITLE .. ":|r " .. msg)
end

local function PlaySnd(name)
    if DB and DB.sounds == false then return end
    if SOUNDKIT and SOUNDKIT[name] then PlaySound(SOUNDKIT[name], "Master") end
end

-- Stor text mitt på skärmen
local function ScreenAlert(text)
    if DB and DB.alertsOnScreen == false then return end
    if RaidNotice_AddMessage and RaidWarningFrame then
        RaidNotice_AddMessage(RaidWarningFrame, text, ChatTypeInfo["RAID_WARNING"])
    end
end

---------------------------------------------------------------------
-- Formatering
---------------------------------------------------------------------
local function FormatPrice(p)
    if p >= 1000 then return string.format("%.0f", p)
    elseif p >= 10 then return string.format("%.2f", p)
    elseif p >= 1 then return string.format("%.3f", p)
    else return string.format("%.5f", p) end
end

local function FormatKR(v)
    local s = string.format("%.0f", v)
    if BreakUpLargeNumbers then s = BreakUpLargeNumbers(tonumber(s)) end
    return s .. " KR"
end

local function FormatAmount(a)
    if a >= 1000 then return string.format("%.0f", a)
    elseif a >= 1 then return string.format("%.3f", a)
    else return string.format("%.6f", a) end
end

local function FormatPct(pct)
    local color = pct > 0.0005 and "|cff33ff33+" or (pct < -0.0005 and "|cffff4444" or "|cffcccccc")
    return color .. string.format("%.1f", pct * 100) .. " %|r"
end

---------------------------------------------------------------------
-- Marknaden
---------------------------------------------------------------------
---------------------------------------------------------------------
-- Gängets påverkan
--
-- Ovanpå den förutbestämda kursen ligger en multiplikator som byggs upp av
-- vad gänget gör: insamling och affärer. Varje påverkan klingar av linjärt
-- under IMPACT_WINDOW. Påverkan delas mellan spelarna med addon-meddelanden,
-- och eftersom den inte ingår i själva kursmotorn glider marknaden aldrig
-- isär för gott om någon missar ett meddelande.
---------------------------------------------------------------------
local function Multiplier(id, at)
    local list = DB and DB.impacts and DB.impacts[id]
    if not list then return 1 end
    local x = 0
    for _, e in pairs(list) do
        local age = at - e.t
        if age >= 0 and age < IMPACT_WINDOW then
            x = x + e.d * (1 - age / IMPACT_WINDOW)
        end
    end
    if x > 3 then x = 3 elseif x < -3 then x = -3 end
    return x >= 0 and (1 + x) or 1 / (1 - x)
end

-- Lägg till en påverkan. Returnerar true om den var ny.
local function AddImpact(key, id, d, t, flow, src, units)
    if not BY_ID[id] then return false end
    DB.impacts[id] = DB.impacts[id] or {}
    local old = DB.impacts[id][key]
    if old then
        -- En insamlingshink som vuxit sedan sist: uppdatera
        if units and old.g and units > old.g then
            old.d, old.g = d, units
            return true
        end
        return false
    end
    DB.impacts[id][key] = { t = t, d = d, fc = flow, s = src, g = units } -- fc = affärsflöde i antal mynt
    return true
end

local function PruneImpacts()
    local limit = GetServerTime() - IMPACT_WINDOW - 60
    for _, list in pairs(DB.impacts) do
        for key, e in pairs(list) do
            if e.t < limit then list[key] = nil end
        end
    end
end

local QueueImpact = function() end -- skickar till gänget (definieras i multiplayer-delen)
local impactCounter = 0
local function LocalImpact(id, d, at, flow, src, units)
    impactCounter = impactCounter + 1
    local t = at or GetServerTime()
    local key = (UnitGUID("player") or "?"):sub(-8) .. "." .. t .. "." .. impactCounter
    if AddImpact(key, id, d, t, flow, src, units) then QueueImpact(key, id) end
end

-- Hur mycket BalmeBoiz har samlat av en källa (t.ex. "fishing") i ett mynt, avklingat
local function GatherFlow(id, src, at)
    local list = DB and DB.impacts and DB.impacts[id]
    if not list then return 0 end
    local total = 0
    for _, e in pairs(list) do
        if e.s == src and e.g then
            local age = at - e.t
            if age >= 0 and age < IMPACT_WINDOW then total = total + e.g * (1 - age / IMPACT_WINDOW) end
        end
    end
    return total
end

local function GatherCurve(spec, units)
    local x = math.abs(spec.k) * math.sqrt(math.max(units, 0) / spec.unit)
    if x > spec.cap then x = spec.cap end
    return spec.k >= 0 and x or -x
end

-- Lägger till insamling/händelse från källan src (units st). Returnerar effekten per mynt.
-- sharedKey: en nyckel som är densamma för alla i gruppen (t.ex. en bosskill),
-- så att händelsen bara räknas en gång även om flera i BalmeBoiz är med.
local function GatherImpact(src, units, at, sharedKey)
    local curves = GATHER_CURVES[src]
    if not curves then return {} end
    at = at or GetServerTime()
    local applied = {}
    local bucket = math.floor(at / 10) * 10
    local key = sharedKey or ((UnitGUID("player") or "?"):sub(-8) .. "." .. bucket .. "." .. src)
    for id, spec in pairs(curves) do
        DB.impacts[id] = DB.impacts[id] or {}
        if sharedKey and DB.impacts[id][key] then return {} end -- redan räknad av någon annan
        local before = GatherFlow(id, src, at)
        local d = GatherCurve(spec, before + units) - GatherCurve(spec, before)
        local e = DB.impacts[id][key]
        if e then
            -- Samma 10-sekundershink: lägg till i den (ett meddelande i stället för många)
            e.d, e.g = e.d + d, e.g + units
        else
            AddImpact(key, id, d, sharedKey and at or bucket, nil, src, units)
        end
        QueueImpact(key, id)
        applied[id] = d
    end
    return applied
end

local function EnginePrice(id)
    return E.Price(BY_ID[id], states[id])
end

-- Det samlade affärsflödet i ett mynt just nu (köp positivt, sälj negativt),
-- avklingat på samma sätt som påverkan
local function NetFlow(id, at)
    local list = DB and DB.impacts and DB.impacts[id]
    if not list then return 0 end
    local total = 0
    for _, e in pairs(list) do
        if e.fc then
            local age = at - e.t
            if age >= 0 and age < IMPACT_WINDOW then total = total + e.fc * (1 - age / IMPACT_WINDOW) end
        end
    end
    return total -- i antal mynt (köp positivt, sälj negativt)
end

local function FlowCurve(id, flow)
    local c = E.BY_ID[id]
    local depth = BASE_DEPTH * ((c and c.depth) or 1)
    local x = IMPACT_K * math.sqrt(math.abs(flow) / depth)
    return flow >= 0 and x or -x * SELL_FACTOR
end

-- Hur mycket en affär på coins mynt (köp positivt, sälj negativt) flyttar kursen.
-- Räknas på det samlade flödet i antal mynt, värderat till grundkursen. Då hamnar
-- en runda med samma antal mynt (köp+sälj eller short+stäng) alltid där den började,
-- och det går inte att tjäna pengar på att dela upp affärer eller studsa fram och tillbaka.
local function TradeImpact(id, coins, at)
    local before = NetFlow(id, at or GetServerTime())
    local ep = EnginePrice(id)
    local d = FlowCurve(id, (before + coins) * ep) - FlowCurve(id, before * ep)
    if d > 0.9 then d = 0.9 elseif d < -0.9 then d = -0.9 end
    return d
end


-- Kursen du ser och handlar till: motorns kurs gånger gängets påverkan
local function Price(id)
    return EnginePrice(id) * Multiplier(id, GetServerTime())
end

-- Visad kurs för historikpunkt i (sista punkten är "nu")
local function HistPrice(id, i)
    local h = hist[id]
    if i == #h then return Price(id) end
    return h[i] * Multiplier(id, (lastTick - (#h - i)) * TICK)
end

-- Kursförändring över de senaste n tick (n = 60 ger senaste timmen)
local function Change(id, n)
    local h = hist[id]
    if #h < 2 then return 0 end
    local old = HistPrice(id, math.max(1, #h - n))
    return (Price(id) - old) / old
end

local function AddNews(t, c, kind, r, live)
    local text = E.Headline(c, kind, r)
    table.insert(DB.news, 1, { t = t, coin = c.id, kind = kind, text = text })
    while #DB.news > MAX_NEWS do table.remove(DB.news) end
    if not live then return end

    if DB.newsInChat then
        local color = kind == "pump" and "|cff33ff33" or "|cffff6644"
        Print(color .. text .. "|r")
    end
    -- Större varning om något händer med ett mynt du äger
    local hold = W.holdings[c.id]
    if hold and hold.amount > 0 then
        ScreenAlert(text)
        if kind == "rug" then PlaySnd("RAID_WARNING") end
    end
end

---------------------------------------------------------------------
-- Shortning
--
-- Att shorta = låna mynt och sälja dem direkt, i hopp om att köpa tillbaka
-- billigare. Du sätter in KR som säkerhet (insats). Faller kursen tjänar du,
-- stiger den förlorar du. Positionen kostar en liten ränta per timme, och om
-- kursen stiger så mycket att 90 % av insatsen är borta likvideras den.
---------------------------------------------------------------------
local pendingLiq = {}

-- Vad positionen är värd om du stänger den nu (före avgift)
local function ShortEquity(sh, price)
    return sh.collateral + sh.amount * (sh.entry - price)
end

local function LiqPrice(sh)
    return sh.entry + (sh.collateral - LIQ_LEVEL * sh.margin) / sh.amount
end

-- Körs varje tick för varje mynt, även när marknaden räknas ikapp
local function UpdateShort(c, price, t, live)
    local sh = W.shorts[c.id]
    if not sh then return end
    sh.collateral = sh.collateral - sh.amount * price * ShortRate(c.id) / 60
    local equity = ShortEquity(sh, price)
    if equity <= LIQ_LEVEL * sh.margin then
        W.cash = W.cash + math.max(equity, 0)
        W.shorts[c.id] = nil
        local lost = sh.margin - math.max(equity, 0)
        RecordTrade("LIQ", c.id, sh.margin, -lost, -lost / sh.margin, t * TICK)
        -- Tvångsåterköpet trycker upp kursen (short squeeze!)
        LocalImpact(c.id, TradeImpact(c.id, sh.amount, t * TICK), t * TICK, sh.amount)
        local msg = string.format("Din short i %s likviderades vid %s KR. Du förlorade %s.",
            c.id, string.format("%.5g", price), string.format("%.0f KR", sh.margin - math.max(equity, 0)))
        if live then
            Print("|cffff4444" .. msg .. "|r")
            ScreenAlert("LIKVIDERAD: short i " .. c.id)
            PlaySnd("RAID_WARNING")
        else
            pendingLiq[#pendingLiq + 1] = date("%d/%m %H:%M", t * TICK) .. ": " .. msg
        end
    end
end

---------------------------------------------------------------------
-- Relansering (V2, V3 ...): värdebevarande byte av mynt
---------------------------------------------------------------------
local pendingNotes = {} -- meddelanden om sådant som hände medan du var borta

-- Byter mynt i en plånbok: kursen gick upp ratio gånger, så antalet delas med ratio
local function ConvertWallet(w, id, ratio, label, live)
    local notes = {}
    local h = w.holdings[id]
    if h and h.amount > 0 then
        local old = h.amount
        h.amount = h.amount / ratio
        notes[#notes + 1] = string.format("%s %s blev %s %s (samma värde)", FormatAmount(old), id,
            FormatAmount(h.amount), label)
    end
    local sh = w.shorts[id]
    if sh then
        sh.amount = sh.amount / ratio
        sh.entry = sh.entry * ratio
        notes[#notes + 1] = "din short räknades om (samma resultat)"
    end
    for _, o in ipairs(w.orders or {}) do
        if o.coin == id then o.price = o.price * ratio end
    end
    return notes
end

-- För ikapp en plånbok med alla relanseringar den har missat (t.ex. en alt)
local function ApplyRelaunches(w, live)
    w.coinVer = w.coinVer or {}
    for id, list in pairs(DB.relaunches or {}) do
        local cur = w.coinVer[id] or 1
        for _, rec in ipairs(list) do
            if rec.ver > cur then
                local label = id .. " V" .. rec.ver
                local notes = ConvertWallet(w, id, rec.ratio, label, live)
                if #notes > 0 then
                    local msg = BY_ID[id].name .. " relanserades som V" .. rec.ver .. ": " .. table.concat(notes, ", ") .. "."
                    if live then Print("|cffffd100" .. msg .. "|r") else pendingNotes[#pendingNotes + 1] = msg end
                end
                cur = rec.ver
            end
        end
        w.coinVer[id] = cur
    end
end

local function CurrentVersions()
    local v = {}
    for id, list in pairs(DB and DB.relaunches or {}) do
        if #list > 0 then v[id] = list[#list].ver end
    end
    return v
end

local function Relaunch(c, ratio, t, live)
    local st = states[c.id]
    DB.relaunches = DB.relaunches or {}
    DB.relaunches[c.id] = DB.relaunches[c.id] or {}
    table.insert(DB.relaunches[c.id], { ver = st.ver, ratio = ratio, t = t })

    -- Grafen skalas om så att linjen hänger ihop
    for i, v in ipairs(hist[c.id]) do hist[c.id][i] = v * ratio end
    for i, v in ipairs(longHist[c.id] or {}) do longHist[c.id][i] = v * ratio end
    -- Affärsflöden räknas i antal mynt: färre mynt nu
    for _, e in pairs(DB.impacts and DB.impacts[c.id] or {}) do
        if e.fc then e.fc = e.fc / ratio end
    end

    local name = E.DisplayName(c, st)
    local text = string.format("%s är död. Länge leve %s! Myntet relanseras på %s KR.", c.name, name, FormatPrice(c.base))
    table.insert(DB.news, 1, { t = t, coin = c.id, kind = "pump", text = text })
    while #DB.news > MAX_NEWS do table.remove(DB.news) end
    if live then
        local hold = W.holdings[c.id]
        if (hold and hold.amount > 0) or W.shorts[c.id] then ScreenAlert(c.name .. " relanseras som " .. name .. "!") end
        if DB.newsInChat ~= false then Print("|cff33ff33" .. text .. "|r") end
    end
    ApplyRelaunches(W, live)
    RunHooks("OnRelaunch", c.id, st.ver, ratio, live)
end

-- Räkna marknaden ett tick framåt för alla mynt
local function AdvanceOne(nowTick)
    local t = lastTick + 1
    for _, c in ipairs(COINS) do
        local ev, r, ratio = E.Step(c, states[c.id], t)
        if ev == "relaunch" then
            Relaunch(c, ratio, t, not syncing)
            ev = nil
        end
        local h = hist[c.id]
        h[#h + 1] = E.Price(c, states[c.id])
        if #h > HISTORY then table.remove(h, 1) end
        local shown = h[#h] * Multiplier(c.id, t * TICK)
        if W.shorts[c.id] then
            UpdateShort(c, shown, t, not syncing)
        end
        RunHooks("OnTick", c, t, shown, h[#h], not syncing)
        if t % LONG_STEP == 0 then
            local lh = longHist[c.id]
            lh[#lh + 1] = shown
            if #lh > LONG_MAX then table.remove(lh, 1) end
        end
        -- Visa bara nyheter från de senaste timmarna, inte hela historiken
        if ev and t > nowTick - HISTORY then
            AddNews(t, c, ev, r, not syncing and t >= nowTick - 1)
        end
    end
    if t % LONG_STEP == 0 then longTick = t end
    lastTick = t
end

local function Copy(list)
    local out = {}
    for i = 1, #list do out[i] = list[i] end
    return out
end

local function SaveMarket()
    if not DB or syncing then return end
    DB.engine = E.ENGINE_VERSION
    DB.keyHash = E.KEYHASH
    DB.tick = lastTick
    DB.states, DB.hist = {}, {}
    for id, st in pairs(states) do
        DB.states[id] = { k = st.k, dk = st.dk, left = st.left, fk = st.fk, low = st.low, ver = st.ver }
        DB.hist[id] = Copy(hist[id])
    end
    DB.long, DB.longTick = {}, longTick
    for id, lh in pairs(longHist) do DB.long[id] = Copy(lh) end
end

-- Räknar fram ett mynt från marknadens födelse till lastTick. Fyller i kort
-- och lång historik. Används för nya mynt och när lång historik saknas efter
-- en uppdatering.
local function Backfill(c)
    local st, h, lh = E.NewState(c), {}, {}
    local firstLong = lastTick - LONG_MAX * LONG_STEP
    for t = E.GENESIS + 1, lastTick do
        E.Step(c, st, t)
        if t > lastTick - HISTORY then h[#h + 1] = E.Price(c, st) end
        if t % LONG_STEP == 0 and t > firstLong then lh[#lh + 1] = E.Price(c, st) end
    end
    return st, h, lh
end

local function LoadMarket()
    if DB.engine == E.ENGINE_VERSION and DB.keyHash == E.KEYHASH and DB.tick and DB.states then
        lastTick = DB.tick
        for _, c in ipairs(COINS) do
            local s = DB.states[c.id]
            local haveLong = DB.long and DB.long[c.id] and DB.longTick
            if s then
                states[c.id] = { k = s.k, dk = s.dk, left = s.left, fk = s.fk or s.k, low = s.low or 0, ver = s.ver or 1 }
                hist[c.id] = DB.hist and DB.hist[c.id] and Copy(DB.hist[c.id]) or {}
                if haveLong then
                    longHist[c.id] = Copy(DB.long[c.id])
                else
                    -- Lång historik saknas (uppdatering från äldre version): räkna fram den
                    local _, _, lh = Backfill(c)
                    longHist[c.id] = lh
                end
            else
                -- Nytt mynt i en ny version: räkna fram det från marknadens födelse
                -- så att alla i gänget får exakt samma kurs
                states[c.id], hist[c.id], longHist[c.id] = Backfill(c)
            end
        end
        longTick = DB.longTick or (math.floor(lastTick / LONG_STEP) * LONG_STEP)
    else
        -- Första gången (eller ny motorversion): räkna från marknadens födelse
        lastTick = E.GENESIS
        DB.news = {}
        DB.relaunches = {}
        DB.marketId = tostring(E.ENGINE_VERSION) .. "." .. tostring(E.KEYHASH)
        for _, c in ipairs(COINS) do
            states[c.id] = E.NewState(c)
            hist[c.id] = {}
            longHist[c.id] = {}
        end
    end
end

-- Räknar ikapp i små portioner så att spelet inte fryser
local catchup
local function CatchUpStep()
    local nowTick = math.floor(GetServerTime() / TICK)
    local start = debugprofilestop()
    while lastTick < nowTick do
        AdvanceOne(nowTick)
        if debugprofilestop() - start > CATCHUP_BUDGET_MS then return false end
    end
    return true
end

local function Update()
    if syncing then
        if CatchUpStep() then
            syncing = false
            SaveMarket()
            if #pendingLiq > 0 or #pendingNotes > 0 then
                Print("|cffff4444Medan du var borta:|r")
                for _, m in ipairs(pendingLiq) do Print("  " .. m) end
                for _, m in ipairs(pendingNotes) do Print("  " .. m) end
                wipe(pendingLiq)
                wipe(pendingNotes)
            end
            RunHooks("OnMarketReady")
        end
        RefreshUI()
        return
    end
    local nowTick = math.floor(GetServerTime() / TICK)
    if lastTick < nowTick then
        while lastTick < nowTick do AdvanceOne(nowTick) end
        RefreshUI()
    end
    RunHooks("OnSecond")
end

---------------------------------------------------------------------
-- Plånboken
---------------------------------------------------------------------
local function NewWallet()
    return { cash = START_CASH, start = START_CASH, holdings = {}, shorts = {}, trades = 0, created = time(),
        coinVer = CurrentVersions(), marketId = DB and DB.marketId }
end

local function Holding(id)
    local h = W.holdings[id]
    if not h then
        h = { amount = 0, cost = 0 }
        W.holdings[id] = h
    end
    return h
end

local function PortfolioValue()
    local v = 0
    for id, h in pairs(W.holdings) do
        if BY_ID[id] and h.amount > 0 then v = v + h.amount * Price(id) end
    end
    return v
end

local function ShortsValue()
    local v = 0
    for id, sh in pairs(W.shorts) do
        if BY_ID[id] then v = v + math.max(ShortEquity(sh, Price(id)), 0) end
    end
    return v
end

local function OpenShort(id, kr)
    if syncing then Print("Vänta tills marknaden är synkad.") return end
    kr = math.min(kr or 0, W.cash)
    if kr < 1 then Print("Du har inte tillräckligt med KR.") return end
    local collateral = kr * (1 - FEE - SHORT_OPEN_FEE)
    -- Hur många mynt säljs? Beror på priset, som beror på hur många... (räknas fram i några steg)
    local p0 = Price(id)
    local amount, impact, price = collateral / p0, 0, p0
    for _ = 1, 5 do
        impact = -TradeImpact(id, -amount) -- positivt tal: hur mycket kursen trycks ner
        price = p0 * (1 - impact / 2)      -- din egen försäljning trycker ner priset
        amount = collateral / price
    end
    local sh = W.shorts[id]
    if sh then
        sh.entry = (sh.amount * sh.entry + amount * price) / (sh.amount + amount)
        sh.amount = sh.amount + amount
        sh.collateral = sh.collateral + collateral
        sh.margin = sh.margin + kr
    else
        W.shorts[id] = { amount = amount, entry = price, collateral = collateral, margin = kr, opened = time() }
        sh = W.shorts[id]
    end
    W.cash = W.cash - kr
    W.trades = W.trades + 1
    Print(string.format("Shortade %s %s vid %s för %s. Likvideras om kursen når %s.",
        FormatAmount(amount), id, FormatPrice(price), FormatKR(kr), FormatPrice(LiqPrice(sh))), "own")
    local m0 = Multiplier(id, GetServerTime())
    LocalImpact(id, -impact, nil, -amount)
    RecordTrade("SHORT", id, kr)
    RunHooks("OnDump", id, 1 - Multiplier(id, GetServerTime()) / m0, nil)
    PlaySnd("LOOT_WINDOW_COIN_SOUND")
    RefreshUI()
end

-- Stänger en short till kursen basePrice. when = tidpunkt (för ordrar som körs
-- medan du är offline), why = text före meddelandet. Returnerar resultatet i KR.
local function CoverAt(id, basePrice, when, why)
    local sh = W.shorts[id]
    if not sh then return end
    local impact = TradeImpact(id, sh.amount, when)
    local price = basePrice * (1 + impact / 2) -- återköpet trycker upp priset
    local back = math.max(ShortEquity(sh, price) - sh.amount * price * FEE, 0)
    W.cash = W.cash + back
    W.shorts[id] = nil
    W.trades = W.trades + 1
    local pl = back - sh.margin
    Print(string.format("%sStängde short i %s vid %s. Resultat: %s%s|r.", why or "",
        id, FormatPrice(price), pl >= 0 and "|cff33ff33+" or "|cffff4444", FormatKR(pl)), (not why) and "own" or nil)
    LocalImpact(id, impact, when, sh.amount)
    RecordTrade("COVER", id, back, pl, pl / sh.margin, when)
    return pl
end

local function CloseShort(id)
    if syncing then Print("Vänta tills marknaden är synkad.") return end
    if not W.shorts[id] then Print("Du har ingen short i " .. id .. ".") return end
    CoverAt(id, Price(id))
    PlaySnd("LOOT_WINDOW_COIN_SOUND")
    RefreshUI()
end

local function Buy(id, kr)
    if syncing then Print("Vänta tills marknaden är synkad.") return end
    kr = math.min(kr or 0, W.cash)
    if kr < 1 then Print("Du har inte tillräckligt med KR.") return end
    local spend = kr * (1 - FEE)
    local p0 = Price(id)
    local amount, impact = spend / p0, 0
    for _ = 1, 5 do
        impact = TradeImpact(id, amount)
        amount = spend / (p0 * (1 + impact / 2)) -- ditt köp trycker upp priset
    end
    local h = Holding(id)
    h.amount = h.amount + amount
    h.cost = h.cost + kr
    W.cash = W.cash - kr
    W.trades = W.trades + 1
    Print(string.format("Köpte %s %s för %s.", FormatAmount(amount), id, FormatKR(kr)), "own")
    LocalImpact(id, impact, nil, amount)
    RecordTrade("BUY", id, kr)
    PlaySnd("LOOT_WINDOW_COIN_SOUND")
    RefreshUI()
end

-- Säljer amount mynt (nil = allt) till kursen basePrice. Se CoverAt.
local function SellAt(id, amount, basePrice, when, why)
    local h = W.holdings[id]
    if not h or h.amount <= 0 then return end
    amount = math.min(amount or h.amount, h.amount)
    if amount * basePrice < 0.01 then return end
    local impact = -TradeImpact(id, -amount, when) -- positivt tal: hur mycket kursen trycks ner
    local proceeds = amount * basePrice * (1 - impact / 2) * (1 - FEE) -- din försäljning trycker ner priset
    local share = amount / h.amount
    local costShare = h.cost * share
    h.cost = h.cost * (1 - share)
    h.amount = h.amount - amount
    if h.amount < 1e-9 then h.amount, h.cost = 0, 0 end
    W.cash = W.cash + proceeds
    W.trades = W.trades + 1
    Print(string.format("%sSålde %s %s för %s.", why or "", FormatAmount(amount), id, FormatKR(proceeds)),
        (not why) and "own" or nil)
    local at = when or GetServerTime()
    local m0 = Multiplier(id, at)
    LocalImpact(id, -impact, when, -amount)
    local pl = proceeds - costShare
    RecordTrade("SELL", id, proceeds, pl, costShare > 0 and pl / costShare or nil, when)
    RunHooks("OnDump", id, 1 - Multiplier(id, at) / m0, when)
    return pl
end

local function Sell(id, kr) -- kr = nil säljer allt
    if syncing then Print("Vänta tills marknaden är synkad.") return end
    local h = W.holdings[id]
    if not h or h.amount <= 0 then Print("Du äger inga " .. id .. ".") return end
    local price = Price(id)
    SellAt(id, kr and kr / price or nil, price)
    PlaySnd("LOOT_WINDOW_COIN_SOUND")
    RefreshUI()
end

-- "Mining": små belöningar när du gör saker i spelet
local function MineReward(kr, reason)
    if syncing then return end
    local c = COINS[math.random(#COINS)]
    local amount = kr / Price(c.id)
    local h = Holding(c.id)
    h.amount = h.amount + amount
    Print(string.format("%s: du minade %s %s (värt %s).", reason, FormatAmount(amount), c.id, FormatKR(kr)), "own")
    RefreshUI()
end

---------------------------------------------------------------------
-- Fönstret
---------------------------------------------------------------------
local ui
local rows = {}
local chart, chartLines = nil, {}
local newsLines = {}
local CHART_W, CHART_H = 400, 170

local function SetSelected(id)
    selected = id
    RefreshUI()
end

local function CreateCoinRow(i, c)
    local row = CreateFrame("Button", nil, ui)
    row:SetSize(200, 19)
    row:SetPoint("TOPLEFT", 14, -28 - (i - 1) * 20)

    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetAllPoints()
    row.bg:SetColorTexture(1, 1, 1, 0.04)
    row.sel = row:CreateTexture(nil, "BORDER")
    row.sel:SetAllPoints()
    row.sel:SetColorTexture(1, 0.82, 0, 0.18)
    row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")

    row.sym = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    row.sym:SetPoint("LEFT", 6, 0)
    row.sym:SetText(c.id)
    row.price = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.price:SetPoint("RIGHT", -62, 0)
    row.change = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.change:SetPoint("RIGHT", -6, 0)

    row:SetScript("OnClick", function() SetSelected(c.id) end)
    row:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine(c.name .. " (" .. c.id .. ")")
        if c.blurb then GameTooltip:AddLine(c.blurb, 1, 1, 1, true) end
        local st = states[c.id]
        if st and (st.low or 0) > 0 then
            local left = E.RELAUNCH_TICKS - st.low
            GameTooltip:AddLine(string.format("Nära döden! Relanseras om ca %d h %d min om kursen inte tar sig över %d %% av grundpriset.",
                math.floor(left / 60), left % 60, E.DEATH_LEVEL * 100), 1, 0.3, 0.3, true)
        end
        GameTooltip:AddLine("Short-ränta: " .. FormatRate(ShortRate(c.id)), 0.8, 0.8, 0.8)
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", GameTooltip_Hide)
    rows[c.id] = row
end

local RANGES = {
    { key = "3h",  label = "3 h",  minutes = 180,   span = "senaste 3 h" },
    { key = "12h", label = "12 h", minutes = 720,   span = "senaste 12 h" },
    { key = "24h", label = "24 h", minutes = 1440,  span = "senaste dygnet" },
    { key = "7d",  label = "7 d",  minutes = 10080, span = "senaste veckan" },
}
local MAX_POINTS = 200

-- Kursförändring över längre tid, från den långa historiken
local function LongChange(id, minutes)
    local lh = longHist[id]
    if not lh or #lh < 2 then return nil end
    local old = lh[math.max(1, #lh - math.floor(minutes / LONG_STEP))]
    return (Price(id) - old) / old
end

-- Bygger punkterna för grafen: värden och tidpunkter (sekunder)
local function ChartSeries(id, range)
    local values, times = {}, {}
    local now = GetServerTime()
    if range.key == "3h" then
        local n = #hist[id]
        for i = 1, n do
            values[i] = HistPrice(id, i)
            times[i] = (i == n) and now or (lastTick - (n - i)) * TICK
        end
    else
        local lh = longHist[id] or {}
        local L = #lh
        local count = math.min(L, math.floor(range.minutes / LONG_STEP))
        for j = L - count + 1, L do
            values[#values + 1] = lh[j]
            times[#times + 1] = (longTick - (L - j) * LONG_STEP) * TICK
        end
        values[#values + 1] = Price(id)
        times[#times + 1] = now
    end
    -- Gles ut om det är för många punkter (behåll alltid den sista)
    if #values > MAX_POINTS then
        local k = math.ceil(#values / MAX_POINTS)
        local v2, t2 = {}, {}
        for i = 1, #values, k do v2[#v2 + 1], t2[#t2 + 1] = values[i], times[i] end
        if t2[#t2] ~= times[#times] then v2[#v2 + 1], t2[#t2 + 1] = values[#values], times[#times] end
        values, times = v2, t2
    end
    return values, times
end

local function CurrentRange()
    local key = DB and DB.chartRange or "3h"
    for _, r in ipairs(RANGES) do if r.key == key then return r end end
    return RANGES[1]
end

local function DrawChart()
    local range = CurrentRange()
    local h, times = ChartSeries(selected, range)
    local n = #h
    for _, l in ipairs(chartLines) do l:Hide() end
    chart.span:SetText(range.span)
    for key, b in pairs(chart.rangeButtons) do
        if key == range.key then b:LockHighlight() else b:UnlockHighlight() end
    end
    chart.series = nil
    if n < 2 then
        chart.minText:SetText("")
        chart.maxText:SetText("")
        return
    end
    local mn, mx = math.huge, 0
    for i = 1, n do
        if h[i] < mn then mn = h[i] end
        if h[i] > mx then mx = h[i] end
    end
    if mx - mn < mx * 1e-6 then mx = mn * 1.001 + 1e-9 end
    local up = h[n] >= h[1]
    local r, g, b = up and 0.2 or 1, up and 1 or 0.3, up and 0.3 or 0.3

    -- x efter tid, så att luckor (t.ex. ny historik) syns rätt
    local now = GetServerTime()
    local startTime = now - range.minutes * 60
    local xs, ys = {}, {}
    for i = 1, n do
        xs[i] = math.max(0, (times[i] - startTime) / (range.minutes * 60)) * CHART_W
        ys[i] = 6 + (h[i] - mn) / (mx - mn) * (CHART_H - 12)
    end
    for i = 1, n - 1 do
        local line = chartLines[i]
        if not line then
            line = chart:CreateLine(nil, "ARTWORK")
            line:SetThickness(2)
            chartLines[i] = line
        end
        line:SetColorTexture(r, g, b, 0.95)
        line:SetStartPoint("BOTTOMLEFT", chart, xs[i], ys[i])
        line:SetEndPoint("BOTTOMLEFT", chart, xs[i + 1], ys[i + 1])
        line:Show()
    end
    chart.maxText:SetText(FormatPrice(mx))
    chart.minText:SetText(FormatPrice(mn))
    chart.series = { values = h, times = times, xs = xs, ys = ys, color = { r, g, b } }
end

-- Tooltip när musen är över grafen
local function ChartHover(self)
    local s = self.series
    if not s then return end
    local cx = GetCursorPosition() / self:GetEffectiveScale() - self:GetLeft()
    local best, bestDist = 1, math.huge
    for i = 1, #s.xs do
        local d = math.abs(s.xs[i] - cx)
        if d < bestDist then best, bestDist = i, d end
    end
    local x, y = s.xs[best], s.ys[best]
    self.hoverLine:ClearAllPoints()
    self.hoverLine:SetPoint("TOP", self, "TOPLEFT", x, 0)
    self.hoverLine:SetPoint("BOTTOM", self, "BOTTOMLEFT", x, 0)
    self.hoverLine:Show()
    self.hoverDot:ClearAllPoints()
    self.hoverDot:SetPoint("CENTER", self, "BOTTOMLEFT", x, y)
    self.hoverDot:SetColorTexture(s.color[1], s.color[2], s.color[3], 1)
    self.hoverDot:Show()

    local t = s.times[best]
    local now = GetServerTime()
    local when
    if best == #s.times then when = "Nu"
    elseif date("%Y%m%d", t) == date("%Y%m%d", now) then when = "Kl " .. date("%H:%M", t)
    else when = date("%d/%m kl %H:%M", t) end
    local price = s.values[best]
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
    GameTooltip:AddLine(selected .. "  ·  " .. when)
    GameTooltip:AddDoubleLine("Kurs", FormatPrice(price) .. " KR", 1, 1, 1, 1, 1, 1)
    if best < #s.values then
        local ch = (s.values[#s.values] - price) / price
        GameTooltip:AddDoubleLine("Sedan dess", string.format("%+.1f %%", ch * 100), 1, 1, 1,
            ch >= 0 and 0.3 or 1, ch >= 0 and 1 or 0.3, 0.3)
    end
    GameTooltip:Show()
end

local function DoRefreshUI()
    if not ui or not ui:IsShown() then return end

    if syncing then
        ui.status:SetText("|cffffd100Synkar marknaden...|r")
    else
        ui.status:SetText("")
    end
    if not states[selected] or #hist[selected] == 0 then return end

    for _, c in ipairs(COINS) do
        local row = rows[c.id]
        row.price:SetText(FormatPrice(Price(c.id)))
        row.change:SetText(FormatPct(Change(c.id, 60)))
        row.sel:SetShown(c.id == selected)
        -- Grön prick = du äger myntet, röd = du shortar det
        local mark = ""
        local hold = W.holdings[c.id]
        if hold and hold.amount > 0 then mark = mark .. " |TInterface\\COMMON\\Indicator-Green:10|t" end
        if W.shorts[c.id] then mark = mark .. " |TInterface\\COMMON\\Indicator-Red:10|t" end
        local st = states[c.id]
        if st and (st.low or 0) > 0 then mark = mark .. " |TInterface\\TargetingFrame\\UI-RaidTargetingIcon_8:10|t" end
        row.sym:SetText(c.id .. ((st and (st.ver or 1) > 1) and (" V" .. st.ver) or "") .. mark)
    end

    local c = BY_ID[selected]
    local price = Price(selected)
    ui.coinName:SetText(E.DisplayName(c, states[selected]) .. " |cff888888(" .. c.id .. ")|r")
    ui.coinPrice:SetText(FormatPrice(price) .. " KR")
    local ch24 = LongChange(selected, 1440)
    ui.coinChange:SetText("1 h: " .. FormatPct(Change(selected, 60)) .. "    24 h: " .. (ch24 and FormatPct(ch24) or "–")
        .. "    Boizens effekt: " .. FormatPct(Multiplier(selected, GetServerTime()) - 1))
    DrawChart()

    local h = W.holdings[selected]
    if h and h.amount > 0 then
        local value = h.amount * price
        local pl = h.cost > 0 and (value - h.cost) / h.cost or 0
        ui.holding:SetText(string.format("Du äger: %s %s  (värt %s, %s)",
            FormatAmount(h.amount), selected, FormatKR(value), FormatPct(pl)))
    else
        ui.holding:SetText("Du äger inga " .. selected .. ".")
    end

    local sh = W.shorts[selected]
    if sh then
        local equity = ShortEquity(sh, price)
        local pl = (equity - sh.margin) / sh.margin
        ui.short:SetText(string.format("Short: %s %s från %s  (%s)  Likvideras vid %s  |cff888888Ränta %s|r",
            FormatAmount(sh.amount), selected, FormatPrice(sh.entry), FormatPct(pl), FormatPrice(LiqPrice(sh)),
            FormatRate(ShortRate(selected))))
    else
        ui.short:SetText("|cff888888Ingen short i " .. selected .. ". Short-ränta: " .. FormatRate(ShortRate(selected)) .. "|r")
    end

    local pv, sv = PortfolioValue(), ShortsValue()
    local total = W.cash + pv + sv
    ui.cash:SetText("Kassa: |cffffffff" .. FormatKR(W.cash) .. "|r   Krypto: |cffffffff" .. FormatKR(pv)
        .. "|r   Shorts: |cffffffff" .. FormatKR(sv) .. "|r")
    ui.total:SetText("Totalt: |cffffffff" .. FormatKR(total) .. "|r  " .. FormatPct((total - W.start) / W.start) .. " sedan start")

    RefreshSocial()

    for i, fs in ipairs(newsLines) do
        local n = DB.news[i]
        if n then
            local color = n.kind == "pump" and "|cff33ff33" or (n.kind == "rumor" and "|cffcc88ff" or "|cffff6644")
            fs:SetText("|cff888888" .. date("%H:%M", n.t * TICK) .. "|r " .. color .. n.text .. "|r")
        else
            fs:SetText(i == 1 and "|cff888888Inga nyheter än.|r" or "")
        end
    end
end
RefreshUI = function()
    DoRefreshUI()
    RunHooks("OnRefresh")
end

local function MakeButton(parent, text, w, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(w, 22)
    b:SetText(text)
    b:SetScript("OnClick", onClick)
    return b
end

local function CreateUI()
    local ok, f = pcall(CreateFrame, "Frame", ns.NAME .. "Frame", UIParent, "BasicFrameTemplateWithInset")
    if not ok or not f then
        f = CreateFrame("Frame", ns.NAME .. "Frame", UIParent, "BackdropTemplate")
        f:SetBackdrop({
            bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            tile = true, tileSize = 32, edgeSize = 32,
            insets = { left = 8, right = 8, top = 8, bottom = 8 },
        })
        local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", -4, -4)
    end
    ui = f
    f:SetSize(640, 440)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relPoint, x, y = self:GetPoint()
        DB.pos = { point, relPoint, x, y }
    end)
    if DB.pos then f:SetPoint(DB.pos[1], UIParent, DB.pos[2], DB.pos[3], DB.pos[4]) else f:SetPoint("CENTER") end
    tinsert(UISpecialFrames, ns.NAME .. "Frame")

    local title = f.TitleText
    if not title then
        title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        title:SetPoint("TOP", 0, -6)
    end
    title:SetText(ns.TITLE)

    -- Vänster: mynten
    for i, c in ipairs(COINS) do CreateCoinRow(i, c) end

    local newsHeader = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    newsHeader:SetPoint("TOPLEFT", 16, -256)
    newsHeader:SetText("Nyheter")
    local rumorBtn = MakeButton(f, "Rykte", 62, function() Action("BuyRumor") end)
    rumorBtn:SetHeight(18)
    rumorBtn:SetPoint("TOPLEFT", 14, -274)
    local fudBtn = MakeButton(f, "Sprid FUD", 70, function() Action("FUD") end)
    fudBtn:SetHeight(18)
    fudBtn:SetPoint("LEFT", rumorBtn, "RIGHT", 2, 0)
    fudBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Sprid FUD om valt mynt")
        GameTooltip:AddLine("Ett falskt rykte hamnar i allas nyhetslista och kursen faller. "
            .. "Men 25 % risk att du blir avslöjad efter en stund: då står ditt namn i flödet och "
            .. "kursen studsar upp igen.", 1, 1, 1, true)
        GameTooltip:AddLine("Pris: 6 % av vad de andra har i myntet (minst 1 000 KR), dubblas för varje "
            .. "gång du gör det under säsongen. Shortar du myntet riskerar du utredning för insiderhandel.", 1, 0.82, 0, true)
        GameTooltip:Show()
    end)
    fudBtn:SetScript("OnLeave", GameTooltip_Hide)
    local defiasBtn = MakeButton(f, "Hyr Defias", 66, function() Action("Defias") end)
    defiasBtn:SetHeight(18)
    defiasBtn:SetPoint("LEFT", fudBtn, "RIGHT", 2, 0)
    defiasBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Hyr Defias mot valt mynt")
        GameTooltip:AddLine("Ett anonymt sabotage som slår till om 5-15 minuter och får kursen att "
            .. "rasa. Men 25 % risk att Defias tar pengarna och försvinner.", 1, 1, 1, true)
        GameTooltip:AddLine("Pris: 12 % av vad de andra har i myntet (minst 2 500 KR), dubblas för varje "
            .. "gång du gör det under säsongen. Shortar du myntet riskerar du utredning för insiderhandel.", 1, 0.82, 0, true)
        GameTooltip:Show()
    end)
    defiasBtn:SetScript("OnLeave", GameTooltip_Hide)
    rumorBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:AddLine("Insiderinfo")
        GameTooltip:AddLine("En skum goblin i Booty Bay säljer rykten om vad som händer på marknaden "
            .. "den närmaste timmen. För det mesta stämmer de...", 1, 1, 1, true)
        GameTooltip:Show()
    end)
    rumorBtn:SetScript("OnLeave", GameTooltip_Hide)
    for i = 1, 3 do
        local fs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fs:SetPoint("TOPLEFT", 16, -298 - (i - 1) * 34)
        fs:SetWidth(198)
        fs:SetHeight(32)
        fs:SetJustifyH("LEFT")
        fs:SetJustifyV("TOP")
        fs:SetWordWrap(true)
        newsLines[i] = fs
    end

    -- Höger: valt mynt
    f.coinName = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    f.coinName:SetPoint("TOPLEFT", 226, -32)
    f.coinPrice = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    f.coinPrice:SetPoint("TOPRIGHT", -16, -32)
    f.coinChange = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.coinChange:SetPoint("TOPLEFT", 226, -54)

    chart = CreateFrame("Frame", nil, f)
    chart:SetSize(CHART_W, CHART_H)
    chart:SetPoint("TOPLEFT", 226, -72)
    local cbg = chart:CreateTexture(nil, "BACKGROUND")
    cbg:SetAllPoints()
    cbg:SetColorTexture(0, 0, 0, 0.5)
    chart.maxText = chart:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    chart.maxText:SetPoint("TOPLEFT", 4, -3)
    chart.minText = chart:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    chart.minText:SetPoint("BOTTOMLEFT", 4, 3)
    chart.span = chart:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    chart.span:SetPoint("BOTTOMRIGHT", -4, 3)

    -- Knappar för tidsperiod
    chart.rangeButtons = {}
    local prevBtn
    for i = #RANGES, 1, -1 do
        local r = RANGES[i]
        local b = MakeButton(chart, r.label, 38, function()
            DB.chartRange = r.key
            RefreshUI()
        end)
        b:SetHeight(16)
        if prevBtn then b:SetPoint("RIGHT", prevBtn, "LEFT", -2, 0) else b:SetPoint("TOPRIGHT", -4, -3) end
        chart.rangeButtons[r.key] = b
        prevBtn = b
    end

    -- Tooltip med exakt kurs där musen pekar
    chart.hoverLine = chart:CreateTexture(nil, "OVERLAY")
    chart.hoverLine:SetWidth(1)
    chart.hoverLine:SetColorTexture(1, 1, 1, 0.35)
    chart.hoverLine:Hide()
    chart.hoverDot = chart:CreateTexture(nil, "OVERLAY")
    chart.hoverDot:SetSize(6, 6)
    chart.hoverDot:Hide()
    chart:EnableMouse(true)
    chart:SetScript("OnEnter", function(self) self:SetScript("OnUpdate", ChartHover) end)
    chart:SetScript("OnLeave", function(self)
        self:SetScript("OnUpdate", nil)
        self.hoverLine:Hide()
        self.hoverDot:Hide()
        GameTooltip:Hide()
    end)

    f.holding = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.holding:SetPoint("TOPLEFT", 226, -250)
    f.short = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.short:SetPoint("TOPLEFT", 226, -267)

    -- Handel
    local input = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
    input:SetSize(110, 20)
    input:SetPoint("TOPLEFT", 232, -290)
    input:SetAutoFocus(false)
    input:SetNumeric(false)
    input:SetMaxLetters(12)
    input:SetScript("OnEnterPressed", input.ClearFocus)
    input:SetScript("OnEscapePressed", input.ClearFocus)
    local unit = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    unit:SetPoint("LEFT", input, "RIGHT", 4, 0)
    unit:SetText("KR")

    local function Amount()
        local v = tonumber(((input:GetText() or ""):gsub(",", "."):gsub("%s", "")))
        input:ClearFocus()
        return v
    end

    local buy = MakeButton(f, "Köp", 70, function()
        local v = Amount()
        if v then Buy(selected, v) else Print("Skriv hur många KR du vill handla för.") end
    end)
    buy:SetPoint("LEFT", input, "RIGHT", 26, 0)
    local sell = MakeButton(f, "Sälj", 70, function()
        local v = Amount()
        if v then Sell(selected, v) else Print("Skriv hur många KR du vill sälja för.") end
    end)
    sell:SetPoint("LEFT", buy, "RIGHT", 4, 0)
    local sellAll = MakeButton(f, "Sälj allt", 80, function() Sell(selected, nil) end)
    sellAll:SetPoint("LEFT", sell, "RIGHT", 4, 0)

    local function Tip(btn, title, text)
        btn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:AddLine(title)
            GameTooltip:AddLine(text, 1, 1, 1, true)
            GameTooltip:Show()
        end)
        btn:SetScript("OnLeave", GameTooltip_Hide)
    end

    local shortBtn = MakeButton(f, "Shorta", 70, function()
        local v = Amount()
        if v then OpenShort(selected, v) else Print("Skriv hur många KR du vill sätta in i shorten.") end
    end)
    shortBtn:SetPoint("TOPLEFT", 226, -316)
    Tip(shortBtn, "Shorta", "Satsa på att kursen faller. Beloppet i rutan blir din insats. "
        .. "Faller kursen tjänar du, stiger den förlorar du. Öppningsavgift 2 %, och en ränta per timme "
        .. "som beror på hur riskabelt myntet är (lugna mynt 0,05 %, memecoins upp till 0,5 %). "
        .. "Positionen likvideras om du förlorat 90 % av insatsen.")
    local closeShort = MakeButton(f, "Stäng short", 90, function() CloseShort(selected) end)
    closeShort:SetPoint("LEFT", shortBtn, "RIGHT", 4, 0)

    local prev = closeShort
    for _, pct in ipairs({ 10, 25, 50, 100 }) do
        local b = MakeButton(f, pct == 100 and "Max" or (pct .. "%"), 52, function()
            input:SetText(string.format("%.0f", W.cash * pct / 100))
        end)
        b:SetPoint("LEFT", prev, "RIGHT", 4, 0)
        Tip(b, pct == 100 and "Max" or (pct .. " %"), "Fyller i " .. pct .. " % av din kassa.")
        prev = b
    end
    local fee = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    fee:SetPoint("TOPLEFT", 226, -398)
    fee:SetText("Avgift 0,5 % per affär  ·  Short: 2 % öppning + ränta per mynt  ·  Likvidering vid 90 % förlust")

    -- Plånboken
    f.cash = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    f.cash:SetPoint("TOPLEFT", 226, -348)
    f.total = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    f.total:SetPoint("TOPLEFT", 226, -368)
    f.status = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.status:SetPoint("BOTTOMRIGHT", -16, 14)

    local socialBtn = MakeButton(f, "Topplista >>", 100, function() ToggleSocial() end)
    socialBtn:SetHeight(18)
    socialBtn:SetPoint("TOPRIGHT", -30, -3)
    local ordersBtn = MakeButton(f, "Ordrar", 70, function() Action("ToggleOrders") end)
    ordersBtn:SetHeight(18)
    local portfolioBtn = MakeButton(f, "Portfölj", 70, function() Action("TogglePortfolio") end)
    portfolioBtn:SetHeight(18)
    portfolioBtn:SetPoint("TOPLEFT", 8, -3)
    ordersBtn:SetPoint("LEFT", portfolioBtn, "RIGHT", 4, 0)
    local betsBtn = MakeButton(f, "Vadslagning", 96, function() Action("ToggleBets") end)
    betsBtn:SetHeight(18)
    betsBtn:SetPoint("LEFT", ordersBtn, "RIGHT", 4, 0)
    local settingsBtn = MakeButton(f, "Inställningar", 96, function() Action("ToggleSettings") end)
    settingsBtn:SetHeight(18)
    settingsBtn:SetPoint("RIGHT", socialBtn, "LEFT", -4, 0)

    f:SetScript("OnShow", function()
        DoRefreshUI()
        if DB.showSocial then ToggleSocial(true) end
    end)
    f:Hide()
end

local function ToggleUI()
    if not ui then CreateUI() end
    ui:SetShown(not ui:IsShown())
end

-- Globalt namn måste matcha AddonCompartmentFunc i .toc-filen
_G[ns.NAME .. "_OnAddonCompartmentClick"] = function()
    ToggleUI()
end

---------------------------------------------------------------------
-- Minimapknapp
---------------------------------------------------------------------
local minimapButton

local function UpdateMinimapPosition()
    local angle = math.rad(DB.minimap.angle or 200)
    local radius = (Minimap:GetWidth() / 2) + 10
    minimapButton:ClearAllPoints()
    minimapButton:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function MinimapTooltip(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine(ns.TITLE)
    if syncing then
        GameTooltip:AddLine("Synkar marknaden...", 1, 1, 1)
    else
        for _, c in ipairs(COINS) do
            local ch = Change(c.id, 60)
            local r, g = ch >= 0 and 0.3 or 1, ch >= 0 and 1 or 0.3
            GameTooltip:AddDoubleLine(c.id .. "  " .. FormatPrice(Price(c.id)),
                string.format("%+.1f %%", ch * 100), 1, 1, 1, r, g, 0.3)
        end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Totalt: " .. FormatKR(W.cash + PortfolioValue() + ShortsValue()), 1, 0.82, 0)
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("|cffffff00Klick:|r öppna börsen   |cffffff00Dra:|r flytta", 1, 1, 1)
    GameTooltip:Show()
end

local function CreateMinimapButton()
    local b = CreateFrame("Button", ns.NAME .. "MinimapButton", Minimap)
    minimapButton = b
    b:SetSize(31, 31)
    b:SetFrameStrata("MEDIUM")
    b:SetFrameLevel(8)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:RegisterForDrag("LeftButton")
    b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

    local overlay = b:CreateTexture(nil, "OVERLAY")
    overlay:SetSize(53, 53)
    overlay:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    overlay:SetPoint("TOPLEFT")
    local bg = b:CreateTexture(nil, "BACKGROUND")
    bg:SetSize(20, 20)
    bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
    bg:SetPoint("TOPLEFT", 7, -5)
    local icon = b:CreateTexture(nil, "ARTWORK")
    icon:SetSize(17, 17)
    icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_01")
    icon:SetTexCoord(0.05, 0.95, 0.05, 0.95)
    icon:SetPoint("TOPLEFT", 7, -6)

    b:SetScript("OnClick", ToggleUI)
    b:SetScript("OnEnter", MinimapTooltip)
    b:SetScript("OnLeave", GameTooltip_Hide)
    b:SetScript("OnDragStart", function(self)
        GameTooltip:Hide()
        self:SetScript("OnUpdate", function()
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            DB.minimap.angle = math.deg(math.atan2(cy / scale - my, cx / scale - mx))
            UpdateMinimapPosition()
        end)
    end)
    b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)

    UpdateMinimapPosition()
    b:SetShown(not DB.minimap.hide)
end


---------------------------------------------------------------------
-- Multiplayer: topplista och affärsflöde
--
-- Addonen skickar korta addon-meddelanden till de andra som har samma
-- marknadsnyckel. Den försöker flera vägar samtidigt:
--   * en dold egen chattkanal (om spelet tillåter det)
--   * guild och grupp/raid
--   * viskningar till vänner (lärs in automatiskt när ni hört varandra)
---------------------------------------------------------------------
local PREFIX = ns.NAME -- dev-versionen pratar på egen prefix och stör inte gänget
local PROTO = "1"
local SEP = "~"
local MAX_FEED = 40
local ONLINE_SECONDS = 180
local ADDON_VERSION = (C_AddOns and C_AddOns.GetAddOnMetadata and C_AddOns.GetAddOnMetadata(ADDON, "Version"))
    or (GetAddOnMetadata and GetAddOnMetadata(ADDON, "Version")) or "?"

local myGuid, myName, keyTag, channelName
local seqCounter = 0
local seen = {}
local lastWhisper = 0
local social
local boardRows, feedLines = {}, {}

local ICON_ONLINE = "|TInterface\\COMMON\\Indicator-Green:12|t"
local ICON_OFFLINE = "|TInterface\\COMMON\\Indicator-Gray:12|t"
local ICON_STAR = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_1:12|t"
local ICON_SKULL = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_8:12|t"

local function Hex32(h)
    return string.format("%04x%04x", math.floor(h / 65536), h % 65536)
end

local function MyName()
    local n, second = UnitName("player")
    if second and second ~= "" and second ~= GetRealmName() then n = n .. " " .. second end
    return n
end

local function Clean(v)
    return (tostring(v or ""):gsub(SEP, "-"):gsub("|", "/"))
end

local function SendRaw(msg, chatType, target)
    if not (C_ChatInfo and C_ChatInfo.SendAddonMessage) then return end
    if chatType == "WHISPER" then lastWhisper = GetTime() end
    pcall(C_ChatInfo.SendAddonMessage, PREFIX, msg, chatType, target)
end

-- Skicka till alla vägar. allFriends = viska även till vänner som inte hörts av nyligen.
local function Broadcast(msg, allFriends)
    if channelName then
        local idx = GetChannelName(channelName)
        if idx and idx > 0 then SendRaw(msg, "CHANNEL", idx) end
    end
    if IsInGuild() then SendRaw(msg, "GUILD") end
    if IsInRaid() then SendRaw(msg, "RAID") elseif IsInGroup() then SendRaw(msg, "PARTY") end
    local now = time()
    for target, fr in pairs(DB.friends) do
        if allFriends or (fr.lastSeen and now - fr.lastSeen < ONLINE_SECONDS) then
            SendRaw(msg, "WHISPER", target)
        end
    end
end

local function TotalValue()
    return W.cash + PortfolioValue() + ShortsValue()
end

-- Mina positioner i KR: innehav positivt, shorts negativt (värdet av shorten)
local function MyHoldings()
    local h = {}
    for id, x in pairs(W.holdings) do
        if BY_ID[id] and x.amount > 0 then h[id] = math.floor(x.amount * Price(id) + 0.5) end
    end
    for id, sh in pairs(W.shorts) do
        if BY_ID[id] then h[id] = (h[id] or 0) - math.floor(math.max(ShortEquity(sh, Price(id)), 0) + 0.5) end
    end
    return h
end

local function EncodeHoldings(h)
    local list = {}
    for id, v in pairs(h) do if v ~= 0 then list[#list + 1] = { id = id, v = v } end end
    table.sort(list, function(a, b) return math.abs(a.v) > math.abs(b.v) end)
    local parts, len = {}, 0
    for _, e in ipairs(list) do
        local s = e.id .. ":" .. e.v
        if len + #s + 1 > 110 then break end
        parts[#parts + 1] = s
        len = len + #s + 1
    end
    return table.concat(parts, ",")
end

local function DecodeHoldings(str)
    local h = {}
    for id, v in (str or ""):gmatch("(%w+):(%-?%d+)") do h[id] = tonumber(v) end
    return h
end

local function UpdateMyBoard()
    if syncing or not myGuid then return end
    DB.board[myGuid] = {
        name = myName, total = TotalValue(), start = W.start, trades = W.trades,
        version = ADDON_VERSION, updated = time(), season = E.Season(GetServerTime()),
        holdings = MyHoldings(),
    }
end

local function StatusMsg()
    UpdateMyBoard()
    return table.concat({ "S", PROTO, keyTag, myGuid, Clean(myName),
        math.floor(TotalValue()), math.floor(W.start), W.trades, Clean(ADDON_VERSION),
        E.Season(GetServerTime()), EncodeHoldings(MyHoldings()) }, SEP)
end

local function HelloMsg()
    return table.concat({ "H", PROTO, keyTag, myGuid, Clean(myName), Clean(ADDON_VERSION) }, SEP)
end

local function SendStatus()
    if syncing or not keyTag then return end
    Broadcast(StatusMsg())
end

---------------------------------------------------------------------
-- Affärsflödet
---------------------------------------------------------------------
local function FeedText(e)
    local who = e.mine and ("|cffffd100" .. e.name .. "|r") or ("|cffffffff" .. e.name .. "|r")
    local custom = RunHooks("FeedText", e, who)
    if custom then return custom end
    local result = ""
    if e.pl then
        local pct = e.pct and string.format(" (%+.0f %%)", e.pct * 100) or ""
        result = (e.pl >= 0 and "|cff33ff33+" or "|cffff4444") .. FormatKR(e.pl) .. pct .. "|r"
    end
    local icon = ""
    if e.kind == "LIQ" or (e.pct and e.pct <= -0.5) then icon = ICON_SKULL .. " "
    elseif e.pct and e.pct >= 0.5 then icon = ICON_STAR .. " " end

    local text
    if e.kind == "GATHER" then
        local actKey, eff = (e.coin or ""):match("^([^:]+):?(.*)$")
        local act = ACTIVITIES[actKey or ""]
        if not act then return who .. " samlade något" end
        local parts = {}
        for id, pm in (eff or ""):gmatch("(%w+)=(%-?%d+)") do
            parts[#parts + 1] = id .. " " .. FormatPct(tonumber(pm) / 1000)
        end
        local tail = #parts > 0 and (": " .. table.concat(parts, ", ")) or ""
        return who .. " " .. act.verb:format(e.kr) .. tail
    elseif e.kind == "BUY" then text = string.format("%s köpte %s för %s", who, e.coin, FormatKR(e.kr))
    elseif e.kind == "SHORT" then text = string.format("%s shortade %s för %s", who, e.coin, FormatKR(e.kr))
    elseif e.kind == "SELL" then text = string.format("%s sålde %s: %s", who, e.coin, result)
    elseif e.kind == "COVER" then text = string.format("%s stängde short i %s: %s", who, e.coin, result)
    elseif e.kind == "LIQ" then text = string.format("%s blev |cffff4444LIKVIDERAD|r i %s: %s", who, e.coin, result)
    else text = who .. " gjorde något oväntat" end
    return icon .. text
end

local CORE_KINDS = { BUY = true, SELL = true, SHORT = true, COVER = true, LIQ = true, GATHER = true }
local QUIET_KINDS = { DUNGEON = true, GOLD = true } -- syns i flödet men inte i chatten
local function IsNotable(e)
    if QUIET_KINDS[e.kind] then return false end
    if not CORE_KINDS[e.kind] then return true end
    if e.kind == "GATHER" then return e.kr >= 10 end
    return e.kind == "LIQ" or (e.pct and math.abs(e.pct) >= 0.2) or (e.pl and math.abs(e.pl) >= 1000)
end

local function AddFeed(e, remote)
    table.insert(DB.feed, 1, e)
    while #DB.feed > MAX_FEED do table.remove(DB.feed) end
    if remote and DB.feedInChat and (IsNotable(e) or e.kind == "BUY" or e.kind == "SHORT") then
        Print(FeedText(e))
    end
    RefreshSocial()
end

RecordTrade = function(kind, coin, kr, pl, pct, when)
    if not myGuid then return end
    seqCounter = seqCounter + 1
    local id = time() .. "." .. seqCounter
    local e = { t = when or time(), name = myName, kind = kind, coin = coin,
        kr = math.floor(kr + 0.5), pl = pl and math.floor(pl + 0.5) or nil, pct = pct, mine = true }
    AddFeed(e, false)
    Broadcast(table.concat({ "T", PROTO, keyTag, myGuid, Clean(myName), id, kind, coin,
        e.kr, e.pl or "", pct and math.floor(pct * 1000 + 0.5) or "", e.t }, SEP))
    C_Timer.After(2, SendStatus)
end

---------------------------------------------------------------------
-- Skicka påverkan (i portioner, så att servern inte stryper oss)
---------------------------------------------------------------------
local pendingImpacts = {}
local sendQueue = {}
local SendAllImpacts

-- "nyckel,mynt,ppm,tid,,källa,antal,flöde i mynt" (femte fältet används inte längre)
local function ImpactEntry(key, id, d, t, coins, src, units)
    local s = key .. "," .. id .. "," .. math.floor(d * 1e6 + 0.5) .. "," .. t
    if coins or src then
        s = s .. ",," .. (src or "") .. "," .. (units or "") .. "," .. (coins and string.format("%.6g", coins) or "")
    end
    return s
end

-- Packa ihop poster i meddelanden på högst ~240 tecken
local function PackImpacts(entries)
    local header = table.concat({ "A", PROTO, keyTag, myGuid, Clean(myName) }, SEP) .. SEP
    local msgs, cur = {}, {}
    local len = #header
    for _, e in ipairs(entries) do
        if len + #e + 1 > 240 and #cur > 0 then
            msgs[#msgs + 1] = header .. table.concat(cur, ";")
            cur, len = {}, #header
        end
        cur[#cur + 1] = e
        len = len + #e + 1
    end
    if #cur > 0 then msgs[#msgs + 1] = header .. table.concat(cur, ";") end
    return msgs
end

-- Kom ihåg vilka påverkningar som ska skickas; de byggs ihop vid nästa utskick
QueueImpact = function(key, id)
    pendingImpacts[id .. "|" .. key] = { id = id, key = key }
end

local function FlushImpacts()
    if not next(pendingImpacts) or not keyTag then return end
    local entries = {}
    for _, p in pairs(pendingImpacts) do
        local e = DB.impacts[p.id] and DB.impacts[p.id][p.key]
        if e then entries[#entries + 1] = ImpactEntry(p.key, p.id, e.d, e.t, e.fc, e.s, e.g) end
    end
    wipe(pendingImpacts)
    for _, msg in ipairs(PackImpacts(entries)) do
        sendQueue[#sendQueue + 1] = { msg = msg }
    end
end

SendAllImpacts = function(target)
    local entries, now = {}, GetServerTime()
    for id, list in pairs(DB.impacts) do
        for key, e in pairs(list) do
            if now - e.t < IMPACT_WINDOW then entries[#entries + 1] = ImpactEntry(key, id, e.d, e.t, e.fc, e.s, e.g) end
        end
    end
    for _, msg in ipairs(PackImpacts(entries)) do
        sendQueue[#sendQueue + 1] = { msg = msg, target = target }
    end
end

local function ProcessSendQueue()
    local item = table.remove(sendQueue, 1)
    if not item then return end
    if item.target then SendRaw(item.msg, "WHISPER", item.target) else Broadcast(item.msg) end
end

---------------------------------------------------------------------
-- Insamling: mining, örter, skinning och fiske
---------------------------------------------------------------------
local lootPatterns = {}
local fishingUntil = 0
local gatherCounts = {}
local gatherApplied = {} -- act -> { coin -> effekt } sedan förra flödesraden

local function BuildLootPatterns()
    for _, g in ipairs({ "LOOT_ITEM_SELF_MULTIPLE", "LOOT_ITEM_PUSHED_SELF_MULTIPLE", "LOOT_ITEM_SELF", "LOOT_ITEM_PUSHED_SELF" }) do
        local str = _G[g]
        if type(str) == "string" then
            local pat = str:gsub("[%(%)%.%+%-%*%?%[%]%^%$]", "%%%0"):gsub("%%s", "(.+)"):gsub("%%d", "(%%d+)")
            lootPatterns[#lootPatterns + 1] = "^" .. pat .. "$"
        end
    end
end

local function ItemClass(itemID)
    local getInfo = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    if not getInfo then return end
    local _, _, _, _, _, classID, subClassID = getInfo(itemID)
    return classID, subClassID
end

local function Gathered(act, qty)
    local a = ACTIVITIES[act]
    local applied = GatherImpact(act, qty)
    gatherApplied[act] = gatherApplied[act] or {}
    for id, d in pairs(applied) do gatherApplied[act][id] = (gatherApplied[act][id] or 0) + d end
    -- Belöning: lite av myntet som hör till yrket
    local h = Holding(a.reward)
    h.amount = h.amount + GATHER_REWARD_KR * qty / Price(a.reward)
    gatherCounts[act] = (gatherCounts[act] or 0) + qty
    RefreshUI()
end

local function OnLoot(msg)
    if syncing or type(msg) ~= "string" or (issecretvalue and issecretvalue(msg)) then return end
    for _, pat in ipairs(lootPatterns) do
        local link, qty = msg:match(pat)
        if link then
            local itemID = tonumber(link:match("item:(%d+)"))
            if not itemID then return end
            qty = tonumber(qty) or 1
            local act
            if GetTime() < fishingUntil then
                act = "fishing"
            else
                local classID, sub = ItemClass(itemID)
                if classID == 7 then -- Trade Goods
                    if sub == 7 then act = "mining"         -- Metal & Stone
                    elseif sub == 9 then act = "herb"       -- Herb
                    elseif sub == 6 then act = "skinning"   -- Leather
                    end
                end
            end
            if act then
                Gathered(act, qty)
                RunHooks("OnGather", act, itemID, qty)
            end
            return
        end
    end
end

-- Lägg ut insamlingen i flödet ungefär varannan minut
local function FlushGatherFeed()
    for act, n in pairs(gatherCounts) do
        if n > 0 then
            -- Skicka med den faktiska effekten: "mining:GBC=52,WAX=-31" (promille)
            local parts = {}
            for id, d in pairs(gatherApplied[act] or {}) do
                parts[#parts + 1] = id .. "=" .. math.floor(d * 1000 + (d >= 0 and 0.5 or -0.5))
            end
            table.sort(parts)
            RecordTrade("GATHER", act .. ":" .. table.concat(parts, ","), n)
        end
    end
    wipe(gatherCounts)
    wipe(gatherApplied)
end

---------------------------------------------------------------------
-- Ta emot meddelanden
---------------------------------------------------------------------
local lastHelloReply = {}

local recentMsgs = {}
local function OnAddonMessage(prefix, text, chatType, sender)
    if prefix ~= PREFIX or not keyTag then return end
    -- Samma meddelande kan komma via flera vägar (guild, grupp, kanal, viskning)
    local now = GetTime()
    if recentMsgs[text] and now - recentMsgs[text] < 120 then return end
    recentMsgs[text] = now
    if math.random(50) == 1 then
        for k, t in pairs(recentMsgs) do if now - t > 120 then recentMsgs[k] = nil end end
    end
    local f = { strsplit(SEP, text) }
    if f[2] ~= PROTO then
        RunHooks("OnForeign", f, sender, "proto")
        return
    end
    if f[3] ~= keyTag then
        RunHooks("OnForeign", f, sender, "key") -- annan nyckel eller motorversion
        return
    end
    local guid, name = f[4], f[5]
    if not guid or guid == myGuid then return end

    -- Lär oss avsändaren, så att vi kan viska till hen i framtiden
    if sender and sender ~= "" then
        local fr = DB.friends[sender] or {}
        fr.lastSeen, fr.guid, fr.name = time(), guid, name
        DB.friends[sender] = fr
    end

    local kind = f[1]
    if kind == "S" then
        DB.board[guid] = {
            name = name, total = tonumber(f[6]) or 0, start = tonumber(f[7]) or START_CASH,
            trades = tonumber(f[8]) or 0, version = f[9], updated = time(), season = tonumber(f[10]),
            holdings = DecodeHoldings(f[11]),
        }
    elseif kind == "T" then
        local id = guid .. ":" .. (f[6] or "")
        if seen[id] then return end
        seen[id] = true
        AddFeed({
            t = tonumber(f[12]) or time(), name = name, kind = f[7], coin = f[8],
            kr = tonumber(f[9]) or 0, pl = tonumber(f[10]),
            pct = (f[11] and f[11] ~= "") and tonumber(f[11]) / 1000 or nil,
        }, true)
    elseif kind == "A" then
        -- Påverkan på kurserna: "nyckel,mynt,ppm,tid;nyckel,mynt,ppm,tid;..."
        local changed = false
        for entry in (f[6] or ""):gmatch("[^;]+") do
            local key, id, ppm, t, _, src, units, coins = strsplit(",", entry)
            ppm, t, units = tonumber(ppm), tonumber(t), tonumber(units)
            local flow = tonumber(coins)
            if src == "" then src = nil end
            if key and id and ppm and t and GetServerTime() - t < IMPACT_WINDOW then
                if AddImpact(key, id, ppm / 1e6, t, flow, src, units) then changed = true end
            end
        end
        if changed then RefreshUI() end
    elseif kind == "H" then
        -- Någon loggade in: svara med vår status (högst var 10:e sekund per spelare)
        if not syncing and (not lastHelloReply[guid] or GetTime() - lastHelloReply[guid] > 10) then
            lastHelloReply[guid] = GetTime()
            if sender and sender ~= "" then
                SendRaw(StatusMsg(), "WHISPER", sender)
                SendAllImpacts(sender) -- så att den som loggade in får gängets påverkan
            end
            if chatType ~= "WHISPER" then SendStatus() end
            RunHooks("OnHello", sender, guid, name)
        end
    end
    RunHooks("OnMessage", kind, f, sender, guid, name)
    RefreshSocial()
end

-- Dölj "Spelaren finns inte"-meddelanden när vi viskar till vänner som är offline
local notFoundPattern
if ERR_CHAT_PLAYER_NOT_FOUND_S then
    notFoundPattern = "^" .. ERR_CHAT_PLAYER_NOT_FOUND_S:gsub("[%(%)%.%+%-%*%?%[%]%^%$]", "%%%0"):gsub("%%s", "(.+)") .. "$"
end
local function SystemFilter(_, _, msg, ...)
    if notFoundPattern and GetTime() - lastWhisper < 5 then
        local who = msg:match(notFoundPattern)
        if who and DB.friends[who] then return true end
    end
    return false, msg, ...
end

local function JoinMarketChannel()
    channelName = "GBorsen" .. keyTag:sub(1, 8)
    local join = JoinTemporaryChannel or JoinChannelByName
    if join then pcall(join, channelName) end
    -- Visa inte kanalen i chattfönstren
    C_Timer.After(2, function()
        if not ChatFrame_RemoveChannel then return end
        for i = 1, (NUM_CHAT_WINDOWS or 10) do
            local cf = _G["ChatFrame" .. i]
            if cf then pcall(ChatFrame_RemoveChannel, cf, channelName) end
        end
    end)
end

local function StartSocial()
    myGuid = UnitGUID("player")
    myName = MyName()
    keyTag = Hex32(E.KEYHASH) .. E.ENGINE_VERSION
    if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
        C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
    end
    local addFilter = ChatFrame_AddMessageEventFilter
        or (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter)
    if addFilter then pcall(addFilter, "CHAT_MSG_SYSTEM", SystemFilter) end

    C_Timer.After(8, function()
        JoinMarketChannel()
        C_Timer.After(3, function() Broadcast(HelloMsg(), true) end)
    end)
    BuildLootPatterns()
    C_Timer.NewTicker(0.4, ProcessSendQueue)   -- ett meddelande i taget
    C_Timer.NewTicker(10, FlushImpacts)        -- påverkan skickas var 10:e sekund
    C_Timer.NewTicker(120, FlushGatherFeed)    -- insamling i flödet varannan minut
    C_Timer.NewTicker(300, PruneImpacts)
    -- Status varje minut, och "hej" till vänner som inte hörts av var 5:e minut
    C_Timer.NewTicker(60, SendStatus)
    C_Timer.NewTicker(300, function()
        local now, msg = time(), HelloMsg()
        for target, fr in pairs(DB.friends) do
            if not fr.lastSeen or now - fr.lastSeen >= ONLINE_SECONDS then SendRaw(msg, "WHISPER", target) end
        end
    end)
end

local function AddFriend(name)
    if not name or name == "" then
        if UnitExists("target") and UnitIsPlayer("target") and not UnitIsUnit("target", "player") then
            name = GetUnitName and GetUnitName("target", true) or UnitName("target")
        end
    end
    if not name or name == "" then
        Print("Ta en spelare som target eller skriv /borsen vän Namn.")
        return
    end
    DB.friends[name] = DB.friends[name] or {}
    Print(name .. " är tillagd som vän. Addonen säger hej och visar hen i topplistan när hen svarar.")
    SendRaw(HelloMsg(), "WHISPER", name)
end

---------------------------------------------------------------------
-- Panelen
---------------------------------------------------------------------
local function CreateSocial()
    local ok, f = pcall(CreateFrame, "Frame", ns.NAME .. "Social", ui, "BasicFrameTemplateWithInset")
    if not ok or not f then
        f = CreateFrame("Frame", ns.NAME .. "Social", ui, "BackdropTemplate")
        f:SetBackdrop({
            bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
            edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
            tile = true, tileSize = 32, edgeSize = 32,
            insets = { left = 8, right = 8, top = 8, bottom = 8 },
        })
    end
    social = f
    f:SetSize(300, 440)
    f:SetPoint("TOPLEFT", ui, "TOPRIGHT", -2, 0)
    if f.CloseButton then
        f.CloseButton:SetScript("OnClick", function() ToggleSocial(false) end)
    end
    local title = f.TitleText
    if not title then
        title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        title:SetPoint("TOP", 0, -6)
    end
    title:SetText("Boizen")

    local h1 = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    h1:SetPoint("TOPLEFT", 14, -30)
    h1:SetText("Topplista")
    for i = 1, 6 do
        local y = -50 - (i - 1) * 29
        local row = {}
        row.rank = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        row.rank:SetPoint("TOPLEFT", 14, y)
        row.name = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        row.name:SetPoint("TOPLEFT", 34, y)
        row.name:SetWidth(130)
        row.name:SetJustifyH("LEFT")
        row.name:SetWordWrap(false)
        row.total = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        row.total:SetPoint("TOPRIGHT", -70, y)
        row.pct = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.pct:SetPoint("TOPRIGHT", -14, y - 1)
        row.hold = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
        row.hold:SetPoint("TOPLEFT", 50, y - 14)
        row.hold:SetWidth(236)
        row.hold:SetJustifyH("LEFT")
        row.hold:SetWordWrap(false)
        boardRows[i] = row
    end

    local h2 = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    h2:SetPoint("TOPLEFT", 14, -230)
    h2:SetText("Affärsflöde")
    for i = 1, 9 do
        local fs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fs:SetPoint("TOPLEFT", 14, -248 - (i - 1) * 17)
        fs:SetWidth(272)
        fs:SetJustifyH("LEFT")
        fs:SetWordWrap(false)
        feedLines[i] = fs
    end

    f.footer = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.footer:SetPoint("BOTTOMLEFT", 14, 12)
    f:Hide()
end

RefreshSocial = function()
    if not social or not social:IsShown() then return end
    UpdateMyBoard()

    local list, online, now = {}, 0, time()
    local season = E.Season(GetServerTime())
    for guid, b in pairs(DB.board) do
        if (b.season or season) == season then list[#list + 1] = { guid = guid, b = b } end
        if guid ~= myGuid and now - (b.updated or 0) < ONLINE_SECONDS then online = online + 1 end
    end
    table.sort(list, function(a, b) return (a.b.total or 0) > (b.b.total or 0) end)

    for i, row in ipairs(boardRows) do
        local e = list[i]
        if e then
            local b = e.b
            local isMe = e.guid == myGuid
            local on = isMe or (now - (b.updated or 0) < ONLINE_SECONDS)
            row.rank:SetText(i .. ".")
            row.name:SetText((on and ICON_ONLINE or ICON_OFFLINE) .. " "
                .. (isMe and "|cffffd100" or "") .. (b.name or "?") .. (isMe and "|r" or ""))
            row.total:SetText(FormatKR(b.total or 0))
            local start = (b.start and b.start > 0) and b.start or START_CASH
            row.pct:SetText(FormatPct(((b.total or 0) - start) / start))
            -- Största positionerna, i procent av totalen
            local list2 = {}
            for id, v in pairs(b.holdings or {}) do list2[#list2 + 1] = { id = id, v = v } end
            table.sort(list2, function(a, c) return math.abs(a.v) > math.abs(c.v) end)
            local parts = {}
            for k = 1, math.min(3, #list2) do
                local e2 = list2[k]
                if e2.v < 0 then
                    parts[#parts + 1] = "|cffff6666" .. e2.id .. " short|r"
                else
                    parts[#parts + 1] = e2.id .. " " .. math.floor(e2.v / math.max(b.total or 1, 1) * 100 + 0.5) .. "%"
                end
            end
            row.hold:SetText(#parts > 0 and table.concat(parts, "  ·  ") or "bara kontanter")
        else
            row.rank:SetText("")
            row.name:SetText(i == 1 and "|cff888888Ingen här än.|r" or "")
            row.total:SetText("")
            row.pct:SetText("")
            row.hold:SetText("")
        end
    end

    for i, fs in ipairs(feedLines) do
        local e = DB.feed[i]
        if e then
            fs:SetText("|cff888888" .. date("%H:%M", e.t) .. "|r " .. FeedText(e))
        else
            fs:SetText(i == 1 and "|cff888888Inga affärer än.|r" or "")
        end
    end

    social.footer:SetText(online == 1 and "1 vän online i börsen" or (online .. " vänner online i börsen"))
end

ToggleSocial = function(show)
    if not social then CreateSocial() end
    if show == nil then show = not social:IsShown() end
    social:SetShown(show)
    DB.showSocial = show
    RefreshSocial()
end

---------------------------------------------------------------------
-- Händelser
---------------------------------------------------------------------
local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(self, event, ...)
    if event == "PLAYER_LOGIN" then
        _G[ns.SV_DB] = _G[ns.SV_DB] or {}
        DB = _G[ns.SV_DB]
        ns.ApplyCoinFeatures() -- innan plånbok och marknad, så att bara påslagna mynt kommer med
        DB.news = DB.news or {}
        DB.minimap = DB.minimap or { angle = 200, hide = false }
        if DB.newsInChat == nil then DB.newsInChat = true end
        _G[ns.SV_WALLET] = _G[ns.SV_WALLET] or NewWallet()
        W = _G[ns.SV_WALLET]
        W.shorts = W.shorts or {}

        LoadMarket()
        DB.marketId = DB.marketId or (tostring(E.ENGINE_VERSION) .. "." .. tostring(E.KEYHASH))
        if W.marketId ~= DB.marketId then
            -- Ny marknad (ny motor eller nyckel): plånboken börjar på version 1 av alla mynt
            W.coinVer, W.marketId = {}, DB.marketId
        end
        ApplyRelaunches(W, false) -- t.ex. en alt som missat relanseringar
        CreateMinimapButton()
        C_Timer.NewTicker(0.05, function() if syncing then Update() end end)
        C_Timer.NewTicker(1, function() if not syncing then Update() end end)
        self:RegisterEvent("PLAYER_LOGOUT")
        self:RegisterEvent("QUEST_TURNED_IN")
        self:RegisterEvent("PLAYER_LEVEL_UP")
        self:RegisterEvent("CHAT_MSG_ADDON")
        DB.board = DB.board or {}
        DB.feed = DB.feed or {}
        DB.friends = DB.friends or {}
        DB.impacts = DB.impacts or {}
        PruneImpacts()
        self:RegisterEvent("CHAT_MSG_LOOT")
        self:RegisterEvent("LOOT_OPENED")
        if DB.feedInChat == nil then DB.feedInChat = true end
        StartSocial()
        RunHooks("OnLogin")
    elseif event == "CHAT_MSG_ADDON" then
        OnAddonMessage(...)
    elseif event == "CHAT_MSG_LOOT" then
        OnLoot(...)
    elseif event == "LOOT_OPENED" then
        if IsFishingLoot and IsFishingLoot() then fishingUntil = GetTime() + 5 end
    elseif event == "PLAYER_LOGOUT" then
        SaveMarket()
    elseif event == "QUEST_TURNED_IN" then
        MineReward(20 + math.random(30), "Quest klar")
    elseif event == "PLAYER_LEVEL_UP" then
        W.cash = W.cash + 250
        Print("Ny level! Goblinbanken ger dig 250 KR i bonus.", "own")
        RefreshUI()
    end
end)
events:RegisterEvent("PLAYER_LOGIN")

---------------------------------------------------------------------
-- Kommandon
---------------------------------------------------------------------
for i, cmd in ipairs(ns.SLASH_COMMANDS) do _G["SLASH_" .. ns.SLASH .. i] = cmd end
SlashCmdList[ns.SLASH] = function(input)
    local cmd = strtrim((input or ""):lower())
    if RunHooks("OnSlash", cmd, input or "") then return end
    if cmd == "minimap" then
        DB.minimap.hide = not DB.minimap.hide
        minimapButton:SetShown(not DB.minimap.hide)
        Print(DB.minimap.hide and "Minimapknappen är dold." or "Minimapknappen visas.")
    elseif cmd == "nyheter" then
        DB.newsInChat = not DB.newsInChat
        Print(DB.newsInChat and "Nyheter visas i chatten." or "Nyheter visas inte längre i chatten.")
    elseif cmd == "topplista" then
        if not ui then CreateUI() end
        ui:Show()
        ToggleSocial()
    elseif cmd == "flöde" or cmd == "flode" then
        DB.feedInChat = not DB.feedInChat
        Print(DB.feedInChat and "Vännernas affärer visas i chatten." or "Vännernas affärer visas inte längre i chatten.")
    elseif cmd:match("^vän") or cmd:match("^van") then
        if cmd:match("^vänner") or cmd:match("^vanner") then
            local n = 0
            for target, fr in pairs(DB.friends) do
                n = n + 1
                local on = fr.lastSeen and time() - fr.lastSeen < ONLINE_SECONDS
                Print("  " .. target .. (on and " |cff33ff33(online)|r" or ""))
            end
            if n == 0 then Print("Inga vänner än. Lägg till med /borsen vän Namn.") end
        else
            AddFriend(strtrim((input or ""):gsub("^%s*%S+", "")))
        end
    elseif cmd == "reset" then
        _G[ns.SV_WALLET] = NewWallet()
        W = _G[ns.SV_WALLET]
        Print("Ny plånbok med " .. FormatKR(START_CASH) .. ". Lycka till!")
        RefreshUI()
    else
        ToggleUI()
    end
end

---------------------------------------------------------------------
-- Gränssnitt för modulerna (Ordrar.lua, Sasong.lua, Insider.lua, Vadslagning.lua)
---------------------------------------------------------------------
ns.G = {
    E = E, COINS = COINS, BY_ID = BY_ID, TICK = TICK, START_CASH = START_CASH, SEP = SEP,
    ADDON_VERSION = ADDON_VERSION,
    Print = Print, FormatKR = FormatKR, FormatPrice = FormatPrice, FormatPct = FormatPct,
    FormatAmount = FormatAmount, Clean = Clean, MakeButton = MakeButton,
    Price = function(id) return Price(id) end,
    EnginePrice = function(id) return EnginePrice(id) end,
    W = function() return W end,
    DB = function() return DB end,
    States = function() return states end,
    LastTick = function() return lastTick end,
    Syncing = function() return syncing end,
    Selected = function() return selected end,
    UI = function() return ui end,
    Social = function() return social end,
    MyGuid = function() return myGuid end,
    MyName = function() return myName end,
    Header = function(kind) return table.concat({ kind, PROTO, keyTag, myGuid, Clean(myName) }, SEP) end,
    Broadcast = function(msg) Broadcast(msg) end,
    Whisper = function(msg, target) SendRaw(msg, "WHISPER", target) end,
    SellAt = SellAt, CoverAt = CoverAt,
    SellAll = function(id) Sell(id, nil) end,
    CloseShort = function(id) CloseShort(id) end,
    SetSelected = function(id) SetSelected(id) end,
    LIQ_LEVEL = LIQ_LEVEL,
    DisplayName = function(id) return E.DisplayName(BY_ID[id], states[id]) end,
    ShortRate = ShortRate, FormatRate = FormatRate,
    Multiplier = function(id, at) return Multiplier(id, at or GetServerTime()) end,
    LocalImpact = function(id, d, at) LocalImpact(id, d, at) end,
    GatherImpact = function(src, units, at, sharedKey) return GatherImpact(src, units, at, sharedKey) end,
    RegisterCurve = RegisterCurve,
    AddNews = function(text, kind, coin)
        table.insert(DB.news, 1, { t = math.floor(GetServerTime() / TICK), coin = coin or "", kind = kind or "dump", text = text })
        while #DB.news > MAX_NEWS do table.remove(DB.news) end
        RefreshUI()
    end,
    Holding = Holding,
    RecordTrade = function(...) return RecordTrade(...) end,
    AddFeed = function(...) return AddFeed(...) end,
    RefreshUI = function() RefreshUI() end,
    TotalValue = function() return TotalValue() end,
    SendStatus = function() SendStatus() end,
    NewWallet = NewWallet,
    SetWallet = function(w) _G[ns.SV_WALLET] = w; W = w end,
    Sound = PlaySnd,
    Alert = ScreenAlert,
}
