# Changelog

## Milestone 2 — NL parser (2026-11-30)

- `Clock` is now zone-aware: `location` (default America/Toronto, via the `timezone` package), plus `today()`, `nowLocal()` and `atLocal()`. `FixedClock.local(...)` freezes wall time in a zone.
- `TaskParser` (`core/lib/src/nlp/`) implements the whole §5 table. It returns the cleaned title, due date, reminder (UTC), RRULE and importance, plus the offsets of each applied phrase for highlighting. Dismissed phrases are passed back in so they stay literal.
- Minimal `Rrule` (FREQ, INTERVAL, BYDAY, BYMONTHDAY) with `firstOnOrAfter`; next-instance logic comes in Milestone 4.
- `LocalDate.addMonths`/`addYears` clamp to month end.
- 160 parser table cases plus DST, dismissal and RRULE tests; the core package now has 201 tests.
- Fixed BOMs and mojibake introduced by Windows PowerShell 5.1 edits in Milestone 1 files.

## Milestone 1 — Scaffold (2026-11-30)

- Monorepo: `packages/core` (pure Dart), `server` (shelf), `app` (Flutter: Windows, Linux, Android targets).
- `core`: `Clock` (`SystemClock` and `FixedClock`), UUIDv7 ids, HLC (`Hlc` and `HlcGenerator`, lexicographically sortable strings, drift guard), `LocalDate`, models for every synced table with JSON round-trip, sync DTOs, and the last-write-wins rule (tombstones win ties). 35 tests.
- `server`: `GET /health` (public), bearer-token middleware on every other path, Dockerfile (build from repo root). 2 tests.
- `app`: Riverpod `ProviderScope`, placeholder shell with smart-list rail, light/dark/system theme, injectable clock. 1 widget test.
- `scripts/check.ps1` runs format, analyze and test for all three packages.
