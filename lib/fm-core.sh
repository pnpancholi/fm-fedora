#!/usr/bin/env bash

# fm-core.sh — shared functions for fm CLI

fm_usage() {
    cat <<'EOF'
Usage: fm <command>

Commands:
  upgrade    Re-run install modules (pull latest, apply changes)
  inspect    Verify system state (packages, configs, services)
  uninstall  Remove fm-fedora packages, COPRs, and configs
  webapp     Manage web apps (Firefox app windows, one shared profile, no address bar)

Run 'fm <command> --help' for more info.
EOF
}

# ── Web apps ──
#
# Web apps run on Firefox through PWAsForFirefox (firefoxpwa): each site gets
# its own window with no tab strip and no address bar, and all of them share
# one dedicated profile (fm-webapps), so a single sign-in covers every app.
# The address bar is never shown, even for out-of-scope links.
#
# The implementation lives in lib/pwa/ — the manifest, the icons, the index
# and the pinned tool, all in one place. This file only parses arguments and
# hands over, so there is one implementation and not two.

# shellcheck source=lib/pwa/webapp.sh
source "$FM_FEDORA_PATH/lib/pwa/webapp.sh"

fm_webapp_usage() {
    cat <<'EOF'
Usage: fm webapp <command>

Commands:
  add <URL> [--name <NAME>]   Install a site as a standalone app window
  list                        List the installed web apps
  remove <NAME>               Remove a web app

Web apps run on Firefox in one shared profile: sign in once and every app is
signed in, and the address bar is never shown. A site that publishes a web app
manifest is installed from it; one that does not is installed from a manifest
built for it, so both end up as their own window with their own icon.
EOF
}

fm_webapp() {
    local sub="${1:-}"
    case "$sub" in
        add) shift; fm_webapp_add "$@";;
        list|ls) shift; pwa_list;;
        remove|rm) shift; pwa_remove "$@";;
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

    pwa_create "$url" "$name"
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