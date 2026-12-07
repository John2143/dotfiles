--!nonstrict
-- Camera snapshot panel: one Home Assistant camera, refreshed every 2 s while the
-- panel is open. `hass-camera-snapshot` (nixos/modules/noctalia.nix) fetches
-- /api/camera_proxy with the agenix token and prints the path of a fresh JPEG;
-- every fetch gets a new filename because ui.image reloads only on a path change.
local ENTITY = "camera.front_door_fluent"
local TITLE = "Front Porch"
local REFRESH_SECONDS = 2

local imagePath = nil
local failed = false
local fetching = false
local open = false
local ticks = 0

local function render()
  local body
  if imagePath ~= nil then
    body = ui.image({ path = imagePath, width = 616, height = 462, radius = 8, fit = "contain" })
  else
    body = ui.label({ text = failed and "Snapshot failed" or "Loading…", color = "on_surface_variant" })
  end
  panel.render(ui.column({ gap = 10, padding = 12 }, {
    ui.label({ text = TITLE, fontWeight = "bold" }),
    body,
  }))
end

local function fetch()
  if fetching then
    return
  end
  fetching = true
  noctalia.runAsync({ "hass-camera-snapshot", ENTITY }, function(result)
    fetching = false
    local path = noctalia.string.trim(result.stdout or "")
    if result.exitCode == 0 and path ~= "" then
      imagePath = path
      failed = false
    else
      failed = true
    end
    if open then
      render()
    end
  end, 12000)
end

function onOpen(_context)
  open = true
  panel.setWantsSecondTicks(true)
  ticks = 0
  render()
  fetch()
end

function onClose()
  open = false
end

function update()
  if not open then
    return
  end
  ticks = ticks + 1
  if ticks % REFRESH_SECONDS == 0 then
    fetch()
  end
end
