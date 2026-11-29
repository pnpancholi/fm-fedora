#!/usr/bin/env bash
# Usage: create-opera-pwa.sh --url <URL> [--out-dir <DIR>]
# Theme is fixed to "dark". Icon is fetched from the site’s favicon.

set -euo pipefail

# Load helper functions for logging
source "$(dirname "${BASH_SOURCE[0]}")/../lib/helpers.sh"

# Default output directory for .desktop files
OUT_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
URL=""

while [[ $# -gt 0 ]]; do
  case $1 in
    --url) URL="$2"; shift 2;;
    --out-dir) OUT_DIR="$2"; shift 2;;
    *) error "Unknown argument: $1"; exit 1;;
  esac
done

if [[ -z "${URL:-}" ]]; then
  error "--url is required"
  exit 1
fi

# Derive a safe name from the URL
NAME=$(echo "$URL" | sed -E 's~https?://~~;s/[^a-zA-Z0-9_-]+/_/g')
DESKTOP_FILE="$OUT_DIR/opera-${NAME}.desktop"

# Fetch favicon (fallback to dark Opera icon)
TMP_ICON=$(mktemp).png
FAVICON_URL="${URL%/}/favicon.ico"
if curl -fsSL "$FAVICON_URL" -o "$TMP_ICON"; then
  ICON="$TMP_ICON"
else
  ICON="/usr/share/icons/Adwaita/scalable/apps/opera.svg"
fi

cat > "$DESKTOP_FILE" <<EOF
[Desktop Entry]
Version=1.0
Name=${NAME^}
Comment=Open ${URL} as a PWA in Opera (dark theme)
Exec=opera --app="${URL}" --user-data-dir="${HOME}/.config/opera-pwa/${NAME}"
Terminal=false
Type=Application
Categories=Network;WebBrowser;
Icon=${ICON}
StartupWMClass=${NAME}
EOF

chmod +x "$DESKTOP_FILE"
info "Created PWA shortcut at $DESKTOP_FILE"
# Clean up temporary favicon file if it was downloaded
[[ -f "$TMP_ICON" ]] && rm -f "$TMP_ICON"
