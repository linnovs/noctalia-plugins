# Grok idle next-span budget Implementation Plan

> **For agentic workers:** Native execution on current checkout (no worktree).

**Goal:** On idle 5h span note, show next allowed span budget %.

**Architecture:** Panel-only: append `formatPercent(spanBudget)` when idle and budget known. Reuse existing published field.

**Tech Stack:** Luau panel + en.json

**Spec:** `docs/superpowers/specs/2026-12-13-grok-next-span-budget-design.md`

## Global Constraints

- Idle only; active note unchanged
- No service/schema/bar/tooltip/settings changes
- Implement on main checkout; no worktree; no commit unless asked

## Review Focus

- Idle with nil `spanBudget` still shows ready note without "Next allowed"
- Active path unchanged

---

### Task 1: Idle note next allowed

**Files:**
- Modify: `grok-usage/panel.luau` (idle note)
- Modify: `grok-usage/translations/en.json` (`panel.span_next_allowed`)

- [ ] Add `panel.span_next_allowed`: `"Next allowed:"`
- [ ] Idle note: if `type(usage.spanBudget) == "number"`, append `" " .. tr(..) .. " " .. formatPercent(spanBudget)`
- [ ] Verify: no commit unless user asks
