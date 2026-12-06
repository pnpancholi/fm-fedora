#!/usr/bin/env bash

# fm-core.sh — shared functions for fm CLI

fm_usage() {
    cat <<'EOF'
Usage: fm <command>

Commands:
  upgrade    Re-run install modules (pull latest, apply changes)
  inspect    Verify system state (packages, configs, services)
  uninstall  Remove fm-fedora packages, COPRs, and configs
  webapp     Manage web apps (Firefox app windows, one shared profile)

Run 'fm <command> --help' for more info.
EOF
}

# ── Web apps ──
#
# Web apps run on Firefox through PWAsForFirefox (firefoxpwa): each site gets
# its own window with no tab strip and no address bar, and all of them share
# one profile, so a single sign-in covers every app.
#
# The index under ~/.local/share/fm-fedora/webapps/ is ours, so listing and
# removing never have to guess at PWAsForFirefox's internal file names.

FM_WEBAPP_INDEX_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/fm-fedora/webapps"

fm_webapp_usage() {
    cat <<'EOF'
Usage: fm webapp <command>

Commands:
  add <URL> [--name <NAME>]   Install a site as a standalone app window
  list                        List the installed web apps
  remove <NAME>               Remove a web app

Web apps run on Firefox in one shared profile: sign in once and every app is
signed in. The site's web app manifest is found automatically; pass
--manifest-url <URL> to create-webapp.sh if a site hides it.
EOF
}

fm_webapp() {
    local sub="${1:-}"
    case "$sub" in
        add) shift; fm_webapp_add "$@";;
        list|ls) shift; fm_webapp_list "$@";;
        remove|rm) shift; fm_webapp_remove "$@";;
        "") fm_webapp_usage;;
        *)
            error "Unknown webapp command: $sub"
            fm_webapp_usage
            return 1;;
    esac
}

fm_webapp_add() {
    local url="" name=""

    while [[ $# -gt 0 ]]; do
        case $1 in
            --name)
                [[ $# -ge 2 ]] || { error "--name needs a value"; return 1; }
                name="$2"; shift 2;;
            -*)
                error "Unknown option: $1"; return 1;;
            *)
                url="$1"; shift;;
        esac
    done

    if [[ -z "$url" ]]; then
        error "Usage: fm webapp add <URL> [--name <NAME>]"
        return 1
    fi

    local helper="$FM_FEDORA_PATH/bin/create-webapp.sh"
    if [[ ! -f "$helper" ]]; then
        error "Web app helper not found: $helper"
        return 1
    fi

    if [[ -n "$name" ]]; then
        bash "$helper" --url "$url" --name "$name"
    else
        bash "$helper" --url "$url"
    fi
}

fm_webapp_list() {
    local file name url site_id found=0

    if ! compgen -G "$FM_WEBAPP_INDEX_DIR/*.conf" >/dev/null; then
        info "No web apps installed."
        info "Add one with: fm webapp add <URL>"
        return 0
    fi

    printf '%-18s %-44s %s\n' "NAME" "URL" "ID"
    for file in "$FM_WEBAPP_INDEX_DIR"/*.conf; do
        [[ -f "$file" ]] || continue
        name="$(sed -n 's/^name=//p' "$file" | head -n1)"
        url="$(sed -n 's/^url=//p' "$file" | head -n1)"
        site_id="$(sed -n 's/^site_id=//p' "$file" | head -n1)"
        printf '%-18s %-44s %s\n' "$name" "$url" "${site_id:--}"
        found=1
    done

    if command -v firefoxpwa >/dev/null 2>&1; then
        echo
        info "Profiles and their web apps (firefoxpwa):"
        firefoxpwa profile list 2>&1 | sed 's/^/  /'
    fi

    return 0
}

fm_webapp_remove() {
    local target="${1:-}"

    if [[ -z "$target" ]]; then
        error "Usage: fm webapp remove <NAME>"
        return 1
    fi

    if ! command -v firefoxpwa >/dev/null 2>&1; then
        error "firefoxpwa not found — cannot remove web apps"
        return 1
    fi

    local file name url site_id slug match=""
    for file in "$FM_WEBAPP_INDEX_DIR"/*.conf; do
        [[ -f "$file" ]] || continue
        name="$(sed -n 's/^name=//p' "$file" | head -n1)"
        url="$(sed -n 's/^url=//p' "$file" | head -n1)"
        site_id="$(sed -n 's/^site_id=//p' "$file" | head -n1)"
        slug="$(basename "$file" .conf)"
        if [[ "$name" == "$target" || "$slug" == "$target" || "$url" == "$target" ]]; then
            match="$file"
            break
        fi
    done

    if [[ -z "$match" ]]; then
        error "No web app found: $target"
        error "Run 'fm webapp list' to see the installed ones."
        return 1
    fi

    if [[ -z "$site_id" ]]; then
        error "The web app has no recorded id: $name"
        error "Remove it with: firefoxpwa site uninstall <id>"
        return 1
    fi

    if ! firefoxpwa site uninstall "$site_id" --quiet; then
        error "Could not remove the web app: $name"
        return 1
    fi

    rm -f "$match"
    success "Web app removed: $name"
}

fm_upgrade() {
    trap fm_fail ERR

    if [[ ! -d "$FM_FEDORA_PATH/.git" ]]; then
        error "Not a git repo: $FM_FEDORA_PATH"
        exit 1
    fi

    # sudo keepalive (same as boot.sh) so module sudo commands don't fail on TTY
    if ! sudo -v; then
        error "sudo authentication failed"
        exit 1
    fi
    ( while true; do sudo -v; sleep 60; done ) &
    FM_SUDO_KEEPALIVE_PID=$!
    export FM_SUDO_KEEPALIVE_PID
    trap 'kill "${FM_SUDO_KEEPALIVE_PID:-}" 2>/dev/null' EXIT

    git -C "$FM_FEDORA_PATH" pull --quiet
    FM_UPGRADE=1
    source "$FM_FEDORA_PATH/install.sh"
}

fm_inspect() {
    info "Inspecting system state..."
    warn "Not yet implemented."
}

fm_uninstall() {
    local uninstall_script="$FM_FEDORA_PATH/uninstall.sh"
    if [[ ! -f "$uninstall_script" ]]; then
        error "Uninstall script not found: $uninstall_script"
        error "Re-clone repo or run bootstrap again."
        exit 1
    fi
    exec bash "$uninstall_script" "$@"
}