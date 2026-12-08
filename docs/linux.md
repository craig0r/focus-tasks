# Focus Tasks on Linux

Linux builds are made from source with `scripts/linux/install.sh`. The script works on Arch-based distros (CachyOS, Manjaro, EndeavourOS), Debian/Ubuntu and derivatives, Fedora and openSUSE. GitHub Actions runs the same script on Ubuntu and Arch for every change to the app.

## Install

The repo is private, so clone it with your GitHub login (the GitHub CLI is easiest):

```bash
sudo pacman -S --needed github-cli git      # Arch/CachyOS; use apt/dnf elsewhere
gh auth login                               # choose "Login with a web browser"
gh repo clone craig0r/focus-tasks ~/src/focus-tasks
cd ~/src/focus-tasks
scripts/linux/install.sh
```

Run it as your normal user. It asks for your password once (for `sudo` and the package manager), then:

1. Installs the build tools and libraries: clang, cmake, ninja, pkg-config, and GTK 3, X11, Xi and libsecret development files.
2. Uses Flutter from your `PATH` if it's the version in `.flutter-version`; otherwise it downloads that version once into `~/.local/share/focus-tasks-flutter`.
3. Builds the app and installs it for your user only: `~/.local/share/focus-tasks/`, a `focus-tasks` command in `~/.local/bin`, and an app-menu entry (with a "Compact mode" action) and icon.

The first run takes a while, mostly for the Flutter download and first build.

**Update:** `scripts/linux/install.sh --update` pulls the latest code, rebuilds and reinstalls. Quit the app from its tray menu first.

**Uninstall:** `scripts/linux/install.sh --uninstall`. Your tasks stay in `~/.local/share/dev.focustasks.focus_tasks`; delete that folder too for a clean slate.

**Data and sync:** the database is separate from any Windows install. Turn on **Settings → Sync…** with the same server URL and token to share tasks between machines.

## Desktop notes

Everything works on an **X11** session. On **Wayland** the compositor decides some things that apps can't force:

| | KDE Plasma | GNOME | Umbriel (Noctalia) | Hyprland / other wlroots |
|---|---|---|---|---|
| Tray icon | ✓ built in | needs the **AppIndicator** extension (preinstalled on Ubuntu) | needs a bar with a system tray | needs a bar with a tray (e.g. Waybar `tray` module) |
| Notifications with buttons | ✓ | ✓ | depends on the notification daemon | depends on the daemon (mako, dunst, swaync) |
| Compact window always on top | use a window rule (below) | via the window menu (below) | pin it with **Mod+P** (below) | use a window rule (below) |
| Global shortcut (Ctrl+Alt+T) | ✓ via the GlobalShortcuts portal (Plasma asks once) | GNOME 48+ via the portal | Umbriel's portal supports it; otherwise bind a key (below) | portal support varies; bind a key yourself (below) |
| Start when I sign in | ✓ (XDG autostart) | ✓ | needs a session that runs XDG autostart | needs a session that runs XDG autostart (e.g. `dex -a` in your config) |

**The compact window on Linux keeps its title bar.** Dragging a frameless window isn't reliable on Wayland, and the title bar always lets you move it. Its title is **`Focus Tasks (compact)`**, so rules can target it alone. The app id (Wayland) / class (X11) is **`dev.focustasks.focus_tasks`**.

**Rendering on Wayland.** On Wayland the app starts with `GDK_GL=disable`. Flutter still draws on the GPU; GTK just copies the finished frames to the window without its own OpenGL context. Without it, the window froze on start under Umbriel: GTK's OpenGL path and Flutter wait for each other. If you have set `GDK_GL` yourself, the app leaves it alone. `FOCUS_TASKS_GTK_GL=1 focus-tasks` turns the workaround off, e.g. to test whether a newer GTK, Flutter or compositor still needs it. Running through Xwayland (`GDK_BACKEND=x11 focus-tasks`) also works.

**KDE Plasma: keep the compact window on top.** In System Settings → Window Management → Window Rules → Add New…:
- **Window class:** `dev.focustasks.focus_tasks` (Exact match). **Window title:** `Focus Tasks (compact)` (Exact match).
- Add property **Keep above other windows** → *Force* → *Yes*. Optionally add **Skip taskbar** and **No titlebar and frame**.

**GNOME:** press **Alt+Space** in the compact window and choose **Always on Top**.

**Umbriel** (`~/.config/umbriel/config.toml`): press **Mod+P** in the compact window to pin it. Window rules can make it float and bind a key to compact mode:

```toml
[keybinds]
"Ctrl+Alt+T" = "spawn focus-tasks --compact"

[[window_rule]]
match.app_id = '^dev\.focustasks\.focus_tasks$'
match.title = '^Focus Tasks \(compact\)$'
default_floating = true
```

Check the values Umbriel sees with `umbriel windows --json`, and the config with `umbriel config validate`.

**Hyprland** (`~/.config/hypr/hyprland.conf`; syntax for 0.4x):

```
windowrulev2 = float, class:^(dev\.focustasks\.focus_tasks)$, title:^(Focus Tasks \(compact\))$
windowrulev2 = pin,   class:^(dev\.focustasks\.focus_tasks)$, title:^(Focus Tasks \(compact\))$
bind = CTRL ALT, T, exec, focus-tasks --compact
```

Running `focus-tasks --compact` while the app is open switches the running copy to compact mode. That makes it a good command for a compositor key binding wherever the global shortcut isn't available.

**Keyring (sync and GitHub tokens):** tokens are stored through the freedesktop **Secret Service** API, so any provider works: GNOME Keyring, KWallet (enable it in System Settings → KWallet), KeePassXC (Settings → Secret Service Integration) or another. Without one the app still runs, but the Sync and update dialogs say they can't save a token until one is running.

**Closing the window** hides it in the tray, as on Windows. If your desktop shows no tray icon, run `focus-tasks` again to bring the window back, or quit with `pkill -x focus_tasks`.
