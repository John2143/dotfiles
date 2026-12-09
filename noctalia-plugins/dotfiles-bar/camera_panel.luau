--!nonstrict
-- Camera wall: a live view of every Home Assistant camera, PTZ by dragging on
-- the picture, and one-way audio.
--
-- The picture is a pixel stream produced by `hass-camera-feed`
-- (nixos/modules/hass-camera-feed.py): it opens a WebRTC session on the camera
-- through Home Assistant's embedded go2rtc and publishes decoded frames over a
-- unix socket. Dragging needs pointer coordinates, which only pixel streams
-- report, so the shell never sees a video codec and the panel never parses one.
-- HLS was tried first and dropped: Home Assistant serves 8 s segments, which
-- leaves the picture 10-15 s behind live and makes pan/tilt unusable.
--
-- PTZ goes through `hass-camera-ptz`, which calls reolink's `ptz_move` service
-- for cameras that accept a speed and presses the plain direction button
-- otherwise. Two-way talk is not exposed by the Home Assistant Reolink
-- integration; the Reolink app remains the only way to speak.

local CAMERAS = {
  {
    id = "camera.front_door_fluent",
    label = "Front Porch",
  },
  {
    id = "camera.front_gate_fluent",
    label = "Front Gate",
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
  },
  {
    id = "camera.side_yard_fluent",
    label = "Side Yard",
  },
  {
    id = "camera.garage_fluent_2",
    label = "Garage",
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
  },
}

local WIDTH = 720
local HEIGHT = 405
local REFRESH_LIMIT = 64
local DRAG_THRESHOLD = 0.02
local REPEAT_MS = 200
local WATCHDOG_TICKS = 3
local MAX_RESTARTS = 5

local selected = 1
local socket = nil
local sequence = 0
local listening = false
local drag = nil
local restarts = 0
local missingTicks = 0
local errorText = ""
local wasReady = false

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

local function logPath()
  return (socket or "") .. ".log"
end

local function startFeed()
  sequence = sequence + 1
  socket = string.format("%s/%s-%d.sock", runtimeDir(), camera().id, sequence)
  missingTicks = 0
  wasReady = false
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
  noctalia.runAsync({ "hass-camera-listen", "--stop", camera().id })
  listening = false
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

local function render()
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
        if index == selected then
          return
        end
        stopAudio()
        stopFeed()
        selected = index
        restarts = 0
        errorText = ""
        startFeed()
        render()
      end,
    })
  end

  local ready = socket ~= nil and noctalia.fileExists(socket .. ".ready")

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
  else
    -- WebRTC start-up (go2rtc dialing the camera) takes several seconds.
    body = ui.label({ text = socket ~= nil and "Connecting to the camera…" or "Starting…", color = "on_surface_variant" })
  end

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
      tooltip = "One-way audio from the camera. Two-way talk still needs the Reolink app.",
      onClick = function()
        if listening then
          stopAudio()
        else
          noctalia.runAsync({ "hass-camera-listen", cam.id })
          listening = true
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
    body,
    ui.row({ align = "center", gap = 8 }, footer),
  }
  -- Chips go under the header, above the picture.
  for index = #chipRows, 1, -1 do
    table.insert(rows, 2, chipRows[index])
  end
  if errorText ~= "" then
    rows[#rows + 1] = ui.label({ text = errorText, fontSize = 10, color = "error", maxLines = 3 })
  end

  panel.render(ui.column({ gap = 10, padding = 12 }, rows))
end

function onOpen(_context)
  panel.setWantsSecondTicks(true)
  selected = selected or 1
  drag = nil
  restarts = 0
  -- A player left over from a previous open (or a crashed panel) would
  -- otherwise keep playing with nothing on screen showing it.
  stopAudio()
  startFeed()
  render()
end

function onClose()
  drag = nil
  stopAudio()
  stopFeed()
end

function update()
  if socket == nil then
    return
  end
  local ready = noctalia.fileExists(socket .. ".ready")
  if ready ~= wasReady then
    wasReady = ready
    render()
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
