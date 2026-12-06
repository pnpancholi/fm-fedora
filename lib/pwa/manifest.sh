#!/usr/bin/env bash

# manifest.sh — the site's web app manifest, or one we make.
#
# PWAsForFirefox installs every web app from a manifest, so this file answers
# two questions:
#
#   1. does the site publish one, and where is it?
#   2. if it does not, what manifest should the app be installed from?
#
# The answer to the second question is the same manifest Firefox's own
# "Install site as app" uses for a site with no web app manifest: the site's
# URL as the start URL, carried in a data: URL that the tool decodes instead
# of downloading. The tool's own source calls this "used for installing
# non-PWA sites".

# ── Fetching ──

# pwa_fetch_page <url>
#
# One request for both halves: curl prints the effective URL after the body,
# so redirects are followed without a second round trip. Sets PWA_PAGE_BODY
# and PWA_PAGE_URL; returns non-zero when the page could not be fetched.
pwa_fetch_page() {
    local url="$1" response

    PWA_PAGE_BODY=""
    PWA_PAGE_URL=""

    response="$(curl -fsSL --max-time 20 -A "$PWA_UA" -w $'\n%{url_effective}' "$url" 2>/dev/null)" || return 1
    PWA_PAGE_URL="${response##*$'\n'}"
    PWA_PAGE_BODY="${response%$'\n'*}"
    return 0
}

# pwa_fetch_manifest <url>
#
# The manifest body, if the URL really answers with a JSON object. Services
# that answer a missing manifest with an HTML page must not pass, so the
# body is parsed rather than sniffed.
pwa_fetch_manifest() {
    local url="$1" body

    body="$(curl -fsSL --max-time 20 -A "$PWA_UA" "$url" 2>/dev/null)" || return 1
    [[ -n "$body" ]] || return 1
    printf '%s' "$body" | pwa_is_json_object || return 1
    printf '%s' "$body"
}

# pwa_is_json_object — true when stdin holds a JSON object.
pwa_is_json_object() {
    "$PWA_PYTHON" -c '
import json, sys
try:
    data = json.load(sys.stdin)
except Exception:
    sys.exit(1)
sys.exit(0 if isinstance(data, dict) else 1)
' 2>/dev/null
}

# pwa_manifest_name <body> — the name the manifest asks for.
pwa_manifest_name() {
    "$PWA_PYTHON" -c '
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

# ── Discovery ──

# pwa_find_manifest
#
# Prints the URL of the site's web app manifest, or nothing when it has none.
# Uses the page already fetched (PWA_PAGE_BODY / PWA_PAGE_URL):
#
#   1. the page's own <link rel="manifest">;
#   2. otherwise the usual well-known paths on the site's origin.
#
# The first candidate that answers with a JSON manifest wins.
pwa_find_manifest() {
    local linked candidate body origin path

    linked="$(printf '%s' "$PWA_PAGE_BODY" \
        | "$PWA_PYTHON" "$PWA_LINKS_PY" --base-url "$PWA_PAGE_URL" --kind manifest 2>/dev/null || true)"

    origin="$(pwa_url_origin "$PWA_PAGE_URL")"

    for candidate in "$linked" \
        "${origin}/manifest.json" \
        "${origin}/site.webmanifest" \
        "${origin}/manifest.webmanifest"; do
        [[ -n "$candidate" ]] || continue
        body="$(pwa_fetch_manifest "$candidate")" || continue
        printf '%s\n' "$candidate"
        return 0
    done

    return 1
}

# ── Synthesis ──

# pwa_build_manifest <url> <name>
#
# The manifest for a site that publishes none, as a data: URL.
#
# The icons are read from stdin, one "<url>\t<type>" per line, best first —
# every one the page offers, so the tool has somewhere to fall back to when
# one of them cannot be fetched. Without any, the tool generates an icon
# from the app name.
#
# The start URL is absolute on purpose: a data-URL manifest is resolved
# against the document URL, so a relative start URL could land outside the
# site's origin and the tool would refuse it.
#
# The JSON is percent-encoded rather than base64: the tool's data-url
# decoder takes both, and this keeps the URL readable in the install log.
pwa_build_manifest() {
    local url="$1" name="$2"

    "$PWA_PYTHON" -c '
import json, sys, urllib.parse

url, name = sys.argv[1:3]

manifest = {"start_url": url}
if name:
    manifest["name"] = name
    manifest["short_name"] = name

icons = []
for line in sys.stdin:
    line = line.rstrip("\n")
    if not line:
        continue
    parts = line.split("\t")
    src = parts[0].strip()
    if not src:
        continue
    declared = parts[1].strip() if len(parts) > 1 else ""

    if declared in ("image/png", "image/jpeg", "image/webp", "image/svg+xml"):
        icon_type = declared
    elif src.endswith(".svg") or src.endswith(".svgz"):
        icon_type = "image/svg+xml"
    elif src.endswith(".jpg") or src.endswith(".jpeg"):
        icon_type = "image/jpeg"
    elif src.endswith(".webp"):
        icon_type = "image/webp"
    else:
        icon_type = "image/png"

    icons.append({
        "src": src,
        # The tool works out the real size from the image it decodes, and
        # needs the "any" purpose to accept it.
        "sizes": "any",
        "type": icon_type,
        "purpose": "any",
    })

if icons:
    manifest["icons"] = icons

print("data:application/manifest+json," + urllib.parse.quote(json.dumps(manifest), safe=""))
' "$url" "$name"
}

# ── URLs ──

# pwa_url_origin <url> — the scheme://host[:port] of a URL.
pwa_url_origin() {
    printf '%s' "$1" | sed -E 's#^([a-zA-Z][a-zA-Z0-9+.-]*://[^/?#]+).*$#\1#'
}

# pwa_url_host <url> — the host of a URL, without the leading www.
pwa_url_host() {
    printf '%s' "$1" | sed -E 's#^[a-zA-Z][a-zA-Z0-9+.-]*://([^/:?#]+).*$#\1#; s#^www\.##'
}
