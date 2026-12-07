# GoblinBörsen

En fiktiv kryptobörs i Azeroth, gjord för en vängrupp i **WoW Forever**.
Köp, sälj och shorta påhittade mynt med låtsaspengar (KR), följ kurserna och
tävla mot gänget på en topplista som börjar om varje vecka.

Kurserna lever sitt eget liv, men de påverkas också av vad ni gör i spelet:
minar ni malm stiger Goblincoin, fiskar ni stiger MurlocCoin, dör ni stiger
Spirit Healer Shard, och lootar ni för mycket guld får goblinerna inflationspanik.

## Installation

1. Hämta zip-filen (`GoblinBorsen-<version>.zip`) från någon i gänget eller bygg den själv (se nedan).
2. Packa upp den i `World of Warcraft\_forever_\Interface\AddOns\`, så att det blir en mapp som heter `GoblinBorsen`.
3. Starta spelet och skriv `/borsen`.

Alla i gänget måste ha **samma version**. Annars ser ni inte samma börs, och
addonen varnar i chatten.

## Så funkar det

- **Mynt med personlighet.** Allt från stabila Goblincoin och Thorium Bar till
  memecoins som MurlocCoin och KoboldCandle, som kan råka ut för rug pulls.
  LinenCoin är en stablecoin som ger ränta, och Moonwell rör sig mest på natten.
- **Samma kurser för alla.** Kurserna räknas fram från serverns klocka och en
  hemlig nyckel, så alla ser exakt samma börs utan någon server. Är du offline
  räknar addonen ikapp när du loggar in.
- **Gänget påverkar marknaden.** Affärer, insamling, dungeons och bosskills
  flyttar kurserna för alla, med avtagande effekt.
- **Shorta.** Satsa på att ett mynt faller. Kostar ränta per timme och
  likvideras om kursen stiger för mycket.
- **Ordrar.** Stop-loss, ta vinst och kursvarningar. Fungerar även när du är utloggad.
- **Döda mynt relanseras.** Kraschar ett mynt och ligger kvar på botten i ett
  dygn kommer det tillbaka som "V2". Ditt innehav byts till samma värde.
- **Veckosäsonger.** Varje måndag 01:00 sparas topplistan i en hall of fame och
  alla börjar om med 10 000 KR.
- **Vadslagning** mellan spelare, **insiderrykten** från en skum goblin (som
  ibland ljuger) och **smutsiga trick** som FUD och att hyra Defias.

## Kommandon

| Kommando | Vad det gör |
|---|---|
| `/borsen` | Öppna eller stäng börsen |
| `/borsen portfölj` | Alla dina positioner |
| `/borsen ordrar` | Dina ordrar och kursvarningar |
| `/borsen topplista` | Topplistan och affärsflödet |
| `/borsen säsong` | Hur länge säsongen håller på, och hall of fame |
| `/borsen vad` | Vadslagning |
| `/borsen rykte` | Köp ett rykte från goblinen |
| `/borsen fud` / `defias` | Smutsiga trick |
| `/borsen vän Namn` | Lägg till en vän (ditt target om inget namn anges) |
| `/borsen vänner` | Lista vänner |
| `/borsen inställningar` | Chattmeddelanden, varningar och ljud |
| `/borsen tyst` | Stäng av eller slå på alla chattmeddelanden |
| `/borsen minimap` | Visa eller dölj minimapknappen |
| `/borsen reset` | Börja om med en ny plånbok |

## Utveckling

Repot är dev-versionen av addonen och klonas som `GoblinBorsen_dev` i
`Interface\AddOns`. Dev-versionen kan vara installerad samtidigt som den riktiga.
Den har egen plånbok, eget kommando (`/borsendev` eller `/bd`) och pratar inte
med gängets börs.

```
git clone https://github.com/JoachimAberg/GoblinBorsen.git GoblinBorsen_dev
```

Bygg den riktiga addonen:

```
build.bat              Windows (eller dubbelklicka)
./build.sh             Linux, macOS, Git Bash
```

Zip-filen hamnar i `dist/`. Med `-Install` / `--install` installeras den
dessutom i `..\GoblinBorsen`.

### Släppa en ny version

GitHub bygger zip-filen automatiskt (`.github/workflows/build.yml`). En tagg
som `v3.2` blir en Release med zip-filen att ladda ner och dela med gänget.

1. Höj `## Version:` i `GoblinBorsen_dev.toc`, t.ex. till `3.2`.
2. Committa och tagga med samma version (taggen måste stämma, annars stoppas bygget):
   ```
   git add -A
   git commit -m "Version 3.2"
   git tag v3.2
   git push
   git push origin v3.2
   ```
3. Hämta zip-filen under *Releases* på GitHub när bygget är klart.

Varje push till `main` byggs också. Den zip-filen hittar du under
*Actions → körningen → Artifacts*. Bygget kan även startas för hand under
*Actions → Bygg → Run workflow*.

Släpp gärna nya versioner under veckan. Se till att alla har uppdaterat före
måndag, så slås det nya på samtidigt för alla.

Nya funktioner slås på först när nästa säsong börjar, så att en ny version
inte ändrar spelet mitt i veckan. Läs mer i:

- [`DEV.md`](DEV.md): dev-versionen och byggskripten
- [`AGENTS.md`](AGENTS.md): hur koden är uppbyggd, kursmotorn, modulerna, nya funktioner och en checklista inför release
