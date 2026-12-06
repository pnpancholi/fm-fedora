#!/usr/bin/env bash

# webapp.sh — the web-app entry point.
#
#   pwa_create <url> [name]   install a site as a standalone app window
#   pwa_list                  list the installed web apps
#   pwa_remove <name>         remove a web app
#
# Runnably on its own as well, for hand use:
#
#   bash lib/pwa/webapp.sh https://linear.app
#
# Web apps run on Firefox through PWAsForFirefox (firefoxpwa): each site gets
# its own window with no tab strip and no address bar, and all of them share
# one profile, so a single sign-in covers every app.
#
# Two routes, chosen per site by whether it publishes a web app manifest:
#
#   A. it does — the manifest is found and handed over, so the app gets the
#      site's own name, icon and start URL. Linear and Pumble are like this.
#
#   B. it does not — Notion, Discord, Slack and Twist are like this. The app
#      is installed from a manifest we make: the site's URL as the start URL
#      and the site's own icon, found on the page. That manifest is handed
#      over as a data: URL, the form the tool decodes for non-PWA sites.
#
# Both routes end up in the same place: a standalone window in the shared
# profile, with a real icon.

# Resolve the real path of this file: the installer symlinks bin/* into
# ~/.local/bin, and a symlink would send "../.." to the wrong place.
SOURCE="${BASH_SOURCE[0]}"
while [[ -L "$SOURCE" ]]; do
    SOURCE_DIR="$(cd "$(dirname "$SOURCE")" && pwd)"
    SOURCE="$(readlink "$SOURCE")"
    [[ "$SOURCE" != /* ]] && SOURCE="${SOURCE_DIR}/${SOURCE}"
done
PWA_DIR="$(cd "$(dirname "$SOURCE")" && pwd)"
FM_FEDORA_PATH="${FM_FEDORA_PATH:-$(cd "$PWA_DIR/../.." && pwd)}"
export FM_FEDORA_PATH

# helpers.sh gives us info/warn/error and write_config_ensure. It is normally
# already sourced by the caller; sourcing it twice is harmless but noisy.
if ! declare -F info >/dev/null 2>&1; then
    # shellcheck source=lib/helpers.sh
    source "$FM_FEDORA_PATH/lib/helpers.sh"
fi

# The Python interpreter.
#
# The system one first: a version manager's shim on PATH may be tied to a
# HOME that is not the one we are running under, and then it fails on
# perfectly good input.
PWA_PYTHON=""
for candidate in /usr/bin/python3 /usr/bin/python3.12 /usr/bin/python3.11 /usr/local/bin/python3; do
    if [[ -x "$candidate" ]]; then
        PWA_PYTHON="$candidate"
        break
    fi
done
if [[ -z "$PWA_PYTHON" ]]; then
    PWA_PYTHON="$(command -v python3 2>/dev/null || true)"
fi

PWA_LINKS_PY="$PWA_DIR/links.py"

# shellcheck source=lib/pwa/manifest.sh
source "$PWA_DIR/manifest.sh"
# shellcheck source=lib/pwa/icons.sh
source "$PWA_DIR/icons.sh"
# shellcheck source=lib/pwa/index.sh
source "$PWA_DIR/index.sh"
# shellcheck source=lib/pwa/firefoxpwa.sh
source "$PWA_DIR/firefoxpwa.sh"

# Where the launcher entries live. PWAsForFirefox writes them there itself —
# this is the same directory the `directories` crate resolves for the user.
PWA_APPS_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/applications"

# A plain desktop UA: sites serve a bot page to obvious tooling, and a bot
# page has no manifest link in it.
PWA_UA="Mozilla/5.0 (X11; Linux x86_64; rv:140.0) Gecko/20100101 Firefox/140.0"

# The page fetched by pwa_fetch_page.
PWA_PAGE_BODY=""
PWA_PAGE_URL=""

# ── The launcher entries ──

# pwa_desktop_entry_exists <id> — true when the web app's launcher entry is
# still on disk.
#
# The entry is written by PWAsForFirefox, so it is found by the id in its
# Exec line rather than by a file name we would have to guess.
pwa_desktop_entry_exists() {
    local id="$1" file

    [[ -n "$id" ]] || return 1
    for file in "$PWA_APPS_DIR"/*.desktop; do
        [[ -f "$file" ]] || continue
        if grep -qF "site launch ${id}" "$file" 2>/dev/null; then
            return 0
        fi
    done
    return 1
}

# pwa_find_site_id <name> — the id of the installed web app called <name>.
#
# The entry whose Name= matches wins; if none matches, the most recently
# written one is used.
pwa_find_site_id() {
    local want="$1" file id entry_name mtime best="" best_mtime=0

    for file in "$PWA_APPS_DIR"/*.desktop; do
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

# pwa_refresh_desktop_database — make the launcher entry visible without a
# logout. Best effort: the file is already on disk, so a missing
# update-desktop-database only delays the listing.
pwa_refresh_desktop_database() {
    if command -v update-desktop-database >/dev/null 2>&1; then
        update-desktop-database "$PWA_APPS_DIR" >/dev/null 2>&1 || true
    fi
}

# ── pwa_create ──

# pwa_create <url> [name]
#
# Installs a site as a standalone app window. Returns 0 when the app was
# created or was already installed, 1 on failure.
pwa_create() {
    local url="${1:-}" name="${2:-}"
    local index_file site_id manifest_url manifest_body final_name
    local install_manifest icons icon_count output rc=0

    if [[ -z "$url" ]]; then
        error "Usage: pwa_create <url> [name]"
        return 1
    fi

    if ! command -v "$FIREFOXPWA_BIN" >/dev/null 2>&1; then
        error "firefoxpwa not found — cannot create web app: ${name:-$url}"
        return 1
    fi

    mkdir -p "$PWA_APPS_DIR" "$PWA_INDEX_DIR"

    # Already installed? Checked before anything else, and before any network
    # request: an app that is already there needs no work, and a re-run of
    # the installer must not depend on the site still answering.
    #
    # `site update` would re-download the manifest and every icon in it, and
    # fail the whole update if any single one of those requests fails — which
    # would turn a re-run into a broken app over a transient network error.
    index_file="$(pwa_index_find "$url" || true)"
    if [[ -n "$index_file" ]]; then
        site_id="$(pwa_index_get "$index_file" site_id)"

        # An entry with no icons key was written before the built manifest
        # carried icons and the tool was given a browser user agent. Such an
        # app was created without a real icon — the tool fell back to one
        # generated from the app name. It is created again, once, so it picks
        # up the icons and the user agent. After that the key is there and it
        # is never touched again.
        if [[ -z "$(pwa_index_get "$index_file" icons)" ]]; then
            warn "Web app ${name:-$url} predates the icon fix — recreating it"
            "$FIREFOXPWA_BIN" site uninstall "$site_id" --quiet >/dev/null 2>&1 || true
            pwa_index_remove "$index_file"
            index_file=""
            site_id=""
        elif [[ -n "$site_id" ]] && pwa_desktop_entry_exists "$site_id"; then
            info "Web app already installed: $(pwa_index_get "$index_file" name)"
            return 0
        else
            # Recorded, but the launcher entry is gone: the app was removed by
            # hand. Drop the stale record so it does not linger.
            warn "Web app entry missing for ${name:-$url} — recreating it"
            "$FIREFOXPWA_BIN" site uninstall "$site_id" --quiet >/dev/null 2>&1 || true
            pwa_index_remove "$index_file"
        fi
    fi

    # The page, fetched once.
    if ! pwa_fetch_page "$url"; then
        # Not fatal: route B needs only the URL.
        warn "Could not fetch $url — installing without a manifest"
    fi

    # Route A or B: does the site publish a web app manifest?
    manifest_url=""
    manifest_body=""
    if [[ -n "$PWA_PAGE_URL" ]]; then
        manifest_url="$(pwa_find_manifest || true)"
        if [[ -n "$manifest_url" ]]; then
            manifest_body="$(pwa_fetch_manifest "$manifest_url" || true)"
            [[ -n "$manifest_body" ]] || manifest_url=""
        fi
    fi

    # The name: what we were given, else the manifest's, else the host.
    final_name="$name"
    if [[ -z "$final_name" && -n "$manifest_body" ]]; then
        final_name="$(pwa_manifest_name "$manifest_body" || true)"
    fi
    if [[ -z "$final_name" ]]; then
        final_name="$(pwa_url_host "$url")"
    fi

    # The icons the page offers, best first.
    icons=""
    if [[ -n "$PWA_PAGE_URL" ]]; then
        icons="$(pwa_discover_icons || true)"
    fi
    icon_count="$(printf '%s\n' "$icons" | grep -c . || true)"

    if [[ -n "$manifest_url" ]]; then
        # Route A. The manifest carries the site's own icons; the tool
        # downloads them.
        install_manifest="$manifest_url"
    else
        # Route B. The site has no manifest, so we make one: its URL as the
        # start URL and every icon the page offers, so the tool has somewhere
        # to fall back to when one of them cannot be fetched.
        install_manifest="$(printf '%s\n' "$icons" | pwa_build_manifest "$url" "$final_name")"
        if [[ -z "$install_manifest" ]]; then
            error "Could not build a manifest for $url"
            return 1
        fi
    fi

    # The tool's own output is kept: when it refuses a site, the reason is in
    # there, and "it failed" on its own helps nobody.
    info "Creating web app: $final_name"
    output="$("$FIREFOXPWA_BIN" site install "$install_manifest" \
        --document-url "$url" --name "$final_name" \
        --user-agent "$PWA_UA" 2>&1)" || rc=$?

    if (( rc != 0 )); then
        error "Could not create web app: $final_name"
        error "URL: $url"
        if [[ -n "$manifest_url" ]]; then
            error "Manifest: $manifest_url"
        fi
        if [[ -n "$output" ]]; then
            error "$output"
        fi
        return 1
    fi

    # Record it.
    site_id="$(pwa_find_site_id "$final_name" || true)"
    if [[ -z "$site_id" ]]; then
        warn "Could not determine the id of the web app: $final_name"
        warn "It was created, but 'fm webapp remove' will not find it."
    fi

    pwa_index_write "$final_name" "$url" "$install_manifest" "$site_id" "$icon_count"

    pwa_refresh_desktop_database

    info "Web app created: $final_name"
}

# ── pwa_list ──

# pwa_list — the installed web apps.
pwa_list() {
    local line name url site_id count

    count="$(pwa_index_count)"
    if [[ "$count" == "0" ]]; then
        info "No web apps installed."
        info "Add one with: fm webapp add <URL>"
        return 0
    fi

    printf '%-18s %-44s %s\n' "NAME" "URL" "ID"
    while IFS=$'\t' read -r name url site_id; do
        [[ -n "$name" ]] || continue
        printf '%-18s %-44s %s\n' "$name" "$url" "${site_id:--}"
    done < <(pwa_index_list)

    if command -v "$FIREFOXPWA_BIN" >/dev/null 2>&1; then
        echo
        info "Profiles and their web apps (firefoxpwa):"
        "$FIREFOXPWA_BIN" profile list 2>&1 | sed 's/^/  /'
    fi

    return 0
}

# ── pwa_remove ──

# pwa_remove <name> — remove a web app, by name, slug or URL.
pwa_remove() {
    local target="${1:-}"
    local file name url site_id slug match=""

    if [[ -z "$target" ]]; then
        error "Usage: pwa_remove <name>"
        return 1
    fi

    if ! command -v "$FIREFOXPWA_BIN" >/dev/null 2>&1; then
        error "firefoxpwa not found — cannot remove web apps"
        return 1
    fi

    while IFS=$'\t' read -r name url site_id; do
        [[ -n "$name" ]] || continue
        slug="$(pwa_index_slug "$name")"
        if [[ "$name" == "$target" || "$slug" == "$target" || "$url" == "$target" ]]; then
            match="$name"
            match_url="$url"
            match_id="$site_id"
            match_file="$PWA_INDEX_DIR/${slug}.conf"
            break
        fi
    done < <(pwa_index_list)

    if [[ -z "$match" ]]; then
        error "No web app found: $target"
        error "Run 'fm webapp list' to see the installed ones."
        return 1
    fi

    if [[ -z "$match_id" ]]; then
        error "The web app has no recorded id: $match"
        error "Remove it with: firefoxpwa site uninstall <id>"
        return 1
    fi

    if ! "$FIREFOXPWA_BIN" site uninstall "$match_id" --quiet; then
        error "Could not remove the web app: $match"
        return 1
    fi

    pwa_index_remove "$match_file"
    pwa_refresh_desktop_database
    success "Web app removed: $match"
}

# ── Direct use ──

# bash lib/pwa/webapp.sh <url> [name]
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    pwa_create "$@"
    exit $?
fi
