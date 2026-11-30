# Changelog

## Milestone 1 — Scaffold (2026-11-30)

- Monorepo: `packages/core` (pure Dart), `server` (shelf), `app` (Flutter: Windows, Linux, Android targets).
- `core`: `Clock` (`SystemClock` and `FixedClock`), UUIDv7 ids, HLC (`Hlc` and `HlcGenerator`, lexicographically sortable strings, drift guard), `LocalDate`, models for every synced table with JSON round-trip, sync DTOs, and the last-write-wins rule (tombstones win ties). 35 tests.
- `server`: `GET /health` (public), bearer-token middleware on every other path, Dockerfile (build from repo root). 2 tests.
- `app`: Riverpod `ProviderScope`, placeholder shell with smart-list rail, light/dark/system theme, injectable clock. 1 widget test.
- `scripts/check.ps1` runs format, analyze and test for all three packages.
