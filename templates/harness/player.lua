-- OMWTest harness — PLAYER context script.
-- Safety init (god mode) + executes driver commands from the global-side harness
-- via storage globalSection('OMWTest').cmd = {seq, action, ...}.
-- Commands: attack{frames} | damage{health,fatigue,source} | cast{spell} | god{on} | screenshot
-- Reports UI mode changes and player-side events back via core.sendGlobalEvent.

local core    = require('openmw.core')
local types   = require('openmw.types')
local debug   = require('openmw.debug')
local storage = require('openmw.storage')
local ui      = require('openmw.ui')
local I       = require('openmw.interfaces')

local self_ = require('openmw.self')
local Actor = types.Actor

local sec = storage.globalSection('OMWTest')

local lastSeq = 0
local driverFrames = 0
local driving = false
local combatOverrideSet = false
local lastUiMode = nil

local function onInit()
    if not debug.isGodMode() then
        debug.toggleGodMode() -- fresh new-game spawns in an unsafe cell; default to god mode
    end
end

local function runCmd(cmd)
    if cmd.action == 'attack' then
        Actor.setStance(self_, Actor.STANCE.Weapon)
        driving = true
        driverFrames = cmd.frames or 30
    elseif cmd.action == 'cast' then
        -- one frame of use in Spell stance = exactly one cast attempt
        Actor.setSelectedSpell(self_, cmd.spell)
        Actor.setStance(self_, Actor.STANCE.Spell)
        driving = true
        driverFrames = 1
    elseif cmd.action == 'damage' then
        -- deterministic self-damage (no combat physics); exercises onHit handlers
        local dmg = {}
        if cmd.health then dmg.health = cmd.health end
        if cmd.fatigue then dmg.fatigue = cmd.fatigue end
        Actor._onHit(self_, { damage = dmg, successful = true, sourceType = cmd.source or 'magic' })
    elseif cmd.action == 'god' then
        local want = cmd.on and true or false
        if debug.isGodMode() ~= want then debug.toggleGodMode() end
    elseif cmd.action == 'screenshot' then
        debug.takeScreenshot()
    else
        core.sendGlobalEvent('omwtest_event', { type = 'cmdUnknown', data = tostring(cmd.action) })
    end
end

local function onUpdate()
    -- take over combat controls from the built-in playercontrols script (best effort:
    -- it may not be registered on our first frames)
    if not combatOverrideSet and I.Controls then
        local ok = pcall(function() I.Controls.overrideCombatControls(true) end)
        if ok then combatOverrideSet = true end
    end

    local cmd = sec:get('cmd')
    if type(cmd) == 'table' and type(cmd.seq) == 'number' and cmd.seq > lastSeq then
        lastSeq = cmd.seq
        runCmd(cmd)
    end

    if driving then
        self_.controls.use = self_.ATTACK_TYPE.Any
        driverFrames = driverFrames - 1
        if driverFrames <= 0 then
            driving = false
            self_.controls.use = self_.ATTACK_TYPE.NoAttack
            Actor.setStance(self_, Actor.STANCE.Nothing)
        end
    elseif self_.controls.use ~= self_.ATTACK_TYPE.NoAttack then
        -- something else (e.g. a test mod under test) set use; leave it alone
    end

    -- report top UI mode on change (stack[1] = bottom, stack[#stack] = current)
    local stack = ui._getUiModeStack()
    local top = stack and stack[#stack] or nil
    if top ~= lastUiMode then
        lastUiMode = top
        core.sendGlobalEvent('omwtest_ui', top or '')
    end
end

-- stringify objects so event data survives serialization across script contexts
local function plain(v, depth)
    depth = depth or 0
    if depth > 3 then return tostring(v) end
    local t = type(v)
    if t == 'table' then
        local out = {}
        for k, val in pairs(v) do out[tostring(k)] = plain(val, depth + 1) end
        return out
    elseif t == 'userdata' or t == 'function' or t == 'thread' then
        return tostring(v)
    end
    return v
end

local function fwd(name, data)
    core.sendGlobalEvent('omwtest_event', { type = name, data = plain(data) })
end

return {
    engineHandlers = {
        onInit = onInit,
        onUpdate = onUpdate,
    },
    -- events the engine sends to this object's scripts (see LuaManager::sendLocalEvent)
    eventHandlers = {
        Hit = function(data) fwd('hit', data) end,
        DialogueResponse = function(data) fwd('dialogueResponse', data) end,
        ApplyMagicEffects = function(data) fwd('applyMagicEffects', data) end,
        Died = function() fwd('died', {}) end,
    },
}
