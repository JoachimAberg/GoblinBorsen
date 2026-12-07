-- GoblinBörsen: insiderinfo från en skum goblin
--
-- Eftersom marknaden är förutbestämd kan addonen titta framåt i tiden. Goblinen
-- säljer rykten om vad som händer den närmaste timmen: vilket mynt, åt vilket
-- håll och ungefär när. Men han ljuger ibland (ungefär 1 gång av 5). Och han
-- vet inget om vad gänget hittar på, så gängets effekt kan ändra utgången.

local ADDON, ns = ...
local G

local COST = 500
local COOLDOWN = 20 * 60   -- ett rykte per 20 minuter
local LOOKAHEAD = 60       -- minuter framåt
local LIE_CHANCE = 0.2

local LINES = {
    pump = {
        "Psst... %s ska upp. Rejält. Om ungefär %d minuter, säger mina källor.",
        "Psst... Gallywix köper %s i hemlighet. Om ett %d minuter vet alla.",
        "Psst... Jag skulle inte sälja %s nu. Inte om %d minuter i alla fall.",
        "Hehe... min kusin på Booty Bays krog hörde två pirater prata om %s. Om %d minuter blir det fest. Glöm inte vem som tipsade dig.",
        "Du har inte fått det här från mig, men %s går till månen om ungefär %d minuter. Och om det inte gör det har du aldrig träffat mig.",
        "Pengar, pengar, pengar! %s smäller uppåt om sådär %d minuter. Jag tar gärna 10 procent av vinsten. Eller 20.",
    },
    dump = {
        "Psst... %s kommer att rasa. Om ungefär %d minuter. Sälj medan du kan.",
        "Psst... Någon stor ska dumpa %s om ungefär %d minuter.",
        "Psst... Shorta %s. Lita på mig. Om ett %d minuter.",
        "Ugh, %s. Jag sålde mina igår. Om %d minuter kommer du önska att du också hade gjort det.",
        "En gnom i Ironforge glömde kryptera sina anteckningar. Där stod att %s faller om %d minuter. Gnomer, alltså.",
        "Hör du det där ljudet? Det är %s som börjar falla. Om ungefär %d minuter i alla fall. Mina öron är bättre än dina.",
    },
    rug = {
        "Psst... %s-gänget packar väskorna. Om ett %d minuter är de borta. Du har inte hört det från mig.",
        "Psst... Ta ut dina pengar ur %s. Om %d minuter finns det inget kvar att ta ut.",
        "Jag såg grundarna av %s köpa enkelbiljett till zeppelinaren. Om %d minuter lyfter den. Med kassan.",
        "Hehehe... %s? Det är ett pyramidspel, kompis. Toppen rasar om %d minuter. Jag vet, för det var jag som byggde den.",
    },
    relaunch = {
        "Psst... %s får en V2 om ungefär %d minuter. Byts mot samma värde, men sen... vem vet?",
        "Jag har sett pressmeddelandet: %s relanseras om ett %d minuter. Nya mynt, nya möjligheter.",
    },
    calm = {
        "Psst... Det händer inget särskilt den närmaste timmen. Spara dina pengar. Eller ge dem till mig.",
        "Psst... Lugnt på marknaden. Lugnet före stormen? Vem vet.",
        "Ingenting. Absolut ingenting. Jag har stått här en timme och inte hört ett enda rykte. Ingen återbetalning.",
        "Marknaden sover. Precis som jag tänkte göra innan du väckte mig. Tack för pengarna i alla fall.",
        "Lugnt, lugnt. Gå och fiska lite. Eller dö i en grotta, det brukar sätta fart på SOUL. Hehe.",
    },
}

local function Pick(list) return list[math.random(#list)] end

-- Tittar framåt i motorn och hittar händelser den närmaste timmen
local function LookAhead()
    local states, last = G.States(), G.LastTick()
    local found = {}
    for _, c in ipairs(G.COINS) do
        local s = states[c.id]
        local copy = { k = s.k, dk = s.dk, left = s.left, fk = s.fk, low = s.low, ver = s.ver }
        for t = last + 1, last + LOOKAHEAD do
            local ev = G.E.Step(c, copy, t)
            if ev and LINES[ev] then
                found[#found + 1] = { coin = c.id, kind = ev, minutes = t - last }
                break
            end
        end
    end
    return found
end

local function BuyRumor()
    if not G or G.Syncing() then G.Print("Vänta tills marknaden är synkad.") return end
    local W = G.W()
    local now = GetServerTime()
    if W.lastRumor and now - W.lastRumor < COOLDOWN then
        G.Print(string.format("Goblinen har inget nytt än. Kom tillbaka om %d minuter.",
            math.ceil((COOLDOWN - (now - W.lastRumor)) / 60)))
        return
    end
    if W.cash < COST then G.Print("Goblinen vill ha " .. G.FormatKR(COST) .. ". Du har inte råd.") return end
    W.cash = W.cash - COST
    W.lastRumor = now

    local events = LookAhead()
    local truth = #events > 0 and events[math.random(#events)] or nil
    local text
    if math.random() < LIE_CHANCE then
        -- Lögn: fel mynt eller fel håll
        local coin = G.COINS[math.random(#G.COINS)].id
        local kind = Pick({ "pump", "dump" })
        if truth and coin == truth.coin then kind = truth.kind == "pump" and "dump" or "pump" end
        text = Pick(LINES[kind]):format(coin, math.random(5, 55))
    elseif truth then
        local minutes = math.max(1, truth.minutes + math.random(-3, 3))
        text = Pick(LINES[truth.kind]):format(truth.coin, minutes)
    else
        text = Pick(LINES.calm)
    end

    G.Print("|cffcc88ffDen skumma goblinen viskar:|r " .. text)
    G.Alert("|cffcc88ff" .. text .. "|r")
    local DB = G.DB()
    table.insert(DB.news, 1, { t = math.floor(now / G.TICK), coin = "", kind = "rumor", text = "Rykte: " .. text })
    G.RecordTrade("RUMOR", "", COST)
    G.RefreshUI()
end

ns.Actions.BuyRumor = BuyRumor

ns.On("OnLogin", function() G = ns.G end)

ns.On("FeedText", function(e, who)
    if e.kind == "RUMOR" then
        return who .. " köpte ett rykte av en skum goblin för " .. G.FormatKR(e.kr) .. " |cffcc88ff(psst...)|r"
    end
end)

ns.On("OnSlash", function(cmd)
    if cmd == "rykte" then BuyRumor() return true end
end)
