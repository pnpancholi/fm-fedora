#!/usr/bin/env bash

# index.sh — what we have installed.
#
# PWAsForFirefox keeps its own record of the web apps it installed, but in
# its own files, with its own names for them. This index is ours: one small
# file per app, keyed by the URL it was created from, so that listing and
# removing never have to guess at the tool's internal layout — and so that a
# re-run of the installer can tell "already installed" from "removed behind
# our back".
#
#   ~/.local/share/fm-fedora/webapps/<slug>.conf
#
#     name=Notion
#     url=https://www.notion.so
#     manifest_url=generated
#     site_id=01M94ZB8J5WT58TZF869Q271Y0
#     profile_id=01J...
#
# An entry with no profile_id was written before the dedicated-profile change
# and so belongs to the tool's default profile — that is the marker the
# migration keys off.

PWA_INDEX_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/fm-fedora/webapps"

# pwa_index_slug <name> — a file name slug for a display name.
pwa_index_slug() {
    local slug
    slug="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9' '-')"
    printf '%s' "${slug%-}"
}

# pwa_index_find <url> — the index file of the app created for <url>.
pwa_index_find() {
    local url="$1" file stored

    for file in "$PWA_INDEX_DIR"/*.conf; do
        [[ -f "$file" ]] || continue
        stored="$(sed -n 's/^url=//p' "$file" | head -n1)"
        if [[ "$stored" == "$url" ]]; then
            printf '%s\n' "$file"
            return 0
        fi
    done
    return 1
}

# pwa_index_get <file> <key> — one value out of an index file.
pwa_index_get() {
    sed -n "s/^$2=//p" "$1" | head -n1
}

# pwa_index_write <name> <url> <manifest> <site_id> <icon_count> [profile_id]
#
# The manifest is recorded as "generated" when it is the one we made rather
# than one the site published: a hundred characters of percent encoding says
# nothing useful in a listing.
#
# The icon count says how many icons we found on the page. It is also how an
# app that predates the icons is recognised: an entry with no icons key at
# all was written before this field existed, and the app is created again so
# it picks up the icons and the user agent.
#
# The profile id is the firefoxpwa profile the app was installed into. It is
# the dedicated one for every app created now; an entry without it is a
# legacy app in the tool's default profile.
pwa_index_write() {
    local name="$1" url="$2" manifest="$3" site_id="$4" icon_count="$5" profile_id="${6:-}"
    local slug file content

    case "$manifest" in
        data:*) manifest="generated";;
    esac

    slug="$(pwa_index_slug "$name")"
    [[ -n "$slug" ]] || return 1
    file="$PWA_INDEX_DIR/${slug}.conf"

    content="name=${name}
url=${url}
manifest_url=${manifest}
site_id=${site_id}
icons=${icon_count}
profile_id=${profile_id}
"
    write_config_ensure "$file" "$content"
}

# pwa_index_remove <file> — drop an index entry.
pwa_index_remove() {
    rm -f "$1"
}

# pwa_index_list — every installed app as "name<TAB>url<TAB>site_id".
pwa_index_list() {
    local file

    for file in "$PWA_INDEX_DIR"/*.conf; do
        [[ -f "$file" ]] || continue
        printf '%s\t%s\t%s\n' \
            "$(pwa_index_get "$file" name)" \
            "$(pwa_index_get "$file" url)" \
            "$(pwa_index_get "$file" site_id)"
    done
}

# pwa_index_count — how many apps the index holds.
pwa_index_count() {
    local count=0 file

    for file in "$PWA_INDEX_DIR"/*.conf; do
        [[ -f "$file" ]] || continue
        count=$((count + 1))
    done
    printf '%s\n' "$count"
}
