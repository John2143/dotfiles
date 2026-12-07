--!nonstrict
-- Eight Sleep bed climate indicator: a read-only twin of thermostat.luau, fed by
-- the same `hass-thermostat-status` helper with the entity and tooltip label
-- passed as arguments. No macropad key drives the bed, so it has no actions.
local status = require("./lib/waybar_json.luau")

local ENTITY = "climate.john_s_eight_sleep_side_climate"

local COLORS = {
  heating = "secondary",
  cooling = "primary",
  off = "outline_variant",
  error = "error",
}

local polling = false

local function poll()
  if polling then
    return
  end
  polling = true
  noctalia.runAsync({ "hass-thermostat-status", ENTITY, "Bed" }, function(result)
    polling = false
    status.applyImperative(status.parse(result.stdout), COLORS, "on_surface", false)
  end)
end

function update()
  noctalia.setUpdateInterval(noctalia.getConfig("thermostat_interval"))
  barWidget.setGlyph("bed")
  poll()
end

function onIpc(event)
  if event == "refresh" then
    poll()
  end
end
