# Changelog

## 0.11.1 (2026-12-09)

- **No built-in sync server.** The Sync dialog's server URL starts empty (with an example); enter your own server's address. Installs that already sync keep their saved URL.
- **Dismiss on the undo banner.** The "Completed …" banner still stays until you act on it, and now has a **Dismiss** button next to **Undo**.
- **Updates without a token.** The repository is public, so the app checks GitHub once a day and **Install** works without a saved token. A token is now optional (it only raises GitHub's rate limit).
- **Android (early).** The app runs on Android phones and foldables, built from this repo: lists slide out as a drawer on narrow screens, task details open full screen (Back closes them), and an unfolded screen shows tasks and details side by side. Long-press a task for its menu. Reminders are scheduled with Android so they arrive while the app is closed, and Complete/Snooze work from the notification without opening it. The release includes `FocusTasks-0.11.1.apk` to sideload. Still to come: the Pomodoro countdown notification and a home-screen quick add.

## 0.10.0 (2026-12-08)

- **Left-over tasks stay in My Day.** Open tasks that are overdue, or were added to an earlier day's My Day, appear in a red **Overdue** section at the top of My Day instead of disappearing. A task carried over without a due date shows a red "From yesterday" (or the date). Overdue tasks stay until you complete or reschedule them; "Overdue" is gone from Suggestions.
- **In-app updates (Windows).** With your GitHub token saved in About & updates, the update banner offers **Install**. It downloads the new installer, checks it against GitHub's SHA-256, installs it silently, and restarts the app. Without a token it still opens the download in your browser.
- **My Day includes tasks due today** automatically, without adding them by hand. They stay while they're due today. To take one out, change its due date. The detail pane and menu show "In My Day (due today)", and "Due today" is gone from Suggestions.

## Milestone 10 — Linux, built from source (2026-12-07)

- **`scripts/linux/install.sh`:** installs build dependencies (Arch/CachyOS, Debian/Ubuntu, Fedora, openSUSE), uses the Flutter version in `.flutter-version` or clones it once, builds a release, and installs it per-user with a `focus-tasks` launcher, an app-menu entry (with a Compact mode action) and an icon. `--update` pulls and rebuilds; `--uninstall` removes the app and its autostart entry and keeps your data. No binary packages.
- **Linux runner:** honours `--background` (start hidden in the tray) and uses the app id as the window icon name.
- **Compact mode:** the window title becomes "Focus Tasks (compact)" on all platforms, so compositor rules can target it. On Linux the compact window keeps its title bar, because a frameless drag isn't reliable on Wayland.
- **Wording:** secret-storage text names the platform's keyring instead of Windows Credential Manager. On source builds, an available update points to `install.sh --update` and the release page.
- **Docs:** `docs/linux.md` covers install and update, plus per-desktop notes for KDE Plasma, GNOME and Hyprland: tray, keep-above rules, global shortcut, keyring and autostart.
- **CI:** `.github/workflows/linux.yml` runs the install script on Ubuntu (then analyze, tests, desktop-file validation, a smoke start under Xvfb, and uninstall) and in an Arch container. `release.yml` now reads `.flutter-version` too.
- **Fixes from the first real runs (2026-12-08):**
  - No crash without a Secret Service keyring; saving a token explains instead.
  - Reminders start on Linux; the app no longer asks for notification launch details, which Linux doesn't support.
  - The window froze on start under Umbriel (Noctalia's wlroots compositor): GTK's OpenGL path deadlocked with Flutter. The runner now sets `GDK_GL=disable` on Wayland; `FOCUS_TASKS_GTK_GL=1` opts out.
  - `docs/linux.md` covers Umbriel, and the keyring notes name any Secret Service provider.
- **Tried on the owner's CachyOS laptop (Umbriel + Noctalia):** runs with the Wayland fix; the full feature check is still to do.

## Milestone 9 — Windows packaging (2026-12-02)

- **Installer (`app/installer/focus_tasks.iss`, Inno Setup 6):**
  - Per-user install to `%LOCALAPPDATA%\Programs\Focus Tasks`, no admin needed.
  - Start menu shortcuts (normal and "compact") carry the app's notification id, so toasts keep working.
  - Optional desktop shortcut, and a "Start Focus Tasks when I sign in" option.
  - Closes a running copy before upgrading. The uninstaller removes the startup entry and keeps your data.
- **Start with Windows:** a switch in About & updates. It registers a per-user startup entry running `focus_tasks.exe --background`; the Windows runner then never shows the window, so the app starts in the tray.
- **Single instance:** a second launch hands its arguments to the running copy, which comes forward (and enters compact mode for `--compact`).
- **Update check:** About & updates shows the version, with Check for updates, Download, Skip this version and the Releases page. Because the repo is private, automatic daily checks need an optional read-only GitHub token (kept in Credential Manager). Without one, Check for updates opens the Releases page. A banner offers new versions.
- **Releases:** `.github/workflows/release.yml` builds and publishes `FocusTasks-Setup-<version>.exe` when a `v*` tag matching the pubspec version is pushed. `scripts/build-installer.ps1` builds one locally (needs Inno Setup).
- **Version 0.9.0.** The executable's product name, company and copyright are set.
- **Tests:** core 290, server 14, app 93. Verified on the release exe:
  - the autostart flags add and remove the startup entry and exit in about 1 s;
  - `--background` starts with the window hidden;
  - a second launch exits and brings the running window forward.

## Milestone 7 — Sync server + client sync (2026-12-02)

- **Server:**
  - SQLite store with one generic `records` table, per-row last-write-wins by HLC (tombstones win ties), a global `server_seq`, and paged pulls.
  - Idempotent re-push. Per-row rejections are `stale`, `invalid` and `clock_drift`. Rows are validated and normalised through `core`.
  - Bearer-token auth (`/health` public), backups at start-up and every 24 h (newest 14 kept), and a `--health` self-check.
- **Deployment:** a Dockerfile (`debian:stable-slim`), `deploy/docker-compose.yml`, and `docs/deploy.md` for a self-hosted server. The compiled server binary was smoke-tested end to end; the Docker image itself was not built (no Docker on the dev PC).
- **Client:**
  - Opt-in sync, off by default (local-only). Settings → Sync… has an on/off switch, the server URL, the token (stored in Windows Credential Manager), Test connection, Sync now, Re-upload everything, and a status line. A sidebar cloud icon shows the state.
  - It syncs on start, after local changes (2 s debounce), on window focus and every 5 min.
  - A second install adopts the first one's "Tasks" list instead of creating a duplicate.
- **Tests:** core 281, server 14, app 80. These include 15 two-install convergence tests against the real server in-process (offline edits, conflicting edits either order, delete vs edit, recurring completion, batching, edits during a push, HLC catch-up, clock drift, re-upload after server loss), 11 controller tests and a Sync dialog widget test.
- **Bugs found while testing:** generic drift column comparisons and updates failed drift's runtime type checks (now typed columns and `customUpdate`), and a fresh second install would have duplicated the default "Tasks" list.

## Milestone 6 — Pomodoro (2026-12-01)

- **`core` Pomodoro logic:**
  - `PomodoroSettings` (synced, defaults 25/5/15/4, optional auto-start).
  - A timestamp-based `PomodoroStatus` that survives sleep, restarts and device switches.
  - `kindAfter`: a long break after every Nth completed focus session in a row; a run resets after a long break or a 2 h gap.
  - Per-day, per-task and per-list stats, and `formatCountdown`.
- **Timer (`PomodoroController`):**
  - **Controls:** start standalone or for a task, stop, and skip (focus → break, break → focus on the same task).
  - **Completion:** when time is up the session completes at its planned end, with a Windows toast. It offers a "Start …" button, or "Stop" when auto-start began the next session.
  - **Restart and sleep:** after a restart the timer resumes. Sessions that ran out more than 5 min ago close quietly, with no toast and no auto-start.
- **Tray (`nativeapi` `TrayIcon`, not `tray_manager`):**
  - **Icon:** drawn at runtime in blue (idle), red (focus) or green (break).
  - **Tooltip:** shows the countdown and the task.
  - **Menu:** Show, Compact mode, Start focus/Stop timer, Quit.
  - **Close to tray:** closing the window (title-bar X / Alt+F4) hides it to the tray, and the first time this happens a toast explains it.
- **Taskbar progress:** via `Application.setProgressBar`.
- **UI:**
  - A Pomodoro bar above quick-add, also shown in the compact window.
  - A timer button on task rows, and a "Start a Pomodoro" entry plus the task's total in the detail pane.
  - Pomodoro settings and a stats dialog (last 7 days, by task, by list).
- **Bugs found by tests:**
  - Auto-start rewrote the just-completed session as abandoned (so no long breaks and wrong stats). Start/stop/skip now read the running session from the database.
  - After stopping focus early the app suggested a break; now it suggests focus.
  - The ticker now publishes only when the displayed second changes.
- **Tests:** core 281, server 2, app 53. Verified on Windows: the tray initialises (3 icons rendered, tray created), and a title-bar close is intercepted (window hidden, process alive).
- **Not yet verified by eye:** the tray icon and tooltip, the taskbar progress bar, and the end-of-session toast (the PC was locked during the check).

## Milestone 5 — Compact always-on-top mode (2026-12-01)

- **`core` geometry:** `Box`, `displayConfigKey`, default bottom-right placement, snapping to edges and corners (24 px), and clamping on-screen (a window left on a disconnected monitor moves to the primary).
- **Compact window:** frameless, 320×480 by default, resizable down to 240×280, pinned on top by default, with an opacity slider (30–100 %).
  - **Header:** a drag grip, list picker (My Day, Important, Planned, All, or any list; synced), pin and expand.
  - **Body:** quick-add with full NL parsing and check-off with undo. Double-clicking a task title opens it in the full window.
- **Toggle:** a sidebar button, the global hotkey Ctrl+Alt+T (configurable under Settings, validated, keeps the old one if invalid or taken), and the `--compact` launch flag. The tray toggle comes with Milestone 6.
- **Window memory:** position and size are remembered per monitor arrangement (device-local) and snapped/clamped after each move. Leaving compact mode restores the normal window where it was.
- **Platform APIs:** `window_manager` 0.7 native API and `nativeapi` (displays, global shortcuts). `hotkey_manager` is not needed.
- **Fixed during real-window testing:** window_manager's `DragToMoveArea` delayed button taps by its double-tap timeout and would maximise on double-click, so it was replaced with a plain drag grip. A one-shot bounds set mis-placed the window (now resize, then move). Awaiting a subscription cancel stalled leaving compact mode.
- **Tests:** core 265, server 2, app 39. Verified on Windows: `--compact` opens a 320×480 topmost frameless window in the primary's bottom-right corner, and the app's own placement is not saved as a user move.
- **Not yet verified by hand:** toggling with Ctrl+Alt+T, dragging to snap, and leaving compact mode on the real desktop.

## Milestone 4 — Reminders & recurrence (2026-12-01)

- **`core` recurrence:** `Rrule.nextAfter` handles daily/weekly (incl. several days and every-N-weeks)/monthly (month-end clamping, or BYMONTHDAY skipping short months)/yearly. `nextInstance` keeps a reminder's local wall time across DST and keeps any offset from the due date. `stepsForNextInstance` copies steps as incomplete. `dueReminders`, `staleReminders` and `nextReminderAfter` decide what to notify.
- **Completing a recurring task** creates the next instance in the same transaction, matching To Do. It copies title, notes, steps (reset), list, importance and recurrence; My Day is not carried over. The completed instance drops its recurrence. Undo removes the new instance and restores the original.
- **Reminders:** native notifications via `flutter_local_notifications` (Windows toasts, reminder scenario) with Complete, Snooze 10 min and Snooze 1 h buttons. Clicking a toast focuses the window and opens the task.
- **Scheduling:** in-process, not handed to the OS. Reminders missed while the app was closed show as "Missed" on the next start if under 24 h old. Which reminders have fired is tracked per device in `local_settings`. Completing a task in the app clears its toast.
- **Window control:** `window_manager` 0.7 with its native API, used here to focus the window.
- **Fixed in `core`:** `FixedClock.local` now reports a plain UTC `DateTime`.
- **Tests:** core 250, server 2, app 27 (reminder service, recurring completion in the repository and through the UI).
- **Not yet verified:** a real toast appearing on the Windows desktop. Everything up to the plugin call is tested with a fake notifier.

## Milestone 3 — Local app, Windows (2026-12-01)

- **Storage:** drift database with every §3 table, sync columns and the client-only `dirty` flag, plus an unsynced `local_settings` table for the HLC node id and state. It lives in `%APPDATA%\dev.focustasks\focus_tasks\`.
- **Repositories (tasks/steps, lists/groups, settings):** each write stamps a fresh HLC and marks the row dirty. Deletes are soft. Deleting a list deletes its tasks; deleting a group ungroups its lists. A default "Tasks" list is created on first run.
- **`core` additions:** smart-list membership, Planned buckets, sorting, search, My Day suggestions, fractional ordering, and `copyWith` on models. `Clock.atLocal` now returns a plain UTC `DateTime`.
- **UI:** a three-pane layout (sidebar, task list, detail).
  - **Lists:** smart lists with counts, lists and groups with emoji and theme colour, a per-view sort menu and a show/hide-completed toggle.
  - **My Day:** a date header and a Suggestions panel.
  - **Detail pane:** steps, My Day, reminder, due date, repeat, list, notes and delete.
  - **Search:** across titles, notes and steps.
- **Quick-add:** uses `TaskParser` with inline highlights and a preview chip. Clicking a highlight, or pressing Backspace right after it is recognised, keeps the phrase as text.
- **Interaction:** drag-and-drop to reorder (manual sort), and dragging a task onto a list, My Day or Important. Shortcuts: Ctrl+N, Ctrl+F, Ctrl+D, Ctrl+T, Ctrl+Enter and Del. Undo snackbars for complete, delete and move. Light/dark/system theme and a Sunday/Monday week start.
- **Tests:** core 229, server 2, app 18 (11 repository tests on in-memory SQLite and 7 widget tests driving the real UI).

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
