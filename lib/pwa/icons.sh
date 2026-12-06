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

# pwa_discover_icons
#
# The icons the page offers, best first, one per line as "<url>\t<type>".
# Nothing at all when the page has none.
#
# Every one of them is offered to the tool, not just the first: the tool has
# a fallback chain across the icons it is given, and with a single icon that
# chain is empty — one failed download and it goes straight to an icon
# generated from the app name.
#
# The apple-touch-icon comes first: it is the biggest image a site usually
# publishes, and it is a PNG almost everywhere. Plain icons follow, largest
# first.
pwa_discover_icons() {
    local line url type count=0

    while IFS= read -r line; do
        [[ -n "$line" ]] || continue

        url="${line%%$'\t'*}"
        type="${line#*$'\t'}"
        type="${type%%$'\t'*}"

        [[ -n "$url" ]] || continue

        printf '%s\t%s\n' "$url" "$type"
        count=$((count + 1))

        # A page with a dozen icon links is not a thing, but there is no
        # reason to hand the tool an unbounded list either.
        if (( count >= 8 )); then
            break
        fi
    done < <(printf '%s' "$PWA_PAGE_BODY" \
        | "$PWA_PYTHON" "$PWA_LINKS_PY" --base-url "$PWA_PAGE_URL" --kind icons 2>/dev/null)

    return 0
}

# pwa_icon_file_exists <site_id>
#
# True when the icon for a web app is on disk.
#
# The tool writes the launcher entry with a themed icon name, not a path:
#
#   Icon=FFPWA-<site_id>
#   → <data dir>/icons/hicolor/<w>x<h>/apps/FFPWA-<site_id>.png
#     (or .svg under scalable/ and symbolic/)
#
# The icons go into the icon theme itself — the data directory, not the
# tool's own directory — so that is where they are looked for.
#
# Checking that the file is really there is what tells us the launcher will
# show the site's own logo rather than a generated one.
pwa_icon_file_exists() {
    local site_id="$1" icon_dir base
    local data_home="${XDG_DATA_HOME:-$HOME/.local/share}"

    [[ -n "$site_id" ]] || return 1
    icon_dir="$data_home/icons/hicolor"
    [[ -d "$icon_dir" ]] || return 1

    base="FFPWA-${site_id}"

    # Any size will do: the theme picks. 48x48 is the one the spec requires,
    # and the tool always writes it.
    for candidate in \
        "$icon_dir"/*/apps/"$base".png \
        "$icon_dir"/*/apps/"$base".svg \
        "$icon_dir"/scalable/apps/"$base".svg \
        "$icon_dir"/symbolic/apps/"$base".svg; do
        if [[ -f "$candidate" ]]; then
            return 0
        fi
    done

    return 1
}
