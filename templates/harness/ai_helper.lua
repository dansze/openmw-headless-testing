-- OMWTest harness — LOCAL context helper script (CUSTOM: attached at runtime).
-- Usage from a case (global context):
--     npc:addScript('omwtest/ai_helper.lua', { target = ctx.player, action = 'combat' })
-- initData: { target = <object>, action = 'combat'|'pursue' }
local self_ = require('openmw.self')

return {
    engineHandlers = {
        onInit = function(initData)
            if not (initData and initData.target) then return end
            local t = initData.target
            if initData.action == 'pursue' then
                self_._startAiPursue(t, true)
            else
                self_._startAiCombat(t, true) -- default: combat
            end
        end,
    },
}
