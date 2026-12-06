#!/usr/bin/env bash

# icons.sh — the site's own icon.
#
# A site with a web app manifest brings its icons with it: the manifest lists
# them and the tool downloads them. A site without one has no icons in its
# manifest, so the icon has to be found on the page instead — otherwise the
# app gets a generic one made out of its name, which is not the near-native
# look we are after.
#
# The icon goes into the manifest we build, so the tool fetches it the same
# way it fetches a manifest icon.

# pwa_discover_icon
#
# Prints the best icon the page offers as "<url>\t<type>", or nothing when
# there is none. Uses the page already fetched (PWA_PAGE_BODY / PWA_PAGE_URL).
#
# The apple-touch-icon is preferred: it is the biggest image a site usually
# publishes, and it is a PNG almost everywhere. Plain icons come next, the
# largest first.
pwa_discover_icon() {
    local line url type

    line="$(printf '%s' "$PWA_PAGE_BODY" \
        | "$PWA_PYTHON" "$PWA_LINKS_PY" --base-url "$PWA_PAGE_URL" --kind icons 2>/dev/null | head -n1)"

    [[ -n "$line" ]] || return 1

    url="${line%%$'\t'*}"
    type="${line#*$'\t'}"
    type="${type%%$'\t'*}"

    [[ -n "$url" ]] || return 1

    # Check it before it goes into the manifest: the tool should not be the
    # first to find out that the icon URL is broken.
    pwa_icon_reachable "$url" || return 1

    printf '%s\t%s\n' "$url" "$type"
}

# pwa_icon_reachable <url> — true when the URL answers with an image.
pwa_icon_reachable() {
    local url="$1" content_type

    content_type="$(curl -fsSL --max-time 20 -A "$PWA_UA" -o /dev/null \
        -w '%{content_type}' "$url" 2>/dev/null)" || return 1

    case "$content_type" in
        image/*) return 0 ;;
        application/octet-stream) return 0 ;;
        *) return 1 ;;
    esac
}

# pwa_icon_type <url> — the media type to declare for an icon URL.
#
# The page's own type attribute is preferred when it says something useful,
# otherwise it is worked out from the file extension. An unknown extension
# is declared as a PNG, which is what the icon theme expects.
pwa_icon_type() {
    local url="$1" declared="${2:-}" type=""

    case "$declared" in
        image/png)    type="image/png" ;;
        image/jpeg)   type="image/jpeg" ;;
        image/webp)   type="image/webp" ;;
        image/svg+xml) type="image/svg+xml" ;;
        image/x-icon|application/x-icon|vnd.microsoft.icon) type="image/png" ;;
    esac

    if [[ -z "$type" ]]; then
        case "$url" in
            *.svg|*.svgz)  type="image/svg+xml" ;;
            *.jpg|*.jpeg)  type="image/jpeg" ;;
            *.webp)        type="image/webp" ;;
            *.ico)         type="image/png" ;;
            *)             type="image/png" ;;
        esac
    fi

    printf '%s\n' "$type"
}
