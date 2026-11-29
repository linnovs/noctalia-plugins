# Grok Usage

Shows how much of this cycle's Grok allowance has been used. The bar shows
either weekly used percent or **5h span pace** (span pace score plus time left).
A warning can change bar color when **span** budget or a **fixed** weekly
threshold is exceeded. The attached panel leads with **span pace**: a linear
score `used ÷ (5 × budget) × 100` (≈20 at fair spend when budget is met; or idle
**5h** when no span is open), absolute used/budget footnote, weekly leftover and
spent bar, per-product shares, usage change over the last 6 hours, reset
countdown, cycle elapsed percent, and last refresh time.

**5h span pace is a personal pacing model**, not a separate Grok billing window.

## Plugin

| Field | Value |
| --- | --- |
| ID | `linnovs/grok-usage` |
| Entries | Bar widget: `usage`; panel: `panel`; service: `sync` |

## Requirements

Sign in once with the Grok CLI:

```sh
grok login
```

The plugin reads the token that command saves. It does not ask for an xAI API
key: an API key cannot read this weekly allowance.

## Usage

Add the **Grok Usage** widget from the bar's Add-widget picker
(`linnovs/grok-usage:usage`).

**Bar display** (`weekly` or `span`) is controlled by the widget setting
`bar_display` and by **right-click** on the bar item (toggles weekly ↔ span;
choice is saved in `usage.json`). **Left-click** opens the panel next to the
widget.

- **Weekly** mode shows cycle used percent, for example `11%`.
- **Span** mode shows **span pace score** (rounded %, uncapped above 100) plus
  time left in the personal window (for example `20%  3h 12m` or `100%  …`).
  Without a known budget it falls back to absolute used this span plus time. With
  no open span it shows idle **`5h`**.

Hover the tooltip for weekly used/left, span used/budget/time, warn reason, reset
time, and status.

The panel is 320 wide and sized to its content (up to 560): refresh at the top
right, **span pace** hero (or idle copy when no logger), span pace bar (fill caps
at 100%), used/budget footnote, weekly leftover and bar, product rows, 6-hour
delta chart, reset countdown with local time, cycle elapsed, last updated, and
status on failure.

Open the same panel with:

```sh
noctalia msg panel-toggle linnovs/grok-usage:panel
```

The `sync` service checks usage while the plugin is enabled. It keeps the last
good reading so the bar is not blank on the next login.

## Settings

| Setting | Type | Default | Description |
| --- | --- | --- | --- |
| `refresh_minutes` | `int` | `15` | Minutes between automatic checks. Clamped to 1–1440. The panel button does not wait for this. |
| `bar_display` | `select` | `weekly` | Bar capsule: weekly used % or 5h span pace % + time left. Right-click toggles; overrides persist in `usage.json`. |
| `weekly_warn_mode` | `enum` | `span` | `span` (5h span pace) or `fixed` weekly used threshold; changes bar color only, not which percentage the bar shows. |
| `weekly_warn_percent` | `int` | `80` | When warn mode is `fixed`, warns once weekly used reaches this percentage (1–100). |

**Span warn mode:** `budget = allowance leftover ÷ ceil(seconds until reset ÷ 5h)`.
Warn when `used this span ≥ budget` (not when span pace score ≥ 100). Example:
40% leftover, 2 days (172800s) until reset → `ceil(172800/18000)=10` blocks →
budget 4%; used this span 5% → warn. Span pace at budget: score ≈ 20
(`used ÷ (5 × budget) × 100`).

**Fixed warn mode:** warn when weekly used ≥ `weekly_warn_percent`.

### Span honesty

- **Used this span** is the rise in weekly used % since the logger opened—when
  weekly used increased after the last observation and a new 5h span started—not
  a full accounting of everything spent while the plugin was off.
- The logger **closes** when five hours pass with no reset, weekly used drops
  below the span baseline, or the allowance window changes. Until the next usage
  rise, the panel shows span idle **5h** and span warn is unavailable.
- Span budget needs a known cycle reset time; fixed weekly warn still works
  without it.

## IPC

```sh
noctalia msg plugin linnovs/grok-usage:sync all refresh
```

`refresh` checks usage immediately, the same as the panel button.

## Notes

- Calendar token totals (as in Codex Usage) are not available from Grok's billing API at this time.
- Weekly bar mode is cycle **used** percent. The panel hero is **span pace**
  (linear score, uncapped display; bar fill caps at 100%). The footnote shows
  absolute used / budget in weekly %-points.
- The percentage is `creditUsagePercent` from
  `GET https://cli-chat-proxy.grok.com/v1/billing?format=credits`. That is the
  weekly pool the Grok usage page shows, not a Monday–Sunday calendar week and
  not a single product's share of the pool. `productUsage` lists those
  shares (`usagePercent` per product). A product row is that product's slice
  of the same pool.
- Each successful check appends the weekly percent to `usage.json` (up to 400
  points in the current allowance window). The panel charts the change between
  15-minute samples over the last 6 hours (not the running weekly total, and
  not every check when refresh is faster than 15 minutes). The line is scaled
  to that span, so a fraction of a percent still shows as a slope. A new
  allowance window drops the old points. A flat line (no change) sits on the
  bottom of the chart.
- The countdown uses that response's period end. Under a day it drops the day
  count; under an hour it shows minutes so it does not sit on `0h`. The clock
  beside it is that same instant in local time. "40% of the current cycle" is
  how far the current period has run, not a second allowance. "Updated 4m ago"
  is when the last successful check finished.
- Network: one HTTPS GET to `cli-chat-proxy.grok.com` per check, with the saved
  login as a bearer token. When that access token is expired, within two
  minutes of expiry, or rejected, the plugin POSTs the saved refresh token to
  `https://auth.x.ai/oauth2/token` and retries the check once. Nothing else is
  contacted.
- Filesystem: reads `~/.grok/auth.json`, or `$GROK_CONFIG_DIR/auth.json` when
  that file exists. When the access token is expired or near expiry, the
  plugin refreshes it with the saved refresh token and writes the new token
  back to that same file. It also writes `usage.json` in the plugin data
  directory (weekly percent, span state, `bar_display`, product shares, reset
  time, and up to 400 points of this window's weekly total, never the token).
  Tokens are not logged.
- A failed check keeps the last percentage on the bar and says why in the
  panel. Run `grok login` again if the saved login is missing or the refresh
  token is rejected.