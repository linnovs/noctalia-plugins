# Grok 5h Span Pace Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace calendar-day today pace in `linnovs/grok-usage` with a personal 5-hour span pace, and let the bar toggle weekly vs span display (setting + right-click).

**Architecture:** Rewrite pace helpers around a persisted `spanState` in `usage.json`, publish span fields from the service, replace the panel today-pace block, and teach the widget left-click=panel / right-click=toggle with live remaining from `spanStartedAt`. No new network calls; no shared library with Codex; do not touch `catalog.toml`.

**Tech Stack:** Luau (Noctalia plugins), existing `noctalia` host APIs, `luau` CLI for unit tests.

## Global Constraints

- Spec: `docs/superpowers/specs/2026-11-29-grok-5h-span-pace-design.md`
- Scope: `grok-usage/` only; never edit `catalog.toml`
- Span length: exactly `18000` seconds; personal/client-side (not a real Grok 5h API window)
- Replace today pace entirely (no keep-both); drop `baseline` / `usedToday` / `todayBudget`
- Warn default mode value: `span` (legacy `"today"` → `"span"`); fixed mode unchanged
- Bar: left-click opens panel; right-click toggles `barDisplay`; span capsule = used% + time left, idle = `5h`
- Panel hero (active) = `spanLeft` (“left in this span”)
- One purpose per commit (repo workflow rule)
- Ask the user before committing if their rules require it; plan steps still list commit commands
- Implementation via subagent only after the user picks the model

## File map

| File | Role |
| --- | --- |
| `grok-usage/lib/usage.luau` | Span state machine, budget math, bar text helpers |
| `grok-usage/lib/usage_test.luau` | Unit tests (replace today-pace cases) |
| `grok-usage/service.luau` | `spanState` load/persist; publish span fields; preserve `barDisplay` |
| `grok-usage/panel.luau` | 5h span pace section |
| `grok-usage/widget.luau` | Capsule toggle, `onRightClick`, tooltip, live remaining |
| `grok-usage/plugin.toml` | `bar_display`, warn mode rename, version bump (last task) |
| `grok-usage/translations/en.json` | Panel/widget/settings strings |
| `grok-usage/README.md` | Document span pace + bar toggle |

---

### Task 1: Span math helpers + unit tests

**Files:**
- Modify: `grok-usage/lib/usage.luau` (replace today-pace helpers at end of file, before `return Usage`)
- Modify: `grok-usage/lib/usage_test.luau` (rewrite)

**Interfaces:**
- Consumes: existing `Usage.percentLeft`, `Usage.formatPercent`
- Produces:
  - `Usage.SPAN_SECONDS` = `18000`
  - `Usage.secondsLeft(now, resetsAt) -> number|nil`
  - `Usage.spanBudget(leftover, secondsLeft) -> number|nil`
  - `Usage.usedSpan(weeklyUsed, baselineUsed) -> number|nil`
  - `Usage.spanLeft(budget, used) -> number|nil`
  - `Usage.shouldWarnFixed(weeklyUsed, threshold) -> boolean`
  - `Usage.shouldWarnSpan(usedSpan, budget) -> boolean`
  - `Usage.normalizeWarnMode(mode) -> "span"|"fixed"` (`"today"` → `"span"`; anything else non-fixed → `"span"`)
  - `Usage.nextSpanState(prev, weeklyUsed, weeklyResetsAt, now) -> spanState`
  - `Usage.paceSnapshot(percent, resetsAt, prevSpanState, now, warnMode, warnPercent) -> { spanState, usedSpan, spanBudget, spanLeft, spanStartedAt, warn, warnReason }`
  - `Usage.formatBarRemainingSeconds(seconds) -> string|nil` (`"3h 12m"` / `"12m"`)
  - `Usage.spanRemainingSeconds(now, spanStartedAt) -> number|nil`
  - `Usage.formatSpanBarText(usedSpan, spanStartedAt, now) -> string` (idle → `"5h"`; active → `"2%  3h 12m"`)
  - `Usage.toggleBarDisplay(current) -> "weekly"|"span"`
  - `Usage.normalizeBarDisplay(value) -> "weekly"|"span"`

Remove: `calendarDaysLeft`, `todayBudget`, `usedToday`, `shouldWarnToday`, `nextBaseline`, and the old today-oriented `paceSnapshot` body (replace in place).

- [ ] **Step 1: Rewrite the failing test file**

Replace `grok-usage/lib/usage_test.luau` entirely with:

```luau
--!nonstrict
local Usage = require("./usage")

local function assertEq(actual, expected, label)
  if actual ~= expected then
    error(string.format("%s: expected %s, got %s", label or "assertEq", tostring(expected), tostring(actual)), 2)
  end
end

assertEq(Usage.SPAN_SECONDS, 18000, "span seconds")

-- Budget: leftover 40%, 47h → ceil(47*3600/18000)=10 → 4
assertEq(Usage.secondsLeft(1000, 1000 + 47 * 3600), 47 * 3600, "secondsLeft")
assertEq(Usage.spanBudget(40, 47 * 3600), 4, "spanBudget 40/10")
assertEq(Usage.spanBudget(40, 0), 40, "spanBudget zero seconds → 1 block")
assertEq(Usage.spanBudget(40, nil), nil, "spanBudget nil")
assertEq(Usage.usedSpan(42, 40), 2, "usedSpan")
assertEq(Usage.usedSpan(2, 40), 0, "usedSpan floor")
assertEq(Usage.spanLeft(4, 2), 2, "spanLeft")
assertEq(Usage.spanLeft(4, 5), 0, "spanLeft floor")
assertEq(Usage.shouldWarnSpan(4, 4), true, "warn span equal")
assertEq(Usage.shouldWarnSpan(3, 4), false, "warn span low")
assertEq(Usage.shouldWarnFixed(80, 80), true, "warn fixed")
assertEq(Usage.normalizeWarnMode("today"), "span", "legacy today")
assertEq(Usage.normalizeWarnMode("span"), "span", "span mode")
assertEq(Usage.normalizeWarnMode("fixed"), "fixed", "fixed mode")
assertEq(Usage.normalizeBarDisplay("span"), "span", "bar span")
assertEq(Usage.normalizeBarDisplay("nope"), "weekly", "bar default")
assertEq(Usage.toggleBarDisplay("weekly"), "span", "toggle to span")
assertEq(Usage.toggleBarDisplay("span"), "weekly", "toggle to weekly")

-- State machine
local t0 = 1000000
local seeded = Usage.nextSpanState(nil, 40, 9000, t0)
assertEq(seeded.lastSeenPercent, 40, "seed lastSeen")
assertEq(seeded.logger, nil, "seed no logger")

local risen = Usage.nextSpanState(seeded, 42, 9000, t0 + 60)
assertEq(risen.logger ~= nil, true, "create logger")
assertEq(risen.logger.baselineUsed, 40, "baseline prior lastSeen")
assertEq(risen.logger.startedAt, t0 + 60, "startedAt")
assertEq(risen.lastSeenPercent, 42, "lastSeen after rise")

local frozen = Usage.nextSpanState(risen, 45, 9000, t0 + 120)
assertEq(frozen.logger.baselineUsed, 40, "freeze baseline")
assertEq(frozen.logger.startedAt, t0 + 60, "keep startedAt")

local expired = Usage.nextSpanState(frozen, 45, 9000, t0 + 60 + 18000)
assertEq(expired.logger, nil, "expire clear")
assertEq(expired.lastSeenPercent, 45, "keep lastSeen on expire")

local again = Usage.nextSpanState(expired, 47, 9000, t0 + 60 + 18000 + 10)
assertEq(again.logger.baselineUsed, 45, "new span after expire")

local dropped = Usage.nextSpanState(risen, 30, 9000, t0 + 90)
assertEq(dropped.logger, nil, "drop below baseline clears")

local windowed = Usage.nextSpanState(risen, 45, 10000, t0 + 90)
assertEq(windowed.logger, nil, "window change clears")
assertEq(windowed.lastSeenPercent, 45, "window seeds percent")

-- Fractional rise creates
local frac = Usage.nextSpanState(seeded, 40.5, 9000, t0 + 1)
assertEq(frac.logger ~= nil, true, "fractional rise creates")

-- Composer
local noon = t0
local resets = noon + 47 * 3600
local paced = Usage.paceSnapshot(
  42,
  resets,
  { lastSeenPercent = 40, windowKey = resets, logger = { startedAt = noon, baselineUsed = 40 } },
  noon + 120,
  "span",
  80
)
assertEq(paced.usedSpan, 2, "pace usedSpan")
assertEq(paced.spanBudget, 4, "pace budget")
assertEq(paced.spanLeft, 2, "pace spanLeft")
assertEq(paced.spanStartedAt, noon, "pace startedAt")
assertEq(paced.warn, false, "pace no warn at 2/4")
assertEq(paced.warnReason, nil, "pace no reason")

local warnSnap = Usage.paceSnapshot(
  45,
  resets,
  { lastSeenPercent = 40, windowKey = resets, logger = { startedAt = noon, baselineUsed = 40 } },
  noon + 120,
  "span",
  80
)
assertEq(warnSnap.usedSpan, 5, "warn usedSpan")
assertEq(warnSnap.warn, true, "span warn")
assertEq(warnSnap.warnReason, "span", "span reason")

local legacy = Usage.paceSnapshot(
  45,
  resets,
  { lastSeenPercent = 40, windowKey = resets, logger = { startedAt = noon, baselineUsed = 40 } },
  noon + 120,
  "today",
  80
)
assertEq(legacy.warnReason, "span", "legacy today → span warn")

local fixed = Usage.paceSnapshot(80, resets, nil, noon, "fixed", 80)
assertEq(fixed.warn, true, "fixed warn")
assertEq(fixed.warnReason, "fixed", "fixed reason")

local idle = Usage.paceSnapshot(40, resets, { lastSeenPercent = 40, windowKey = resets, logger = nil }, noon, "span", 80)
assertEq(idle.usedSpan, nil, "idle usedSpan")
assertEq(idle.spanStartedAt, nil, "idle startedAt")
assertEq(idle.warn, false, "idle no span warn")

local noReset = Usage.paceSnapshot(
  42,
  nil,
  { lastSeenPercent = 40, windowKey = nil, logger = { startedAt = noon, baselineUsed = 40 } },
  noon + 60,
  "span",
  80
)
assertEq(noReset.spanBudget, nil, "no budget without resetsAt")
assertEq(noReset.warn, false, "no span warn without budget")

-- Bar text
assertEq(Usage.formatSpanBarText(nil, nil, noon), "5h", "idle bar")
assertEq(Usage.spanRemainingSeconds(noon + 120, noon), 18000 - 120, "remaining secs")
assertEq(
  Usage.formatSpanBarText(2, noon, noon + 2 * 3600 + 12 * 60),
  "2%  2h 12m",
  "active bar"
)
assertEq(Usage.formatBarRemainingSeconds(12 * 60), "12m", "minutes only")

print("ok")
```

- [ ] **Step 2: Run tests — expect fail**

Run: `luau grok-usage/lib/usage_test.luau`  
Expected: fail (missing `SPAN_SECONDS` / `nextSpanState` / etc.)

- [ ] **Step 3: Implement helpers in `grok-usage/lib/usage.luau`**

Delete the today-pace block (`calendarDaysLeft` through old `paceSnapshot`). Add before `return Usage`:

```luau
Usage.SPAN_SECONDS = 18000

function Usage.secondsLeft(now, resetsAt)
  if type(now) ~= "number" or type(resetsAt) ~= "number" then
    return nil
  end
  return math.max(0, resetsAt - now)
end

function Usage.spanBudget(leftover, secondsLeft)
  if type(leftover) ~= "number" or type(secondsLeft) ~= "number" then
    return nil
  end
  local blocks = math.max(1, math.ceil(secondsLeft / Usage.SPAN_SECONDS))
  return math.max(0, leftover) / blocks
end

function Usage.usedSpan(weeklyUsed, baselineUsed)
  if type(weeklyUsed) ~= "number" or type(baselineUsed) ~= "number" then
    return nil
  end
  return math.max(0, weeklyUsed - baselineUsed)
end

function Usage.spanLeft(budget, used)
  if type(budget) ~= "number" or type(used) ~= "number" then
    return nil
  end
  return math.max(0, budget - used)
end

function Usage.shouldWarnFixed(weeklyUsed, threshold)
  return type(weeklyUsed) == "number" and type(threshold) == "number" and weeklyUsed >= threshold
end

function Usage.shouldWarnSpan(usedSpan, budget)
  return type(usedSpan) == "number" and type(budget) == "number" and usedSpan >= budget
end

function Usage.normalizeWarnMode(mode)
  if mode == "fixed" then
    return "fixed"
  end
  return "span"
end

function Usage.normalizeBarDisplay(value)
  if value == "span" then
    return "span"
  end
  return "weekly"
end

function Usage.toggleBarDisplay(current)
  if Usage.normalizeBarDisplay(current) == "span" then
    return "weekly"
  end
  return "span"
end

function Usage.nextSpanState(prev, weeklyUsed, weeklyResetsAt, now)
  local lastSeen = nil
  local windowKey = nil
  local logger = nil
  if type(prev) == "table" then
    if type(prev.lastSeenPercent) == "number" then
      lastSeen = prev.lastSeenPercent
    end
    windowKey = prev.windowKey
    if type(prev.logger) == "table"
      and type(prev.logger.startedAt) == "number"
      and type(prev.logger.baselineUsed) == "number"
    then
      logger = {
        startedAt = prev.logger.startedAt,
        baselineUsed = prev.logger.baselineUsed,
      }
    end
  end

  if type(weeklyUsed) ~= "number" or type(now) ~= "number" then
    return {
      lastSeenPercent = lastSeen,
      windowKey = windowKey,
      logger = logger,
    }
  end

  if windowKey ~= weeklyResetsAt then
    return {
      lastSeenPercent = weeklyUsed,
      windowKey = weeklyResetsAt,
      logger = nil,
    }
  end

  if logger ~= nil then
    if weeklyUsed < logger.baselineUsed then
      logger = nil
    elseif now - logger.startedAt >= Usage.SPAN_SECONDS then
      logger = nil
    end
  end

  if logger == nil and type(lastSeen) == "number" and weeklyUsed > lastSeen then
    logger = {
      startedAt = now,
      baselineUsed = lastSeen,
    }
  end

  return {
    lastSeenPercent = weeklyUsed,
    windowKey = weeklyResetsAt,
    logger = logger,
  }
end

function Usage.spanRemainingSeconds(now, spanStartedAt)
  if type(now) ~= "number" or type(spanStartedAt) ~= "number" then
    return nil
  end
  return math.max(0, Usage.SPAN_SECONDS - (now - spanStartedAt))
end

function Usage.formatBarRemainingSeconds(seconds)
  if type(seconds) ~= "number" then
    return nil
  end
  local whole = math.floor(math.max(0, seconds))
  local hours = math.floor(whole / 3600)
  local minutes = math.floor((whole % 3600) / 60)
  if hours > 0 then
    return string.format("%dh %dm", hours, minutes)
  end
  return string.format("%dm", minutes)
end

function Usage.formatSpanBarText(usedSpan, spanStartedAt, now)
  if type(usedSpan) ~= "number" then
    return "5h"
  end
  local text = Usage.formatPercent(usedSpan)
  local remaining = Usage.spanRemainingSeconds(now, spanStartedAt)
  local countdown = Usage.formatBarRemainingSeconds(remaining)
  if countdown ~= nil then
    text = text .. "  " .. countdown
  end
  return text
end

function Usage.paceSnapshot(percent, resetsAt, prevSpanState, now, warnMode, warnPercent)
  if type(percent) ~= "number" or type(now) ~= "number" then
    return {
      spanState = prevSpanState,
      usedSpan = nil,
      spanBudget = nil,
      spanLeft = nil,
      spanStartedAt = nil,
      warn = false,
      warnReason = nil,
    }
  end

  local spanState = Usage.nextSpanState(prevSpanState, percent, resetsAt, now)
  local usedSpan = nil
  local spanStartedAt = nil
  if type(spanState.logger) == "table" then
    usedSpan = Usage.usedSpan(percent, spanState.logger.baselineUsed)
    spanStartedAt = spanState.logger.startedAt
  end

  local spanBudget = nil
  local leftSeconds = Usage.secondsLeft(now, resetsAt)
  if type(leftSeconds) == "number" then
    spanBudget = Usage.spanBudget(Usage.percentLeft(percent), leftSeconds)
  end
  local spanLeft = Usage.spanLeft(spanBudget, usedSpan)

  local mode = Usage.normalizeWarnMode(warnMode)
  local warn = false
  local warnReason = nil
  if mode == "fixed" then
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
    warn = Usage.shouldWarnSpan(usedSpan, spanBudget)
    if warn then
      warnReason = "span"
    end
  end

  return {
    spanState = spanState,
    usedSpan = usedSpan,
    spanBudget = spanBudget,
    spanLeft = spanLeft,
    spanStartedAt = spanStartedAt,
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
feat(grok-usage): replace today-pace math with 5h span state

EOF
)"
```

---

### Task 2: Service spanState + warn settings

**Files:**
- Modify: `grok-usage/service.luau`
- Modify: `grok-usage/plugin.toml` (warn mode options/default only; version bump in Task 5)
- Modify: `grok-usage/translations/en.json` (settings warn keys only)

**Interfaces:**
- Consumes: `Usage.paceSnapshot`, `Usage.normalizeWarnMode`
- Produces: `grok.usage` fields `usedSpan`, `spanBudget`, `spanLeft`, `spanStartedAt`, `warn`, `warnReason`; persisted `spanState`; preserves `barDisplay` in `usage.json`

- [ ] **Step 1: Update warn settings in `plugin.toml`**

Change `weekly_warn_mode` default from `"today"` to `"span"`, and options from `today` to `span`:

```toml
[[setting]]
key = "weekly_warn_mode"
type = "enum"
label_key = "settings.weekly_warn_mode.label"
description_key = "settings.weekly_warn_mode.description"
default = "span"
options = [
  { value = "span", label_key = "settings.weekly_warn_mode.span" },
  { value = "fixed", label_key = "settings.weekly_warn_mode.fixed" },
]
```

- [ ] **Step 2: Update settings strings in `translations/en.json`**

Under `settings.weekly_warn_mode`, replace the `today` key with `span`, and refresh description/label copy:

```json
"weekly_warn_mode": {
  "description": "Controls bar color when allowance pace is high. Does not change which percentage mode the bar shows.",
  "fixed": "Fixed weekly threshold",
  "label": "Weekly warn mode",
  "span": "5h span pace"
}
```

- [ ] **Step 3: Wire `service.luau`**

Replace `baseline` with `spanState`. Keep a module-level `cachedBarDisplay` (or re-read from disk on persist) so writes preserve `barDisplay`.

Concrete changes:

1. `local spanState = nil` (remove `baseline`).
2. `emptyUsage` / snapshot copies: replace `usedToday`/`todayBudget` with `usedSpan`, `spanBudget`, `spanLeft`, `spanStartedAt`.
3. `applyPace`:

```luau
local function applyPace(snapshot)
  local mode = Usage.normalizeWarnMode(noctalia.getConfig("weekly_warn_mode"))
  local threshold = tonumber(noctalia.getConfig("weekly_warn_percent")) or 80
  local paced = Usage.paceSnapshot(
    snapshot.percent,
    snapshot.resetsAt,
    spanState,
    os.time(),
    mode,
    threshold
  )
  if type(snapshot.percent) == "number" then
    spanState = paced.spanState
  end
  snapshot.usedSpan = paced.usedSpan
  snapshot.spanBudget = paced.spanBudget
  snapshot.spanLeft = paced.spanLeft
  snapshot.spanStartedAt = paced.spanStartedAt
  snapshot.warn = paced.warn == true
  snapshot.warnReason = paced.warnReason
  return snapshot
end
```

4. `persist`: encode `spanState = spanState` instead of `baseline`. When building the table to write, read existing file (if any) and copy through `barDisplay` when it is `"weekly"` or `"span"` so service writes do not clobber the widget toggle:

```luau
local function readBarDisplay()
  if cachePath == nil then
    return nil
  end
  local raw = noctalia.readFile(cachePath)
  if type(raw) ~= "string" or raw == "" then
    return nil
  end
  local decoded = noctalia.json.decode(raw)
  if type(decoded) ~= "table" then
    return nil
  end
  if decoded.barDisplay == "weekly" or decoded.barDisplay == "span" then
    return decoded.barDisplay
  end
  return nil
end

local function persist(snapshot)
  if cachePath == nil then
    return
  end
  local payload = {
    percent = snapshot.percent,
    resetsAt = snapshot.resetsAt,
    windowStart = snapshot.windowStart,
    weekly = snapshot.weekly,
    fetchedAt = snapshot.fetchedAt,
    products = snapshot.products,
    history = snapshot.history,
    spanState = spanState,
  }
  local barDisplay = readBarDisplay()
  if barDisplay ~= nil then
    payload.barDisplay = barDisplay
  end
  local encoded = noctalia.json.encode(payload)
  if encoded == nil then
    return
  end
  noctalia.writeFile(cachePath, encoded)
end
```

5. `loadCache`: ignore `baseline`. If `decoded.spanState` is a table, use it; else if `type(decoded.percent) == "number"`, seed `{ lastSeenPercent = decoded.percent, windowKey = decoded.resetsAt, logger = nil }`. Then `applyPace` + publish as today.

6. Failed-fetch publish paths: copy the new span fields instead of today fields (do not call `applyPace` on failure — keep previous span fields).

- [ ] **Step 4: Sanity-check unit tests still pass**

Run: `luau grok-usage/lib/usage_test.luau`  
Expected: `ok`

- [ ] **Step 5: Commit** (if user approved commits)

```bash
git add grok-usage/service.luau grok-usage/plugin.toml grok-usage/translations/en.json
git commit -m "$(cat <<'EOF'
feat(grok-usage): persist spanState and publish span pace fields

EOF
)"
```

---

### Task 3: Panel 5h span section

**Files:**
- Modify: `grok-usage/panel.luau`
- Modify: `grok-usage/translations/en.json` (panel keys)

**Interfaces:**
- Consumes: published `usedSpan`, `spanBudget`, `spanLeft`, `warn`, `warnReason`; `Usage.formatPercent`, `Usage.progress`

- [ ] **Step 1: Replace panel translation keys**

In `translations/en.json` `panel` object, replace today-pace keys with:

```json
"span_pace": "5h span pace",
"left_in_span": "left in this span",
"span_budget": "5h span budget",
"span_budget_note": "Allowance left ÷ number of 5h blocks until reset.",
"span_idle": "5h",
"span_idle_note": "5h span ready — opens on the next usage rise.",
"warn_span": "Warn: used this span ≥ budget.",
"warn_fixed": "Warn: weekly usage reached the fixed threshold."
```

Remove obsolete `today_pace`, `used_today`, `today_budget`, `today_budget_note`, `warn_today` panel keys.

- [ ] **Step 2: Replace the today-pace block in `panel.luau`**

Where `todayPace` is built (after title/refresh, before cycle leftover), use:

- **Active** when `type(usage.usedSpan) == "number"`:
  - Hero: `Usage.formatPercent(usage.spanLeft)` + `noctalia.tr("panel.left_in_span")`
  - Progress fill from `(usedSpan / spanBudget) * 100` when budget &gt; 0; warn coloring when `usage.warn`
  - Label: `noctalia.tr("panel.span_budget") .. " " .. Usage.formatPercent(usage.spanBudget)`
  - Note: `noctalia.tr("panel.span_budget_note")`
  - Warn line: `warn_span` or `warn_fixed` by `warnReason`
- **Idle** when `usedSpan` is not a number:
  - Show `noctalia.tr("panel.span_idle")` (static `5h`) and `panel.span_idle_note`
  - If `usage.warn` (fixed mode), still show `panel.warn_fixed`

Keep section wrapper the same pattern as the current today block.

- [ ] **Step 3: Manual check**

Reload plugin / open panel: active span shows left hero; idle shows `5h`; cycle leftover below unchanged.

- [ ] **Step 4: Commit** (if user approved commits)

```bash
git add grok-usage/panel.luau grok-usage/translations/en.json
git commit -m "$(cat <<'EOF'
feat(grok-usage): show 5h span pace in the panel

EOF
)"
```

---

### Task 4: Bar display toggle + capsule + tooltip

**Files:**
- Modify: `grok-usage/widget.luau`
- Modify: `grok-usage/plugin.toml` (`[[widget.setting]]` for `bar_display`)
- Modify: `grok-usage/translations/en.json` (widget + `settings.bar_display`)

**Interfaces:**
- Consumes: `Usage.formatSpanBarText`, `Usage.toggleBarDisplay`, `Usage.normalizeBarDisplay`, `Usage.formatBarRemainingSeconds`, `Usage.spanRemainingSeconds`, published span fields
- Produces: effective `barDisplay` in `usage.json`; `onRightClick` toggle; capsule text

- [ ] **Step 1: Add widget setting + translation keys**

Under `[[widget]]` `id = "usage"` in `plugin.toml`, add:

```toml
[[widget.setting]]
key = "bar_display"
type = "select"
label_key = "settings.bar_display.label"
description_key = "settings.bar_display.description"
default = "weekly"
options = [
  { value = "weekly", label_key = "settings.bar_display.weekly" },
  { value = "span", label_key = "settings.bar_display.span" },
]
```

(If this plugin’s `plugin_api` / host rejects nested `[[widget.setting]]` TOML array syntax used elsewhere, mirror `codex-usage/plugin.toml` exactly.)

Add to `translations/en.json`:

```json
"settings": {
  "bar_display": {
    "description": "What the bar capsule shows. Right-click the bar item to toggle. Left-click still opens the panel.",
    "label": "Bar display",
    "weekly": "Weekly used %",
    "span": "5h span used % + time left"
  }
}
```

(Merge into existing `settings` object; keep other settings keys.)

Widget tooltip keys — replace today keys with:

```json
"span_used": "Used this 5h span",
"span_budget": "5h span budget",
"span_left_time": "Span time left",
"span_ready": "5h span ready",
"warn_span": "Warn: used this span ≥ budget:",
"warn_fixed": "Warn: weekly usage reached the fixed threshold."
```

Remove `today_used`, `today_budget`, `warn_today` widget keys.

- [ ] **Step 2: Implement persistence helpers + render in `widget.luau`**

Pattern:

1. Resolve cache path via `noctalia.pluginDataDir() .. "/usage.json"` (same as service).
2. Module state: `local barDisplay = "weekly"`.
3. On load: read `barDisplay` from file if present; else `Usage.normalizeBarDisplay(noctalia.getConfig("bar_display"))`; write back if adopting from setting.
4. Define `onConfigChanged` if the host supports it (or rely on script reload): when `bar_display` setting changes, adopt into `barDisplay` and merge-write `usage.json`.
5. `persistBarDisplay(value)`: read existing JSON object (or `{}`), set `barDisplay`, write back without dropping other keys (`percent`, `spanState`, etc.).
6. Capsule:
   - If `barDisplay == "span"`: `barWidget.setText(Usage.formatSpanBarText(usage and usage.usedSpan, usage and usage.spanStartedAt, os.time()))`
   - Else: existing weekly `Usage.formatPercent(percent)` / `"—"`
7. Tooltip: keep week/left/reset/status; add span rows when active; idle span mode → `span_ready` / `5h`; warn uses `warn_span` / `warn_fixed`.
8. Keep warn coloring logic.
9. `onClick` unchanged → `noctalia.togglePanel("linnovs/grok-usage:panel")`.
10. Add:

```luau
function onRightClick()
  barDisplay = Usage.toggleBarDisplay(barDisplay)
  persistBarDisplay(barDisplay)
  render()
end
```

- [ ] **Step 3: Verify helpers still pass**

Run: `luau grok-usage/lib/usage_test.luau`  
Expected: `ok`

- [ ] **Step 4: Manual check**

Left-click opens panel; right-click flips weekly ↔ span; span shows `N%  Hh Mm` or `5h`; setting change adopts after reload/config change; after fetch, `barDisplay` still present in `usage.json`.

- [ ] **Step 5: Commit** (if user approved commits)

```bash
git add grok-usage/widget.luau grok-usage/plugin.toml grok-usage/translations/en.json
git commit -m "$(cat <<'EOF'
feat(grok-usage): toggle bar weekly vs 5h span on right-click

EOF
)"
```

---

### Task 5: README + version bump

**Files:**
- Modify: `grok-usage/README.md`
- Modify: `grok-usage/plugin.toml` (`version`, `description`)

**Interfaces:** none (docs + manifest metadata only)

- [ ] **Step 1: Update README**

Rewrite the intro, usage, and settings sections to describe:

- Personal **5h span pace** (not a real Grok limit)
- Panel: left in this span, budget, idle `5h`
- Bar: weekly vs span via **setting** and **right-click**; **left-click** opens panel; span capsule includes time left
- Warn modes: `span` / `fixed`
- Honesty: span usage is change since the rise that opened the logger; expire clears until next spend
- Keep the existing note that calendar tokens are unavailable

- [ ] **Step 2: Bump `plugin.toml`**

- `version`: `1.5.0` → `1.6.0` (semver minor: user-facing pace redesign)
- `description`: mention 5h span pace and bar weekly/span toggle instead of today pace

- [ ] **Step 3: Final test**

Run: `luau grok-usage/lib/usage_test.luau`  
Expected: `ok`

- [ ] **Step 4: Commit** (if user approved commits)

```bash
git add grok-usage/README.md grok-usage/plugin.toml
git commit -m "$(cat <<'EOF'
docs(grok-usage): document 5h span pace; bump to 1.6.0

EOF
)"
```

---

## Spec coverage checklist

| Spec requirement | Task |
| --- | --- |
| `spanState` machine + expire clear | Task 1 |
| Budget `leftover / ceil(seconds/18000)` | Task 1 |
| Publish span fields; drop today/baseline | Task 2 |
| Preserve `barDisplay` on service persist | Task 2 |
| Warn `span`/`fixed`; legacy `today` | Task 1–2 |
| Panel hero = span left; idle `5h` | Task 3 |
| Bar left=panel, right=toggle | Task 4 |
| Span capsule `%` + time / idle `5h` | Task 1 + 4 |
| `bar_display` setting | Task 4 |
| README + version; no `catalog.toml` | Task 5 |
