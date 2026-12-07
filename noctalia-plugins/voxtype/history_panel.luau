--!nonstrict
-- Voxtype history panel: the clipboard-style list of dictations, plus a
-- Recordings mode that lists micring's transcripts and searches their text.
--
-- Dictations come from `voxtype history list -n 100 --json`; recordings from
-- `micring recordings`; the search from `micring search` (which asks voxtype's
-- full-text index and keeps only micring's own meetings).
local mode = "dictations"
local filter = ""
local entries = nil
local recordings = nil
local hits = nil
local ticks = 0
local dirty = false

local render

local function decode(text)
  local body = (text or ""):match("^%s*(.-)%s*$")
  if body == "" then
    return nil
  end
  local ok, value = pcall(noctalia.json.decode, body)
  if ok then
    return value
  end
  return nil
end

local function fetchDictations(callback)
  noctalia.runAsync({ "voxtype", "history", "list", "-n", "100", "--json" }, function(result)
    local value = decode(result and result.stdout)
    if type(value) == "table" and type(value.entries) == "table" then
      entries = value.entries
    end
    callback()
    render()
  end)
end

local function fetchRecordings(callback)
  noctalia.runAsync({ "micring", "recordings", "-n", "50" }, function(result)
    local value = decode(result and result.stdout)
    if type(value) == "table" then
      recordings = value
    end
    callback()
    render()
  end)
end

local function fetch()
  if mode == "dictations" then
    fetchDictations(function() end)
  else
    fetchRecordings(function() end)
  end
end

local function act(argv)
  noctalia.runAsync(argv)
  dirty = true
end

local function bestText(entry)
  local corrected = entry.corrected_text
  if type(corrected) == "string" and corrected ~= "" then
    return corrected
  end
  local text = entry.text
  if type(text) == "string" and text ~= "" then
    return text
  end
  if type(entry.raw_text) == "string" then
    return entry.raw_text
  end
  return ""
end

local function metaLine(entry)
  local stamp = tostring(entry.ts_start or "")
  local day = stamp:sub(6, 10)
  local clock = stamp:sub(12, 19)
  local when = (day ~= "" and clock ~= "") and (day .. " " .. clock) or stamp
  local app = type(entry.app) == "string" and entry.app ~= "" and entry.app or "?"
  local outcome = tostring(entry.outcome or "?")
  return when .. " · " .. app .. " · " .. outcome
end

local function copyDictation(entry)
  act({ "voxtype", "history", "copy", entry.id })
  noctalia.notify("Voxtype", "Copied")
end

local function sendDictation(entry)
  panel.close()
  noctalia.runAsync({ "voxtype", "history", "paste", entry.id, "--delay-ms", "400" })
end

-- Spawn first: the close must not race the command. A search hit passes its
-- offset so the viewer opens at the matching line.
local function openRecording(meetingId, startMs)
  local argv = { "micring", "view", tostring(meetingId) }
  if type(startMs) == "number" then
    argv[#argv + 1] = "--at"
    argv[#argv + 1] = tostring(math.floor(startMs))
  end
  noctalia.runAsync(argv)
  panel.close()
end

local function dictationRows()
  local rows = {}
  local needle = filter:lower()
  local shown = 0
  for _, entry in ipairs(entries or {}) do
    local text = bestText(entry)
    if text ~= "" and (needle == "" or text:lower():find(needle, 1, true) ~= nil) then
      rows[#rows + 1] = ui.column({
        key = "dict-" .. tostring(entry.id),
        gap = 3,
        fill = "surface_container/0.5",
        radius = 8,
        padding = 8,
      }, {
        ui.label({ text = text, fontSize = 12, maxLines = 3 }),
        ui.row({ align = "center", gap = 6 }, {
          ui.label({ text = metaLine(entry), fontSize = 10, color = "on_surface_variant", flexGrow = 1, maxLines = 1 }),
          ui.button({
            glyph = "copy",
            variant = "ghost",
            controlSize = "sm",
            tooltip = "Copy",
            onClick = function()
              copyDictation(entry)
            end,
          }),
          ui.button({
            glyph = "send",
            variant = "ghost",
            controlSize = "sm",
            tooltip = "Type it again",
            onClick = function()
              sendDictation(entry)
            end,
          }),
        }),
      })
      shown = shown + 1
      if shown >= 50 then
        break
      end
    end
  end
  if shown == 0 then
    rows[1] = ui.label({
      text = filter == "" and "No dictations yet." or "No dictation matches.",
      fontSize = 11,
      color = "on_surface_variant",
    })
  end
  return rows
end

local function recordingRow(meetingId, title, meta, startMs)
  return ui.column({
    key = "rec-" .. tostring(meetingId) .. tostring(meta),
    gap = 3,
    fill = "surface_container/0.5",
    radius = 8,
    padding = 8,
    -- The whole row opens the transcript; the play button is only a hint. A
    -- click on the button may fire both, which opens the same window twice.
    onClick = function()
      openRecording(meetingId, startMs)
    end,
  }, {
    ui.label({ text = title, fontSize = 12, maxLines = 2 }),
    ui.row({ align = "center", gap = 6 }, {
      ui.label({ text = meta, fontSize = 10, color = "on_surface_variant", flexGrow = 1, maxLines = 1 }),
      ui.button({
        glyph = "player-play",
        variant = "ghost",
        controlSize = "sm",
        tooltip = "Open the transcript",
        onClick = function()
          openRecording(meetingId, startMs)
        end,
      }),
    }),
  })
end

local function offsetLabel(ms)
  local seconds = math.max(0, math.floor((tonumber(ms) or 0) / 1000))
  local minutes = math.floor(seconds / 60)
  local rest = seconds % 60
  if rest < 10 then
    return minutes .. ":0" .. rest
  end
  return minutes .. ":" .. rest
end

local function searchRows()
  local rows = {}
  if type(hits) ~= "table" then
    return rows
  end
  for _, hit in ipairs(hits) do
    local title = type(hit.snippet_plain) == "string" and hit.snippet_plain or ""
    local speaker = type(hit.speaker) == "string" and hit.speaker or "?"
    local meta = tostring(hit.title or "") .. " · +" .. offsetLabel(hit.start_ms) .. " · " .. speaker
    rows[#rows + 1] = recordingRow(hit.meeting_id, title, meta, hit.start_ms)
  end
  if #rows == 0 then
    rows[1] = ui.label({ text = "No matches.", fontSize = 11, color = "on_surface_variant" })
  end
  return rows
end

local function recordingRows()
  if hits ~= nil then
    return searchRows()
  end
  local rows = {}
  for _, row in ipairs(recordings or {}) do
    local meta = offsetLabel(row.duration_ms) .. " · " .. tostring(row.segments or 0) .. " lines"
    rows[#rows + 1] = recordingRow(row.meeting_id, tostring(row.title or ""), meta, nil)
  end
  if #rows == 0 then
    rows[1] = ui.label({ text = "No micring transcripts yet.", fontSize = 11, color = "on_surface_variant" })
  end
  return rows
end

local function runSearch()
  local words = {}
  for word in filter:gmatch("%S+") do
    words[#words + 1] = word
  end
  if #words == 0 then
    hits = nil
    render()
    return
  end
  noctalia.runAsync({ "micring", "search", table.unpack(words) }, function(result)
    local value = decode(result and result.stdout)
    if type(value) == "table" then
      hits = value
    else
      hits = {}
    end
    render()
  end)
end

local function modeButton(label, value)
  local selected = mode == value
  return ui.button({
    text = label,
    variant = selected and "primary" or "ghost",
    selected = selected,
    controlSize = "sm",
    onClick = function()
      if mode == value then
        return
      end
      mode = value
      filter = ""
      hits = nil
      entries = nil
      recordings = nil
      fetch()
      render()
    end,
  })
end

function render()
  local hasMicring = noctalia.commandExists("micring")
  local headerButtons = {
    modeButton("Dictations", "dictations"),
    modeButton("Recordings", "recordings"),
    ui.button({
      glyph = "x",
      variant = "ghost",
      controlSize = "sm",
      tooltip = "Close",
      onClick = function()
        panel.close()
      end,
    }),
  }

  local children = {
    ui.row({ align = "center", gap = 8 }, {
      ui.glyph({ name = "history", size = 18, color = "primary" }),
      ui.label({ text = "Voxtype history", fontSize = 15, fontWeight = "bold", flexGrow = 1 }),
      table.unpack(headerButtons),
    }),
    ui.input({
      placeholder = mode == "dictations" and "Filter" or "Search transcripts (Enter)",
      value = filter,
      onChange = function(text)
        filter = text or ""
        if mode == "recordings" and filter == "" then
          hits = nil
        end
        render()
      end,
      onSubmit = function(text)
        filter = text or filter
        if mode == "recordings" then
          runSearch()
        else
          render()
        end
      end,
    }),
  }

  local rows
  if mode == "dictations" then
    rows = dictationRows()
  else
    rows = recordingRows()
  end
  children[#children + 1] = ui.scroll({ flexGrow = 1, gap = 6 }, rows)

  children[#children + 1] = ui.row({ gap = 6 }, {
    ui.button({
      text = "Open full history",
      variant = "ghost",
      controlSize = "sm",
      flexGrow = 1,
      onClick = function()
        panel.close()
        noctalia.runAsync({ "voxtype", "history", "view" })
      end,
    }),
  })

  if mode == "recordings" and not hasMicring then
    children[#children + 1] = ui.label({
      text = "micring is not on this host: only dictations are listed.",
      fontSize = 10,
      color = "on_surface_variant",
    })
  end

  panel.render(ui.column({ gap = 10, padding = 12 }, children))
end

function onOpen(_context)
  panel.setWantsSecondTicks(true)
  ticks = 0
  dirty = false
  -- A search left over from the last time the panel was open would hide the
  -- list; start the recordings tab fresh.
  if mode == "recordings" then
    filter = ""
    hits = nil
    recordings = nil
  end
  fetch()
  render()
end

function update()
  if dirty then
    dirty = false
    fetch()
    return
  end
  -- Search results stay put while they are being read.
  if mode == "recordings" and hits ~= nil then
    return
  end
  ticks = ticks + 1
  if ticks % 5 == 0 then
    fetch()
  end
end

function onIpc(event, _payload)
  if event == "refresh" then
    fetch()
    render()
  end
end
