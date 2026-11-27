# Grok Today Pace Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add Codex-style today pace (used today, daily budget, configurable warn) to `linnovs/grok-usage`, without calendar tokens.

**Architecture:** Port Codex pace helpers into `grok-usage/lib/usage.luau`, expose a small `Usage.paceSnapshot` composer for the service, persist `baseline` in `usage.json`, and surface pace in the panel/tooltip with bar warning color. No new network calls; no shared library with Codex; do not touch `catalog.toml`.

**Tech Stack:** Luau (Noctalia plugins), existing `noctalia` host APIs, `luau` CLI for unit tests.

## Global Constraints

- Spec: `docs/superpowers/specs/2026-11-27-grok-today-pace-design.md`
- Scope: `grok-usage/` only; never edit `catalog.toml`
- Tokens UI: out of scope; README must say calendar tokens are unavailable
- Warn settings names/defaults match Codex: `weekly_warn_mode` default `today`; `weekly_warn_percent` default `80` (1–100)
- Baseline / budget / used-today semantics must match Codex (local calendar days; first sample that day; window reset → 0)
- One purpose per commit (repo workflow rule)
- Ask the user before committing if their rules require it; plan steps still list commit commands

## File map

| File | Role |
| --- | --- |
| `grok-usage/lib/usage.luau` | Pace helpers + `paceSnapshot` |
| `grok-usage/lib/usage_test.luau` | Unit tests (new) |
| `grok-usage/service.luau` | Baseline load/persist; apply pace on publish |
| `grok-usage/plugin.toml` | Warn settings + version bump |
| `grok-usage/translations/en.json` | Panel/widget/settings strings |
| `grok-usage/panel.luau` | Today pace section |
| `grok-usage/widget.luau` | Warn color + tooltip rows |
| `grok-usage/README.md` | Document pace; note no tokens |

---

### Task 1: Pace math helpers + unit tests

**Files:**
- Modify: `grok-usage/lib/usage.luau`
- Create: `grok-usage/lib/usage_test.luau`

**Interfaces:**
- Consumes: existing `Usage.percentLeft`
- Produces:
  - `Usage.calendarDaysLeft(now, resetsAt) -> number|nil`
  - `Usage.todayBudget(leftover, daysLeft) -> number|nil`
  - `Usage.usedToday(weeklyUsed, baselineUsed) -> number|nil`
  - `Usage.shouldWarnFixed(weeklyUsed, threshold) -> boolean`
  - `Usage.shouldWarnToday(usedToday, budget) -> boolean`
  - `Usage.nextBaseline(prev, weeklyUsed, weeklyResetsAt, localDayKey, _now) -> {baselineUsed, dayKey, windowKey}`
  - `Usage.paceSnapshot(percent, resetsAt, prevBaseline, now, warnMode, warnPercent) -> {baseline, usedToday, todayBudget, warn, warnReason}`

- [ ] **Step 1: Write the failing test file**

Create `grok-usage/lib/usage_test.luau`:

```luau
--!nonstrict
local Usage = require("./usage.luau")

local function assertEq(actual, expected, label)
  if actual ~= expected then
    error(string.format("%s: expected %s, got %s", label or "assertEq", tostring(expected), tostring(actual)), 2)
  end
end

-- Budget / used today / warn (Codex parity numbers).
assertEq(Usage.todayBudget(60, 4), 15, "budget")
assertEq(Usage.usedToday(58, 40), 18, "usedToday")
assertEq(Usage.usedToday(2, 40), 0, "usedToday floor")
assertEq(Usage.shouldWarnToday(18, 15), true, "warn today high")
assertEq(Usage.shouldWarnToday(15, 15), true, "warn today equal")
assertEq(Usage.shouldWarnToday(14, 15), false, "warn today low")
assertEq(Usage.shouldWarnFixed(80, 80), true, "warn fixed equal")
assertEq(Usage.shouldWarnFixed(79, 80), false, "warn fixed low")
assertEq(Usage.shouldWarnToday(nil, 15), false, "warn today nil")

-- Baseline day / window / drop.
local baseline = Usage.nextBaseline(nil, 40, 9000, "2026-11-15", 1000)
assertEq(baseline.baselineUsed, 40, "first baseline")
assertEq(Usage.nextBaseline(baseline, 58, 9000, "2026-11-15", 1001).baselineUsed, 40, "same day")
assertEq(Usage.nextBaseline(baseline, 58, 9000, "2026-11-16", 1001).baselineUsed, 58, "new day")
assertEq(Usage.nextBaseline(baseline, 2, 10000, "2026-11-15", 1001).baselineUsed, 0, "new window")
assertEq(Usage.nextBaseline(baseline, 2, 9000, "2026-11-15", 1001).baselineUsed, 0, "drop below")

-- Calendar days: later today is one day.
local noon = os.time({year=2026, month=11, day=15, hour=12, min=0, sec=0, isdst=false})
local later = os.time({year=2026, month=11, day=15, hour=18, min=0, sec=0, isdst=false})
local nextDay = os.time({year=2026, month=11, day=16, hour=12, min=0, sec=0, isdst=false})
local inFour = os.time({year=2026, month=11, day=19, hour=12, min=0, sec=0, isdst=false})
assertEq(Usage.calendarDaysLeft(noon, later), 1, "later today")
assertEq(Usage.calendarDaysLeft(noon, nextDay), 1, "tomorrow")
assertEq(Usage.calendarDaysLeft(noon, inFour), 4, "four days")
assertEq(Usage.calendarDaysLeft(nil, later), nil, "nil now")

-- Composer: today mode warn. leftover 42% / 4 days = 10.5; usedToday 18 → warn.
local paced = Usage.paceSnapshot(
  58,
  inFour,
  { baselineUsed = 40, dayKey = "2026-11-15", windowKey = inFour },
  noon,
  "today",
  80
)
assertEq(paced.usedToday, 18, "pace usedToday")
assertEq(paced.todayBudget, 10.5, "pace budget 42/4")
assertEq(paced.warn, true, "pace warn today")
assertEq(paced.warnReason, "today", "pace reason today")
assertEq(paced.baseline.baselineUsed, 40, "pace keep baseline")

-- Composer: fixed mode.
local fixed = Usage.paceSnapshot(80, inFour, {baselineUsed=40, dayKey="2026-11-15", windowKey=inFour}, noon, "fixed", 80)
assertEq(fixed.warn, true, "fixed warn")
assertEq(fixed.warnReason, "fixed", "fixed reason")

-- Missing resetsAt → no budget, today warn false.
local noReset = Usage.paceSnapshot(58, nil, {baselineUsed=40, dayKey="2026-11-15", windowKey=nil}, noon, "today", 80)
assertEq(noReset.todayBudget, nil, "no budget")
assertEq(noReset.warn, false, "no today warn without budget")

print("ok")
```

- [ ] **Step 2: Run tests — expect fail**

Run: `luau grok-usage/lib/usage_test.luau`  
Expected: fail (missing `calendarDaysLeft` / `paceSnapshot` / etc.)

- [ ] **Step 3: Implement helpers in `grok-usage/lib/usage.luau`**

Reuse Grok’s existing `daysFromCivil` (already in the file) for ordinals — do not duplicate Codex’s private `ordinal` if `daysFromCivil` is equivalent. Add near the bottom, before `return Usage`:

```luau
function Usage.calendarDaysLeft(now, resetsAt)
  if type(now) ~= "number" or type(resetsAt) ~= "number" then
    return nil
  end
  local a, b = os.date("*t", now), os.date("*t", resetsAt)
  local left = daysFromCivil(b.year, b.month, b.day) - daysFromCivil(a.year, a.month, a.day)
  return math.max(1, left)
end

function Usage.todayBudget(leftover, daysLeft)
  if type(leftover) ~= "number" or type(daysLeft) ~= "number" then
    return nil
  end
  return math.max(0, leftover) / math.max(1, daysLeft)
end

function Usage.usedToday(weeklyUsed, baselineUsed)
  if type(weeklyUsed) ~= "number" or type(baselineUsed) ~= "number" then
    return nil
  end
  return math.max(0, weeklyUsed - baselineUsed)
end

function Usage.shouldWarnFixed(weeklyUsed, threshold)
  return type(weeklyUsed) == "number" and type(threshold) == "number" and weeklyUsed >= threshold
end

function Usage.shouldWarnToday(usedToday, budget)
  return type(usedToday) == "number" and type(budget) == "number" and usedToday >= budget
end

function Usage.nextBaseline(prev, weeklyUsed, weeklyResetsAt, localDayKey, _now)
  local baseline = weeklyUsed
  if type(prev) == "table" and type(prev.baselineUsed) == "number" then
    if prev.windowKey ~= weeklyResetsAt or weeklyUsed < prev.baselineUsed then
      baseline = 0
    elseif prev.dayKey == localDayKey then
      baseline = prev.baselineUsed
    end
  end
  return {
    baselineUsed = baseline,
    dayKey = localDayKey,
    windowKey = weeklyResetsAt,
  }
end

-- warnMode: "today" (default) or "fixed". warnPercent used only in fixed mode.
function Usage.paceSnapshot(percent, resetsAt, prevBaseline, now, warnMode, warnPercent)
  if type(percent) ~= "number" or type(now) ~= "number" then
    return {
      baseline = prevBaseline,
      usedToday = nil,
      todayBudget = nil,
      warn = false,
      warnReason = nil,
    }
  end
  local dayKey = os.date("%Y-%m-%d", now)
  local baseline = Usage.nextBaseline(prevBaseline, percent, resetsAt, dayKey, now)
  local usedToday = Usage.usedToday(percent, baseline.baselineUsed)
  local todayBudget = Usage.todayBudget(Usage.percentLeft(percent), Usage.calendarDaysLeft(now, resetsAt))
  local warn = false
  local warnReason = nil
  if warnMode == "fixed" then
    local threshold = warnPercent
    if type(threshold) ~= "number" then
      threshold = 80
    end
    if threshold < 1 then
      threshold = 1
    elseif threshold > 100 then
      threshold = 100
    end
    warn = Usage.shouldWarnFixed(percent, threshold)
    if warn then
      warnReason = "fixed"
    end
  else
    warn = Usage.shouldWarnToday(usedToday, todayBudget)
    if warn then
      warnReason = "today"
    end
  end
  return {
    baseline = baseline,
    usedToday = usedToday,
    todayBudget = todayBudget,
    warn = warn,
    warnReason = warnReason,
  }
end
```

- [ ] **Step 4: Run tests — expect pass**

Run: `luau grok-usage/lib/usage_test.luau`  
Expected: prints `ok` and exits 0.

- [ ] **Step 5: Commit** (if user approved commits)

```bash
git add grok-usage/lib/usage.luau grok-usage/lib/usage_test.luau
git commit -m "$(cat <<'EOF'
feat(grok-usage): add today-pace math helpers

EOF
)"
```

---

### Task 2: Service baseline + warn publish

**Files:**
- Modify: `grok-usage/service.luau`
- Modify: `grok-usage/plugin.toml` (settings only; version bump in Task 4)
- Modify: `grok-usage/translations/en.json` (settings keys only)

**Interfaces:**
- Consumes: `Usage.paceSnapshot(...)`
- Produces: `grok.usage` fields `usedToday`, `todayBudget`, `warn`, `warnReason`; persisted `baseline` in `usage.json`

- [ ] **Step 1: Add settings to `plugin.toml`**

After the existing `refresh_minutes` setting block, insert:

```toml
[[setting]]
key = "weekly_warn_mode"
type = "enum"
label_key = "settings.weekly_warn_mode.label"
description_key = "settings.weekly_warn_mode.description"
default = "today"
options = [
  { value = "today", label_key = "settings.weekly_warn_mode.today" },
  { value = "fixed", label_key = "settings.weekly_warn_mode.fixed" },
]

[[setting]]
key = "weekly_warn_percent"
type = "int"
label_key = "settings.weekly_warn_percent.label"
description_key = "settings.weekly_warn_percent.description"
default = 80
min = 1
max = 100
visible_when = { key = "weekly_warn_mode", values = ["fixed"] }
```

- [ ] **Step 2: Add settings translation strings**

In `grok-usage/translations/en.json`, under `settings`, add:

```json
"weekly_warn_mode": {
  "description": "Controls bar color when weekly allowance pace is high. Does not change which percentage the bar shows.",
  "fixed": "Fixed weekly threshold",
  "label": "Weekly warn mode",
  "today": "Today pace"
},
"weekly_warn_percent": {
  "description": "When warn mode is Fixed, warn once weekly used reaches this percentage.",
  "label": "Weekly warn percent"
}
```

- [ ] **Step 3: Wire baseline into the service**

In `grok-usage/service.luau`:

1. Add module-level `local baseline = nil` near `cachePath`.
2. Extend `emptyUsage()` with `usedToday = nil`, `todayBudget = nil`, `warn = false`, `warnReason = nil`.
3. Add helper:

```luau
local function applyPace(snapshot)
  local mode = noctalia.getConfig("weekly_warn_mode")
  local threshold = tonumber(noctalia.getConfig("weekly_warn_percent")) or 80
  local paced = Usage.paceSnapshot(
    snapshot.percent,
    snapshot.resetsAt,
    baseline,
    os.time(),
    mode,
    threshold
  )
  if type(snapshot.percent) == "number" then
    baseline = paced.baseline
  end
  snapshot.usedToday = paced.usedToday
  snapshot.todayBudget = paced.todayBudget
  snapshot.warn = paced.warn == true
  snapshot.warnReason = paced.warnReason
  return snapshot
end
```

4. Update `withFetchFlag` / `fail` / `persist` / `loadCache` / successful `requestBilling` publish paths so every published snapshot with a numeric `percent` goes through `applyPace`, and `persist` writes `baseline = baseline` (the module variable) into the JSON allowlist alongside existing fields.
5. On `loadCache`, after decoding, set `baseline` from `decoded.baseline` when it is a table, build the snapshot, call `applyPace(snapshot)`, then `publish` (so midnight cold-start advances the day baseline).
6. On failed fetch, keep previous pace fields (clone/preserve `usedToday`, `todayBudget`, `warn`, `warnReason`); do not call `applyPace` on incomplete failures.

Reference shape for persist payload:

```luau
{
  percent = snapshot.percent,
  resetsAt = snapshot.resetsAt,
  windowStart = snapshot.windowStart,
  weekly = snapshot.weekly,
  fetchedAt = snapshot.fetchedAt,
  products = snapshot.products,
  history = snapshot.history,
  baseline = baseline,
}
```

- [ ] **Step 4: Sanity-check helpers still pass**

Run: `luau grok-usage/lib/usage_test.luau`  
Expected: `ok`

- [ ] **Step 5: Commit** (if user approved commits)

```bash
git add grok-usage/service.luau grok-usage/plugin.toml grok-usage/translations/en.json
git commit -m "$(cat <<'EOF'
feat(grok-usage): persist baseline and compute today pace

EOF
)"
```

---

### Task 3: Panel + widget UI

**Files:**
- Modify: `grok-usage/panel.luau`
- Modify: `grok-usage/widget.luau`
- Modify: `grok-usage/translations/en.json`

**Interfaces:**
- Consumes: `usage.usedToday`, `usage.todayBudget`, `usage.warn`, `usage.warnReason`

- [ ] **Step 1: Add panel/widget translation keys**

Merge into `en.json`:

```json
"panel": {
  "today_pace": "Today pace",
  "used_today": "Used today",
  "today_budget": "Today's budget",
  "today_budget_note": "Allowance left ÷ local calendar days until reset.",
  "warn_today": "Warn: used today ≥ budget:",
  "warn_fixed": "Warn: weekly usage reached the fixed threshold."
},
"widget": {
  "today_used": "Used today",
  "today_budget": "Today's budget",
  "pace": "Pace",
  "warn": "Warn",
  "warn_today": "Warn: used today ≥ budget:",
  "warn_fixed": "Warn: weekly usage reached the fixed threshold."
}
```

(Keep all existing keys; only add these.)

- [ ] **Step 2: Panel — Today pace section**

In `panel.luau` `render()`, after the cycle `summary` section is inserted and **before** the products section, add:

```luau
  if type(usage.usedToday) == "number" then
    local pace = {
      ui.label({ text = noctalia.tr("panel.today_pace"), color = "on_surface" }),
      ui.row({ justify = "space_between", align = "center", gap = 8 }, {
        ui.label({ text = noctalia.tr("panel.used_today"), color = "on_surface_variant" }),
        ui.label({ text = Usage.formatPercent(usage.usedToday), color = "on_surface" }),
      }),
      ui.row({ justify = "space_between", align = "center", gap = 8 }, {
        ui.label({ text = noctalia.tr("panel.today_budget"), color = "on_surface_variant" }),
        ui.label({ text = Usage.formatPercent(usage.todayBudget), color = "on_surface" }),
      }),
      ui.label({
        text = noctalia.tr("panel.today_budget_note"),
        color = "on_surface_variant",
        fontSize = 12,
      }),
    }
    if usage.warn then
      local explanation = noctalia.tr("panel.warn_fixed")
      if usage.warnReason == "today" then
        explanation = noctalia.tr("panel.warn_today")
          .. " "
          .. Usage.formatPercent(usage.usedToday)
          .. " ≥ "
          .. Usage.formatPercent(usage.todayBudget)
      end
      table.insert(pace, ui.label({ text = explanation, color = "warning", fontSize = 12 }))
    end
    table.insert(sections, section(pace))
  elseif usage.warn then
    table.insert(sections, section({
      ui.label({ text = noctalia.tr("panel.warn_fixed"), color = "warning", fontSize = 12 }),
    }))
  end
```

Also: when drawing the main progress bar, if `usage.warn` then use `fill = "warning"` (and matching percent label color) instead of `"primary"`, same idea as Codex.

- [ ] **Step 3: Widget — warn color + tooltip**

In `widget.luau` `render()`:

1. After a successful percent is shown, if `usage.warn` then `barWidget.setColor("warning")` (still prefer `error` when status is a failure / no percent).
2. After the existing week/left/resets tooltip rows, append Codex-style today/budget/pace rows:

```luau
  if type(usage.usedToday) == "number" then
    table.insert(rows, {
      key = noctalia.tr("widget.today_used"),
      value = Usage.formatPercent(usage.usedToday),
    })
  end
  if type(usage.todayBudget) == "number" then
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
```

- [ ] **Step 4: Re-run unit tests**

Run: `luau grok-usage/lib/usage_test.luau`  
Expected: `ok`

- [ ] **Step 5: Commit** (if user approved commits)

```bash
git add grok-usage/panel.luau grok-usage/widget.luau grok-usage/translations/en.json
git commit -m "$(cat <<'EOF'
feat(grok-usage): show today pace in panel and bar

EOF
)"
```

---

### Task 4: README + version bump

**Files:**
- Modify: `grok-usage/README.md`
- Modify: `grok-usage/plugin.toml` (`version` only)

- [ ] **Step 1: Bump version**

In `plugin.toml`, set `version = "1.5.0"` and update `description` to mention today pace, e.g.:

```toml
description = "Shows this cycle's used Grok allowance on the bar, with leftover, today pace, and the full breakdown in an attached panel."
```

- [ ] **Step 2: Update README**

Update the intro and panel description to mention today pace / warn. Add settings rows for `weekly_warn_mode` and `weekly_warn_percent` matching Codex’s explanations (budget = leftover ÷ local days; used today = change since first sample that local day). Add an explicit note:

> Calendar token totals (as in Codex Usage) are not available from Grok’s billing API at this time.

Do not claim token support. Do not edit `catalog.toml`.

- [ ] **Step 3: Final test**

Run: `luau grok-usage/lib/usage_test.luau`  
Expected: `ok`

- [ ] **Step 4: Commit** (if user approved commits)

```bash
git add grok-usage/README.md grok-usage/plugin.toml
git commit -m "$(cat <<'EOF'
docs(grok-usage): document today pace; bump to 1.5.0

EOF
)"
```

---

## Self-review (plan vs spec)

| Spec requirement | Task |
| --- | --- |
| Pace math + baseline rules | Task 1 |
| `paceSnapshot` / service apply + persist + cold start | Task 2 |
| Warn settings `today`/`fixed` | Task 2 |
| Panel today pace + warn copy | Task 3 |
| Bar warning color + tooltip | Task 3 |
| README + no tokens note + version | Task 4 |
| No `catalog.toml` | Global constraint |
| No token UI | Global / Task 4 note |

No TBD placeholders. Names (`usedToday`, `todayBudget`, `warnReason`, `nextBaseline`, `paceSnapshot`) are consistent across tasks.
