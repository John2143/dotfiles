--!nonstrict
-- micring panel: what the recorder is doing, the hold buttons, the two
-- transcription actions, and the source picker (microphone and app audio).
--
-- State comes from `micring status` and `micring sources`; every action writes
-- through `micring`, and the daemon reconciles the PipeWire links within two
-- seconds, so the panel never edits the graph itself.
local status = { class = "unknown", tooltip = "", holding = false, text = "" }
local sources = nil
local dirty = false
local ticks = 0

local render

local function decode(text)
  local body = (text or ""):match("^%s*(.-)%s*$")
  if body == "" then
    return nil
  end
  local ok, value = pcall(noctalia.json.decode, body)
  if ok and type(value) == "table" then
    return value
  end
  return nil
end

local function fetch()
  noctalia.runAsync({ "micring", "status" }, function(result)
    local value = decode(result and result.stdout)
    if value ~= nil then
      status = value
    end
    render()
  end)

  noctalia.runAsync({ "micring", "sources" }, function(result)
    local value = decode(result and result.stdout)
    if value ~= nil then
      sources = value
    end
    render()
  end)
end

local function act(argv)
  noctalia.runAsync(argv)
  dirty = true
end

local function sectionTitle(text)
  return ui.label({ text = text, fontSize = 11, fontWeight = "bold", color = "on_surface_variant" })
end

local function actionButton(text, argv, primary, grow)
  return ui.button({
    text = text,
    variant = primary and "primary" or "ghost",
    controlSize = "sm",
    flexGrow = grow and 1 or nil,
    onClick = function()
      act(argv)
    end,
  })
end

local function recorderRunning()
  return status.class ~= "stopped"
end

local function firstTooltipLine()
  local lines = {}
  for line in tostring(status.tooltip or ""):gmatch("[^\n]+") do
    if line:match("^%s*$") == nil then
      lines[#lines + 1] = line
    end
  end
  return lines[1] or ""
end

function render()
  local children = {
    ui.row({ align = "center", gap = 8 }, {
      ui.glyph({ name = "player-record", size = 18, color = "error" }),
      ui.label({ text = "micring", fontSize = 15, fontWeight = "bold", flexGrow = 1 }),
      ui.button({
        text = recorderRunning() and "Stop recorder" or "Start recorder",
        variant = recorderRunning() and "outline" or "primary",
        controlSize = "sm",
        onClick = function()
          act({ "micring", recorderRunning() and "stop" or "start" })
        end,
      }),
      ui.button({
        glyph = "x",
        variant = "ghost",
        controlSize = "sm",
        tooltip = "Close",
        onClick = function()
          panel.close()
        end,
      }),
    }),

    ui.label({
      text = firstTooltipLine() ~= "" and firstTooltipLine() or "Reading the recorder…",
      fontSize = 11,
      color = "on_surface_variant",
      maxLines = 2,
    }),
  }

  if status.holding then
    children[#children + 1] = ui.row({ gap = 6 }, {
      actionButton("Stop & transcribe", { "micring", "hold", "stop" }, true, true),
      actionButton("Discard", { "micring", "hold", "discard" }, false, true),
    })
  elseif status.class == "recording" or status.class == "stalled" then
    children[#children + 1] = ui.row({ gap = 6 }, {
      actionButton("Record from 5 min ago", { "micring", "hold", "start", "--since", "300" }, true, true),
      actionButton("Record from now", { "micring", "hold", "start", "--since", "0" }, false, true),
    })
  end

  children[#children + 1] = ui.column({ gap = 6, fill = "surface_container/0.5", radius = 8, padding = 10 }, {
    sectionTitle("Now"),
    ui.row({ gap = 6 }, {
      actionButton("Transcribe 1 min", { "micring", "transcribe", "60" }, false, true),
      actionButton("Transcribe 5 min", { "micring", "transcribe", "300" }, false, true),
    }),
    ui.row({ gap = 6 }, {
      actionButton("Save clip 5 min", { "micring", "clip", "300" }, false, true),
      ui.button({
        text = "History",
        variant = "ghost",
        controlSize = "sm",
        flexGrow = 1,
        onClick = function()
          panel.close()
          noctalia.togglePanel("john/voxtype:history")
        end,
      }),
    }),
  })

  local micChildren = {}
  if sources ~= nil and type(sources.mic) == "table" then
    local chosen = sources.mic.selected
    for _, option in ipairs(sources.mic.options or {}) do
      local selected = option.name == chosen
      micChildren[#micChildren + 1] = ui.button({
        text = option.description,
        variant = selected and "primary" or "ghost",
        selected = selected,
        contentAlign = "start",
        controlSize = "sm",
        onClick = function()
          act({ "micring", "mic", option.name })
        end,
      })
    end
  end
  children[#children + 1] = ui.column({ gap = 6, fill = "surface_container/0.5", radius = 8, padding = 10 }, {
    sectionTitle("Microphone"),
    ui.column({ gap = 4 }, micChildren),
  })

  local appRows = {}
  if sources ~= nil and type(sources.apps) == "table" then
    for _, app in ipairs(sources.apps) do
      local name = app.name
      if app.live == false then
        name = name .. " (not running)"
      end
      appRows[#appRows + 1] = ui.row({ align = "center", gap = 8 }, {
        ui.label({ text = name, fontSize = 12, color = "on_surface_variant", flexGrow = 1 }),
        ui.button({
          text = app.selected and "On" or "Off",
          variant = app.selected and "primary" or "ghost",
          selected = app.selected,
          controlSize = "sm",
          onClick = function()
            act({ "micring", "app", app.name, app.selected and "off" or "on" })
          end,
        }),
      })
    end
  end
  if #appRows == 0 then
    appRows[1] = ui.label({ text = "No app audio is playing.", fontSize = 11, color = "on_surface_variant" })
  end
  children[#children + 1] = ui.column({ gap = 6, fill = "surface_container/0.5", radius = 8, padding = 10 }, {
    sectionTitle("App audio"),
    ui.scroll({ gap = 4, flexGrow = 1 }, appRows),
  })

  children[#children + 1] = ui.label({
    text = "left = recorder on/off, right = transcribe 5 min (or stop a hold), middle = this panel",
    fontSize = 10,
    color = "on_surface_variant",
    maxLines = 2,
  })

  panel.render(ui.column({ gap = 10, padding = 12 }, children))
end

function onOpen(_context)
  panel.setWantsSecondTicks(true)
  ticks = 0
  dirty = false
  fetch()
end

function update()
  if dirty then
    dirty = false
    fetch()
    return
  end
  ticks = ticks + 1
  if ticks % 2 == 0 then
    fetch()
  end
end

function onIpc(event, _payload)
  if event == "refresh" then
    fetch()
  end
end
