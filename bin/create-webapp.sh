#!/usr/bin/env bash
# Usage: create-webapp.sh --url <URL> [--name <NAME>] [--out-dir <DIR>]
#
# The single implementation of "create a web-app launcher": used by the
# installer (install/core/05-software-installation.sh) and runnable by hand,
# so the two can never drift.
#
# Browser: Brave, in Chromium's app mode (--app=URL), which opens the site as
# a proper PWA — its own bare window, no tabs, no address bar. Opera cannot
# do this: it is Chromium-based but ignores --app= entirely (Omarchy issue
# #8298, confirmed against Opera 135/137). Each web app gets, so it can be
# tracked and restarted on its own:
#
#   * a NAMED PROCESS — the entry runs Brave through the symlink
#     ~/.local/bin/pwa-<slug>, so `ps` / the system monitor show `pwa-notion`,
#     `pwa-linear`, … one clearly-named row each (memory-per-app at a glance);
#
#   * its own PROFILE — --user-data-dir=~/.config/brave-pwa/<slug>, a separate
#     Brave instance and sign-in context, app-by-app;
#
#   * its own WINDOW IDENTITY — --class / StartupWMClass = pwa-<slug>, so the
#     window is grouped and named as the app, not the browser.
#
# The native app logo (Google's 128px icon service for the site's host) is
# saved next to the icons and referenced by absolute path. If it cannot be
# fetched, the entry is written WITHOUT an Icon= line (generic launcher icon)
# — never a Brave/browser icon, never a pointer at a missing image.
#
# `--name` drives the display name, desktop filename, process name and
# profile directory; without it the name is derived from the URL.

set -euo pipefail

# Load helper functions for logging (info/warn/error, write_config_ensure).
source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"

OUT_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
ICON_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/icons"
URL=""
NAME=""

while [[ $# -gt 0 ]]; do
  case $1 in
    --url) URL="$2"; shift 2;;
    --name) NAME="$2"; shift 2;;
    --out-dir) OUT_DIR="$2"; shift 2;;
    *) error "Unknown argument: $1"; exit 1;;
  esac
done

if [[ -z "$URL" ]]; then
  error "--url is required"
  exit 1
fi

# Fall back to a name derived from the URL so the script stays usable on its
# own; the installer always passes --name (e.g. "Notion").
if [[ -z "$NAME" ]]; then
  NAME="$(printf '%s' "$URL" | sed -E 's~^https?://~~; s~/.*$~~; s/^www\.//')"
fi

SLUG="$(printf '%s' "$NAME" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9' '-')"
SLUG="${SLUG%-}"

BRAVE_BIN="brave-browser"
if ! command -v "$BRAVE_BIN" >/dev/null 2>&1; then
  error "Brave not found — cannot create web app: $NAME"
  exit 1
fi

DESKTOP_FILE="$OUT_DIR/fm-${SLUG}.desktop"
ICON_PATH="$ICON_DIR/fm-${SLUG}.png"
PROFILE_DIR="$HOME/.config/brave-pwa/${SLUG}"
PWA_LINK="$HOME/.local/bin/pwa-${SLUG}"

mkdir -p "$OUT_DIR" "$ICON_DIR" "$PROFILE_DIR" "$(dirname "$PWA_LINK")"

# Named process: the desktop entry launches Brave via this symlink, so the
# kernel's process name (comm) becomes `pwa-<slug>` and every app shows as its
# own clearly-named row in `ps` / the system monitor. ln -sfn keeps the step
# idempotent and follows a Brave upgrade.
ln -sfn "$(command -v "$BRAVE_BIN")" "$PWA_LINK"

# Native app icon: best effort. Google's 128px icon service for the site's
# host; any failure removes any partial file and the entry is written with no
# Icon= line, so it never points at a missing image or a browser icon.
ICON_LINE=""
ICON_HOST="$(printf '%s' "$URL" | sed -E 's~^https?://~~; s~/.*$~~; s/^www\.//')"
if curl -fsSL --max-time 15 \
    "https://www.google.com/s2/favicons?domain=${ICON_HOST}&sz=128" \
    -o "$ICON_PATH" 2>/dev/null && [[ -s "$ICON_PATH" ]]; then
    ICON_LINE="Icon=$ICON_PATH"
else
    rm -f "$ICON_PATH"
    info "No app icon for $NAME — leaving a generic launcher icon"
fi

EXEC_LINE="Exec=$PWA_LINK --app=\"$URL\" --user-data-dir=\"$PROFILE_DIR\" --class=pwa-$SLUG --no-first-run --no-default-browser-check"
COMMENT_LINE="Comment=$NAME web app (Brave app window)"

# Idempotent: write_config_ensure only rewrites when the content changed, so a
# re-run (or `fm upgrade`) leaves an unchanged entry alone. Built piecewise so
# a failed icon leaves NO blank line and no Icon= key at all.
CONTENT="[Desktop Entry]
Type=Application
Name=$NAME
$COMMENT_LINE
$EXEC_LINE
"
if [[ -n "$ICON_LINE" ]]; then
    CONTENT+="Icon=$ICON_PATH
"
fi
CONTENT+="Terminal=false
StartupNotify=true
Categories=Network;WebBrowser;
StartupWMClass=pwa-$SLUG"

write_config_ensure "$DESKTOP_FILE" "$CONTENT"

# Make it visible without a logout. Best effort: the file is already on disk,
# so a missing update-desktop-database only delays the listing.
if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$OUT_DIR" >/dev/null 2>&1 || true
fi
info "Web app created: $NAME → $DESKTOP_FILE"