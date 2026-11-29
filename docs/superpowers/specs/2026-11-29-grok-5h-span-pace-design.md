# Grok Usage: 5-Hour Span Pace Design

Date: 2026-11-29  
Plugin: `linnovs/grok-usage`  
Status: approved for planning  
Supersedes: today-pace design (`2026-11-27-grok-today-pace-design.md`) for pace behavior

## Goal

Replace calendar-day **Today pace** with a personal **5-hour span** pace limit (Grok has no real 5h limit). Let the **bar widget** show either **weekly usage** or **5h span usage**, chosen via **right-click** and a **plugin setting**. Left-click still opens the panel.

## Context

| Capability | Before (today pace) | After (this design) |
| --- | --- | --- |
| Weekly allowance % | Yes | Unchanged |
| Pace window | Local calendar day + day baseline | Personal 5h span after a usage rise |
| Bar capsule | Always weekly used % | Toggle: weekly % **or** span used % + time left |
| Real Grok 5h API window | N/A | Still none — span is client-side only |

## Approach

**Approach A:** single persisted `spanState` (not day baseline, not append-only history). Rewrite pace helpers and the state machine in `grok-usage/lib/usage.luau`; wire through service / panel / widget / settings / translations / README; version bump in `plugin.toml` only. Do **not** edit `catalog.toml`.

## Data model

Persisted in plugin `usage.json` (replaces `baseline`):

```text
spanState = {
  lastSeenPercent: number,
  windowKey: resetsAt | nil,
  logger: null | { startedAt: unix, baselineUsed: number }
}
```

Also persisted in the same cache (or adjacent prefs in that file):

```text
barDisplay = "weekly" | "span"
```

Published on `grok.usage` (pace fields; existing week fields unchanged):

| Field | Meaning |
| --- | --- |
| `usedSpan` | `max(0, percent - baselineUsed)` while logger active; **nil** when idle |
| `spanBudget` | `leftover / max(1, ceil(secondsLeft / 18000))`; nil if `resetsAt` missing |
| `spanLeft` | `max(0, spanBudget - usedSpan)` while both numbers present; else nil |
| `spanScore` | `usedSpan / (5 * spanBudget) * 100` when both present and budget &gt; 0; else nil |
| `spanStartedAt` | logger `startedAt` while active; **nil** when idle (widget derives live remaining each minute) |
| `warn` | boolean |
| `warnReason` | `"span"` or `"fixed"` when `warn` |

Drop published `usedToday`, `todayBudget`, and persisted `baseline`.

Constants: span length = **18000** seconds (5 hours); span pace score divisor **k = 5** (`SPAN_SCORE_K`).

### Span pace score (UI)

`spanScore = usedSpan / (k * spanBudget) * 100` with `k = 5`. Display rounds half-up to int via `formatPercentUncapped` (may exceed 100). Progress bar fill uses `Usage.progress(spanScore)` (caps visual at 100%). **Warn unchanged:** `usedSpan ≥ spanBudget`, not `spanScore ≥ 100`. At fair spend (used = budget), score ≈ **20**. Nil when used or budget missing or budget ≤ 0.

| used | budget | spanScore (raw) | rounded UI |
| --- | --- | --- | --- |
| 1 | 4 | 5 | 5% |
| 4 | 4 | 20 | 20% |
| 20 | 4 | 100 | 100% |
| 0.4 | 4 | 2 | 2% |

### Pace math

- `secondsLeft`: `max(0, resetsAt - now)`. Budget divisor is `max(1, ceil(secondsLeft / 18000))` (past or missing reset → treat as one block when `resetsAt` is present but non-positive left; missing `resetsAt` → no budget).
- `spanBudget`: leftover weekly percent ÷ that divisor.
- `usedSpan`: rise since span create baseline (not reconstructed while the plugin was stopped beyond persisted state).
- `spanLeft`: remaining of this span’s budget.
- `spanRemainingSeconds` (derived, not necessarily published): `max(0, 18000 - (now - spanStartedAt))` while active.

**Budget example:** leftover 40%, 47h left → `ceil(47×3600/18000) = 10` → span budget **4%**.

### Span state machine (tick order)

On each good numeric `%` publish:

1. **Window change** (`windowKey` ≠ `resetsAt`) → `logger = null`, seed `lastSeenPercent = percent` (no create this tick).
2. Else if **active** and `percent < baselineUsed` → clear logger.
3. Else if **active** and `now - startedAt ≥ 18000` → clear logger.
4. Else if **no logger** and `percent > lastSeenPercent` → create: `baselineUsed = lastSeenPercent`, `startedAt = now`.
5. If **active** (logger set, age &lt; 5h) → freeze baseline; `usedSpan = max(0, percent - baselineUsed)`.
6. Always (except already seeded in step 1): `lastSeenPercent = percent`, refresh `windowKey`.

Rules:

- Create on **any** `%` increase (including fractional `0.xx` if the API sends floats). Internals use floats; UI `formatPercent` still rounds to ints.
- First sample only seeds `lastSeenPercent` — no span until a later rise.
- After expire (≥5h): **clear logger until next spend** — do **not** auto-roll an empty span. Idle UI shows static **5h** (not a fake countdown).
- Weekly window reset or `%` drop below active baseline → clear logger.

### Warn rules

| Setting | Behavior |
| --- | --- |
| `weekly_warn_mode = span` (default; replaces `today`) | Warn when `usedSpan ≥ spanBudget` (both numbers present) |
| `weekly_warn_mode = fixed` | Warn when `percent ≥ weekly_warn_percent` (clamped 1–100, default 80) |

Legacy cached/config value `"today"` is treated as `"span"`.

Warn affects bar color and copy only; it does not change which percentage mode the bar is displaying.

## UI

### Panel

Replace the **Today pace** section (same slot: after title/refresh, before cycle leftover) with **5h span pace**:

**Active** (logger present):

- Hero: rounded `spanScore` via `formatPercentUncapped` + label **span pace**; progress bar **side** label shows the same score; fill width caps at 100% via `Usage.progress(spanScore)` (score display may exceed 100%)
- Progress: `spanScore` drives bar fill (warn coloring when `warn`)
- Footnote: absolute `usedSpan / spanBudget` in weekly %-points (real share of budget)
- Note: allowance left ÷ number of 5h blocks until reset
- When warning: span- or fixed-mode explanation

**Idle** (no logger): no used/budget hero block; show static **5h** (span ready). Fixed-mode warn alone may still show a warn line if the weekly threshold tripped.

Cycle leftover, product rows, 6h graph, and reset countdown stay as they are.

### Bar widget

| Gesture | Action |
| --- | --- |
| Left-click | Open panel (unchanged) |
| Right-click | Toggle `barDisplay`: `weekly` ↔ `span`; persist; re-render |
| Middle-click | Host default (widget settings) |

**Capsule text**

| `barDisplay` | Active span | Idle (no logger) |
| --- | --- | --- |
| `weekly` | Weekly used % (current behavior) | same |
| `span` | rounded **span pace %** + remaining time, e.g. `20%  3h 12m` or `100%  …`; if budget unknown but span active, absolute `usedSpan` + time | static `5h` |

Remaining time is derived in the widget each `update()` from `spanStartedAt` and `os.time()` (so it ticks between fetches). Format like existing short remaining helpers (hours/minutes). `formatPercentUncapped` allows negatives and values above 100%.

If `warn` and status is otherwise healthy: bar color `warning` (error/missing still use `error`).

**Tooltip:** week used / left / reset as today; when span active add used span + budget + remaining time; when idle in span mode note ready **5h**; pace warn reason when `warn`.

### Settings

| Key | Scope | Type | Default | Notes |
| --- | --- | --- | --- | --- |
| `bar_display` | `[[widget.setting]]` | select | `weekly` | `weekly` \| `span` |
| `weekly_warn_mode` | plugin | enum/select | `span` | `span` \| `fixed` (replace `today`) |
| `weekly_warn_percent` | plugin | int | `80` | 1–100; `visible_when` mode is `fixed` |

`refresh_minutes` unchanged.

### Bar display persistence

Plugins can **read** settings (`getConfig`) but **cannot write** them from Luau.

- Effective mode lives in persisted plugin data (`barDisplay` in `usage.json`).
- The **widget** owns flips: right-click updates `barDisplay`, writes it into `usage.json` (merge; do not drop service fields), and re-renders.
- The **service**, whenever it rewrites `usage.json`, **preserves** any existing `barDisplay` key so fetches do not clobber the toggle.
- On widget load / when the user changes `bar_display` in the settings UI, adopt `getConfig("bar_display")` into the persisted field.
- After a right-click, the settings GUI may still show the previous value until the user edits it there (API limit). Effective bar mode always follows the persisted field.

## Service behavior

Whenever the service publishes a reading that includes a numeric `percent` (successful billing parse, or cold-start publish from a valid cache), it:

1. Loads previous `spanState` from cache/state.
2. Runs the span tick / pace snapshot (warn from settings).
3. Publishes `usedSpan`, `spanBudget`, `spanLeft`, `spanStartedAt`, `spanScore`, `warn`, `warnReason`.
4. Persists `spanState` with the rest of `usage.json`, **preserving** `barDisplay` if already stored.

Failed fetches keep the last good snapshot, including span fields, and do not advance `spanState` from an incomplete reading.

**Migration:** ignore old `baseline` / today-pace fields on load; seed `lastSeenPercent` from cached `%` with `logger = null`. Map legacy `weekly_warn_mode = "today"` → `"span"`.

No new network endpoints. History graph and product slices unchanged.

Widget owns right-click toggle, `barDisplay` persistence, and capsule formatting (including live remaining from `spanStartedAt`); it reads published span fields and persisted/effective `barDisplay`.

## Files

Within `grok-usage/` only:

- `lib/usage.luau` — span helpers / state machine / bar text helpers
- usage unit tests (replace/extend today-pace cases)
- `service.luau` — `spanState` + warn publish/persist
- service tests if present / add focused coverage
- `panel.luau`, `widget.luau` (incl. `onRightClick`)
- `plugin.toml` (settings + version bump), `translations/en.json`, `README.md`

Do **not** edit `catalog.toml`.

## Testing

- Unit: span create / freeze / expire-clear / window reset / drop below baseline; budget `ceil(seconds/18000)`; `spanLeft`; warn span/fixed; bar text active (`%` + time) vs idle (`5h`); legacy `"today"` → span.
- Service: `spanState` persists across reloads; expire and next-rise create a new span; settings drive warn reason.
- Widget (mocked host): left-click toggles panel; right-click flips `barDisplay`.
- Tests stay offline (no real auth or network).

## Out of scope

- Calendar / absolute token counts UI
- Shared package with `codex-usage`
- Auto-rolling empty spans after expire
- Keeping today pace alongside span pace
- Writing shell/plugin settings from Luau (no `setConfig`)
- `catalog.toml` updates

## Docs

README: document personal 5h span pace (not a real Grok limit), warn settings, bar weekly/span toggle (setting + right-click; left-click opens panel), idle `5h`, and honesty that span usage is change since the rise that opened the logger. Note that calendar token totals remain unavailable from Grok’s billing API.

## Success criteria

1. Panel shows **span pace** (`used/(5×budget)×100`, uncapped display) and used/budget footnote; bar side shows the same score; idle shows static 5h without fake used numbers.
2. Bar warns under span-pace and fixed modes per settings (`usedSpan ≥ spanBudget`, not score ≥ 100).
3. Bar toggles weekly vs span via setting and right-click; span mode shows span pace % + time left (or absolute used + time without budget, or `5h` when idle); left-click opens the panel.
4. `spanState` survives plugin restart via `usage.json`; expire clears until the next spend.
5. Existing week %, products, 6h graph, and reset countdown still behave as before.
6. README states the 5h span is personal/client-side and tokens are not available yet.
