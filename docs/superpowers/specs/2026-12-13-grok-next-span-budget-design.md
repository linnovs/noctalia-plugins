# Grok next 5h span budget on idle note

**Status:** approved (chat 2026-12-13)

## Intent

When no 5h span is open, the idle note line also shows the allowed weekly-% for the span that will open on the next usage rise.

## Approaches

1. **Append on idle note** (chosen) — reuse published `spanBudget`; leave active note unchanged.
2. Active-span projection — rejected; user wants idle only.
3. New service field — rejected; `spanBudget` already computed when idle.

## Design

- Idle note: existing ready copy + `Next allowed: N%` when `usage.spanBudget` is a number.
- `N%` via `Usage.formatPercent(usage.spanBudget)`.
- Active span: no change to budget note.
- Non-goals: bar, tooltip, warn, settings, schema.
