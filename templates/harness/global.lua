-- OMWTest harness — GLOBAL context script.
-- Loads omwtest/case.lua, runs setup + tests in a coroutine across frames,
-- and emits [OMWTEST] marker lines that the runner converts to TAP.
-- Do not edit; cases use the ctx API documented in templates/harness/README.md.

local core    = require('openmw.core')
local world   = require('openmw.world')
local types   = require('openmw.types')
local util    = require('openmw.util')
local vfs     = require('openmw.vfs')
local async   = require('openmw.async')
local storage = require('openmw.storage')

local sec         = storage.globalSection('OMWTest')
-- frames allowed per test. Vision-loop tests (playbook 09) need wall time for
-- the agent to read screenshots and aim xdotool clicks: ~3600 frames covers a
-- minute or two of that at typical llvmpipe frame rates.
local FRAME_BUDGET  = 3600
local READY_TIMEOUT = 3600   -- frames to wait for world/player before giving up

local S = { phase = 'boot', frame = 0, waitFrames = 0, budget = 0, co = nil,
            testNo = 0, total = 0, fails = 0, uiMode = '', case = nil }

-- merged event log: global engine events + player-side events (via omwtest_event)
local events = {}
local function logEvent(name, data)
    events[#events + 1] = { type = name, frame = S.frame, data = data }
end

local function emit(fmt, ...) print(('[OMWTEST] ' .. fmt):format(...)) end

-- ---------------------------------------------------------------- ctx ------
local ctx = { world = world, types = types, core = core, util = util,
              vfs = vfs, async = async, events = events, player = nil }

function ctx.wait(n) coroutine.yield(n or 1) end

-- live MWScript global variables store: read g[id], write g[id] = v, pairs(g).
-- Some builds expose it only via the getGlobalVariables() accessor.
function ctx.globals()
  return world.mwscript.globals or world.mwscript.getGlobalVariables()
end

function ctx.objects(recordId) return world.getObjectsByRecordId(recordId, nil, true) end

function ctx.npc(recordId)
    for _, o in ipairs(ctx.objects(recordId)) do
        if o.type == types.NPC then return o end
    end
    return nil
end

local function inventory() return types.Actor.inventory(ctx.player) end

function ctx.inventory() return inventory() end
function ctx.countItem(recordId) return inventory():countOf(recordId) end
function ctx.findItem(recordId) return inventory():find(recordId) end

function ctx.addItem(recordId, count)
    local o = world.createObject(recordId, count or 1)
    o:moveInto(inventory())
    return o
end

function ctx.removeItem(recordId, count)
    for _ = 1, (count or 1) do
        local o = inventory():find(recordId)
        if not o then break end
        o:remove()
    end
end

-- teleport player; position optional (defaults to cell origin, on-ground snap)
function ctx.teleport(cellName, x, y, z)
    ctx.player:teleport(cellName, util.vector3(x or 0, y or 0, z or 0), { onGround = true })
end

-- wait for a logged event of the given type; returns its data table or nil.
-- covers: activate, useItem, dropped, placed (global) and hit, dialogueResponse,
-- applyMagicEffects, died (forwarded from the player script).
function ctx.waitForEvent(type, timeout)
    local seen = #events
    local left = timeout or FRAME_BUDGET
    while left > 0 do
        for i = seen + 1, #events do
            if events[i].type == type then return events[i].data end
        end
        coroutine.yield(1)
        left = left - 1
    end
    return nil
end

function ctx.advanceTime(hours) world.advanceTime(hours) end

-- standard actions (same code path as player input); effects apply next frame
function ctx.activate(obj) world._runStandardActivationAction(obj, ctx.player) end
function ctx.useItem(obj, force) world._runStandardUseAction(obj, ctx.player, force or false) end
function ctx.equip(obj) world._runStandardUseAction(obj, ctx.player, false) end

-- commands executed by the player-side script (templates/harness/player.lua)
local cmdSeq = 0
local function sendCmd(action, extra)
    cmdSeq = cmdSeq + 1
    local c = { seq = cmdSeq, action = action }
    for k, v in pairs(extra or {}) do c[k] = v end
    sec:set('cmd', c)
end

function ctx.attack(frames) sendCmd('attack', { frames = frames or 30 }) end
-- deterministic self-damage via _onHit (no combat physics); source: melee|ranged|magic
function ctx.applyDamage(health, fatigue, source)
    sendCmd('damage', { health = health, fatigue = fatigue, source = source or 'magic' })
end
function ctx.cast(spellId) sendCmd('cast', { spell = spellId }) end
function ctx.godMode(on) sendCmd('god', { on = on and true or false }) end
function ctx.screenshot() sendCmd('screenshot') end

-- player-side state (updated via omwtest_ui / omwtest_event global events)
function ctx.uiMode() return S.uiMode end

-- stats & magic queries (live values; read after ctx.wait following an action)
-- NOTE: types.Actor.stats is a table of accessor functions taking the object:
--   types.Actor.stats.dynamic.health(obj).current  etc.
local function pdyn(name) return types.Actor.stats.dynamic[name](ctx.player) end
function ctx.health()  return pdyn('health').current end
function ctx.magicka() return pdyn('magicka').current end
function ctx.fatigue() return pdyn('fatigue').current end
function ctx.activeEffect(effectId, arg)
    return types.Actor.activeEffects(ctx.player):getEffect(effectId, arg)
end
function ctx.isSpellActive(spellId)
    return types.Actor.activeSpells(ctx.player):isSpellActive(spellId)
end

-- dialogue record inspection (no UI involved).
-- returns the ESM::Dialogue record: .infos is an array of DialInfo with
-- .text, .id, .conditions (array), .resultScript; nil if no such topic.
function ctx.dialogueRecord(npcIdOrObj)
    local id = type(npcIdOrObj) == 'string' and npcIdOrObj or npcIdOrObj.id
    return core.dialogue.topic.records[id]
end

-- ---------------------------------------------------------------- runner ---
local function failSetup(msg)
    emit('plan 1')
    emit('not ok 1 - setup: %s', msg)
    S.phase = 'quit'
end

local function startTest(i, spec)
    S.testNo = i
    S.budget = FRAME_BUDGET
    S.co = coroutine.create(function()
        local ok, err = pcall(spec.run, ctx)
        if ok then
            emit('ok %d - %s', i, spec.name)
        else
            emit('not ok %d - %s', i, spec.name)
            emit('diag %d: %s', i, tostring(err))
            S.fails = S.fails + 1
        end
    end)
end

-- resume the current coroutine; returns true if it is still alive
local function step()
    if S.waitFrames > 0 then
        S.waitFrames = S.waitFrames - 1
        return true
    end
    local co = S.co
    if not co or coroutine.status(co) ~= 'suspended' then return false end
    local ok, arg = coroutine.resume(co)
    if type(arg) == 'number' and ok then
        S.waitFrames = arg
        S.budget = S.budget - math.max(1, arg)
        if S.budget <= 0 and coroutine.status(co) == 'suspended' then
            if S.phase == 'setup' then
                failSetup('timed out after ' .. FRAME_BUDGET .. ' frames')
            else
                emit('not ok %d - (test timed out after %d frames)', S.testNo, FRAME_BUDGET)
                emit('diag %d: test did not finish within frame budget', S.testNo)
                S.fails = S.fails + 1
            end
            S.co = nil
        end
        return true
    end
    if not ok then
        if S.phase == 'setup' then
            failSetup(tostring(arg))
        else
            emit('not ok %d - (harness error: %s)', S.testNo, tostring(arg))
            S.fails = S.fails + 1
        end
        S.co = nil
        return false
    end
    S.co = nil -- finished normally
    return false
end

local function nextTest()
    local case = S.case
    if not case then return end
    S.testNo = S.testNo + 1
    if S.testNo <= #case.tests then
        startTest(S.testNo, case.tests[S.testNo])
    else
        emit('done')
        S.phase = 'quit'
        S.waitFrames = 5 -- let the log flush before quitting
    end
end

local function onUpdate()
    S.frame = S.frame + 1
    if S.player == nil then
        local p = world.players[1]
        if not p then
            if S.frame > READY_TIMEOUT then failSetup('player never appeared') end
            return
        end
        S.player = p
        ctx.player = p
        logEvent('ready', 'harness started, player=' .. tostring(p))
    end

    if S.phase == 'boot' then
        local f = vfs.open('omwtest/case.lua')
        if not f then failSetup('cannot open omwtest/case.lua'); return end
        local code = f:read('*a')
        f:close()
        local ok, err = pcall(function()
            local fn = util.loadCode(code, _G)
            local t = fn()
            if type(t) ~= 'table' or type(t.tests) ~= 'table' then
                error('case must return a table with .tests')
            end
            S.total = #t.tests
            emit('plan %d', S.total)
            S.case = t
        end)
        if not ok then failSetup(tostring(err)); return end
        S.phase = 'setup'
        S.budget = FRAME_BUDGET
        local setupFn = S.case.setup  -- optional
        S.co = coroutine.create(function()
            if not setupFn then return end
            local ok, err = pcall(setupFn, ctx)
            if not ok then error('setup failed: ' .. tostring(err)) end
        end)
    elseif S.phase == 'quit' then
        if S.waitFrames > 0 then
            S.waitFrames = S.waitFrames - 1
        elseif not S.quitRequested then
            S.quitRequested = true
            core.quit()
        end
    else -- setup / test
        if step() then return end
        if S.phase == 'quit' then return end -- failed inside step()
        nextTest()
    end
end

return {
    engineHandlers = {
        onUpdate = onUpdate,
        onNewGame = function() logEvent('newGame', 'world ready') end,
        onActivate = function(obj, actor) logEvent('activate', { obj = tostring(obj), actor = tostring(actor) }) end,
        _onUseItem = function(obj, actor, force) logEvent('useItem', { obj = tostring(obj), actor = tostring(actor), force = force }) end,
        onDropped = function(obj, actor) logEvent('dropped', { obj = tostring(obj) }) end,
        onPlaced = function(obj, actor) logEvent('placed', { obj = tostring(obj) }) end,
    },
    eventHandlers = {
        omwtest_ui = function(mode) S.uiMode = mode or '' end,
        omwtest_event = function(data)
            if type(data) == 'table' then logEvent(data.type or 'player', data.data) end
        end,
    },
}
