--!nonstrict
-- micring bar widget: the recorder's state as a glyph, plus a label while a
-- hold runs (its elapsed time, as reported in the status JSON `text`).
--
-- The stream is `micring status --follow`: one JSON object per change,
-- {"class", "text", "tooltip", "holding"}.
--
--   recording     player-record, error colour
--   holding       player-record, error colour, elapsed time as the label
--   transcribing  sparkles, secondary colour
--   stalled       alert-triangle, error colour
--   stopped       player-stop, dim
--
-- Left click toggles the recorder, right click transcribes the last five
-- minutes (or stops a running hold), middle click opens the panel.

local STREAM_CMD = "micring status --follow"
local UPDATE_INTERVAL_MS = 5000
-- Never restart the stream more often than this: processMatches only notices a
-- dead stream from update(), so a tight loop would respawn it every tick.
local RESTART_BACKOFF_MS = 15000

local STYLES = {
  recording = { glyph = "player-record", color = "error" },
  holding = { glyph = "player-record", color = "error" },
  transcribing = { glyph = "sparkles", color = "secondary" },
  stalled = { glyph = "alert-triangle", color = "error" },
  stopped = { glyph = "player-stop", color = "outline_variant" },
}
local FALLBACK = { glyph = "player-stop", color = "outline_variant" }

local state = "unknown"
local label = ""
local tooltip = ""
local holding = false
local streamStartedMs = 0

local function render()
  local style = STYLES[state] or FALLBACK
  barWidget.setGlyph(style.glyph)
  barWidget.setGlyphColor(style.color)
  barWidget.setColor(style.color)
  barWidget.setText(label)
  barWidget.setTooltip(tooltip)
end

local function apply(payload)
  if type(payload) ~= "table" then
    return
  end
  if type(payload.class) == "string" and payload.class ~= "" then
    state = payload.class
  else
    state = "unknown"
  end
  -- Read the explicit boolean rather than inferring it from the class: while a
  -- hold is transcribing the class is "transcribing" but right click must still
  -- mean "stop the hold".
  holding = payload.holding == true
  label = type(payload.text) == "string" and payload.text or ""
  tooltip = type(payload.tooltip) == "string" and payload.tooltip or ""
  render()
end

local function handleLine(line)
  if type(line) ~= "string" then
    return
  end
  local trimmed = noctalia.string.trim(line)
  if trimmed == "" then
    return
  end
  local payload, err = noctalia.json.decode(trimmed)
  if payload == nil then
    noctalia.log("micring: could not decode status line: " .. tostring(err))
    return
  end
  apply(payload)
end

local function startStream()
  streamStartedMs = noctalia.nowMs()
  if not noctalia.runStream(STREAM_CMD, handleLine) then
    noctalia.log("micring: could not start the status stream")
  end
end

function update()
  noctalia.setUpdateInterval(UPDATE_INTERVAL_MS)
  noctalia.processMatches(function(matched)
    if matched == true then
      return
    end
    if noctalia.nowMs() - streamStartedMs < RESTART_BACKOFF_MS then
      return
    end
    startStream()
  end, "micring", "--follow")
end

function onClick()
  if not noctalia.commandExists("micring") then
    noctalia.notifyError(noctalia.tr("title"), "micring was not found on PATH")
    return
  end
  noctalia.runAsync({ "micring", "toggle" })
end

function onRightClick()
  if holding then
    noctalia.runAsync({ "micring", "hold", "stop" })
  else
    noctalia.runAsync({ "micring", "transcribe", "300" })
  end
end

function onMiddleClick()
  noctalia.togglePanel("john/micring:panel")
end

function onIpc(event, _payload)
  if event == "refresh" then
    render()
  end
end

if noctalia.commandExists("micring") then
  startStream()
else
  state = "stopped"
  tooltip = "micring was not found on PATH"
end
render()
