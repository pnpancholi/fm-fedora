#!/usr/bin/env bash
# Usage: create-webapp.sh --url <URL> [--name <NAME>] [--out-dir <DIR>]
#
# The single implementation of "create a web-app launcher": used by the
# installer (install/core/05-software-installation.sh) and runnable by hand,
# so the two can never drift.
#
# Browser: Google Chrome in Chromium's app mode (--app=URL), which opens the
# site as a proper PWA — its own window, no tabs, no address bar. Opera
# cannot do this: it is Chromium-based but ignores --app= entirely (Omarchy
# issue #8298, confirmed against Opera 135 and 137: the flag reaches the
# process and the window still shows Speed Dial), which is why a
# `--new-window` launcher for Opera turned out to be just another tab.
#
# The site's favicon is saved next to the icons and referenced by absolute
# path; if it cannot be fetched, the entry falls back to `Icon=google-chrome`
# so it never points at a missing image.
#
# `--name` controls both the display name and the file slug; without it the
# name is derived from the URL.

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
DESKTOP_FILE="$OUT_DIR/fm-${SLUG}.desktop"
ICON_PATH="$ICON_DIR/fm-${SLUG}.png"

mkdir -p "$OUT_DIR" "$ICON_DIR"

# Icon: best effort. A failed fetch removes any partial file and leaves the
# `google-chrome` fallback, which the icon theme resolves.
ICON="google-chrome"
if curl -fsSL --max-time 15 "${URL%/}/favicon.ico" -o "$ICON_PATH" 2>/dev/null \
    && [[ -s "$ICON_PATH" ]]; then
  ICON="$ICON_PATH"
else
  rm -f "$ICON_PATH"
  info "No favicon for $NAME — using the Chrome icon"
fi

# Idempotent: write_config_ensure only rewrites when the content changed, so
# a re-run (or `fm upgrade`) leaves an unchanged entry alone.
write_config_ensure "$DESKTOP_FILE" "[Desktop Entry]
Type=Application
Name=$NAME
Comment=$NAME web app (Chrome app window)
Exec=google-chrome --app=\"$URL\" --class=fm-$SLUG
Icon=$ICON
Terminal=false
StartupNotify=true
Categories=Network;WebBrowser;
StartupWMClass=fm-$SLUG"

# Make it visible without a logout. Best effort: the file is already on disk,
# so a missing update-desktop-database only delays the listing.
if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$OUT_DIR" >/dev/null 2>&1 || true
fi
info "Web app created: $NAME → $DESKTOP_FILE"