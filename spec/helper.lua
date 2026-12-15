-------------------------------------------------------------------------------
-- spec/helper.lua
-- Shared busted fixture for DragonShout specs.
--
-- Points package.path at the shared WoW test harness (wow-workflows/testing),
-- installs the WoW API mock and secret-value wrappers, and loads addon files
-- with the `(ADDON_NAME, ns)` varargs the client passes to every TOC file.
--
-- Require this module at the top of every spec, before any addon file loads:
-- the secret wrappers replace ipairs/pairs/next/... and must be in place
-- before addon code caches those globals.
-------------------------------------------------------------------------------

local testingRoot = os.getenv("WOW_TESTING") or "../wow-workflows/testing"
package.path = testingRoot .. "/?.lua;" .. package.path

local mock = require("wow_mock")
mock.install()

local H = {
    ADDON_NAME = "DragonShout",
    ADDON_DIR = "DragonShout/",
    PLAYER_GUID = "Player-1-00000001",
    mock = mock,
    secrets = require("secrets"),
    events = require("events"),
}

local function noop() end

-- Fresh addon namespace with the fields Init.lua would provide. Debug sinks
-- are no-ops; ns.L returns the key, matching AceLocale's default locale.
function H.newNamespace(fields)
    local ns = {
        DebugPrint = noop,
        DebugPrintCLEU = noop,
        playerGUID = H.PLAYER_GUID,
        L = setmetatable({}, { __index = function(_, key) return key end }),
    }
    for key, value in pairs(fields or {}) do
        ns[key] = value
    end
    return ns
end

-- TOC file entries (forward slashes), in load order.
local tocFiles
local function TocFiles()
    if tocFiles then return tocFiles end
    local toc = assert(io.open(H.ADDON_DIR .. H.ADDON_NAME .. ".toc", "r"))
    tocFiles = {}
    for line in toc:lines() do
        line = line:gsub("\r$", "")
        if line ~= "" and not line:find("^#") and line:find("%.lua$") then
            tocFiles[#tocFiles + 1] = (line:gsub("\\", "/"))
        end
    end
    toc:close()
    return tocFiles
end

-- Run one Lua file as the client would: chunk(ADDON_NAME, ns).
function H.loadFile(path, ns)
    local chunk = assert(loadfile(path))
    chunk(H.ADDON_NAME, ns)
end

-- Load the requested addon files (paths relative to DragonShout/, as listed
-- in the TOC) in TOC order. `substitutes` maps a TOC path to another file to
-- load in its place, e.g. an older revision of the same module.
function H.load(ns, files, substitutes)
    local wanted = {}
    for _, file in ipairs(files) do
        wanted[file] = true
    end
    for _, file in ipairs(TocFiles()) do
        if wanted[file] then
            wanted[file] = nil
            local path = substitutes and substitutes[file] or (H.ADDON_DIR .. file)
            H.loadFile(path, ns)
        end
    end
    local missing = next(wanted)
    if missing then
        error("not listed in " .. H.ADDON_NAME .. ".toc: " .. missing, 2)
    end
    return ns
end

return H
