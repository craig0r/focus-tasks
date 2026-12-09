# CLAUDE.md — Focus Tasks

Working name: **Focus Tasks** (`focus_tasks`). Rename freely; nothing depends on it.

A self-hosted replacement for Microsoft To Do (retiring 30 June 2027), plus a built-in Pomodoro timer, natural-language scheduling, and a compact always-on-top mode.

**Platforms:** Windows first (primary target). Linux second, Android third. Do not spend effort on Linux/Android until the Windows milestones are done, but don't make choices that block them.

**Owner context:** single user (Craig), Canadian locale (en-CA, CAD, Sunday-start weeks by default, America/Toronto). Sync server runs on a self-hosted homelab behind an existing reverse proxy with TLS.

---

## 1. Tech stack

| Layer | Choice | Notes |
|---|---|---|
| App | Flutter (stable channel), Dart 3 | One codebase for Windows/Linux/Android |
| State | Riverpod | |
| Local DB | SQLite via `drift` | Same schema shared conceptually with server |
| Window control | `window_manager` (0.7+, native API) | Always-on-top, frameless, size/position, opacity, taskbar progress. 0.7 is built on `nativeapi`: use `WindowManager.instance.getCurrent()` and `Window` properties (`isAlwaysOnTop`, `opacity`, `setFrameless`, …), **not** the deprecated `legacy.dart` `windowManager`. Taskbar progress is on `Application.instance`. `nativeapi` also offers tray, global shortcuts, notifications and launch-at-login, so evaluate it before adding `tray_manager`/`hotkey_manager` |
| Tray | `nativeapi` `TrayIcon` (swapped from `tray_manager` in Milestone 6) | Icon drawn at runtime with `dart:ui` and passed via `Image.fromBase64` (no icon files). Tooltip shows the countdown. Context menu on right-click. Closing the window hides it to the tray. All in `NativeDesktopShell` (`app/lib/services/desktop_shell.dart`) behind the `DesktopShell` interface (fake in tests) |
| Notifications | `flutter_local_notifications` (23+, Windows via `flutter_local_notifications_windows`) | Chosen in Milestone 4: Windows toasts with action buttons, works unpackaged (AUMID + GUID in `LocalReminderNotifier`), also covers Linux and Android |
| Global hotkey | `nativeapi` `ShortcutManager` (swapped from `hotkey_manager` in Milestone 5) | Already a dependency via window_manager. Accelerators like `Ctrl+Alt+T`; validate with `isValidAccelerator` and check `isAvailable`. Import `package:nativeapi/nativeapi.dart` with a prefix (`as na`): its names clash with Flutter's |
| Secrets | `flutter_secure_storage` | Sync token → Windows Credential Manager |
| Server | Dart + `shelf` + `shelf_router` + `sqlite3` | Shares models and validation with the app via `packages/core`. Plain `sqlite3` (no drift) for the generic store (§4) |
| Sync client | `http` + `flutter_secure_storage` | `SyncApi` → `SyncEngine` → `SyncController`, with `SyncRepository` over drift. Tests run two installs against the real server handler in-process (`app/test/sync/sync_harness.dart`) |
| Deploy | Docker image, SQLite file on a volume | Behind reverse proxy; server itself speaks plain HTTP |

Flutter 3.50+ ships Material as the `material_ui` package: import `package:material_ui/material_ui.dart`, not `package:flutter/material.dart`. Dart 3.14's lints prefer `new(...)` / `factory name(...)` constructor syntax; `dart fix --apply` converts it.

**Flutter gotchas found so far:**
- `material_ui` also exports a `Step` (the Stepper widget). In files that use `core`'s `Step`, import `package:material_ui/material_ui.dart` with `hide Step` (or `show` what you need).
- Riverpod 3 family types (`ProviderFamily`, `StreamProviderFamily`, …) come from `package:flutter_riverpod/misc.dart`. Never import `riverpod/src/...`, even if `dart fix` suggests it.
- Drift code is generated: after changing `app/lib/data/db/database.dart`, run `cd app; dart run build_runner build`. The generated `database.g.dart` is committed.
- Don't put widgets with `onDoubleTap` around buttons. A parent double-tap recogniser holds child taps until the double-tap timeout (~300 ms lag, and taps never resolve in widget tests). window_manager's `DragToMoveArea` has one, which also maximises on double-click, so the compact header uses its own pan-only drag grip.
- Don't `await` a `StreamSubscription.cancel()` on a broadcast stream in a user flow: it stalled leaving compact mode. Fire and forget.
- nativeapi `Window.bounds = …` in one call mis-placed a large window being shrunk into a corner. `NativeWindowController` sets size, then position, and ignores move events for 600 ms after its own placement.
- nativeapi reports the title-bar close / Alt+F4 (`WM_SYSCOMMAND SC_CLOSE`) as a cancelable `WindowCloseRequestedEvent`. A raw posted `WM_CLOSE` is not intercepted and closes the app. When testing close-to-tray from outside, send `SC_CLOSE` to the window.
- Don't trust Riverpod `state` for "what's running" inside a multi-step async action: it may not reflect a write made moments ago. Pomodoro start/stop/skip query the database (`runningSession(await repo.all())`).
- Linux: `flutter_secure_storage_linux` aborts the whole app (uncaught C++ `LibsecretError`) when no Secret Service is running. `SecureSecretStore` checks D-Bus for `org.freedesktop.secrets` first; without it, reads return null and writes throw `SecretStoreUnavailable`.
- Linux: `flutter_local_notifications` doesn't implement `getNotificationAppLaunchDetails` there; calling it threw and stopped reminders from starting. It's skipped on Linux.
- Linux/Wayland: GTK's OpenGL presentation deadlocked with Flutter on Umbriel (wlroots): the UI thread waited in a resize for a new-size frame while the raster thread waited in EGL for a frame callback. `app/linux/runner/main.cc` sets `GDK_GL=disable` on Wayland (unless `GDK_GL` is set or `FOCUS_TASKS_GTK_GL=1`) and startup unsets it so child processes don't inherit it. CI (Xvfb/X11) can't catch this; test on the owner's laptop.
- Tests read real platform getters (`Platform.isLinux`) unless overridden. Override providers such as `builtFromSourceProvider` so tests behave the same on Windows and Linux CI.
- Android builds on this PC: Gradle failed with `IOException: Unable to establish loopback connection` (Java's AF_UNIX sockets in the 8.3-short `%TEMP%` path). Set `$env:JAVA_TOOL_OPTIONS='-Djdk.net.unixdomain.tmpdir=C:\dev\tmp'` (folder must exist) before `flutter build apk` / `flutter run`. The first build takes ~10 min (security software scanning Gradle caches).
- Android SDK: Studio's first launch hung once with no window; once it ran, its Standard setup left out **Command-line Tools** (add them in SDK Manager → SDK Tools). The new tools name packages `ndk/28.2.13676358` (slash, not `;`), and Gradle couldn't auto-install the NDK, so install it with `sdkmanager --install 'ndk/<version>'` (JAVA_HOME = Studio's `jbr`).
- Android app config: `compileSdk = 37` and core library desugaring (`desugar_jdk_libs`) are required by `flutter_local_notifications`. Desktop-only services (window, tray, hotkeys, launch at login, single-instance lock) are swapped for stand-ins in `app/lib/services/mobile_services.dart` when `!isDesktop`.
- adb screenshots on the razr fold: it has two displays, so `adb exec-out screencap -d <id> -p` (ids from `adb shell dumpsys SurfaceFlinger --display-id`); write the PNG from Bash, since PowerShell's `>` corrupts binary output.
- Widget tests with drift: create the in-memory database and do all database work inside the test's fake-async zone (no `tester.runAsync`). Await database futures by pumping (`settle()` in `test/widget_test.dart`), read with one-off `get()` queries (not `watch().first`), and pump about 1 s before and after `db.close()`.

Verify current package versions and platform support with `flutter pub outdated` / pub.dev before adding; swap a package if it's unmaintained, and note the swap in this file.

---

## 2. Repo layout (monorepo)

```
/
├── CLAUDE.md
├── packages/
│   └── core/            # Pure Dart. No Flutter imports. Models, NL date parser,
│                        # recurrence logic, sync DTOs, validation. Fully unit-tested.
├── app/                 # Flutter app (windows/, linux/, android/ targets)
└── server/              # Dart shelf sync server + Dockerfile
```

Rules:
- `packages/core` must stay pure Dart so it runs in `dart test`, the server, and the app.
- Business logic goes in `core`; `app` is UI + platform glue; `server` is HTTP + storage.
- Every feature in `core` ships with tests. Run `dart test` in `packages/core` before committing.

---

## 3. Data model

All IDs are **UUIDv7** generated on the client. All timestamps stored as UTC ISO-8601. Every synced table has the sync columns below.

**Sync columns (every synced table):**
- `id` TEXT PK (UUIDv7)
- `created_at` TEXT (UTC)
- `updated_at` TEXT — Hybrid Logical Clock (HLC) string, set by the client on every local change
- `deleted` INTEGER 0/1 — soft delete (tombstone); never hard-delete synced rows on the client
- `server_seq` INTEGER NULL — assigned by server on accept; NULL = not yet synced
- `dirty` INTEGER 0/1 — client-only; 1 = needs push

**Tables:**

`list_groups` — id, name, sort_order

`lists` — id, group_id (nullable), name, emoji, theme_color, sort_order, show_completed (bool), sort_mode (enum: manual, due, importance, alpha, created)

`tasks`
- id, list_id
- title (TEXT, parsed — date phrases stripped)
- notes (TEXT, plain/markdown)
- important (bool)
- completed_at (UTC, nullable)
- due_date (local DATE `YYYY-MM-DD`, nullable) — a date, not a timestamp, matching To Do semantics
- reminder_at (UTC timestamp, nullable)
- recurrence (TEXT, RFC 5545 RRULE, nullable) — e.g. `FREQ=WEEKLY;BYDAY=MO`; chosen so CalDAV VTODO mapping is trivial later
- my_day_date (local DATE, nullable) — task is in My Day iff `my_day_date == today`
- sort_order (REAL — fractional indexing for cheap reorders)
- source (TEXT, nullable) — e.g. `mstodo:<graph-id>` for imported tasks (dedupe on re-import)

`steps` (subtasks) — id, task_id, title, completed (bool), sort_order

`attachments` — id, task_id, filename, mime, size, sha256, blob stored server-side by hash; client caches locally. (Milestone 7+; schema now, implementation later.)

`pomodoro_sessions` — id, task_id (nullable), kind (work/short_break/long_break), started_at, ended_at (nullable), planned_seconds, completed (bool)

`settings` — key/value, synced (pomodoro lengths, week start, theme, compact-mode list, etc.). The row `id` **is** the key (not a UUID), so one setting edited on two devices is one row under LWW. Device-local settings (window position, compact-mode geometry) live in a separate unsynced table.

**Recurrence behaviour (match To Do):** completing a recurring task marks it complete and creates the next instance with the next due date computed from the RRULE, copying title/notes/steps (steps reset to incomplete), list, importance, and recurrence. Logic lives in `core`.

---

## 4. Sync protocol

Offline-first. The app is fully usable with no server configured; sync is opt-in in Settings (server URL + token).

**Clock:** HLC (`<wall-ms>-<counter>-<node-id>`; wall-ms zero-padded to 15 digits, counter 4 hex digits, so plain string comparison orders correctly in SQL; remote timestamps > 1 min ahead are rejected) to avoid device clock skew breaking last-write-wins. Implement in `core`.

**Conflict rule (v1):** record-level last-write-wins by HLC. Tombstones win ties. (Field-level merge is a possible later improvement; don't build it now.)

**Endpoints** (all JSON, `Authorization: Bearer <token>` on everything except `/health`, which stays public for proxy/Docker health checks):

- `GET  /health` → `{ ok: true, version }`
- `GET  /sync?since=<server_seq>&limit=500` → `{ changes: [ {table, row} ... ], next_since, more: bool }`
- `POST /sync` body `{ changes: [ {table, row} ... ] }` → `{ accepted: [ {id, server_seq} ], rejected: [ {id, reason} ] }`
  - Server applies each row only if its HLC > stored HLC; otherwise rejects as stale (client then pulls the winner).
  - Server assigns a global monotonically increasing `server_seq` to every accepted row.
- `PUT/GET /blobs/<sha256>` — attachments (later milestone)

**Client loop:** push dirty rows → pull since last `server_seq` → apply → repeat while `more`. Trigger on app start, on local change (debounced ~2 s), on window focus, and every 5 min. Never block the UI on sync.

**Auth:** single-user static token (env var `SYNC_TOKEN` on the server). Multi-user is out of scope.

**Server storage (changed in Milestone 7):** SQLite via the `sqlite3` package, in **one generic `records` table** (`table_name`, `id`, `updated_at`, `deleted`, `server_seq`, `row_json`), not per-table shapes. The server never queries individual fields, so this needs no server migration when the client schema grows. Every incoming row is validated and normalised through `core`'s `recordFromJson` (client-only fields like `dirty` are dropped). Backups: `VACUUM INTO` at start-up and every 24 h, newest 14 kept (`BACKUP_DIR`, default `/data/backups`). Code: `server/lib/sync_store.dart`.

**Decisions made while implementing (Milestone 7):**
- **Deployment:** the owner's Linux server (Ubuntu 24.04), Docker, behind the existing TLS proxy, published on `127.0.0.1:8087`. See `docs/deploy.md` and `deploy/docker-compose.yml`. The image is `debian:stable-slim` with the AOT binary and the bundled `libsqlite3`; `server --health` is the container healthcheck.
- **Push results:** re-pushing the exact stored version is accepted idempotently (a retry after a network failure is harmless). Per-row rejections are `stale`, `invalid` and `clock_drift` (HLC more than 1 min ahead of the server clock).
- **Client config (device-local):** `sync.enabled` (default off = local-only), `sync.url` (no default: the owner enters their server's URL; the field hints `https://tasks.example.com`), `sync.cursor`, `sync.last_success`, `sync.synced_url`. The token lives in the OS secret store (`focus_tasks.sync_token`, Windows Credential Manager), never in the database. Switching to a different server marks every row dirty and resets the cursor.
- **Marking clean:** a pushed row is marked clean only if its `updated_at` is unchanged since the push. `stale`/`invalid` rejections are marked clean (the winner arrives with the pull). `clock_drift` stays dirty and surfaces as "this PC's clock is ahead".
- **Applying remote rows:** the same LWW rule as the server, even over an unpushed local edit. Each remote HLC is observed so later local edits sort after it.
- **First sync of a second install:** if the server already has data, this device's untouched auto-created "Tasks" list and its `default_list_id` setting are dropped before syncing, so the server's default list is adopted instead of creating a duplicate. "Untouched" means never synced, no tasks, default name and look. A used default list is kept.
- **Triggers:** start, local change (debounced 2 s, only if there are dirty rows, so applying a pull never loops), window focus (if the last sync was more than 30 s ago), and every 5 min. "Re-upload everything" (Sync dialog) re-sends all rows, e.g. after restoring the server from an older backup.

---

## 5. Natural-language scheduling

Parse task input as the user types; extract date/time/recurrence/importance; strip matched phrases from the title.

**UX rules:**
- Matched phrase is highlighted inline in the input field while typing.
- Clicking the highlight, or pressing Backspace immediately after it is recognised, dismisses the match for that phrase (title keeps the literal text). Needed for titles like "Read Friday Night Lights".
- A small chip under the input previews the result ("Due Fri 27 Nov · Reminder 3:00 PM").
- Parser is pure Dart in `packages/core/lib/src/nlp/` (`TaskParser`) with an exhaustive test table in `test/nlp/`. A dismissed phrase is identified by its start offset and exact text (`DismissedPhrase`), and it also blocks any shorter phrase overlapping it.

**Supported phrases (v1):**

| Input | Result |
|---|---|
| `today`, `tonight` | due today (`tonight` also reminder 20:00) |
| `tomorrow`, `tmrw` | due tomorrow |
| `on Friday`, `Friday`, `fri` | next occurrence of Friday; **today if today is Friday** |
| `next Friday` | Friday in the following calendar week (week start per settings) |
| `this weekend` | coming Saturday |
| `next week` | first day of next week |
| `in 3 days`, `in 2 weeks`, `in a month` | relative |
| `on the 15th`, `Dec 3`, `3 Dec`, `2026-12-03` | that date; if already past this year/month, roll forward |
| `at 3pm`, `at 15:00`, `at 3` | reminder at that time on the due date. Bare hour: 1–7 → PM, 8–11 → AM, 12 → noon |
| time with no date | today if the time is still ahead, otherwise tomorrow |
| `every day`, `daily`, `every weekday`, `every Monday`, `every 2 weeks`, `monthly`, `every month on the 1st`, `yearly` | RRULE; first due date = next matching occurrence |
| `!` or `!!` at end | important |

**Ambiguity rules:** prefer the *last* date phrase in the string; only match whole words; only match at word boundaries preceded by start/space; never match inside quotes. Ambiguous numeric dates like `03/04` are **not** parsed in v1.

**Decisions made while implementing (Milestone 2):**
- Overlapping phrases: the longest wins ("every Monday" beats "Monday"); then the last of each kind (date, time, recurrence) applies. Earlier unused phrases stay in the title.
- Bare `sat`/`sun` are ordinary words; they count only after `on`/`this`/`next`/`every`. Full names and other abbreviations (`mon`, `tue(s)`, `wed`, `thu(r)(s)`, `fri`) work bare.
- `this weekend` on a Saturday or Sunday means today.
- `at` is optional when the time has `am`/`pm` (`3pm`, `4:45 pm`). `at noon` is supported. A time with minutes but no am/pm uses the bare-hour rule (`at 3:30` → 15:30). Hours 0 and 13–23 are 24-hour.
- "Still ahead" means strictly after now (`at 10` at exactly 10:00 → tomorrow).
- Recurrence with a time and no explicit date: if today's time has passed, the first due date is the next occurrence.
- An explicit date alongside a recurrence sets the first due date.
- Extras beyond the table: `this <weekday>`, `on the weekend`, word numbers up to twelve, `every other …`, `fortnightly`, `annually`, `monthly on the 15th`, `the 3rd of March`.
- An unclosed `"` quotes to the end of the input, so nothing is parsed while a quote is being typed. Curly quotes count.
- DST: reminders are local wall times converted with the tz database. A nonexistent time (spring-forward gap) shifts forward by an hour; a repeated time (fall-back) uses the first (EDT) occurrence.

**Later (not v1):** optional fallback to a self-hosted OpenAI-compatible LLM endpoint for phrases the rules miss; must never be required, must time out fast, and must show its result as a suggestion the user accepts.

---

## 6. Features

### Core (port from Microsoft To Do)
- Lists and list groups; emoji + theme colour per list
- Tasks: title, notes, steps, important star, due date, reminder, recurrence
- Smart lists: **My Day**, Important, Planned (grouped: overdue / today / tomorrow / this week / later), All, Completed
- My Day: resets daily (tasks remain in their lists); tasks **due today join it automatically**, and open tasks **left over from earlier days** (overdue, or added to an earlier My Day) stay in it, in red at the top (owner's requests, 2026-12-08; To Do only suggests them); **Suggestions** pane offers due soon, recently added
- Sorting per list (manual, due, importance, alpha, created); show/hide completed
- Global search (title, notes, steps)
- Drag-and-drop reorder; drag task onto a list to move it
- Reminders as native notifications with Complete / Snooze actions where the platform supports them
- Light/dark/system theme
- Keyboard shortcuts: `Ctrl+N` new task, `Ctrl+F` search, `Ctrl+D` toggle My Day, `Ctrl+T` toggle important, `Ctrl+Enter` complete, `Del` delete (with undo snackbar)
- Undo for complete/delete/move
- ~~Import from Microsoft To Do~~ (skipped, see §7)

**Decisions made while implementing (Milestone 3):**
- **App layering:** `app/lib/data/` holds drift (`db/`) and repositories that return `core` models. `app/lib/providers/` holds Riverpod providers plus `TaskActions`, the user-level operations that return `UndoAction`s. `app/lib/ui/` holds widgets only.
- **Smart-list membership:** My Day and All include completed tasks, in a collapsible Completed section. Important and Planned show only open tasks.
- **My Day = added today, due today, or left over** (`Task.isInMyDay` = `isAddedToMyDay` || `isDueOn(today)` || `isLateForMyDay`, changed 2026-12-08). Left over (`isLateForMyDay`) = open and overdue, or open and added to an earlier day's My Day (`isCarriedOver`) and not due today. Left-over tasks sit in a red "Overdue" section at the top of My Day, oldest due first; a carried-over task without a due date shows a red "From yesterday"/"From <date>". Tasks due today or overdue can't be removed from My Day (complete or reschedule them): the toggle, Ctrl+D and the menu leave them alone. A carried-over task can be removed. Suggestions keep only "Due soon" and "Recently added".
- **Quick-add destinations:** from a smart list, a new task goes to the default list (the synced setting `default_list_id`, first-run "Tasks"). My Day sets `my_day_date`, Important sets the star, Planned sets due today unless the parser found a date.
- **Ordering:** new tasks go to the top of their list (`sort_order` below the minimum). Manual reorder uses fractional ordering and renumbers the list when the gap runs out. Drag-to-reorder is offered only in user lists with Custom order.
- **View options:** sort mode and show-completed for smart lists are synced settings (`sort_mode.<smartList>`, `show_completed.<smartList>`). User lists store them on the list row.
- **Undo:** for complete, delete and move. It restores the earlier snapshot with a fresh HLC (so undo syncs as a normal edit). Deleting a list asks for confirmation instead of offering undo, and the default list cannot be deleted.
- **Shortcut scope:** Del deletes the selected task only when focus isn't in a text field.

**Decisions made while implementing (Milestone 4):**
- **Recurrence:** the next due date follows the completed instance's due date, even if it is still in the past (To Do behaviour), or follows today when there was none. Monthly/yearly without BYMONTHDAY clamp to the month end (so 31 Jan → 28 Feb → 28 Mar drifts). With BYMONTHDAY, short months are skipped. INTERVAL weeks count from Monday (RFC WKST=MO).
- **Series ownership:** the completed instance loses its `recurrence`; only the newest open instance carries the series.
- **Scheduling:** reminders are scheduled in-process (timer to the next reminder, capped at 1 min), not with OS-scheduled toasts. They therefore fire only while the app runs; the Milestone 6 tray keeps it running. Missed reminders under 24 h old show as "Missed" on start; older ones are marked handled silently.
- **Fired state:** tracked per device in `local_settings` under `reminders_fired` (task id → reminderAt). A changed or snoozed reminder fires again.
- **Snooze:** sets `reminder_at` to now + 10 min / 1 h. It is a synced edit, visible on other devices.
- **Toast arguments:** `open:<id>`, `complete:<id>`, `snooze<minutes>:<id>`. Notification ids are FNV-1a of the task id.

### Pomodoro
- Start from any task (button on task row and in task detail) or standalone
- Configurable work / short break / long break lengths and cycles before long break (defaults 25 / 5 / 15 / 4)
- Optional auto-start of next session
- Timer is **timestamp-based** (`started_at` + `planned_seconds`), not tick-counting, so it survives sleep, restarts, and device switches; running session syncs
- Notifications at session end; tray tooltip shows countdown; Windows taskbar progress bar via `window_manager`
- Stats view: pomodoros per day / per task / per list

**Decisions made while implementing (Milestone 6):**
- **Session rules:** completed sessions end at `started_at + planned_seconds`, even if noticed later; stopped or skipped sessions end now with `completed = false`. Only completed focus sessions count towards stats and the long-break cycle.
- **Cycle:** a long break follows every `cycles_before_long_break`-th completed focus session in a row. A run resets after a long break or a gap of more than 2 h.
- **Stop vs skip:** Stop abandons and next suggests focus again. Skip abandons and immediately starts what follows (break after focus, focus after a break).
- **Tasks:** breaks have no `task_id`; the next focus session carries the last focus session's task.
- **Late sessions:** a session that ran out more than 5 min ago (app closed or PC asleep) is closed quietly, with no toast and no auto-start.
- **Settings:** synced keys `pomodoro.work_minutes`, `pomodoro.short_break_minutes`, `pomodoro.long_break_minutes`, `pomodoro.cycles_before_long_break`, `pomodoro.auto_start`.
- **Toast arguments:** `pomodoro:next|stop|open`. The reminder service owns the notification plugin's single click handler and forwards `pomodoro:*` to `PomodoroController.handleActivation`.
- **Close to tray:** always on when the tray exists. Quit lives in the tray menu. A first-time toast explains it (local flag `tray.hint_shown`).

### Compact always-on-top mode (Windows first)
- Toggle via button, tray menu, and global hotkey (default `Ctrl+Alt+T`, configurable)
- Small frameless window (default ~320×480), resizable, draggable by a slim header
- Always-on-top on by default in compact mode (toggle pin icon); optional opacity slider
- Shows one chosen list (default My Day), quick-add field with NL parsing, check-off, and the running Pomodoro countdown + controls
- Remembers position/size per monitor configuration (device-local setting); snaps to screen corners; clamps on-screen if a monitor disconnects
- Implement with `window_manager` (`setAlwaysOnTop`, `setAsFrameless`, `setSize`, `setPosition`, `setOpacity`)
- **Decisions made while implementing (Milestone 5):**
  - **Single window:** compact mode reshapes the one app window (no second window). `CompactController` (`app/lib/providers/compact_providers.dart`) owns the switch. `WindowController`/`GlobalHotkeys` wrap the native APIs so tests use fakes (`app/test/fakes.dart`).
  - **Storage:** device-local `compact.pinned`, `compact.opacity`, `hotkey.compact`, `window.normal_bounds`, and `compact.bounds.<displayConfigKey>` (one per monitor arrangement). Synced: `compact_list` (`smart:<name>` / `list:<id>`). A deleted list falls back to My Day.
  - **Placement:** default bottom-right of the primary work area, 16 px margin. After a move settles (400 ms) it snaps within 24 px of an edge and is clamped on-screen. Opacity never goes below 30 %.
  - **Header:** a pan-only drag grip plus the empty header space (no double-tap, see gotchas). Double-click a task *title* to open it in the full window.
  - **Launch flag:** `--compact` starts in compact mode.
  - **Deferred:** the tray toggle and the Pomodoro countdown slot in the compact view come with Milestone 6.
- **Linux note:** works on X11 via `window_manager`. On Wayland, apps can't force always-on-top; document compositor rules instead (e.g. Hyprland `windowrule` with `float` + `pin` matched on the app class). Set a stable app class/ID so such rules are easy.

### Out of scope (for now)
Shared lists, task assignment, Outlook flagged email, Planner/Teams integration, multi-user accounts.

---

## 7. Microsoft To Do import — skipped (2026-12-02)

**Dropped by the owner:** not worth it for a single-user app. Kept below for reference only; don't build it unless asked.

- Microsoft Graph To Do API: `/me/todo/lists`, `/me/todo/lists/{id}/tasks`, `/tasks/{id}/checklistItems` (steps), attachments (later), `linkedResources` (ignore).
- Auth: MSAL device-code flow with a public-client Azure app registration; delegated scope `Tasks.Read` (+ `offline_access` not required for one-shot import). Must work with **personal** Microsoft accounts.
- Map: list → list (wellknownListName `defaultList` → "Tasks"), task title/body/importance/status/dueDateTime/reminderDateTime/recurrence → our fields (Graph recurrence pattern → RRULE), checklistItems → steps, `isInMyDay` is not exposed reliably — skip.
- Idempotent: store `source = mstodo:<id>`; re-running import updates instead of duplicating.
- Lives in the app (desktop) as a one-time wizard under Settings → Import.

---

## 8. Milestones

Each milestone ends with: tests passing, app runs on Windows, short note appended to `CHANGELOG.md`.

1. **Scaffold** — monorepo, `packages/core` with models + HLC + UUIDv7, `app` boots on Windows, `server` boots with `/health`. CI-free; local scripts only.
2. **NL parser** — full §5 table implemented in `core` with ≥ 80 test cases including edge cases (today is Friday, month rollover, leap year, DST change in America/Toronto).
3. **Local app (Windows)** — drift DB, lists/groups, tasks, steps, smart lists, My Day + suggestions, search, sort, DnD, shortcuts, undo, theme. Quick-add uses the parser.
4. **Reminders & recurrence** — native notifications, snooze, recurrence completion behaviour.
5. **Compact always-on-top mode** — per §6.
6. **Pomodoro** — timer, tray, taskbar progress, notifications, stats.
7. **Sync server + client sync** — §4, Dockerfile, deploy notes; two Windows installs stay in sync, offline edits reconcile.
8. ~~**Microsoft To Do import**~~ — skipped (see §7).
9. **Packaging (Windows)** — MSIX or Inno Setup installer, start-with-Windows option, auto-update check (manual download is fine).
   - **Decisions (Milestone 9):**
     - **Installer:** Inno Setup, not MSIX. MSIX needs a signing certificate, and its virtualisation would change data paths and toast identity.
     - **Install location:** per-user to `%LOCALAPPDATA%\Programs\Focus Tasks`. Data stays in `%APPDATA%\dev.focustasks` and is kept on uninstall.
     - **Shortcuts:** carry `AppUserModelID dev.focustasks.FocusTasks` (= `appId` in `app/lib/services/platform_services.dart` = the notification AUMID). The installer's AppId GUID must never change.
     - **Start with Windows:** nativeapi `LaunchAtLogin`, a per-user startup entry named `dev.focustasks.FocusTasks` that runs the exe with `--background`. The installer calls `--enable-autostart` / `--disable-autostart`, which set the entry and exit without UI. `windows/runner/flutter_window.cpp` skips `Show()` when `--background` is present. With no tray, the Dart side shows the window anyway.
     - **Single instance:** `Application.requestSingleInstanceLock(appId)` (debug builds use `appId.debug`). A second launch forwards its arguments and exits; the running copy focuses and handles `--compact`.
     - **Releases:** the repo is **public** (since 2026-12-09). The update check calls `GET /repos/craig0r/focus-tasks/releases/latest` anonymously, daily (local `updates.last_check`), and respects a skipped version (`updates.skipped`). An optional token (Credential Manager key `focus_tasks.github_token`) only raises GitHub's rate limit.
     - **In-app install (added 2026-12-08):** the update banner and About dialog offer **Install** on the Windows installer build (`inAppInstallProvider`). It downloads the release's `…Setup….exe` through the asset API (`Accept: application/octet-stream`, plus the token if one is saved; the redirect to the signed URL is followed without it), checks the asset's GitHub `digest` (SHA-256), starts the installer with `/SILENT /SUPPRESSMSGBOXES /NORESTART /RELAUNCH=1` and quits. The installer's `ShouldRelaunch` check starts the new version. On source builds the button is **Download** (browser). The first in-app update needs a version that has this code (0.10.0+); 0.9.0 is updated by hand.
     - **Versioning:** `app/pubspec.yaml` `version:` is the source of truth (Flutter writes it into the exe; `package_info_plus` reads it back).
10. **Linux** — build, tray, notifications, compact mode (X11) + Wayland docs.
   - **Decisions (Milestone 10):**
     - **No binary packages:** Linux is **built from source** with `scripts/linux/install.sh`. It installs distro build deps (Arch/CachyOS, Debian/Ubuntu, Fedora, openSUSE), uses or clones the Flutter in `.flutter-version`, builds, and installs per-user to `~/.local/share/focus-tasks` with a `focus-tasks` launcher, `.desktop` entry and SVG icon. `--update` and `--uninstall` are supported. The owner tests on CachyOS (KDE Plasma) and may switch distros. User guide: `docs/linux.md`.
     - **Build dependencies:** GTK 3, X11 and Xi (`nativeapi`'s build hook) and libsecret (`flutter_secure_storage_linux`). Tray, autostart and shortcuts use freedesktop interfaces: StatusNotifierItem over D-Bus (no appindicator library), XDG autostart (`~/.config/autostart/dev.focustasks.FocusTasks.desktop`), and X11 grabs or the Wayland GlobalShortcuts portal.
     - **Ids:** the app id / Wayland `app_id` / desktop-file name / icon name is `dev.focustasks.focus_tasks` (`APPLICATION_ID`), with `StartupWMClass=focus_tasks`. Window titles are `Focus Tasks` and, in compact mode, `Focus Tasks (compact)` on all platforms, so compositor rules can target the compact window.
     - **Compact mode on Linux keeps the title bar:** a Flutter-initiated move of a frameless window isn't reliable on Wayland. Always-on-top on Wayland is the compositor's call; `docs/linux.md` has KWin/GNOME/Hyprland recipes.
     - **Runner:** `app/linux/runner/my_application.cc` skips showing the window for `--background` and sets the window icon name.
     - **Wayland rendering:** the runner starts GTK with `GDK_GL=disable` on Wayland (see gotchas). Verified on the owner's CachyOS laptop running **Umbriel** (Noctalia's wlroots compositor), where the window otherwise froze on start. `docs/linux.md` covers Umbriel alongside KDE/GNOME/Hyprland.
     - **Updates:** Linux builds report `builtFromSourceProvider`. An available update says to run `scripts/linux/install.sh --update`, and "Download" opens the release page instead of the Windows installer.
     - **CI:** `.github/workflows/linux.yml` runs `install.sh` end to end on Ubuntu (plus analyze/test, desktop-file validation, a 20 s smoke start under Xvfb, uninstall) and in an `archlinux` container (the pacman path, as a non-root user).
11. **Android** — layouts, notifications, persistent Pomodoro notification, home-screen quick add.
   - **Decisions (Milestone 11, in progress):**
     - **Test device:** the owner's Motorola razr fold (2026), Android 16: a ~412 dp cover screen and a ~860 dp inner screen. Built and run from this Windows PC over USB (`adb`).
     - **Layouts by width** (`LayoutSize` in `app/lib/ui/layout.dart`, any platform): under 600 dp, *compact*: lists in a slide-out drawer (menu button in the list header), a task's details cover the list and Back closes them. 600–1000 dp, *medium*: drawer, tasks and details side by side. 1000 dp and up, *expanded*: the desktop three columns. Narrow desktop windows get the same layouts. Suggestions cover the list on compact.
     - **Reminders on Android:** Android doesn't keep the app running, so the nearest 64 upcoming reminders are also handed to the OS (`zonedSchedule`, exact alarms via `USE_EXACT_ALARM`, inexact fallback), tracked per device in `local_settings` under `reminders_scheduled`. One that comes due while the app runs is marked fired without a second toast. Complete/Snooze run in a background isolate (`reminderActionInBackground`) without opening the app; the database uses drift's `shareAcrossIsolates` so an open UI sees the change, and a snooze is rescheduled there. Known gap: an edit made on another device reaches the phone's alarms only when the phone app next runs and syncs.
     - **Android releases:** `FocusTasks-X.Y.Z.apk` is built on this PC (`flutter build apk --release`) and attached to the GitHub release by hand (`gh release upload`). It is signed with this PC's debug key (`%USERPROFILE%\.android\debug.keystore`, via the release `signingConfig`), so it installs over the debug builds; keep (and back up) that keystore or the next APK won't install as an update. A proper release key and CI build can come later.
     - **Touch:** on Android a long-press on a task opens its menu (including Move to…). Tasks aren't dragged onto lists there; drag-to-reorder by the handle still works. Compact mode and the hotkey setting are hidden off desktop.
12. **Optional** — CalDAV VTODO backend as alternative sync target; attachments; LLM parse fallback.

---

## 9. Conventions

- Dart: `dart format`, `flutter analyze` / `dart analyze` clean, `very_good_analysis` or `flutter_lints`.
- No business logic in widgets. Widgets call providers; providers call repositories; repositories wrap drift.
- All dates through one `Clock` abstraction in `core` so tests can freeze "now" and time zone. `Clock.location` is the user's zone (default America/Toronto via the `timezone` package; the app will pass the user's setting). Use `clock.today()` for local dates and `clock.atLocal(date, h, m)` for reminder instants, never `DateTime.now()`.
- Commit small, one concern per commit, imperative messages.
- **Repo and CI:** public GitHub repo `craig0r/focus-tasks` (`main`, public since 2026-12-09; the history was rewritten before publishing to drop the owner's work email, employer details and homelab names, so never add those back). CI is three workflows. `.github/workflows/server-image.yml`: on pushes touching `server/`, `packages/core/` or the workflow, it runs the core and server tests, then builds and pushes `ghcr.io/craig0r/focus-tasks-sync:latest` (and `:sha-<short>`) as a private package. `.github/workflows/release.yml` runs on `v*` tags (tests, release build, installer, GitHub Release). `.github/workflows/linux.yml` builds and tests the Linux app with `scripts/linux/install.sh` on pushes touching the app. Ordinary pushes don't build the app, so run `scripts/check.ps1` locally before pushing.
- When a decision in this file changes, update this file in the same commit.

## 10. Dev environment (Windows)

**Paths on this machine**
- Flutter SDK: `C:\dev\flutter` (extracted from the stable zip, not git-cloned). `C:\dev\flutter\bin` is on the **user** PATH.
- Project repo: `C:\dev\focus-tasks` (this folder).
- Dart package cache: `%LOCALAPPDATA%\Pub\Cache`.

**Prerequisites**
- Flutter SDK (stable); `flutter doctor` must show green for *Windows Version* and *Visual Studio – develop Windows apps*. Android toolchain and Chrome warnings are expected and ignored until Milestone 11.
- Visual Studio 2022 (Community is fine) with the **Desktop development with C++** workload. VS Code alone is not enough.
- Windows **Developer Mode** on (Settings → System → For developers), required for plugin symlinks.
- Git.

**Machine quirks**
- Endpoint security software on this machine scans each new file. It made extracting the SDK zip with Explorer hang, and it will slow `flutter pub get` and Windows builds too. Folder exclusions are requested/expected for `C:\dev\flutter`, `%LOCALAPPDATA%\Pub\Cache` and `C:\dev\focus-tasks` (at least `build\` and `.dart_tool\`). Never exclude processes such as `dart.exe` or `flutter.bat`. If builds are unusually slow, suspect the endpoint security software before suspecting the code.
- Shell is **PowerShell**. `where` there is an alias for `Where-Object`; use `where.exe` or `Get-Command` to locate executables. Use PowerShell syntax in any commands you suggest.
- After any PATH change, every terminal app (Windows Terminal, VS Code) must be fully closed and reopened; new tabs inherit the old PATH.
- Keep all project and SDK paths free of spaces and outside OneDrive-synced folders.

**Commands**
- Run app: `cd app; flutter run -d windows`
- Test core: `cd packages/core; dart test`
- Server locally: `cd server; $env:SYNC_TOKEN='dev'; $env:DB_PATH='.\dev.db'; dart run bin/server.dart`
- Everything (format, analyze, test across core/server/app): `.\scripts\check.ps1`
- Linux (on a Linux machine): `scripts/linux/install.sh` (first time), `--update`, `--uninstall`. Flutter version for every build: `.flutter-version`.
- Release: bump `version:` in `app/pubspec.yaml`, add a CHANGELOG entry, commit and push, then `git tag vX.Y.Z; git push origin vX.Y.Z`. `.github/workflows/release.yml` tests, builds and publishes `FocusTasks-Setup-X.Y.Z.exe` as a GitHub Release. Local installer build: `.\scripts\build-installer.ps1` (needs Inno Setup 6).

---

## 11. Current status & open items

- [x] Feature set, stack and architecture agreed (this file)
- [x] Flutter SDK extracted to `C:\dev\flutter` and added to PATH
- [x] `flutter doctor` clean for Windows (Flutter 3.50.1 / Dart 3.14, VS 2022 C++ workload, Developer Mode) — 2026-11-30
- [x] Milestone 1 (Scaffold) — 2026-11-30
- [x] Milestone 2 (NL parser) — 2026-11-30
- [x] Milestone 3 (Local app, Windows) — 2026-12-01
- [x] Milestone 4 (Reminders & recurrence) — 2026-12-01, except one open check below
- [x] Real reminder toast confirmed on Windows by the owner — 2026-12-01
- [x] Milestone 5 (Compact always-on-top mode) — 2026-12-01
- [ ] Manually try compact mode: Ctrl+Alt+T in and out, drag the grip near a corner (it should snap), change monitors, pin/opacity. The automated check covered `--compact` placement only.
- [x] Milestone 6 (Pomodoro) — 2026-12-01
- [ ] Manually check Pomodoro on the desktop: the tray icon changes colour and its tooltip counts down, the taskbar shows progress, a 1-minute focus session (set Focus to 1 in Pomodoro settings) ends with a toast whose button starts the break, the tray menu works, and closing the window keeps it in the tray.
- [x] Milestone 7 (Sync server + client sync) — 2026-12-02.
- [ ] Deploy the sync server on the owner's server with `deploy/docker-install.sh` (then `--check`), per `docs/deploy.md`: `docker login ghcr.io` with a `read:packages` token, write the compose file and `.env` into `/opt/focus-tasks` (owned by the user, see the doc), `docker compose pull` + `up -d`, point the reverse proxy at `127.0.0.1:8087`, then turn on sync in each install (Settings → Sync…). Not yet tested: two real installs syncing.
- [x] Milestone 8 (Microsoft To Do import) — skipped by the owner, 2026-12-02. Tasks will be re-entered by hand.
- [x] Milestone 9 (Windows packaging) — 2026-12-02. First release: tag `v0.9.0`.
- [x] Released `FocusTasks-Setup-0.9.0.exe` installed on this PC by the owner; compact mode confirmed working — 2026-12-07
- [x] Milestone 10 (Linux, build from source) — 2026-12-07
- [x] Linux build installs and runs on the owner's CachyOS laptop (Umbriel + Noctalia, not KDE) with the `GDK_GL=disable` workaround — 2026-12-08
- [ ] On the CachyOS laptop (Umbriel): `scripts/linux/install.sh --update`, then check plain `focus-tasks` works without env vars, the tray icon (Noctalia), a reminder notification, compact mode (+ Mod+P / the Umbriel rule from `docs/linux.md`), Ctrl+Alt+T, start at sign-in, and sync with the Windows install.

Update this checklist as items are completed.
