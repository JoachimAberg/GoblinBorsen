-- GoblinBörsen: marknadsmotorn
--
-- Kurserna är DETERMINISTISKA: priset vid en viss tidpunkt räknas fram från
-- serverns klocka och en fast startpunkt, inte från slumpen på din dator.
-- Alla som kör samma version av addonen ser därför exakt samma kurser och
-- nyheter, utan att addonen behöver prata med någon. Det är grunden för
-- multiplayer senare.
--
-- En hemlig nyckel (Nyckel.lua) blandas in, så bara de som har samma nyckel
-- kan räkna fram kurserna.
--
-- För att Mac och Windows garanterat ska få samma resultat används bara
-- + - * / och floor (inga log/exp/sin), och allt sparat tillstånd är heltal.

local ADDON, ns = ...
local E = {}
ns.Engine = E

E.ENGINE_VERSION = 3           -- ändras om reglerna ändras (då räknas allt om)

-- Version 2: varje mynt har ett dolt "rätt värde" som vandrar långsamt och
-- slumpmässigt. Kursen dras mot det rörliga värdet, inte mot ett fast grundpris.
-- En del av varje pump/dump/rug pull blir bestående. Då är det inte längre
-- gratis att köpa dippar: ett mynt som rasat kan ha rasat på riktigt.
-- Det mesta av rörelsen ligger i det rätta värdet (bestående, som en riktig
-- aktie). Ovanpå finns bara små tillfälliga svängningar som studsar tillbaka.
E.NOISE = 0.35        -- tillfälliga svängningar, andel av myntets "vol"
E.FV_PULL = 0.00001   -- mycket svag dragning av det rätta värdet mot grundpriset
E.PERMANENT = 1       -- händelser är helt bestående (ingen förutsägbar studs tillbaka)
E.EVENT_RATE = 0.3    -- färre händelser än i version 1, eftersom de nu är bestående
E.FV_MIN, E.FV_MAX = 0.03, 8 -- det rätta värdet håller sig mellan 3 % och 8 gånger grundpriset

-- Version 3: döda mynt relanseras. Ligger kursen under 10 % av grundpriset i ett
-- dygn startar myntet om som "V2" (sedan V3 ...) på grundpriset. Innehav byts
-- till samma värde, så det går inte att tjäna pengar på själva relanseringen.
E.DEATH_LEVEL = 0.10
E.DYING_NEWS_TICKS = 60       -- nyhet om "V2-rykten" efter en timme under gränsen
E.RELAUNCH_TICKS = 1440       -- relansering efter ett dygn under gränsen
E.TICK = 60                    -- sekunder per kursrörelse
E.HISTORY = 180                -- antal tick som sparas för grafen (3 h)
E.EPOCH = 1796083200           -- 2026-12-01 00:00 UTC, marknadens födelse
E.GENESIS = math.floor(E.EPOCH / E.TICK)

-- Säsonger: en vecka, från måndag 00:00 UTC. Samma för alla.
E.SEASON_START = 1795996800    -- måndag 2026-11-30 00:00 UTC
E.SEASON_LENGTH = 7 * 86400
function E.Season(serverTime)
    return math.floor((serverTime - E.SEASON_START) / E.SEASON_LENGTH) + 1
end
function E.SeasonEnd(season)
    return E.SEASON_START + season * E.SEASON_LENGTH
end

-- q = antal "kvanta" per KR; priset sparas som ett heltal k och är k / q
-- feature = "namn": myntet finns först när funktionen slagits på (se Funktioner.lua).
-- Nya mynt läggs alltid sist så att de gamla inte påverkas.
E.COINS = {
    { id = "GBC", eventScale = 0.3, fvDaily = 0.05, depth = 3, shortRate = 0.0005, blurb = "Goblinernas eget mynt. Stabilt. Stiger när Boizen minar.",  name = "Goblincoin",   seed = 101, base = 100,  q = 1e6, vol = 0.005, revert = 0.002,
      eventChance = 0.004, hype = 0.35, fear = 0.5, events = { pump = 0.5, dump = 0.5 } },
    { id = "MRGL", eventScale = 0.8, fvDaily = 0.15, depth = 0.8, shortRate = 0.003, blurb = "Memecoin. Stiger när Boizen fiskar. Kan råka ut för rug pulls.", name = "MurlocCoin",   seed = 202, base = 1.5,  q = 1e8, vol = 0.016, revert = 0.003,
      eventChance = 0.008, hype = 1.1,  fear = 1.0, events = { pump = 0.55, dump = 0.37, rug = 0.08 } },
    { id = "GNT", eventScale = 0.5, fvDaily = 0.08, depth = 2, shortRate = 0.001, blurb = "Gnomernas teknikmynt. Stiger när Boizen plockar örter.",  name = "GnomeToken",   seed = 303, base = 25,   q = 1e7, vol = 0.009, revert = 0.0025,
      eventChance = 0.005, hype = 0.7,  fear = 0.9, events = { pump = 0.5, dump = 0.5 } },
    { id = "FEL", eventScale = 0.6, fvDaily = 0.1, depth = 1.5, shortRate = 0.0015, blurb = "Demoniskt och kraschbenäget. Stiger när Boizen skinnar.",  name = "FelBit",       seed = 404, base = 450,  q = 1e6, vol = 0.011, revert = 0.002,
      eventChance = 0.006, hype = 0.8,  fear = 1.2, events = { pump = 0.4, dump = 0.6 } },
    { id = "WAX", eventScale = 0.8, fvDaily = 0.2, depth = 0.5, shortRate = 0.005, blurb = "Extremt volatilt. Faller när Boizen minar (You no take candle!).",  name = "KoboldCandle", seed = 505, base = 0.08, q = 1e9, vol = 0.012, revert = 0.003,
      eventChance = 0.009, hype = 1.3,  fear = 1.0, events = { pump = 0.5, dump = 0.38, rug = 0.12 } },
    -- Version 1.8: nya mynt (läggs alltid sist så att de gamla inte påverkas)
    { id = "DBL", eventScale = 0.6, fvDaily = 0.1, depth = 1.5, shortRate = 0.0015, blurb = "Piratmynt. Stiger medan någon i Boizen är i Booty Bay eller Ratchet. Skattfynd ger stora pumpar.",  name = "Bloodsail Doubloon",  seed = 606, base = 12,  q = 1e7, vol = 0.010, revert = 0.0025,
      eventChance = 0.005, hype = 1.2,  fear = 0.8, events = { pump = 0.7, dump = 0.3 } },
    { id = "LNN", eventScale = 0, fvDaily = 0, depth = 20, shortRate = 0.0005, blurb = "Stablecoin, ligger på 1 KR. Ger 1 % ränta per dygn till den som äger det.",  name = "LinenCoin",           seed = 707, base = 1,   q = 1e9, vol = 0.0004, revert = 0.05,
      eventChance = 0, hype = 0, fear = 0, events = {}, stable = true },
    { id = "HRTH", eventScale = 0.5, fvDaily = 0.08, depth = 2, shortRate = 0.001, blurb = "Stiger varje gång någon i Boizen använder sin hearthstone.", name = "HearthToken",         seed = 808, base = 8,   q = 1e7, vol = 0.008, revert = 0.003,
      eventChance = 0.004, hype = 0.8,  fear = 0.8, events = { pump = 0.5, dump = 0.5 } },
    { id = "SOUL", eventScale = 0.5, fvDaily = 0.08, depth = 1.5, shortRate = 0.0015, blurb = "Dödsmyntet. Stiger varje gång någon i Boizen dör.", name = "Spirit Healer Shard", seed = 909, base = 66,  q = 1e6, vol = 0.009, revert = 0.0025,
      eventChance = 0.004, hype = 0.9,  fear = 0.9, events = { pump = 0.5, dump = 0.5 } },
    { id = "THOR", eventScale = 0.3, fvDaily = 0.03, depth = 3, shortRate = 0.0005, blurb = "Långsamt och stabilt. Stiger när Boizen minar mithril, truesilver, thorium och annan högnivåmalm.", name = "Thorium Bar",         seed = 1010, base = 250, q = 1e6, vol = 0.004, revert = 0.0015,
      eventChance = 0.003, hype = 0.5,  fear = 0.4, events = { pump = 0.6, dump = 0.4 } },
    { id = "MOON", eventScale = 0.8, fvDaily = 0.12, depth = 0.6, shortRate = 0.004, blurb = "Rör sig mest på natten (22-06) och nästan inte alls på dagen.", name = "Moonwell",            seed = 1111, base = 4.2, q = 1e8, vol = 0.007, revert = 0.003,
      eventChance = 0.006, hype = 1.4,  fear = 1.0, events = { pump = 0.5, dump = 0.42, rug = 0.08 }, night = true },
}
-- Händelserna balanseras så att pumpar och dumpar i snitt tar ut varandra (även
-- rug pulls räknas in). Myntens personlighet ligger i storleken: DBL har många
-- små pumpar men sällsynta och stora krascher, osv.
local RUG_LOG = 4 * 0.4307829160924542 -- en rug pull: ungefär 4 minuter på -35 %

E.BY_ID = {}
for i, c in ipairs(E.COINS) do
    c.index = i
    E.BY_ID[c.id] = c
    local ev = c.events or {}
    local sc = c.eventScale or 0.5
    if (ev.dump or 0) > 0 then
        local up = (ev.pump or 0) * 0.5 * (c.hype or 0) * sc
        local down = (ev.rug or 0) * RUG_LOG
        c.fearEff = math.max(0.1, (up - down) / ((ev.dump or 0) * 0.375 * sc))
    else
        c.fearEff = c.fear or 0
    end
    c.fvComp = 0
end
-- Alla mynt, även de som inte slagits på än. E.COINS/E.BY_ID filtreras vid
-- inloggning av ns.ApplyCoinFeatures (Funktioner.lua).
E.ALL_COINS = {}
for i, c in ipairs(E.COINS) do E.ALL_COINS[i] = c end

---------------------------------------------------------------------
-- Deterministisk slump (32-bitars hash, exakt i flyttal)
---------------------------------------------------------------------
local bxor, rshift = bit.bxor, bit.rshift
local floor = math.floor
local TWO32 = 4294967296

local function mul32(a, b)
    local alo, ahi = a % 65536, floor(a / 65536)
    local blo, bhi = b % 65536, floor(b / 65536)
    return (((ahi * blo + alo * bhi) % 65536) * 65536 + alo * blo) % TWO32
end

local function mix(x)
    x = bxor(x, rshift(x, 16)) % TWO32
    x = mul32(x, 0x7feb352d)
    x = bxor(x, rshift(x, 15)) % TWO32
    x = mul32(x, 0x846ca68b)
    x = bxor(x, rshift(x, 16)) % TWO32
    return x
end

-- Den hemliga nyckeln (från Nyckel.lua) blandas in i all slump
local function HashString(str)
    local h = 2166136261
    for i = 1, #str do
        h = mix(bxor(h, str:byte(i)) % TWO32)
    end
    return h
end
E.KEYHASH = HashString(ns.MARKET_KEY or "")

local function Seed(seed, t)
    local x = bxor(mix(t % TWO32), (seed * 2654435761) % TWO32) % TWO32
    return mix(bxor(x, E.KEYHASH) % TWO32)
end

local function Rand(h, n) -- likformig i [0, 1)
    return mix((h + n * 0x9E3779B9) % TWO32) / TWO32
end
E.Rand, E.Seed = Rand, Seed

---------------------------------------------------------------------
-- Ett tick för ett mynt
---------------------------------------------------------------------
local EVENT_ORDER = { "pump", "dump", "rug" }

function E.NewState(c)
    local k = floor(c.base * c.q + 0.5)
    -- fk = det dolda rätta värdet, low = minuter under dödsgränsen, ver = version (V2 ...)
    return { k = k, dk = 0, left = 0, fk = k, low = 0, ver = 1 }
end

function E.Price(c, st)
    return st.k / c.q
end

-- Moonwell rör sig mest på natten (22-06 svensk vintertid, UTC+1) och nästan inte alls på dagen
local function TimeFactor(c, t)
    if not c.night then return 1 end
    local hour = floor(((t * E.TICK + 3600) % 86400) / 3600)
    if hour >= 22 or hour < 6 then return 3 end
    return 0.3
end
E.TimeFactor = TimeFactor

-- Flyttar tillståndet st ett tick fram till tick t. Returnerar händelsetyp (eller nil)
-- och ett slumptal för att välja nyhetsrubrik.
function E.Step(c, st, t)
    local h = Seed(c.seed, t)
    local z = (Rand(h, 1) + Rand(h, 2) + Rand(h, 3) + Rand(h, 4) - 2) * 1.7320508

    local ev
    local tf = TimeFactor(c, t)
    if st.left > 0 then
        st.left = st.left - 1
        if st.left == 0 then st.dk = 0 end
    elseif Rand(h, 5) < c.eventChance * E.EVENT_RATE * tf then
        local roll, mag, len = Rand(h, 6), Rand(h, 7), Rand(h, 8)
        local acc = 0
        for _, kind in ipairs(EVENT_ORDER) do
            acc = acc + (c.events[kind] or 0)
            if not ev and roll < acc then ev = kind end
        end
        ev = ev or "pump"
        local dur, drift
        if ev == "pump" then
            dur = 8 + floor(len * 25)
            drift = (0.2 + mag * 0.6) * c.hype * (c.eventScale or 0.5) / dur
        elseif ev == "dump" then
            dur = 5 + floor(len * 20)
            drift = -(0.2 + mag * 0.35) * c.fearEff * (c.eventScale or 0.5) / dur
        else -- rug pull
            dur = 3 + floor(len * 3)
            drift = -(0.3 + mag * 0.1)
        end
        st.dk = floor(drift * 1e9 + 0.5)
        st.left = dur
    end

    -- Det rätta värdet vandrar (egen slump), tar upp en del av händelserna och
    -- dras mycket svagt mot grundpriset så att det inte försvinner iväg för alltid
    local fv = (st.fk or st.k) / c.q
    local z2 = (Rand(h, 10) + Rand(h, 11) + Rand(h, 12) + Rand(h, 13) - 2) * 1.7320508
    local pull
    local x = c.base / fv
    pull = E.FV_PULL * 2 * (x - 1) / (x + 1) -- ungefär ln(x), men med bara + - * / (samma resultat på alla datorer)
    if pull > 0.001 then pull = 0.001 elseif pull < -0.001 then pull = -0.001 end
    -- fvDaily = typisk rörelse per dygn för det rätta värdet (1440 minuter, sqrt ~ 38)
    local drift = st.dk / 1e9
    local perm = drift <= -0.25 and 1 or E.PERMANENT -- rug pulls (stora fall per minut) är helt bestående
    local fr = (c.fvDaily or 0) / 37.95 * tf * z2 + perm * drift + c.fvComp * tf + pull
    if fr < -0.5 then fr = -0.5 end
    fv = fv * (1 + fr)
    if fv < c.base * E.FV_MIN then fv = c.base * E.FV_MIN elseif fv > c.base * E.FV_MAX then fv = c.base * E.FV_MAX end
    st.fk = floor(fv * c.q + 0.5)

    -- Kursen dras mot det rätta värdet, starkare ju längre bort den är
    local p = st.k / c.q
    local mr
    if p > fv then
        mr = -c.revert * (p / fv - 1)
    else
        mr = c.revert * (fv / p - 1)
    end
    if mr > 0.05 then mr = 0.05 elseif mr < -0.05 then mr = -0.05 end
    local r = c.vol * E.NOISE * tf * z + st.dk / 1e9 + mr
    -- Kursen följer också med när det rätta värdet rör sig
    r = r + fr - perm * drift
    if r < -0.6 then r = -0.6 end
    local np = p * (1 + r)
    local minp = c.base * 0.002
    if np < minp then np = minp end
    st.k = floor(np * c.q + 0.5)

    -- Döende mynt: nyhet efter en timme, relansering efter ett dygn
    if np < c.base * E.DEATH_LEVEL then
        st.low = (st.low or 0) + 1
        if st.low >= E.RELAUNCH_TICKS then
            local ratio = c.base / np -- så mycket priset hoppar upp
            local k = floor(c.base * c.q + 0.5)
            st.k, st.fk, st.dk, st.left, st.low = k, k, 0, 0, 0
            st.ver = (st.ver or 1) + 1
            return "relaunch", Rand(h, 9), ratio
        end
        if st.low == E.DYING_NEWS_TICKS and not ev then ev = "dying" end
    else
        st.low = 0
    end

    return ev, Rand(h, 9)
end

---------------------------------------------------------------------
-- Nyhetsrubriker
---------------------------------------------------------------------
E.HEADLINES = {
    pump = {
        "%s rusar efter att goblinkartellen köpt in sig!",
        "Rykten: Gallywix har placerat sin förmögenhet i %s!",
        "%s listas på Booty Bay-börsen!",
        "Murloc-influencer hypar %s: \"Mrglglgl!\"",
        "Dvärgarna i Ironforge börjar ta betalt i %s!",
        "Gnomeregan-ingenjörer kallar %s \"framtidens valuta\".",
    },
    dump = {
        "%s faller efter en hackerattack från Gnomeregan.",
        "Stormwinds bank varnar för %s.",
        "En jätteplånbok dumpar sitt innehav av %s.",
        "%s-utvecklarna har gått på semester i Booty Bay.",
        "Defias-brödraskapet påstås ha stulit %s.",
        "Orgrimmar förbjuder %s i auktionshuset.",
    },
    dying = {
        "Ryktet säger att %s-teamet planerar en V2...",
        "%s-forumet är tyst. Folk pratar om en relansering.",
        "Goblins i Booty Bay byter ut sina %s mot ljus. Är det över?",
    },
    rug = {
        "RUG PULL! Grundarna av %s har flytt till Outland!",
        "%s-teamet har försvunnit, och likviditeten med dem!",
        "Koboldar har tagit kassan i %s. \"You no take candle!\"",
    },
}

-- Namn med version, t.ex. "MurlocCoin V2"
function E.DisplayName(c, st)
    local v = st and st.ver or 1
    return v > 1 and (c.name .. " V" .. v) or c.name
end

function E.Headline(c, kind, r)
    local list = E.HEADLINES[kind]
    local text = list[floor(r * #list) + 1]
    return (text:format(c.name))
end
