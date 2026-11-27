--!nonstrict
local Usage = require("./usage")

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