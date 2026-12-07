#!/usr/bin/env bash
# Build Focus Tasks from source and install it for the current user.
#
#   scripts/linux/install.sh              install build deps, build, install
#   scripts/linux/install.sh --update     git pull, then rebuild and reinstall
#   scripts/linux/install.sh --uninstall  remove the app (keeps your data)
#   scripts/linux/install.sh --help
#
# Options: --no-deps   don't install system packages (you've done it)
#
# Works on Arch/CachyOS/Manjaro/EndeavourOS, Debian/Ubuntu/Mint/Pop!_OS,
# Fedora and openSUSE; elsewhere it lists the packages to install yourself.
# Run as your normal user from a checkout of the repo; it uses sudo only
# for the package manager. Nothing is written outside your home directory
# apart from system packages.
#
# Installs to:
#   ~/.local/share/focus-tasks/            the built app
#   ~/.local/bin/focus-tasks               launcher symlink
#   ~/.local/share/applications/dev.focustasks.focus_tasks.desktop
#   ~/.local/share/icons/hicolor/scalable/apps/dev.focustasks.focus_tasks.svg
# Flutter (the version in .flutter-version) is used from PATH if it matches,
# otherwise cloned once into ~/.local/share/focus-tasks-flutter.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
APP_ID=dev.focustasks.focus_tasks      # = APPLICATION_ID in app/linux/CMakeLists.txt
AUTOSTART_ID=dev.focustasks.FocusTasks # = appId in app/lib/services/platform_services.dart
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"
INSTALL_DIR="$DATA_HOME/focus-tasks"
DESKTOP_FILE="$DATA_HOME/applications/$APP_ID.desktop"
ICON_FILE="$DATA_HOME/icons/hicolor/scalable/apps/$APP_ID.svg"
AUTOSTART_FILE="$CONFIG_HOME/autostart/$AUTOSTART_ID.desktop"
FLUTTER_VERSION="$(tr -d '[:space:]' < "$REPO_ROOT/.flutter-version")"
FLUTTER_HOME="${FLUTTER_HOME:-$DATA_HOME/focus-tasks-flutter}"

bold() { printf '\033[1m%s\033[0m\n' "$*"; }
ok()   { printf '  \033[32m✓\033[0m %s\n' "$*"; }
info() { printf '  %s\n' "$*"; }
warn() { printf '  \033[33m!\033[0m %s\n' "$*"; }
die()  { printf '\033[31mError:\033[0m %s\n' "$*" >&2; exit 1; }

usage() { sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; }

# --- System packages ---------------------------------------------------------

DEPS_DOC="a C/C++ toolchain (clang + gcc/g++), cmake, ninja, pkg-config, and the
  development packages for GTK 3, X11, Xi and libsecret, plus git, curl,
  unzip, xz and which"

install_deps() {
  bold "1. Build dependencies"
  local id="" like=""
  if [ -r /etc/os-release ]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    id="${ID:-}"
    like="${ID_LIKE:-}"
  fi
  local family=""
  case " $id $like " in
    *" arch "*|*" cachyos "*|*" manjaro "*|*" endeavouros "*) family=arch ;;
    *" debian "*|*" ubuntu "*) family=debian ;;
    *" fedora "*|*" rhel "*|*" centos "*) family=fedora ;;
    *" opensuse"*|*" suse "*|*" sles "*) family=suse ;;
  esac
  case "$family" in
    arch)
      sudo pacman -S --needed --noconfirm base-devel clang cmake ninja pkgconf \
        gtk3 libx11 libxi libsecret git curl unzip xz which ;;
    debian)
      sudo apt-get update -qq
      sudo apt-get install -y build-essential clang cmake ninja-build pkg-config \
        libgtk-3-dev libx11-dev libxi-dev libsecret-1-dev liblzma-dev \
        git curl unzip xz-utils ;;
    fedora)
      sudo dnf install -y clang gcc-c++ cmake ninja-build pkgconf-pkg-config \
        gtk3-devel libX11-devel libXi-devel libsecret-devel git curl unzip xz which ;;
    suse)
      sudo zypper --non-interactive install clang gcc-c++ cmake ninja pkgconf-pkg-config \
        gtk3-devel libX11-devel libXi-devel libsecret-devel git curl unzip xz which ;;
    *)
      warn "Unrecognised distro (${id:-unknown}). Install $DEPS_DOC,"
      warn "then re-run with --no-deps."
      exit 1 ;;
  esac
  ok "build dependencies installed ($family family)"
}

# --- Flutter -------------------------------------------------------------------

flutter_version_of() {
  "$1" --version --machine 2>/dev/null | sed -n 's/.*"frameworkVersion": *"\([^"]*\)".*/\1/p' | head -n1
}

ensure_flutter() {
  bold "2. Flutter $FLUTTER_VERSION"
  local on_path
  on_path="$(command -v flutter || true)"
  if [ -n "$on_path" ] && [ "$(flutter_version_of "$on_path")" = "$FLUTTER_VERSION" ]; then
    FLUTTER="$on_path"
    ok "using $FLUTTER"
    return
  fi
  if [ -x "$FLUTTER_HOME/bin/flutter" ]; then
    if [ "$(flutter_version_of "$FLUTTER_HOME/bin/flutter")" != "$FLUTTER_VERSION" ]; then
      info "Switching $FLUTTER_HOME to $FLUTTER_VERSION..."
      git -C "$FLUTTER_HOME" fetch --depth 1 origin "refs/tags/$FLUTTER_VERSION:refs/tags/$FLUTTER_VERSION"
      git -C "$FLUTTER_HOME" checkout -q "$FLUTTER_VERSION"
    fi
  else
    info "Downloading Flutter $FLUTTER_VERSION to $FLUTTER_HOME (one-off, ~1 GB with tools)..."
    mkdir -p "$(dirname "$FLUTTER_HOME")"
    git clone --depth 1 --branch "$FLUTTER_VERSION" https://github.com/flutter/flutter.git "$FLUTTER_HOME"
  fi
  FLUTTER="$FLUTTER_HOME/bin/flutter"
  "$FLUTTER" --disable-analytics >/dev/null 2>&1 || true
  "$FLUTTER" precache --linux >/dev/null
  ok "using $FLUTTER ($(flutter_version_of "$FLUTTER"))"
}

# --- Build and install -----------------------------------------------------------

build() {
  bold "3. Build"
  cd "$REPO_ROOT/app"
  "$FLUTTER" pub get
  "$FLUTTER" build linux --release
  local arch
  case "$(uname -m)" in
    aarch64|arm64) arch=arm64 ;;
    *) arch=x64 ;;
  esac
  BUNDLE="$REPO_ROOT/app/build/linux/$arch/release/bundle"
  [ -x "$BUNDLE/focus_tasks" ] || die "build finished but $BUNDLE/focus_tasks is missing"
  ok "built $BUNDLE"
}

install_app() {
  bold "4. Install"
  if pgrep -x focus_tasks >/dev/null 2>&1; then
    warn "Focus Tasks is running; quit it from the tray menu and start it again after this."
  fi
  rm -rf "$INSTALL_DIR"
  mkdir -p "$INSTALL_DIR" "$BIN_DIR" "$(dirname "$DESKTOP_FILE")" "$(dirname "$ICON_FILE")"
  cp -r "$BUNDLE"/. "$INSTALL_DIR"/
  ln -sfn "$INSTALL_DIR/focus_tasks" "$BIN_DIR/focus-tasks"
  install -m 644 "$REPO_ROOT/app/linux/focus-tasks.svg" "$ICON_FILE"
  cat > "$DESKTOP_FILE" <<EOF
[Desktop Entry]
Type=Application
Name=Focus Tasks
GenericName=Task list
Comment=Tasks, natural-language dates, Pomodoro and a compact always-on-top list
Exec="$INSTALL_DIR/focus_tasks"
Icon=$APP_ID
Terminal=false
Categories=Office;ProjectManagement;Utility;
Keywords=todo;tasks;pomodoro;reminders;
StartupWMClass=focus_tasks
StartupNotify=true
Actions=compact;

[Desktop Action compact]
Name=Compact mode
Exec="$INSTALL_DIR/focus_tasks" --compact
EOF
  command -v update-desktop-database >/dev/null && update-desktop-database -q "$(dirname "$DESKTOP_FILE")" || true
  command -v gtk-update-icon-cache >/dev/null && gtk-update-icon-cache -q -t "$DATA_HOME/icons/hicolor" || true
  ok "installed to $INSTALL_DIR"
  ok "menu entry: Focus Tasks (and Focus Tasks › Compact mode)"
  case ":$PATH:" in
    *":$BIN_DIR:"*) ok "launcher: focus-tasks" ;;
    *) warn "$BIN_DIR is not on your PATH; start it from the menu or run $BIN_DIR/focus-tasks" ;;
  esac
}

uninstall() {
  bold "Uninstall"
  rm -f "$AUTOSTART_FILE" && ok "start-at-sign-in entry removed (if there was one)"
  rm -rf "$INSTALL_DIR"
  rm -f "$BIN_DIR/focus-tasks" "$DESKTOP_FILE" "$ICON_FILE"
  command -v update-desktop-database >/dev/null && update-desktop-database -q "$(dirname "$DESKTOP_FILE")" || true
  ok "Focus Tasks removed"
  info "Kept: your data in $DATA_HOME/$APP_ID and the Flutter SDK in $FLUTTER_HOME"
  info "(delete those folders too for a complete removal)."
}

main() {
  local deps=1 mode=install
  for arg in "$@"; do
    case "$arg" in
      --no-deps) deps=0 ;;
      --update) mode=update ;;
      --uninstall) mode=uninstall ;;
      -h|--help) usage; exit 0 ;;
      *) usage; exit 64 ;;
    esac
  done
  [ "$(id -u)" -ne 0 ] || die "run as your normal user (it uses sudo for packages), not as root"
  [ "$(uname -s)" = Linux ] || die "this script is for Linux"

  if [ "$mode" = uninstall ]; then
    uninstall
    exit 0
  fi
  if [ "$mode" = update ]; then
    bold "Updating the checkout"
    git -C "$REPO_ROOT" pull --ff-only
    deps=0 # dependencies rarely change; run without --update to reinstall them
  fi
  if [ "$deps" = 1 ]; then install_deps; else info "Skipping system packages (--no-deps/--update)."; fi
  ensure_flutter
  build
  install_app
  echo
  bold "Done. Start Focus Tasks from your app menu or with: focus-tasks"
  info "Desktop notes (tray, always-on-top on Wayland, keyring): docs/linux.md"
}

# Run main unless sourced (sourcing lets the steps be tested on their own).
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
