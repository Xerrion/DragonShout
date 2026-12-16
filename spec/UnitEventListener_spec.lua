-------------------------------------------------------------------------------
-- UnitEventListener_spec.lua
-- UNIT_AURA translation on retail Midnight, including restricted ("secret")
-- payloads that cannot be iterated.
-------------------------------------------------------------------------------

local H = require("spec.helper")
local M, S, E = H.mock, H.secrets, H.events

local LISTENER = "Listeners/UnitEventListener.lua"
local FILES = { "Data/CC_Retail.lua", LISTENER, "Listeners/AuraListener.lua" }

-- Verbatim listener from before secret-value handling (DragonShout 1.3.6,
-- commit b520371). Kept as a fixture so CI needs no git history.
local PRE_FIX_FIXTURE = "spec/fixtures/UnitEventListener_prefix.lua"

local POLYMORPH = 118    -- RETAIL_CC: polymorph
local CHEAP_SHOT = 1833  -- RETAIL_CC: stun
local REJUVENATION = 774 -- not crowd control

local ns, calls

-- Load the listener with a fresh namespace and module state, record
-- AuraListener.OnAuraApplied calls, and register events.
-- opts.listenerPath loads another revision of the listener in its TOC slot;
-- opts.cleuRestricted defaults to true (retail Midnight).
local function Setup(opts)
    opts = opts or {}
    local listenerPath = opts.listenerPath
    M.reset()
    M.SetUnit("player", { guid = H.PLAYER_GUID, name = "Tester" })
    _G.WOW_PROJECT_MAINLINE = 1
    _G.WOW_PROJECT_ID = 1

    ns = H.newNamespace({ capabilities = { cleuRestricted = opts.cleuRestricted ~= false } })
    H.load(ns, FILES, listenerPath and { [LISTENER] = listenerPath } or nil)

    calls = {}
    ns.AuraListener.OnAuraApplied = function(...)
        calls[#calls + 1] = { n = select("#", ...), ... }
    end
    ns.UnitEventListener.Initialize(ns.Addon)
end

local function Aura(id, spellId, isHarmful)
    return { auraInstanceID = id, spellId = spellId, isHarmful = isHarmful, name = "Spell " .. tostring(id) }
end

local function FireAura(updateInfo, unit)
    E.fireUnit("UNIT_AURA", unit or "player", updateInfo)
end

local function SetHarmful(list)
    M.SetUnitAuras("player", "HARMFUL", list)
end

describe("UnitEventListener UNIT_AURA", function()
    before_each(function()
        Setup()
    end)

    after_each(function()
        M.reset()
    end)

    it("uses real CC data for the fixture spells", function()
        assert.is_not_nil(ns.AuraListener.CC_TYPE[POLYMORPH])
        assert.is_not_nil(ns.AuraListener.CC_TYPE[CHEAP_SHOT])
        assert.is_nil(ns.AuraListener.CC_TYPE[REJUVENATION])
    end)

    describe("plain payload", function()
        it("translates a harmful CC aura into OnAuraApplied on the player", function()
            local aura = Aura(1, POLYMORPH, true)
            aura.sourceUnit = "player"
            FireAura({ addedAuras = { aura } })

            assert.are.equal(1, #calls)
            local args = calls[1]
            assert.are.equal(H.PLAYER_GUID, args[1])
            assert.are.equal(H.PLAYER_GUID, args[5])
            assert.are.equal("Tester", args[6])
            assert.are.same({ spellId = POLYMORPH, spellName = "Spell 1", auraType = "DEBUFF" }, args[9])
        end)

        it("ignores non-harmful and non-CC auras", function()
            FireAura({
                addedAuras = {
                    Aura(1, POLYMORPH, false),
                    Aura(2, REJUVENATION, true),
                }
            })

            assert.are.equal(0, #calls)
        end)

        it("ignores a payload without addedAuras", function()
            FireAura({ isFullUpdate = true })

            assert.are.equal(0, #calls)
        end)
    end)

    describe("secret payload", function()
        it("falls back to C_UnitAuras.GetUnitAuras when addedAuras is secret", function()
            local scan = spy.on(C_UnitAuras, "GetUnitAuras")

            assert.has_no.errors(function()
                FireAura({ addedAuras = S.new({}) })
            end)

            assert.spy(scan).was.called_with("player", "HARMFUL")
            scan:revert()
        end)

        it("falls back to C_UnitAuras.GetUnitAuras when updateInfo itself is secret", function()
            local scan = spy.on(C_UnitAuras, "GetUnitAuras")

            assert.has_no.errors(function()
                FireAura(S.new({ addedAuras = { Aura(1, POLYMORPH, true) } }))
            end)

            assert.spy(scan).was.called_with("player", "HARMFUL")
            assert.are.equal(0, #calls)
            scan:revert()
        end)

        it("does not announce a CC already on the player when the listener initialized", function()
            SetHarmful({ Aura(1, POLYMORPH, true) })
            ns.UnitEventListener.Initialize(ns.Addon) -- login/reload with CC active

            FireAura({ addedAuras = S.new({}) })
            assert.are.equal(0, #calls)
        end)

        it("announces a CC applied before the first secret payload", function()
            SetHarmful({ Aura(1, POLYMORPH, true) })
            FireAura({ addedAuras = S.new({}) })

            assert.are.equal(1, #calls)
            assert.are.equal(POLYMORPH, calls[1][9].spellId)
        end)

        it("does not re-announce an aura the plain path already announced", function()
            FireAura({ addedAuras = { Aura(1, POLYMORPH, true) } })
            assert.are.equal(1, #calls)

            SetHarmful({ Aura(1, POLYMORPH, true) })
            FireAura({ addedAuras = S.new({}) })
            assert.are.equal(1, #calls)
        end)

        it("announces a CC that appears after earlier scans exactly once", function()
            SetHarmful({ Aura(1, POLYMORPH, true) })
            ns.UnitEventListener.Initialize(ns.Addon)
            FireAura({ addedAuras = S.new({}) })
            assert.are.equal(0, #calls)

            SetHarmful({ Aura(1, POLYMORPH, true), Aura(2, CHEAP_SHOT, true) })
            FireAura({ addedAuras = S.new({}) })
            assert.are.equal(1, #calls)
            assert.are.equal(CHEAP_SHOT, calls[1][9].spellId)

            FireAura(S.new({}))
            assert.are.equal(1, #calls)
        end)

        it("skips auras whose spellId or isHarmful is secret", function()
            assert.has_no.errors(function()
                FireAura({
                    addedAuras = {
                        Aura(1, S.new(POLYMORPH), true),
                        Aura(2, CHEAP_SHOT, S.new(true)),
                    }
                })
            end)
            assert.are.equal(0, #calls)

            SetHarmful({})
            FireAura({ addedAuras = S.new({}) })
            SetHarmful({ Aura(3, S.new(POLYMORPH), true), Aura(4, CHEAP_SHOT, S.new(true)) })
            assert.has_no.errors(function()
                FireAura({ addedAuras = S.new({}) })
            end)
            assert.are.equal(0, #calls)
        end)

        it("skips secret aura entries and a secret GetUnitAuras result", function()
            assert.has_no.errors(function()
                FireAura({ addedAuras = { S.new({}) } })
            end)

            SetHarmful(S.new({}))
            assert.has_no.errors(function()
                FireAura({ addedAuras = S.new({}) })
            end)
            assert.are.equal(0, #calls)
        end)
    end)

    describe("guards", function()
        it("ignores UNIT_AURA for units other than the player", function()
            E.fire("UNIT_AURA", "target", { addedAuras = { Aura(1, POLYMORPH, true) } })
            FireAura({ addedAuras = { Aura(2, POLYMORPH, true) } }, "target")

            assert.are.equal(0, #calls)
        end)

        it("ignores UNIT_AURA before playerGUID is known", function()
            ns.playerGUID = nil
            FireAura({ addedAuras = { Aura(1, POLYMORPH, true) } })

            assert.are.equal(0, #calls)
        end)

        it("registers nothing when CLEU is not restricted", function()
            Setup({ cleuRestricted = false })
            FireAura({ addedAuras = { Aura(1, POLYMORPH, true) } })

            assert.are.equal(0, #calls)
        end)
    end)
end)

describe("UnitEventListener secret addedAuras regression", function()
    setup(function()
        local file = assert(io.open(PRE_FIX_FIXTURE, "r"))
        local source = file:read("*a")
        file:close()
        assert.truthy(source:find("ipairs(addedAuras)", 1, true), "pre-fix listener must iterate addedAuras")
        assert.falsy(source:find("issecretvalue", 1, true), "pre-fix listener must not handle secrets")
    end)

    teardown(function()
        M.reset()
    end)

    it("pre-fix listener raises on a secret addedAuras payload", function()
        Setup({ listenerPath = PRE_FIX_FIXTURE })

        local ok, err = pcall(FireAura, { addedAuras = S.new({}) })
        assert.is_false(ok)
        assert.truthy(tostring(err):find("bad argument #1 to 'ipairs' (table expected, got secret)", 1, true), err)
    end)

    it("current listener handles the same payload without raising", function()
        Setup()

        assert.has_no.errors(function()
            FireAura({ addedAuras = S.new({}) })
        end)
    end)
end)
