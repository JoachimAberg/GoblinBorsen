-- GoblinBörsen: miljö (dev eller skarp version)
--
-- Laddas först av alla filer. Avgör utifrån mappnamnet om det är dev-versionen
-- (GoblinBorsen_dev) eller den riktiga (GoblinBorsen), så att båda kan vara
-- installerade samtidigt utan att krocka:
--   * egna SavedVariables  (GoblinBorsenDevDB / GoblinBorsenDevWallet)
--   * egna globala ramnamn  (GoblinBorsenDevFrame osv.)
--   * eget slash-kommando   (/borsendev, /bd)
--   * egen addon-prefix     (dev-versionen syns inte för gänget)
--
-- Namnen här måste stämma med .toc-filen (SavedVariables, AddonCompartmentFunc).
-- build.ps1 skriver om .toc-filen till den riktiga versionens namn.

local ADDON, ns = ...

ns.IS_DEV = ADDON ~= "GoblinBorsen"
ns.NAME = ns.IS_DEV and "GoblinBorsenDev" or "GoblinBorsen"
ns.TITLE = ns.IS_DEV and "GoblinBörsen |cffff8800[DEV]|r" or "GoblinBörsen"

ns.SV_DB = ns.NAME .. "DB"
ns.SV_WALLET = ns.NAME .. "Wallet"

ns.SLASH = ns.IS_DEV and "GOBLINBORSENDEV" or "GOBLINBORSEN"
ns.SLASH_COMMANDS = ns.IS_DEV and { "/borsendev", "/bd" } or { "/borsen", "/goblinborsen" }
