--!nonstrict
-- Bar widget: allowance used this cycle, as a percentage.

local Usage = require("./lib/usage.luau")

local usage = noctalia.state.get("grok.usage")

local function render()
  local percent = usage and usage.percent
  local left = Usage.percentLeft(percent)
  local now = os.time()

  local icon = "assets/grok_light.webp"
  if noctalia.isDarkMode() then
    icon = "assets/grok_dark.webp"
  end
  barWidget.setImage(icon, false, 18)

  if type(percent) == "number" then
    barWidget.setText(Usage.formatPercent(percent))
    if usage and usage.warn then
      barWidget.setColor("warning")
    else
      barWidget.setColor("primary")
    end
  else
    barWidget.setText("—")
    if usage == nil or usage.status == "loading" then
      barWidget.setColor("on_surface")
    else
      barWidget.setColor("error")
    end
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
  if usage and type(usage.usedToday) == "number" then
    table.insert(rows, {
      key = noctalia.tr("widget.today_used"),
      value = Usage.formatPercent(usage.usedToday),
    })
  end
  if usage and type(usage.todayBudget) == "number" then
    table.insert(rows, {
      key = noctalia.tr("widget.today_budget"),
      value = Usage.formatPercent(usage.todayBudget),
    })
  end
  if usage and usage.warn then
    local reason = noctalia.tr("widget.warn")
    if usage.warnReason == "today"
      and type(usage.usedToday) == "number"
      and type(usage.todayBudget) == "number"
    then
      reason = noctalia.tr("widget.warn_today")
        .. " "
        .. Usage.formatPercent(usage.usedToday)
        .. " ≥ "
        .. Usage.formatPercent(usage.todayBudget)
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

render()
