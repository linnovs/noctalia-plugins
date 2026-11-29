--!nonstrict
local Usage = require("./usage")

local function assertEq(actual, expected, label)
  if actual ~= expected then
    error(string.format("%s: expected %s, got %s", label or "assertEq", tostring(expected), tostring(actual)), 2)
  end
end

assertEq(Usage.SPAN_SECONDS, 18000, "span seconds")
assertEq(Usage.SPAN_SCORE_K, 5, "span score k")

assertEq(Usage.spanScore(1, 4), 5, "spanScore 1/4 → 5")
assertEq(Usage.spanScore(4, 4), 20, "spanScore 4/4 → 20")
assertEq(Usage.spanScore(20, 4), 100, "spanScore 20/4 → 100")
assertEq(Usage.spanScore(0.4, 4), 2, "spanScore 0.4/4 → 2")
assertEq(Usage.spanScore(2, nil), nil, "spanScore nil budget")
assertEq(Usage.spanScore(nil, 4), nil, "spanScore nil used")
assertEq(Usage.spanScore(1, 0), nil, "spanScore zero budget")

assertEq(Usage.formatPercentUncapped(50), "50%", "formatPercentUncapped 50")
assertEq(Usage.formatPercentUncapped(100), "100%", "formatPercentUncapped 100")
assertEq(Usage.formatPercentUncapped(125), "125%", "formatPercentUncapped 125")
assertEq(Usage.formatPercentUncapped(nil), "—", "formatPercentUncapped nil")
assertEq(Usage.formatPercentUncapped(-1), "-1%", "formatPercentUncapped negative")
assertEq(Usage.formatPercentUncapped(-25.4), "-25%", "formatPercentUncapped negative round")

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
  60,
  resets,
  { lastSeenPercent = 58, windowKey = resets, logger = { startedAt = noon, baselineUsed = 58 } },
  noon + 120,
  "span",
  80
)
assertEq(paced.usedSpan, 2, "pace usedSpan")
assertEq(paced.spanBudget, 4, "pace budget")
assertEq(paced.spanLeft, 2, "pace spanLeft")
assertEq(paced.spanStartedAt, noon, "pace startedAt")
assertEq(paced.spanScore, 10, "pace spanScore 2/4 → 10")
assertEq(paced.warn, false, "pace no warn at 2/4")
assertEq(paced.warnReason, nil, "pace no reason")

local warnSnap = Usage.paceSnapshot(
  60,
  resets,
  { lastSeenPercent = 55, windowKey = resets, logger = { startedAt = noon, baselineUsed = 55 } },
  noon + 120,
  "span",
  80
)
assertEq(warnSnap.usedSpan, 5, "warn usedSpan")
assertEq(warnSnap.warn, true, "span warn")
assertEq(warnSnap.warnReason, "span", "span reason")

local legacy = Usage.paceSnapshot(
  60,
  resets,
  { lastSeenPercent = 55, windowKey = resets, logger = { startedAt = noon, baselineUsed = 55 } },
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
  Usage.formatSpanBarText(20, noon, noon + Usage.SPAN_SECONDS - (2 * 3600 + 12 * 60)),
  "20%  2h 12m",
  "active bar spanScore"
)
assertEq(
  Usage.formatSpanBarText(nil, noon, noon + 120, 2),
  "2%  4h 58m",
  "active bar absolute without budget"
)
assertEq(Usage.formatBarRemainingSeconds(12 * 60), "12m", "minutes only")

print("ok")