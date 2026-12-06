#!/usr/bin/env bash
# Usage: create-webapp.sh --url <URL> [--name <NAME>] [--manifest-url <URL>]
#
# The single implementation of "create a web-app launcher": used by the
# installer (install/core/05-software-installation.sh) and by `fm webapp add`,
# so the two can never drift.
#
# Engine: PWAsForFirefox (firefoxpwa) — Mozilla's official way to run a site
# as a standalone app on Linux. It ships a private, patched Firefox runtime
# whose windows have no tab strip and no address bar, which is the same
# native feel Chromium's --app= gave us. Firefox has no --app= of its own,
# and PWAsForFirefox is the mechanism Mozilla ships for exactly this.
#
# ONE SHARED PROFILE: --profile is deliberately NOT passed to `site install`,
# so every web app lands in PWAsForFirefox's default profile. That is the
# whole point — sign in once, and every app is signed in.
#
# MANIFEST DISCOVERY: PWAsForFirefox installs a web app from the site's web
# app manifest, and sites do not advertise that URL consistently. This script
# finds it:
#
#   1. fetch the page and look for <link rel="manifest" href="...">;
#   2. if there is no link tag, probe /manifest.json, /site.webmanifest and
#      /manifest.webmanifest on the site's origin;
#   3. accept the first candidate that really is a JSON manifest.
#
# Many sites publish no manifest at all (Notion, Discord, Slack and Twist do
# not). For those, PWAsForFirefox can build a static manifest itself: passing
# only --document-url and no manifest URL makes it generate one. So the
# manifest is a nicety, not a requirement — the app is created either way.
#
# Icons come from the manifest when there is one. Without a manifest there are
# no icons to fetch, and PWAsForFirefox falls back to an icon generated from
# the app name.
#
# `--name` overrides the app name; without it the manifest's short_name (or
# name) is used, falling back to the host name.
#
# Re-running is safe: an app already created for the same URL is updated
# (manifest and icons refreshed) instead of being created a second time.

set -euo pipefail

# Resolve the real path of this script: the installer symlinks bin/* into
# ~/.local/bin, and a symlink would send "../lib" to the wrong place.
SOURCE="${BASH_SOURCE[0]}"
while [[ -L "$SOURCE" ]]; do
    SOURCE_DIR="$(cd "$(dirname "$SOURCE")" && pwd)"
    SOURCE="$(readlink "$SOURCE")"
    [[ "$SOURCE" != /* ]] && SOURCE="${SOURCE_DIR}/${SOURCE}"
done
SCRIPT_DIR="$(cd "$(dirname "$SOURCE")" && pwd)"
FM_FEDORA_PATH="${FM_FEDORA_PATH:-$(cd "$SCRIPT_DIR/.." && pwd)}"
export FM_FEDORA_PATH

# Load helper functions for logging (info/warn/error, write_config_ensure).
source "$FM_FEDORA_PATH/lib/helpers.sh"

URL=""
NAME=""
MANIFEST_OVERRIDE=""

while [[ $# -gt 0 ]]; do
    case $1 in
        --url)
            [[ $# -ge 2 ]] || { error "--url needs a value"; exit 1; }
            URL="$2"; shift 2;;
        --name)
            [[ $# -ge 2 ]] || { error "--name needs a value"; exit 1; }
            NAME="$2"; shift 2;;
        --manifest-url)
            [[ $# -ge 2 ]] || { error "--manifest-url needs a value"; exit 1; }
            MANIFEST_OVERRIDE="$2"; shift 2;;
        *)
            error "Unknown argument: $1"; exit 1;;
    esac
done

if [[ -z "$URL" ]]; then
    error "--url is required"
    exit 1
fi

FIREFOXPWA_BIN="firefoxpwa"

# A plain desktop UA: sites serve a bot page to obvious tooling, and a bot
# page has no manifest link in it.
UA="Mozilla/5.0 (X11; Linux x86_64; rv:140.0) Gecko/20100101 Firefox/140.0"

APPS_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
INDEX_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/fm-fedora/webapps"

# ── Helpers ──

# The origin (scheme://host[:port]) of a URL.
url_origin() {
    printf '%s' "$1" | sed -E 's#^([a-zA-Z][a-zA-Z0-9+.-]*://[^/?#]+).*$#\1#'
}

# The host of a URL, without the leading www.
url_host() {
    printf '%s' "$1" | sed -E 's#^[a-zA-Z][a-zA-Z0-9+.-]*://([^/:?#]+).*$#\1#; s#^www\.##'
}

# A file name slug for a display name.
slugify() {
    local slug
    slug="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9' '-')"
    printf '%s' "${slug%-}"
}

# fetch_page <url>
#
# One request for both halves: curl prints the effective URL after the body,
# so redirects are followed without a second round trip. Sets FETCH_BODY and
# FETCH_URL; returns non-zero when the page could not be fetched.
fetch_page() {
    local url="$1" response
    response="$(curl -fsSL --max-time 20 -A "$UA" -w $'\n%{url_effective}' "$url" 2>/dev/null)" || return 1
    FETCH_URL="${response##*$'\n'}"
    FETCH_BODY="${response%$'\n'*}"
}

# is_json_manifest — true when stdin holds a JSON object.
#
# The body is parsed, not sniffed: services that answer a missing manifest
# with an HTML page would otherwise look like a valid candidate.
is_json_manifest() {
    python3 -c '
import json, sys
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(1)
sys.exit(0 if isinstance(data, dict) else 1)
' 2>/dev/null
}

# manifest_name — the app name a manifest asks for, on stdout.
manifest_name() {
    python3 -c '
import json, sys
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(1)
if not isinstance(data, dict):
    sys.exit(1)
name = data.get("short_name") or data.get("name") or ""
print(" ".join(str(name).split()))
' 2>/dev/null
}

# build_data_manifest <url> — a manifest for a site that publishes none.
#
# PWAsForFirefox installs every web app from a manifest, and the manifest
# URL is a required argument. Sites that have no web app manifest of their
# own — Notion, Discord, Slack and Twist — are installed with a minimal
# manifest carried in a data: URL, which the tool decodes instead of
# downloading.
#
# The manifest carries the site's URL as start_url, so the app opens the
# site itself. scope is left out: the tool derives it from the start URL.
#
# The JSON is percent-encoded rather than base64: the data-url crate decodes
# both, and this keeps the URL readable in the install log.
build_data_manifest() {
    local url="$1" json encoded

    json="$(python3 -c '
import json, sys
print(json.dumps({"start_url": sys.argv[1]}))
' "$url")" || return 1

    encoded="$(python3 -c '
import sys, urllib.parse
print(urllib.parse.quote(sys.argv[1], safe=""))
' "$json")" || return 1

    printf 'data:application/manifest+json,%s' "$encoded"
}

# find_site_id <name> — the id of the installed web app called <name>.
#
# PWAsForFirefox writes its own desktop entry, whose Exec line launches the
# app through `firefoxpwa site launch <id>`. That line is the one stable
# thing to anchor on: the entry's file name and the id's format are
# internal details that may change. The entry whose Name= matches wins; if
# none matches, the most recently written one is used.
find_site_id() {
    local want="$1" file id entry_name mtime best="" best_mtime=0

    for file in "$APPS_DIR"/*.desktop; do
        [[ -f "$file" ]] || continue
        id="$(grep -oE 'site launch [A-Za-z0-9_-]+' "$file" 2>/dev/null | head -n1 | awk '{print $3}')"
        [[ -n "$id" ]] || continue
        entry_name="$(sed -n 's/^Name=//p' "$file" | head -n1)"
        if [[ "$entry_name" == "$want" ]]; then
            printf '%s\n' "$id"
            return 0
        fi
        mtime="$(stat -c %Y "$file" 2>/dev/null || echo 0)"
        if [[ -z "$best" || "$mtime" -gt "$best_mtime" ]]; then
            best="$id"
            best_mtime="$mtime"
        fi
    done

    [[ -n "$best" ]] || return 1
    printf '%s\n' "$best"
}

# index_entry <url> — the index file of the app already created for <url>.
index_entry() {
    local url="$1" file stored
    for file in "$INDEX_DIR"/*.conf; do
        [[ -f "$file" ]] || continue
        stored="$(sed -n 's/^url=//p' "$file" | head -n1)"
        if [[ "$stored" == "$url" ]]; then
            printf '%s\n' "$file"
            return 0
        fi
    done
    return 1
}

# desktop_entry_exists <id> — true when the web app's launcher entry is
# still on disk.
#
# The entry is written by PWAsForFirefox, so it is found by the id in its
# Exec line rather than by a file name we would have to guess.
desktop_entry_exists() {
    local id="$1" file
    [[ -n "$id" ]] || return 1
    for file in "$APPS_DIR"/*.desktop; do
        [[ -f "$file" ]] || continue
        if grep -qF "site launch ${id}" "$file" 2>/dev/null; then
            return 0
        fi
    done
    return 1
}

# write_index — record the app in our own index.
#
# Ours, so listing and removing never have to guess at PWAsForFirefox's
# internal file names, and so a re-run can tell "already installed" from
# "removed behind our back".
#
# The manifest URL is recorded as "generated" when it is the data: URL we
# made, not as the URL itself: it is a hundred characters of percent
# encoding that says nothing useful in a listing.
write_index() {
    local index_file="$INDEX_DIR/${SLUG}.conf"
    local manifest_record="$MANIFEST_URL"
    case "$manifest_record" in
        data:*) manifest_record="generated";;
    esac
    local content="name=$NAME
url=$URL
manifest_url=$manifest_record
site_id=$SITE_ID
"
    write_config_ensure "$index_file" "$content"
}

# refresh_desktop_database — make the launcher entry visible without a
# logout. Best effort: the file is already on disk, so a missing
# update-desktop-database only delays the listing.
refresh_desktop_database() {
    if command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database "$APPS_DIR" >/dev/null 2>&1 || true
    fi
}

# ── 1. The tool must be there ──
if ! command -v "$FIREFOXPWA_BIN" >/dev/null 2>&1; then
    error "firefoxpwa not found — cannot create web app: ${NAME:-$URL}"
    exit 1
fi

mkdir -p "$APPS_DIR" "$INDEX_DIR"

# ── 2. Is it already installed? ──
#
# Checked before anything else, and before any network request: an app that
# is already there needs no work, and a re-run of the installer must not
# depend on the network or on the site still answering.
#
# `site update` would re-download the manifest and every icon in it, and
# fail the whole update if any single one of those requests fails — which
# would turn a re-run into a broken app over a transient network error. So
# an app that is already there is left alone.
#
# The one case worth acting on: the app is in our index but its launcher
# entry is gone, which means it was removed behind our back. The stale
# record is dropped and the app is created again.
EXISTING_INDEX="$(index_entry "$URL" || true)"
SITE_ID=""
if [[ -n "$EXISTING_INDEX" ]]; then
    SITE_ID="$(sed -n 's/^site_id=//p' "$EXISTING_INDEX" | head -n1)"
fi

if [[ -n "$SITE_ID" ]] && desktop_entry_exists "$SITE_ID"; then
    NAME="$(sed -n 's/^name=//p' "$EXISTING_INDEX" | head -n1)"
    [[ -n "$NAME" ]] || NAME="$(url_host "$URL")"
    info "Web app already installed: $NAME"
    exit 0
fi

if [[ -n "$SITE_ID" ]]; then
    # Recorded, but the launcher entry is gone: the app was removed by hand.
    # Drop the stale record so it does not linger.
    warn "Web app entry missing for ${NAME:-$URL} — recreating it"
    "$FIREFOXPWA_BIN" site uninstall "$SITE_ID" --quiet >/dev/null 2>&1 || true
    SITE_ID=""
    EXISTING_INDEX=""
fi

# ── 3. Find the manifest ──
#
# A manifest is optional. When there is one, it is passed to the tool so the
# app gets the site's own name, icon and start URL. When there is none, the
# tool is given only the document URL and builds a static manifest itself.
MANIFEST_URL=""
MANIFEST_BODY=""

if [[ -n "$MANIFEST_OVERRIDE" ]]; then
    if ! MANIFEST_BODY="$(curl -fsSL --max-time 20 -A "$UA" "$MANIFEST_OVERRIDE" 2>/dev/null)" \
        || ! printf '%s' "$MANIFEST_BODY" | is_json_manifest; then
        error "Not a valid web app manifest: $MANIFEST_OVERRIDE"
        exit 1
    fi
    MANIFEST_URL="$MANIFEST_OVERRIDE"
else
    # 3a. The page's own <link rel="manifest">.
    if fetch_page "$URL"; then
        CANDIDATES=()
        LINKED="$(printf '%s' "$FETCH_BODY" \
            | python3 "$FM_FEDORA_PATH/lib/webapp-manifest.py" --base-url "$FETCH_URL" 2>/dev/null || true)"
        if [[ -n "$LINKED" ]]; then
            CANDIDATES+=("$LINKED")
        fi

        # 3b. Well-known paths on the site's origin.
        ORIGIN="$(url_origin "$FETCH_URL")"
        for path in /manifest.json /site.webmanifest /manifest.webmanifest; do
            CANDIDATES+=("${ORIGIN}${path}")
        done

        for candidate in "${CANDIDATES[@]}"; do
            body="$(curl -fsSL --max-time 20 -A "$UA" "$candidate" 2>/dev/null || true)"
            if [[ -n "$body" ]] && printf '%s' "$body" | is_json_manifest; then
                MANIFEST_URL="$candidate"
                MANIFEST_BODY="$body"
                break
            fi
        done
    fi

    if [[ -z "$MANIFEST_URL" ]]; then
        # No manifest from the site. PWAsForFirefox can still install the
        # site, but it needs a manifest URL to work from, and the only one
        # we can offer is one we make ourselves: a data: URL carrying a
        # minimal manifest. This is the same manifest upstream builds
        # internally for non-PWA sites.
        #
        # The document URL is what a data-URL manifest is resolved against,
        # so start_url must be absolute — a relative one would be joined
        # onto the document URL and could land outside the site's origin.
        warn "No web app manifest for $URL — installing with a generated one"
        MANIFEST_URL="$(build_data_manifest "$URL")"
        if [[ -z "$MANIFEST_URL" ]]; then
            error "Could not build a manifest for $URL"
            exit 1
        fi
    fi
fi

# ── 4. The app name ──
if [[ -z "$NAME" ]]; then
    NAME="$(printf '%s' "$MANIFEST_BODY" | manifest_name || true)"
fi
if [[ -z "$NAME" ]]; then
    NAME="$(url_host "$URL")"
fi
SLUG="$(slugify "$NAME")"

if [[ -z "$SLUG" ]]; then
    error "Could not derive a name for $URL"
    exit 1
fi

# ── 5. Create it ──
# The tool's own output is kept: when it refuses a site, the reason is in
# there, and "it failed" on its own helps nobody.
FFPWA_OUTPUT=""
FFPWA_RC=0

# The manifest URL is a required argument for `site install`, even for sites
# that publish no manifest — in that case it is the data: URL we built above.
FFPWA_MANIFEST_ARG=("$MANIFEST_URL")

info "Creating web app: $NAME"
FFPWA_OUTPUT="$("$FIREFOXPWA_BIN" site install "${FFPWA_MANIFEST_ARG[@]}" \
    --document-url "$URL" --name "$NAME" 2>&1)" || FFPWA_RC=$?

if (( FFPWA_RC != 0 )); then
    error "Could not create web app: $NAME"
    error "URL: $URL"
    if [[ -n "$MANIFEST_URL" ]]; then
        error "Manifest: $MANIFEST_URL"
    fi
    if [[ -n "$FFPWA_OUTPUT" ]]; then
        error "$FFPWA_OUTPUT"
    fi
    exit 1
fi

# ── 6. Record it ──
if [[ -z "$SITE_ID" ]]; then
    SITE_ID="$(find_site_id "$NAME" || true)"
fi
if [[ -z "$SITE_ID" ]]; then
    warn "Could not determine the id of the web app: $NAME"
    warn "It was created, but 'fm webapp remove' will not find it."
fi

write_index

refresh_desktop_database

info "Web app created: $NAME → ${MANIFEST_URL:-$URL}"
