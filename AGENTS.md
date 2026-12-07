# AGENTS.md – GoblinBörsen

Instruktioner och översikt för den som (människa eller AI-agent) jobbar i koden.

## Vad är det här?

GoblinBörsen är en WoW-addon för **WoW Forever** (`## Interface: 16001`, klassisk
klient). Den är en fiktiv kryptobörs för en vängrupp, "BalmeBoiz": man köper,
säljer och shortar påhittade mynt med låtsaspengar (KR). Kurserna påverkas av
vad gänget gör i spelet, och det finns en gemensam topplista med veckosäsonger.

All text i spelet och alla kommentarer är på **svenska**. Filnamn är svenska
utan å/ä/ö (`Sasong.lua`, `Portfolj.lua`).

## Mappar och versioner

| Mapp | Roll |
|---|---|
| `GoblinBorsen_dev` | Dev-versionen och git-repot. All utveckling sker här. |
| `GoblinBorsen` | Den riktiga versionen som gänget kör. Skapas av byggskriptet, redigeras aldrig för hand. |

`Miljo.lua` läser mappnamnet och sätter `ns.IS_DEV`, `ns.NAME`, `ns.TITLE`,
`ns.SV_DB`, `ns.SV_WALLET`, `ns.SLASH` och `ns.SLASH_COMMANDS`. Därför kan båda
vara installerade samtidigt utan att krocka (egna SavedVariables, ramnamn,
kommandon och addon-prefix). **Hårdkoda aldrig `GoblinBorsen...`-namn på globala
saker**, använd `ns.NAME .. "Något"`, `_G[ns.SV_DB]` och `SlashCmdList[ns.SLASH]`.

Bygg den riktiga versionen med `build.bat` / `build.ps1` (Windows) eller
`build.sh` (Linux/macOS/Git Bash), se `DEV.md`. Skripten:
- tar med bara filerna i `GoblinBorsen_dev.toc` (plus `.tga/.blp/.ogg/.mp3`)
- skriver om `.toc`-filen: tar bort `[DEV]` och byter `GoblinBorsenDev` mot `GoblinBorsen`
- packar `dist/GoblinBorsen-<version>.zip` med mappen `GoblinBorsen/` i roten
- `-Install`/`--install` installerar dessutom i `../GoblinBorsen`

**Ny fil?** Lägg till den i `GoblinBorsen_dev.toc`, annars kommer den inte med.

## Filer (i laddningsordning)

| Fil | Innehåll |
|---|---|
| `Miljo.lua` | Dev eller riktig version, namn på globala saker. |
| `Nyckel.lua` | `ns.MARKET_KEY`, den hemliga marknadsnyckeln. Får inte spridas utanför gänget. |
| `Engine.lua` | Den deterministiska kursmotorn: mynt (`E.COINS`), slump, `E.Step`, säsongsberäkning, nyhetsrubriker. |
| `Funktioner.lua` | Register över nya funktioner och vilken säsong de slås på (se nedan). |
| `GoblinBorsen.lua` | Kärnan: krokar, gängets påverkan, plånbok, affärer, shorts, relanseringar, huvudfönster, minimapknapp, multiplayer, insamling, händelser, kommandon och `ns.G` (API för modulerna). |
| `Ordrar.lua` | Stop-loss, ta vinst och kursvarningar. Körs per tick, även offline. |
| `Version.lua` | Varnar när någon kör annan nyckel, motorversion eller addonversion. |
| `Sasong.lua` | Veckosäsonger, rollover, hall of fame. |
| `Insider.lua` | En goblin säljer (ibland falska) tips om kommande händelser. |
| `Vadslagning.lua` | Vad mellan spelare, avgörs på grundkursen. |
| `Specialmynt.lua` | Mekanik för DBL, LNN, HRTH, SOUL och THOR. |
| `Installningar.lua` | Inställningsfönster (chattmeddelanden, varningar, ljud). |
| `Portfolj.lua` | Portföljöversikt. |
| `Rugpull.lua` | Pekar ut stora säljare, panikförsäljning vid stora fall. |
| `Dungeons.lua` | Dungeons, bossar och lootat guld påverkar kurser. |
| `Sabotage.lua` | FUD och Defias: dyra smutsiga trick mot ett mynt. |

## Kärnidéer

### 1. Kurserna är förutbestämda
Grundkursen räknas fram från serverklockan (`GetServerTime()`), marknadens
födelse (`E.EPOCH`) och nyckeln. Alla med samma nyckel och motorversion får
exakt samma kurs utan att prata med varandra, och den som varit offline räknar
ikapp tick för tick (`CatchUpStep`, i portioner så att spelet inte fryser).

Regler för `Engine.lua`:
- Bara `+ - * /` och `floor`, inga `log/exp/sin`. Sparat tillstånd är heltal
  (`k`, `fk`, `dk`), så att Mac och Windows får samma resultat.
- Ett tick = 60 s (`E.TICK`). `E.Step(c, st, t)` flyttar ett mynt ett tick.
- `E.ENGINE_VERSION` ändras bara om alla kurser ska räknas om från början.
  Det skapar en ny marknad (nytt `marketId`), och den som kör en annan version
  ser en annan börs. Undvik det mitt i en säsong.
- Nya mynt läggs **sist** i `E.COINS`. När de dyker upp räknas de fram från
  `E.GENESIS` (`Backfill`), så alla får samma kurs.
- Döda mynt (under 10 % av grundpriset i ett dygn) relanseras som V2, V3 … och
  innehav byts till samma värde (`Relaunch`, `ConvertWallet`, `ApplyRelaunches`).

### 2. Gängets påverkan ligger ovanpå
Kursen som visas och handlas = grundkurs × `Multiplier(id, t)`. Multiplikatorn
byggs av "påverkningar" (`DB.impacts`): affärer, insamling, dungeons, FUD m.m.
De klingar av linjärt under 3 h (`IMPACT_WINDOW`) och delas med addon-meddelanden.
Eftersom påverkan inte ingår i motorn glider marknaden aldrig isär för gott om
någon missar ett meddelande.

- Affärers påverkan växer med roten ur flödet och myntets `depth`
  (`TradeImpact`). Försäljningar slår 1,5× hårdare. En runda köp+sälj hamnar
  där den började, så det går inte att tjäna på att dela upp affärer.
- Insamling och händelser har avtagande effekt med tak (`GATHER_CURVES`,
  `GatherImpact`). Moduler lägger till egna källor med `G.RegisterCurve`.
- `sharedKey`: en händelse som hela gruppen ser (t.ex. en bosskill) räknas en gång.

### 3. Säsonger
En säsong är en vecka från måndag 00:00 UTC (01:00 svensk tid):
`E.Season(t)`, `E.SeasonEnd(n)`. Säsong 1 började 2026-11-30. Vid ny säsong
(`Sasong.lua`) sparas slutställningen i `DB.hof`, resultatet skickas till gänget
(`SF`), och alla får en ny plånbok. Marknaden fortsätter som vanligt.

### 4. Nya funktioner slås på vid säsongsstart
En ny version får inte ändra pågående säsong. Därför:

1. Lägg till funktionen i `ns.FEATURES` i `Funktioner.lua`:
   `namn = { season = 4, text = "Kort beskrivning som visas när säsongen börjar" }`
2. Vakta koden:
   - Vanlig funktion (krok, kommando, knapp): `if not ns.FeatureOn("namn") then return end`
   - Nytt mynt: sätt `feature = "namn"` på myntet i `E.COINS`, inget mer behövs.
     `ns.ApplyCoinFeatures()` plockar bort det vid inloggning tills säsongen börjar.
   - Ändrade kursregler i `E.Step`: fråga **per tick**,
     `ns.FeatureOn("namn", t * E.TICK)`, så att tick före säsongsstarten räknas med
     de gamla reglerna och alla får samma kurs oavsett när de loggar in.
3. Vid säsongsstart visas `text` i chatten. Nya mynt kräver `/reload` (det sägs till).

Vanliga funktioner slås på direkt vid säsongsgränsen, mynt efter nästa reload.
I dev-versionen är alla funktioner på direkt (`DEV_ALL_ON` i `Funktioner.lua`).
Okänt funktionsnamn i `FeatureOn` ger ett felmeddelande i chatten och räknas som av.

Släpp alltså nya versioner under veckan. Så länge alla har uppdaterat före
måndag slås det nya på samtidigt för alla.

## Modulsystemet

Modulerna kopplar in sig via krokar och använder kärnan genom `ns.G`.

```lua
local ADDON, ns = ...
local G
ns.On("OnLogin", function() G = ns.G end)   -- ns.G finns först efter inloggning
ns.On("OnSlash", function(cmd, input)
    if cmd == "mittkommando" then ... return true end   -- true = hanterat
end)
```

`ns.On(namn, fn)` registrerar, `RunHooks` anropar i tur och ordning i `pcall`
(fel skrivs i chatten). Första krok som returnerar något annat än `nil` vinner.

| Krok | Argument | När |
|---|---|---|
| `OnLogin` | – | Efter `PLAYER_LOGIN`, när DB och plånbok finns |
| `OnMarketReady` | – | När marknaden räknats ikapp efter inloggning |
| `OnTick` | `c, t, shown, engine, live` | Varje tick per mynt, även när marknaden räknas ikapp (`live` = false då) |
| `OnSecond` | – | Varje sekund (inte under ikappräkning) |
| `OnRefresh` | – | När fönstret ritas om |
| `OnSlash` | `cmd, input` | `/borsen <cmd>` |
| `OnMessage` | `kind, f, sender, guid, name` | Addon-meddelande med rätt nyckel |
| `OnForeign` | `f, sender, why` | Meddelande med annat protokoll/nyckel/motor |
| `OnHello` | `sender, guid, name` | Någon loggade in |
| `OnGather` | `act, itemID, qty` | Insamling (mining/herb/skinning/fishing) |
| `OnDump` | `coin, drop, when` | En försäljning/short tryckte ner kursen |
| `OnRelaunch` | `coin, ver, ratio, live` | Ett mynt relanserades |
| `FeedText` | `e, who` | Text för en egen händelsetyp i affärsflödet |

`ns.G` innehåller bland annat: `W()`, `DB()`, `Price(id)`, `EnginePrice(id)`,
`Multiplier`, `GatherImpact`, `LocalImpact`, `RegisterCurve`, `Broadcast`,
`Whisper`, `Header(kind)`, `SellAt`, `CoverAt`, `RecordTrade`, `AddFeed`,
`AddNews`, `Print`, `Format*`, `MakeButton`, `Alert`, `Sound`, `RefreshUI`,
`SendStatus`, `NewWallet`, `SetWallet`, `Syncing()`, `E`, `COINS`, `BY_ID`.
Se slutet av `GoblinBorsen.lua`.

## Multiplayer

Addon-meddelanden med prefix `ns.NAME`, fält separerade med `~`
(`G.SEP`). Alla börjar med `kind, PROTO, keyTag, guid, namn` (`G.Header(kind)`).
`keyTag` = hash av nyckeln + motorversionen, så att olika marknader inte blandas.
Skickas samtidigt via en dold kanal, guild, grupp/raid och viskningar till kända
vänner. Dubbletter filtreras. Håll meddelanden under ~250 tecken.

| Typ | Fil | Betydelse |
|---|---|---|
| `H` | kärnan | Hej, jag loggade in (svar: status + påverkan) |
| `S` | kärnan | Status: totalvärde, version, säsong, innehav |
| `T` | kärnan | Affär till flödet |
| `A` | kärnan | Påverkningar (packade) |
| `SF` | Sasong | Slutresultat för en säsong |
| `BO/BA/BC/BX` | Vadslagning | Vad: öppna, anta, avgjort, avbryt |
| `BK` | Dungeons | Bosskill |
| `FN`, `DF` | Sabotage | FUD, Defias |

Ändrar du formatet på ett meddelande som andra versioner tar emot, lägg nya
fält **sist** så att äldre versioner inte går sönder. `PROTO` höjs bara vid
helt inkompatibla ändringar.

## Sparad data

- `GoblinBorsenDB` (per konto): marknadstillstånd (`engine`, `keyHash`, `tick`,
  `states`, `hist`, `long`), `news`, `relaunches`, `impacts`, `board`
  (topplistan), `feed`, `friends`, `hof`, `bets`, inställningar, minimap.
- `GoblinBorsenWallet` (per karaktär): `cash`, `start`, `holdings`, `shorts`,
  `trades`, `season`, `coinVer`, `marketId` och modulernas fält (ordrar m.m.).
- Dev: `GoblinBorsenDevDB` / `GoblinBorsenDevWallet`.

Nya fält: initiera alltid med `x = x or ...` (gamla sparfiler saknar dem).

## Kommandon

`/borsen` (dev: `/borsendev`, `/bd`) med: `minimap`, `nyheter`, `reset`,
`topplista`, `flöde`, `vän [Namn]`, `vänner`, `portfölj`/`p`, `tyst`,
`inställningar`, `ordrar`, `hof`/`säsong`, `rykte`, `vad`, `anta`, `fud`,
`defias`, `dungeon`.

## Testa

Det finns inga automatiska tester. Lua-syntax kan kontrolleras utanför spelet
(t.ex. `luac -p *.lua` med Lua 5.1). Testa i spelet med dev-versionen; den har
egen plånbok och egen prefix och påverkar inte gängets börs.

## Checklista före release

1. Nya funktioner vaktade med `ns.FeatureOn` och inlagda i `Funktioner.lua` med rätt säsong.
2. Nya filer inlagda i `GoblinBorsen_dev.toc`.
3. `## Version:` höjd i `GoblinBorsen_dev.toc`.
4. `E.ENGINE_VERSION` orörd (om du inte verkligen vill starta en ny marknad).
5. Bygg och dela zip-filen med alla före måndag.
