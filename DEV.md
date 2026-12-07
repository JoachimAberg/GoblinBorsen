# GoblinBörsen – dev

Den här mappen (`GoblinBorsen_dev`) är dev-versionen och git-repot. Den kan vara
installerad samtidigt som den riktiga `GoblinBorsen` utan att de krockar:

| | Dev | Riktig |
|---|---|---|
| Titel i addonlistan | GoblinBörsen [DEV] | GoblinBörsen |
| Kommando | `/borsendev`, `/bd` | `/borsen`, `/goblinborsen` |
| SavedVariables | `GoblinBorsenDevDB`, `GoblinBorsenDevWallet` | `GoblinBorsenDB`, `GoblinBorsenWallet` |
| Addon-prefix | `GoblinBorsenDev` | `GoblinBorsen` |

Dev-versionen har alltså en egen plånbok och pratar bara med andra som kör
dev-versionen. Allt det styrs av `Miljo.lua`, som känner av mappnamnet. Koden är
densamma i båda versionerna; det är bara `.toc`-filen som skiljer.

## Bygga

Windows (cmd/PowerShell):
```
build.bat            bygger zip (eller dubbelklicka)
build.bat -Install   bygger och installerar dessutom i ..\GoblinBorsen
```

Linux, macOS eller Git Bash på Windows:
```
./build.sh             bygger zip
./build.sh --install   bygger och installerar dessutom i ../GoblinBorsen
```
`build.sh` packar med `zip`, `python3` eller PowerShell, det som finns först.

Resultatet hamnar i `dist/GoblinBorsen-<version>.zip`, med mappen `GoblinBorsen\`
i roten. Versionen läses från `## Version:` i `GoblinBorsen_dev.toc`, så höj den
där innan ni bygger något som ska ut till gänget.

## Nya filer

Lägg till dem i `GoblinBorsen_dev.toc`. Bara filer som står där (plus bilder och
ljud: `.tga`, `.blp`, `.ogg`, `.mp3`) kommer med i zip-filen, så `.git`, `dist`,
byggskripten och den här filen stannar hemma.
