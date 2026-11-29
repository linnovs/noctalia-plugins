--!nonstrict
-- Bar widget: allowance used this cycle, as a percentage.

local Usage = require("./lib/usage.luau")

local usage = noctalia.state.get("grok.usage")
local barDisplay = "weekly"
local cachePath = nil

local function resolveCachePath()
  if cachePath ~= nil then
    return cachePath
  end
  local dir = noctalia.pluginDataDir()
  if type(dir) ~= "string" or dir == "" then
    return nil
  end
  cachePath = dir .. "/usage.json"
  return cachePath
end

local function readCacheObject()
  local path = resolveCachePath()
  if path == nil then
    return {}
  end
  local raw = noctalia.readFile(path)
  if type(raw) ~= "string" or raw == "" then
    return {}
  end
  local decoded = noctalia.json.decode(raw)
  if type(decoded) ~= "table" then
    return {}
  end
  return decoded
end

local function readBarDisplayFromFile()
  local decoded = readCacheObject()
  if decoded.barDisplay == "weekly" or decoded.barDisplay == "span" then
    return decoded.barDisplay
  end
  return nil
end

local function persistBarDisplay(value)
  local path = resolveCachePath()
  if path == nil then
    return
  end
  local decoded = readCacheObject()
  decoded.barDisplay = Usage.normalizeBarDisplay(value)
  local encoded = noctalia.json.encode(decoded)
  if encoded == nil then
    return
  end
  noctalia.writeFile(path, encoded)
end

local function adoptBarDisplayFromConfig()
  return Usage.normalizeBarDisplay(noctalia.getConfig("bar_display"))
end

local function initBarDisplay()
  local fromFile = readBarDisplayFromFile()
  if fromFile ~= nil then
    barDisplay = fromFile
    return
  end
  barDisplay = adoptBarDisplayFromConfig()
  persistBarDisplay(barDisplay)
end

initBarDisplay()

local function setBarColor(percent)
  if type(percent) == "number" then
    if usage and usage.warn then
      barWidget.setColor("warning")
    else
      barWidget.setColor("primary")
    end
  elseif usage == nil or usage.status == "loading" then
    barWidget.setColor("on_surface")
  else
    barWidget.setColor("error")
  end
end

local function render()
  local percent = usage and usage.percent
  local left = Usage.percentLeft(percent)
  local now = os.time()

  local icon = "assets/grok_light.webp"
  if noctalia.isDarkMode() then
    icon = "assets/grok_dark.webp"
  end
  barWidget.setImage(icon, false, 18)

  if barDisplay == "span" then
    local spanScore = usage and usage.spanScore
    if type(spanScore) ~= "number" and usage and type(usage.usedSpan) == "number" then
      spanScore = Usage.spanScore(usage.usedSpan, usage.spanBudget)
    end
    barWidget.setText(
      Usage.formatSpanBarText(
        spanScore,
        usage and usage.spanStartedAt,
        now,
        usage and usage.usedSpan
      )
    )
    setBarColor(percent)
  elseif type(percent) == "number" then
    barWidget.setText(Usage.formatPercent(percent))
    setBarColor(percent)
  else
    barWidget.setText("—")
    setBarColor(percent)
  end

  local rows = {}
  if type(percent) == "number" then
    table.insert(rows, {
      key = noctalia.tr("widget.week"),
      value = Usage.formatPercent(percent),
    })
  end
  if type(left) == "number" then
    table.insert(rows, {
      key = noctalia.tr("widget.left"),
      value = Usage.formatPercent(left),
    })
  end
  local remaining = usage and Usage.formatRemaining(now, usage.resetsAt)
  if remaining ~= nil then
    table.insert(rows, {
      key = noctalia.tr("widget.resets"),
      value = remaining,
    })
  end
  local status = usage and usage.status
  local statusKey = Usage.statusKey(status)
  if statusKey ~= nil and status ~= "ok" and status ~= "loading" then
    table.insert(rows, {
      key = noctalia.tr("widget.status"),
      value = noctalia.tr(statusKey),
    })
  end
  if usage and type(usage.usedSpan) == "number" then
    table.insert(rows, {
      key = noctalia.tr("widget.span_used"),
      value = Usage.formatPercent(usage.usedSpan),
    })
  end
  if usage and type(usage.spanBudget) == "number" then
    table.insert(rows, {
      key = noctalia.tr("widget.span_budget"),
      value = Usage.formatPercent(usage.spanBudget),
    })
  end
  local spanRemaining = usage and Usage.spanRemainingSeconds(now, usage.spanStartedAt)
  local spanRemainingText = Usage.formatBarRemainingSeconds(spanRemaining)
  if spanRemainingText ~= nil then
    table.insert(rows, {
      key = noctalia.tr("widget.span_left_time"),
      value = spanRemainingText,
    })
  end
  if barDisplay == "span" and (usage == nil or type(usage.usedSpan) ~= "number") then
    table.insert(rows, {
      key = noctalia.tr("widget.span_ready"),
      value = "5h",
    })
  end
  if usage and usage.warn then
    local reason = noctalia.tr("widget.warn")
    if usage.warnReason == "span"
      and type(usage.usedSpan) == "number"
      and type(usage.spanBudget) == "number"
    then
      reason = noctalia.tr("widget.warn_span")
        .. " "
        .. Usage.formatPercent(usage.usedSpan)
        .. " ≥ "
        .. Usage.formatPercent(usage.spanBudget)
    elseif usage.warnReason == "fixed" then
      reason = noctalia.tr("widget.warn_fixed")
    end
    table.insert(rows, {
      key = noctalia.tr("widget.pace"),
      value = reason,
    })
  end
  if #rows == 0 then
    barWidget.setTooltip(noctalia.tr("status.loading"))
  else
    barWidget.setTooltip(rows)
  end
end

noctalia.state.watch("grok.usage", function(value)
  usage = value
  render()
end)

function update()
  noctalia.setUpdateInterval(60000)
  render()
end

function onClick()
  noctalia.togglePanel("linnovs/grok-usage:panel")
end

function onRightClick()
  barDisplay = Usage.toggleBarDisplay(barDisplay)
  persistBarDisplay(barDisplay)
  render()
end

function onConfigChanged(key)
  if key ~= nil and key ~= "bar_display" then
    return
  end
  local nextDisplay = adoptBarDisplayFromConfig()
  if nextDisplay ~= barDisplay then
    barDisplay = nextDisplay
    persistBarDisplay(barDisplay)
    render()
  end
end

render()