--!nonstrict
-- Camera wall: a live view of every Home Assistant camera, PTZ by dragging on
-- the picture, one-way audio and named preset positions.
--
-- The picture is a pixel stream produced by `hass-camera-feed`
-- (nixos/modules/hass-camera-feed.py): it opens a WebRTC session on the camera
-- through Home Assistant's embedded go2rtc and publishes decoded frames over a
-- unix socket. Dragging needs pointer coordinates, which only pixel streams
-- report, so the shell never sees a video codec and the panel never parses one.
-- HLS was tried first and dropped: Home Assistant serves 8 s segments, which
-- leaves the picture 10-15 s behind live and makes pan/tilt unusable.
--
-- Opening the panel must feel instant, but go2rtc needs several seconds to dial
-- a camera. Two things hide that: the feed for the selected camera keeps
-- running after the panel closes, so reopening the same camera finds live
-- frames already flowing; and the feed writes its latest frame to
-- `<runtime>/<entity>.jpg` every few seconds, so any camera that has been
-- watched paints its last scene immediately while its session connects.
--
-- Audio arrives over its own WebRTC session (`hass-camera-listen`) and is played
-- by `paplay`; the panel reads the player's marker file to keep the button
-- truthful. PTZ goes through `hass-camera-ptz`, presets through
-- `hass-camera-preset`, floodlights through `hass-camera-light`, and the
-- camera's guard ("monitor") position through the same press action. Two-way
-- talk is not exposed by the Home Assistant Reolink integration; the Reolink app
-- remains the only way to speak.

local CAMERAS = {
  {
    id = "camera.front_door_fluent",
    label = "Front Porch",
  },
  {
    id = "camera.front_gate_fluent",
    label = "Front Gate",
    preset = "select.front_gate_ptz_preset",
    light = "light.front_gate_floodlight",
    guard = "button.front_gate_guard_go_to",
    ptz = {
      left = "button.front_gate_ptz_left",
      right = "button.front_gate_ptz_right",
      up = "button.front_gate_ptz_up",
      down = "button.front_gate_ptz_down",
      stop = "button.front_gate_ptz_stop",
      speed = true,
    },
  },
  {
    id = "camera.front_driveway_fluent",
    label = "Driveway",
    light = "light.front_driveway_floodlight",
  },
  {
    id = "camera.side_yard_fluent",
    label = "Side Yard",
    light = "light.side_yard_floodlight",
  },
  {
    id = "camera.garage_fluent_2",
    label = "Garage",
    preset = "select.garage_ptz_preset_2",
    guard = "button.garage_guard_go_to_2",
    ptz = {
      left = "button.garage_ptz_left_2",
      right = "button.garage_ptz_right_2",
      up = "button.garage_ptz_up_2",
      down = "button.garage_ptz_down_2",
      stop = "button.garage_ptz_stop_2",
      speed = false,
    },
  },
  {
    id = "camera.back_yard_fluent_2",
    label = "Back Yard",
    light = "light.back_yard_floodlight_2",
  },
}

local WIDTH = 720
local HEIGHT = 405
local REFRESH_LIMIT = 64
local DRAG_THRESHOLD = 0.02
local REPEAT_MS = 200
local WATCHDOG_TICKS = 3
local STALL_TICKS = 3
local MAX_RESTARTS = 5

local selected = 1
local socket = nil
local sequence = 0
local listening = false
local listenPendingUntil = 0
local drag = nil
local restarts = 0
local missingTicks = 0
local errorText = ""
local wasReady = false
local presets = {}
local presetToken = 0
local lights = {}
local lightToken = 0
local lastBeat = nil
local stallTicks = 0
local stalled = false
local render

local function camera()
  return CAMERAS[selected]
end

local function runtimeDir()
  local dir = noctalia.getenv("XDG_RUNTIME_DIR")
  if type(dir) ~= "string" or dir == "" then
    local data = noctalia.pluginDataDir()
    dir = (type(data) == "string" and data or "/tmp") .. "/run"
  end
  return dir .. "/noctalia-camera"
end

local function stateDir()
  -- Persistent, unlike XDG_RUNTIME_DIR: the still must survive a reboot.
  local dir = noctalia.getenv("XDG_STATE_HOME")
  if type(dir) ~= "string" or dir == "" then
    local home = noctalia.getenv("HOME")
    dir = (type(home) == "string" and home ~= "" and home or "/tmp") .. "/.local/state"
  end
  return dir .. "/noctalia-camera"
end

local function stillPath(cam)
  -- Written by the feed every few seconds; the panel paints it until frames flow.
  return stateDir() .. "/" .. cam.id .. ".jpg"
end

-- The still only bridges the seconds a WebRTC session takes to dial. A frame from
-- another time of day reads as a lie (daylight flashing over a night view), so one
-- older than the feed's 10-minute idle retirement is not shown at all.
local STILL_MAX_AGE = 600

local function freshStill(cam)
  local path = stillPath(cam)
  local ok, info = pcall(noctalia.fileInfo, path)
  if not ok or type(info) ~= "table" or info.isDir then
    return nil
  end
  local now = os.time()
  local mtime = tonumber(info.mtime) or 0
  if mtime > now then
    -- Some hosts report milliseconds; a future stamp can only mean that.
    mtime = mtime / 1000
  end
  if now - mtime > STILL_MAX_AGE then
    return nil
  end
  return path
end

local function logPath()
  return (socket or "") .. ".log"
end

local function selectionPath()
  local dir = noctalia.pluginDataDir()
  if type(dir) ~= "string" then
    return nil
  end
  return dir .. "/camera-panel.json"
end

local function loadSelection()
  local path = selectionPath()
  if path == nil or not noctalia.fileExists(path) then
    return 1
  end
  local ok, decoded = pcall(noctalia.json.decode, noctalia.readFile(path) or "")
  if not ok or type(decoded) ~= "table" then
    return 1
  end
  local id = decoded.camera
  for index, entry in ipairs(CAMERAS) do
    if entry.id == id then
      return index
    end
  end
  return 1
end

local function saveSelection()
  local path = selectionPath()
  if path ~= nil then
    noctalia.writeFile(path, noctalia.json.encode({ camera = camera().id }))
  end
end

selected = loadSelection()

local function socketFor(cam)
  -- The feed's socket name starts with the entity id; the suffix is the attempt.
  return socket ~= nil and string.find(socket, "/" .. cam.id .. "-", 1, true) ~= nil and noctalia.fileExists(socket)
end

local function startFeed()
  sequence = sequence + 1
  socket = string.format("%s/%s-%d.sock", runtimeDir(), camera().id, sequence)
  missingTicks = 0
  wasReady = false
  lastBeat = nil
  stallTicks = 0
  stalled = false
  noctalia.runAsync({ "hass-camera-feed", camera().id, socket })
end

local function stopFeed()
  if socket ~= nil then
    noctalia.runAsync({ "hass-camera-feed", "--stop", socket })
    socket = nil
  end
end

local function stopAudio()
  -- Unconditional: the player lives outside this panel's state, so a stale one
  -- (panel closed while the sound was still running) must be stoppable too.
  noctalia.runAsync({ "hass-camera-listen", "--stop" })
  listening = false
  listenPendingUntil = 0
end

local function ptzStop()
  local ptz = camera().ptz
  if ptz == nil then
    return
  end
  noctalia.runAsync({ "hass-camera-ptz", "press", ptz.stop })
end

local function ptzMove(direction, speed)
  local ptz = camera().ptz
  if ptz == nil or ptz[direction] == nil then
    return
  end
  if ptz.speed then
    noctalia.runAsync({ "hass-camera-ptz", "move", ptz[direction], tostring(speed) })
  else
    -- Fixed-speed cameras: one press starts the movement, stop ends it.
    noctalia.runAsync({ "hass-camera-ptz", "press", ptz[direction] })
  end
end

local function fetchPresets(cam)
  if cam.preset == nil then
    return
  end
  presetToken = presetToken + 1
  local token = presetToken
  noctalia.runAsync({ "hass-camera-preset", cam.preset }, function(result)
    if token ~= presetToken then
      return
    end
    local decoded = nil
    if result.exitCode == 0 then
      local ok, value = pcall(noctalia.json.decode, noctalia.string.trim(result.stdout or ""))
      if ok and type(value) == "table" then
        decoded = value
      end
    end
    presets[cam.id] = decoded
    render()
  end)
end

local function fetchLight(cam)
  if cam.light == nil then
    return
  end
  lightToken = lightToken + 1
  local token = lightToken
  noctalia.runAsync({ "hass-camera-light", cam.light }, function(result)
    if token ~= lightToken then
      return
    end
    local state = nil
    if result.exitCode == 0 then
      local ok, value = pcall(noctalia.json.decode, noctalia.string.trim(result.stdout or ""))
      if ok and type(value) == "table" then
        state = value.state
      end
    end
    lights[cam.id] = state
    render()
  end)
end

local function switchTo(index)
  if index == selected then
    return
  end
  stopAudio()
  stopFeed()
  selected = index
  restarts = 0
  errorText = ""
  drag = nil
  saveSelection()
  startFeed()
  fetchPresets(camera())
  fetchLight(camera())
  render()
end

render = function()
  local cam = camera()

  local chips = {}
  for index, entry in ipairs(CAMERAS) do
    chips[index] = ui.button({
      key = entry.id,
      text = entry.label,
      variant = index == selected and "primary" or "ghost",
      controlSize = "sm",
      fontSize = 11,
      onClick = function()
        switchTo(index)
      end,
    })
  end

  local ready = socket ~= nil and noctalia.fileExists(socket .. ".ready")
  local still = freshStill(cam)

  local body
  if socket ~= nil and ready then
    body = ui.pixelStream({
      key = socket,
      path = socket,
      width = WIDTH,
      height = HEIGHT,
      radius = 8,
      fit = "contain",
      onPointerDown = function(x, y)
        if cam.ptz == nil then
          return
        end
        drag = { x0 = tonumber(x) or 0, y0 = tonumber(y) or 0, direction = nil, at = noctalia.nowMs() }
      end,
      onPointerMove = function(x, y)
        if drag == nil then
          return
        end
        local dx = (tonumber(x) or 0) - drag.x0
        local dy = (tonumber(y) or 0) - drag.y0
        local distance = math.sqrt(dx * dx + dy * dy)
        if distance < DRAG_THRESHOLD then
          return
        end
        local direction
        if math.abs(dx) >= math.abs(dy) then
          direction = dx > 0 and "right" or "left"
        else
          direction = dy > 0 and "down" or "up"
        end
        -- A fresh direction always goes out. Speed-capable cameras also get the
        -- same direction repeated at a modest rate (the camera keeps moving, and
        -- a faster drag raises the speed); fixed-speed cameras press once.
        local changed = direction ~= drag.direction
        local repeat_due = cam.ptz.speed and noctalia.nowMs() - drag.at >= REPEAT_MS
        if changed or repeat_due then
          local speed = math.max(8, math.min(REFRESH_LIMIT, math.floor(distance * 120)))
          drag.direction = direction
          drag.at = noctalia.nowMs()
          ptzMove(direction, speed)
        end
      end,
      onPointerUp = function()
        if drag ~= nil then
          ptzStop()
          drag = nil
        end
      end,
      onPointerCancel = function()
        if drag ~= nil then
          ptzStop()
          drag = nil
        end
      end,
    })
  elseif still ~= nil then
    -- A recent frame: a live session takes seconds, a still does not.
    body = ui.column({ gap = 4 }, {
      ui.image({ key = cam.id .. ":still", path = still, width = WIDTH, height = HEIGHT, radius = 8, fit = "contain" }),
      ui.label({ text = "Last frame — connecting…", fontSize = 10, color = "on_surface_variant" }),
    })
  else
    -- First sight of this camera: WebRTC start-up (go2rtc dialing the camera)
    -- takes several seconds, and there is nothing cached to show yet.
    body = ui.label({ text = socket ~= nil and "Connecting to the camera…" or "Starting…", color = "on_surface_variant" })
  end

  local presetRows = {}
  local entry = presets[cam.id]
  if entry ~= nil and entry.state ~= "unavailable" and type(entry.options) == "table" and #entry.options > 0 then
    presetRows[#presetRows + 1] = ui.label({ text = "Presets", fontSize = 11, color = "on_surface_variant" })
    local group = {}
    for _, option in ipairs(entry.options) do
      group[#group + 1] = ui.button({
        key = cam.id .. ":" .. option,
        text = option,
        variant = "ghost",
        controlSize = "sm",
        fontSize = 10,
        disabled = not ready or stalled,
        onClick = function()
          noctalia.runAsync({ "hass-camera-preset", cam.preset, option })
        end,
      })
      if #group == 3 then
        presetRows[#presetRows + 1] = ui.row({ gap = 6 }, group)
        group = {}
      end
    end
    if #group > 0 then
      presetRows[#presetRows + 1] = ui.row({ gap = 6 }, group)
    end
  end

  local controls = {}
  if cam.guard ~= nil then
    controls[#controls + 1] = ui.button({
      key = cam.id .. ":guard",
      text = "Monitor point",
      variant = "ghost",
      controlSize = "sm",
      fontSize = 10,
      disabled = not ready or stalled,
      tooltip = "Return the camera to its guard position",
      onClick = function()
        noctalia.runAsync({ "hass-camera-ptz", "press", cam.guard })
      end,
    })
  end
  local lightState = lights[cam.id]
  if cam.light ~= nil and lightState ~= nil and lightState ~= "unavailable" then
    local on = lightState == "on"
    controls[#controls + 1] = ui.button({
      key = cam.id .. ":light",
      text = on and "Floodlight off" or "Floodlight on",
      variant = on and "primary" or "ghost",
      controlSize = "sm",
      fontSize = 10,
      disabled = not ready or stalled,
      tooltip = "Switch this camera's floodlight",
      onClick = function()
        -- Optimistic, then the helper's answer replaces it.
        lights[cam.id] = on and "off" or "on"
        noctalia.runAsync({ "hass-camera-light", cam.light, on and "off" or "on" }, function()
          fetchLight(cam)
        end)
        render()
      end,
    })
  end
  local controlRow = #controls > 0 and ui.row({ align = "center", gap = 6 }, controls) or nil

  local footer = {
    ui.label({
      text = cam.ptz ~= nil and "Drag on the picture to pan and tilt" or "This camera does not pan or tilt",
      fontSize = 11,
      color = "on_surface_variant",
      flexGrow = 1,
    }),
    ui.button({
      text = listening and "Stop audio" or "Listen",
      glyph = "volume",
      variant = listening and "primary" or "ghost",
      controlSize = "sm",
      fontSize = 11,
      disabled = not ready and not listening,
      tooltip = "Live audio from the camera. Two-way talk still needs the Reolink app.",
      onClick = function()
        if listening then
          stopAudio()
        else
          noctalia.runAsync({ "hass-camera-listen", cam.id })
          listening = true
          -- The player writes its marker on the first frame; until then the
          -- button stays optimistic instead of flickering back to "Listen".
          listenPendingUntil = noctalia.nowMs() + 20000
        end
        render()
      end,
    }),
    ui.button({
      text = "Snapshot",
      glyph = "camera",
      variant = "ghost",
      controlSize = "sm",
      fontSize = 11,
      onClick = function()
        noctalia.runAsync({ "hass-camera-snapshot", cam.id }, function(result)
          local path = noctalia.string.trim(result.stdout or "")
          if result.exitCode == 0 and path ~= "" then
            noctalia.runAsync({ "xdg-open", path })
          end
        end, 12000)
      end,
    }),
    ui.button({
      text = "Reconnect",
      glyph = "refresh",
      variant = "ghost",
      controlSize = "sm",
      fontSize = 11,
      onClick = function()
        stopFeed()
        restarts = 0
        errorText = ""
        startFeed()
        render()
      end,
    }),
  }

  -- Chips wrap three per row, so adding or dropping a camera needs no layout edit.
  local chipRows = {}
  for first = 1, #chips, 3 do
    local group = {}
    for index = first, math.min(first + 2, #chips) do
      group[#group + 1] = chips[index]
    end
    chipRows[#chipRows + 1] = ui.row({ gap = 6 }, group)
  end

  local rows = {
    ui.row({ align = "center", gap = 6 }, {
      ui.label({ text = "Cameras", fontWeight = "bold", flexGrow = 1 }),
      ui.button({
        text = "Home Assistant",
        glyph = "external-link",
        variant = "ghost",
        controlSize = "sm",
        fontSize = 11,
        onClick = function()
          noctalia.runAsync({ "xdg-open", "https://home.ts.2143.me" })
        end,
      }),
    }),
  }
  -- Chips go under the header, above the picture; presets below the picture.
  for _, row in ipairs(chipRows) do
    rows[#rows + 1] = row
  end
  rows[#rows + 1] = body
  for _, row in ipairs(presetRows) do
    rows[#rows + 1] = row
  end
  if controlRow ~= nil then
    rows[#rows + 1] = controlRow
  end
  rows[#rows + 1] = ui.row({ align = "center", gap = 8 }, footer)
  if stalled then
    rows[#rows + 1] = ui.label({ text = "Signal lost — reconnecting…", fontSize = 10, color = "error" })
  end
  if errorText ~= "" then
    rows[#rows + 1] = ui.label({ text = errorText, fontSize = 10, color = "error", maxLines = 3 })
  end

  panel.render(ui.column({ gap = 10, padding = 12 }, rows))
end

function onOpen(_context)
  panel.setWantsSecondTicks(true)
  drag = nil
  restarts = 0
  -- A player left over from a previous open (or a crashed panel) would
  -- otherwise keep playing with nothing on screen showing it.
  stopAudio()
  -- A feed kept warm since the last open already streams frames; starting a
  -- second one would pay the go2rtc dial-in again for nothing.
  if not socketFor(camera()) then
    startFeed()
  end
  fetchPresets(camera())
  fetchLight(camera())
  render()
end

function onClose()
  drag = nil
  stopAudio()
  -- The feed keeps running: reopening this camera then paints live frames at
  -- once. It exits by itself after ten minutes without a viewer, and the next
  -- open (or a camera switch) replaces it.
end

function update()
  -- The player writes audio.playing on its first frame and removes it on exit,
  -- so the button follows the process rather than the last click.
  local playing = noctalia.fileExists(runtimeDir() .. "/audio.playing")
  if playing then
    listenPendingUntil = 0
    if not listening then
      listening = true
      render()
    end
  elseif listening and noctalia.nowMs() >= listenPendingUntil then
    listening = false
    render()
  end

  if socket == nil then
    return
  end
  local ready = noctalia.fileExists(socket .. ".ready")
  if ready ~= wasReady then
    wasReady = ready
    stallTicks = 0
    stalled = false
    render()
  end
  if ready then
    local beat = tonumber(noctalia.string.trim(noctalia.readFile(socket .. ".beat") or ""))
    if beat ~= nil and beat ~= lastBeat then
      lastBeat = beat
      stallTicks = 0
      if stalled then
        stalled = false
        render()
      end
    elseif beat ~= nil then
      stallTicks = stallTicks + 1
      if stallTicks >= STALL_TICKS and not stalled then
        stalled = true
        render()
      end
    end
  end
  if noctalia.fileExists(socket) then
    missingTicks = 0
    return
  end
  missingTicks = missingTicks + 1
  if missingTicks < WATCHDOG_TICKS then
    return
  end
  if restarts >= MAX_RESTARTS then
    local detail = noctalia.readFile(logPath())
    errorText = "Camera feed stopped" .. (detail and (": " .. noctalia.string.trim(detail)) or "")
    return
  end
  restarts = restarts + 1
  startFeed()
  render()
end
