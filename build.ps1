<#
.SYNOPSIS
    Bygger en release-zip av GoblinBörsen från dev-mappen.

.DESCRIPTION
    Tar filerna som listas i dev-versionens .toc, skriver om .toc-filen till den
    riktiga addonens namn (GoblinBorsen.toc, utan [DEV] och med de riktiga
    SavedVariables) och packar allt i dist\GoblinBorsen-<version>.zip med mappen
    GoblinBorsen\ i roten, redo att packas upp i Interface\AddOns.

    Bara filer som står i .toc-filen (plus ev. bilder/ljud) kommer med, så .git,
    dist, byggskript och dokumentation hamnar aldrig i zip-filen.

.PARAMETER Install
    Installera även bygget i ..\GoblinBorsen (ersätter innehållet där).
    SavedVariables ligger i WTF-mappen och påverkas inte.

.EXAMPLE
    .\build.ps1
    .\build.ps1 -Install
#>
param(
    [switch]$Install
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$Name  = 'GoblinBorsen'
$Root  = $PSScriptRoot
$utf8  = New-Object System.Text.UTF8Encoding($false)

# --- Läs dev-.toc --------------------------------------------------------
$tocs = @(Get-ChildItem -LiteralPath $Root -Filter '*.toc' -File)
if ($tocs.Count -ne 1) { throw "Hittade $($tocs.Count) .toc-filer i $Root, väntade exakt en." }
$lines = [IO.File]::ReadAllLines($tocs[0].FullName, $utf8)

$versionLine = $lines | Where-Object { $_ -match '^##\s*Version:' } | Select-Object -First 1
if (-not $versionLine) { throw 'Ingen "## Version:" i .toc-filen.' }
$version = ($versionLine -replace '^##\s*Version:\s*', '').Trim()

# Filerna som addonen laddar (rader som inte är tomma eller kommentarer)
$files = @($lines | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' -and -not $_.StartsWith('#') })

# Bilder och ljud som inte står i .toc men refereras från koden
$media = @(Get-ChildItem -LiteralPath $Root -Recurse -File -Include *.tga, *.blp, *.ogg, *.mp3 |
    Where-Object { $_.FullName -notmatch '\\(\.git|dist)\\' } |
    ForEach-Object { $_.FullName.Substring($Root.Length + 1) })
$files = @($files + $media | Select-Object -Unique)

foreach ($f in $files) {
    if (-not (Test-Path -LiteralPath (Join-Path $Root $f) -PathType Leaf)) {
        throw "Filen '$f' står i .toc men finns inte."
    }
}

# --- Gör om .toc till den riktiga versionen ------------------------------
$release = foreach ($l in $lines) {
    if ($l -match '^##\s*Title:') { $l = $l -replace '\s*\|c[0-9a-fA-F]{8}\[DEV\]\|r', '' }
    $l -creplace 'GoblinBorsenDev', $Name
}
$leftovers = @($release | Where-Object { $_ -cmatch 'Dev|DEV' })
if ($leftovers.Count) { throw "Dev-rester kvar i release-.toc:`n$($leftovers -join "`n")" }

# --- Packa zip -----------------------------------------------------------
$dist = Join-Path $Root 'dist'
New-Item -ItemType Directory -Force -Path $dist | Out-Null
$zipPath = Join-Path $dist "$Name-$version.zip"
if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }

$stream = [IO.File]::Open($zipPath, [IO.FileMode]::CreateNew)
$zip = New-Object IO.Compression.ZipArchive($stream, [IO.Compression.ZipArchiveMode]::Create)
try {
    $entry = $zip.CreateEntry("$Name/$Name.toc", [IO.Compression.CompressionLevel]::Optimal)
    $writer = New-Object IO.StreamWriter($entry.Open(), $utf8)
    $writer.Write(($release -join "`n") + "`n")
    $writer.Dispose()

    foreach ($f in $files) {
        # Snedstreck framåt i zip-sökvägar, annars kan andra uppackare bli förvirrade
        $entryName = "$Name/" + ($f -replace '\\', '/')
        [IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
            $zip, (Join-Path $Root $f), $entryName, [IO.Compression.CompressionLevel]::Optimal) | Out-Null
    }
}
finally {
    $zip.Dispose()
    $stream.Dispose()
}

Write-Host "Byggde $zipPath" -ForegroundColor Green
Write-Host "  version $version, $($files.Count + 1) filer"

# --- Installera i ..\GoblinBorsen (valfritt) -----------------------------
if ($Install) {
    $addons = Split-Path $Root -Parent
    $target = Join-Path $addons $Name
    if ($target -eq $Root) { throw 'Dev-mappen heter GoblinBorsen, vägrar installera över sig själv.' }
    if (Test-Path -LiteralPath (Join-Path $target '.git')) { throw "$target är ett git-repo, rör det inte." }

    if (Test-Path -LiteralPath $target) {
        Get-ChildItem -LiteralPath $target -Force | Remove-Item -Recurse -Force
    }
    [IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $addons)
    Write-Host "Installerade i $target" -ForegroundColor Green
}
