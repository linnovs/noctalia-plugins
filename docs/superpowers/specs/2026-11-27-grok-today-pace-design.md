# Grok Usage: Today Pace Design

Date: 2026-11-27  
Plugin: `linnovs/grok-usage`  
Status: approved for planning

## Goal

Add Codex-style **today pace** to Grok Usage: used today, daily budget, and configurable bar warning. Dig for calendar token counts; if none exist, ship pace alone and document that tokens are unavailable.

## Context

| Capability | Codex Usage | Grok Usage (today) |
| --- | --- | --- |
| Weekly allowance % | Yes | Yes (`creditUsagePercent`) |
| Today pace (used / budget / warn) | Yes | No |
| Calendar token buckets | Yes (`profiles/me`) | No known API |

Token dig (CLI strings, public billing docs, `GetGrokCreditsConfig` shape): Grok exposes credit/percent usage and optional credit units (`monthlyLimit` / `used`), not Codex-style calendar token buckets. **Tokens are out of this release.**

## Approach

Port Codex pace logic into `grok-usage` only (no shared library). Reuse the same formulas against Grok’s weekly cycle fields (`percent`, `resetsAt`).

## Data model

Persisted in plugin `usage.json` alongside existing fields:

```text
baseline = { baselineUsed: number, dayKey: "YYYY-MM-DD", windowKey: resetsAt }
```

Published on `grok.usage` (in addition to existing fields):

| Field | Meaning |
| --- | --- |
| `usedToday` | `max(0, percent - baseline.baselineUsed)` |
| `todayBudget` | `percentLeft(percent) / calendarDaysLeft(now, resetsAt)` |
| `warn` | boolean |
| `warnReason` | `"today"` or `"fixed"` when `warn` |

### Pace math

- `calendarDaysLeft`: local calendar days from now to reset; minimum 1 (reset later today counts as one day).
- `todayBudget`: leftover weekly percent ÷ days left.
- `usedToday`: change since the first observed sample that local day (not reconstructed while the plugin was stopped).

### Baseline rules

Mirror Codex `nextBaseline`:

1. First-ever observation: baseline = current `percent`.
2. Same local day and same window: keep previous `baselineUsed`.
3. New local day (same window): baseline = current `percent`.
4. New allowance window (`windowKey` / `resetsAt` change) or `percent` drops below previous baseline: baseline = `0`.

### Warn rules

| Setting | Behavior |
| --- | --- |
| `weekly_warn_mode = today` (default) | Warn when `usedToday >= todayBudget` (both numbers present) |
| `weekly_warn_mode = fixed` | Warn when `percent >= weekly_warn_percent` (clamped 1–100, default 80) |

Warn affects bar color and copy only; it does not change the percentage shown on the bar.

## UI

### Panel

Insert a **Today pace** section after the cycle leftover/progress summary and before product rows:

- Heading: Today pace
- Row: Used today → formatted percent
- Row: Today’s budget → formatted percent (when available)
- Note: allowance left ÷ local calendar days until reset
- When warning: today- or fixed-mode explanation (Codex wording adapted)

Omit invented values: if `usedToday` is unavailable, skip the section (fixed-mode warn alone may still show a warn line if weekly threshold tripped without today numbers — match Codex panel behavior).

### Bar widget

- If `warn` and status is otherwise healthy: bar color `warning` (error/missing still use `error`).
- Tooltip: add used today, today’s budget, and pace warn reason when present (same pattern as Codex).

### Settings (`plugin.toml`)

| Key | Type | Default | Notes |
| --- | --- | --- | --- |
| `weekly_warn_mode` | enum | `today` | `today` \| `fixed` |
| `weekly_warn_percent` | int | `80` | 1–100; `visible_when` mode is `fixed` |

Existing `refresh_minutes` unchanged.

## Service behavior

Whenever the service publishes a reading that includes a numeric `percent` (successful billing parse, or cold-start publish from a valid cache), it:

1. Loads previous `baseline` from cache/state.
2. Sets `baseline = nextBaseline(prev, percent, resetsAt, localDayKey, now)`.
3. Computes `usedToday`, `todayBudget` (nil when `resetsAt` missing), and `warn` / `warnReason` from settings.
4. Persists `baseline` with the rest of `usage.json`.

Failed fetches keep the last good snapshot, including pace fields, and do not advance baseline from an incomplete reading. Cold start after a local midnight therefore treats the cached percent as the first observation of the new day (new baseline), matching Codex.

No new network endpoints. History graph and product slices unchanged.

## Files

Within `grok-usage/` only:

- `lib/usage.luau` — pace helpers
- usage unit tests (new or extended)
- `service.luau` — baseline + warn publish/persist
- service tests if present / add focused coverage
- `panel.luau`, `widget.luau`
- `plugin.toml`, `translations/en.json`, `README.md`
- version bump in `plugin.toml`

Do **not** edit `catalog.toml`.

## Testing

- Unit: calendar days, budget, used today, warn today/fixed, baseline day/window/drop cases (Codex parity).
- Service: baseline persists across reloads; day change and window change update baseline correctly; settings drive warn reason.
- Tests stay offline (no real auth or network).

## Out of scope

- Calendar / absolute token counts UI
- Shared package with `codex-usage`
- Bar window/metric settings (Codex-only)
- Placeholder empty tokens section
- `catalog.toml` updates

## Docs

README: document today pace, warn settings, baseline caveats (same honesty as Codex: usage today is change since first sample that local day). Explicitly note that calendar token totals are not available from Grok’s billing API at this time.

## Success criteria

1. Panel shows used today and budget with correct math for known inputs.
2. Bar warns under today-pace and fixed modes per settings.
3. Baseline survives plugin restart via `usage.json`.
4. Existing week %, products, 6h graph, and reset countdown still behave as before.
5. README states tokens are not available yet.
