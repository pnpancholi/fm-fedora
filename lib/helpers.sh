#!/usr/bin/env bash

# Real escape bytes, not literal backslash sequences: these are passed through
# printf %s arguments, which do not interpret escapes.
c_reset=$'\033[0m'
c_brand=$'\033[38;2;167;139;250m'   # violet
c_dim=$'\033[2m'

# for logging colors
c_info=$'\033[1;34m'; c_ok=$'\033[1;32m'; c_warn=$'\033[1;33m'; c_err=$'\033[1;31m'

info() {
    if (( ${FM_UI_ACTIVE:-0} )); then
        return 0
    fi
    echo -e "${c_info}==>${c_reset} $*"
}

success() {
    if (( ${FM_UI_ACTIVE:-0} )); then
        return 0
    fi
    echo -e "${c_ok}✔${c_reset} $*"
}

warn() {
    FM_UI_WARN_COUNT=$(( ${FM_UI_WARN_COUNT:-0} + 1 ))
    if (( ${FM_UI_ACTIVE:-0} )); then
        ui_note "${c_warn}⚠${c_reset} $*"
    else
        echo -e "${c_warn}⚠${c_reset} $*"
    fi
}

error() {
    if (( ${FM_UI_ACTIVE:-0} )); then
        # During an install the reason belongs in the log: install.sh's ERR
        # trap reports the failure as a single line on screen.
        mkdir -p "$(dirname "${FM_UI_LOG:-$PWD/install.log}")" 2>/dev/null || true
        printf 'error: %s\n' "$*" >> "${FM_UI_LOG:-$PWD/install.log}" 2>/dev/null || true
    else
        echo -e "${c_err}✖${c_reset} $*" >&2
    fi
}

# One line for any failure: install.sh and `fm upgrade` install this as an ERR
# trap, so the user never sees a command dump — the details go to $FM_UI_LOG.
fm_fail() {
    printf '\r\033[2K%s✖ Installation failed.%s\n' "$c_err" "$c_reset" >&2
    exit 1
}

print_banner() {
    # Callers stack (bin/fm sources install.sh), so print only once per run.
    if (( ${FM_BANNER_SHOWN:-0} )); then
        return 0
    fi
    FM_BANNER_SHOWN=1

    # Fall back to a simple line on narrow terminals where block letters
    # would wrap awkwardly.
    local cols="${COLUMNS:-}"
    if ! [[ "$cols" =~ ^[0-9]+$ ]] || (( cols < 50 )); then
        cols="$(tput cols 2>/dev/null || echo 80)"
    fi
    if (( cols < 74 )); then
        printf '\n%sfm-fedora%s — Your Productive Workstation\n\n' \
            "$c_brand" "$c_reset"
        return
    fi

    printf '\n\n%s' "$c_brand"
    cat <<'BANNER'
███████╗███╗   ███╗      ███████╗███████╗██████╗  ██████╗ ██████╗  █████╗
██╔════╝████╗ ████║      ██╔════╝██╔════╝██╔══██╗██╔═══██╗██╔══██╗██╔══██╗
█████╗  ██╔████╔██║█████╗█████╗  █████╗  ██║  ██║██║   ██║██████╔╝███████║
██╔══╝  ██║╚██╔╝██║╚════╝██╔══╝  ██╔══╝  ██║  ██║██║   ██║██╔══██╗██╔══██║
██║     ██║ ╚═╝ ██║      ██║     ███████╗██████╔╝╚██████╔╝██║  ██║██║  ██║
╚═╝     ╚═╝     ╚═╝      ╚═╝     ╚══════╝╚═════╝  ╚═════╝ ╚═╝  ╚═╝╚═╝  ╚═╝
BANNER
    printf '%s' "$c_reset"
    printf '\n\n%sYour Productive Workstation%s\n\n' \
        "$c_brand" "$c_reset"
}

write_config_if_missing() {
    local dest="$1"
    local content="$2"
    if [[ ! -f "$dest" ]]; then
        mkdir -p "$(dirname "$dest")"
        printf "%s\n" "$content" > "$dest"
        info "Created config: $dest"
    fi
}

write_config_ensure() {
    local dest="$1"
    local expected_content="$2"

    if [[ ! -f "$dest" ]]; then
        mkdir -p "$(dirname "$dest")"
        printf "%s\n" "$expected_content" > "$dest"
        info "Created config: $dest"
        return
    fi

    local current_content
    current_content="$(cat "$dest")"
    if [[ "$current_content" != "$expected_content" ]]; then
        mkdir -p "$(dirname "$dest")"
        printf "%s\n" "$expected_content" > "$dest"
        info "Updated config: $dest"
    fi
}

# ── Install helpers ──
#
# A re-run (`fm upgrade`, or a second `install.sh`) should never pay for a dnf
# transaction when every package it wants is already in the rpmdb. One dnf call
# costs a metadata resolve against every enabled repo plus its own transaction;
# on a VM that is a noticeable pause per call, and there are ~15 call sites in
# the modules. These helpers filter to what is missing first and skip the call
# entirely when nothing is missing.

# pkg_installed <package> — true when <package> is in the rpmdb.
pkg_installed() {
    [[ -n "$1" ]] && rpm -q "$1" >/dev/null 2>&1
}

# dnf_install_missing [<dnf option>...] <package>...
#
# Installs only the packages that are not installed yet, in a single dnf
# transaction. Arguments starting with `-` are passed to dnf as options; the
# rest are package names:
#
#   dnf_install_missing --disablerepo='terra*' "$GHOSTTY_PKG"
#
# Returns 0 when everything is present (no dnf call) or when dnf succeeds.
# A failed transaction is returned to the caller, which decides how to report
# it — this helper never aborts the install.
dnf_install_missing() {
    local -a opts=() pkgs=() missing=()
    local arg

    # Classify by shape so both `dnf_install_missing pkg` and
    # `dnf_install_missing -- --disablerepo=x pkg` work: options start with a
    # dash, package names never do. `--` is just a separator we can ignore.
    while (( $# )); do
        arg="$1"; shift
        [[ "$arg" == "--" ]] && continue
        if [[ "$arg" == -* ]]; then
            opts+=("$arg")
        else
            pkgs+=("$arg")
        fi
    done

    local pkg
    for pkg in "${pkgs[@]}"; do
        pkg_installed "$pkg" || missing+=("$pkg")
    done

    if (( ${#missing[@]} == 0 )); then
        if (( ${#pkgs[@]} > 0 )); then
            info "Already installed: ${pkgs[*]}"
        fi
        return 0
    fi

    ui_exec sudo dnf install -y "${opts[@]}" "${missing[@]}"
}

enable_copr() {
    local copr_name="$1"
    local repo_file="/etc/yum.repos.d/_copr:copr.fedorainfracloud.org:${copr_name//\//:}.repo"
    if [[ -f "$repo_file" ]]; then
        info "COPR already enabled: $copr_name"
        return 0
    fi
    # A COPR that cannot be enabled — no network, a chroot that does not exist
    # for this release — is a warning, not an abort. The package install that
    # follows will report it, and the rest of the install continues.
    if ! ui_exec sudo dnf copr enable -y "$copr_name"; then
        warn "Could not enable COPR: $copr_name — see the install log"
        return 0
    fi
    return 0
}

# Same as enable_copr, but a failure is logged quietly and returned to the
# caller instead of printing the red "command failed" block. For optional
# packages (e.g. Ghostty) whose COPR does not build on every Fedora release.
enable_copr_try() {
    local copr_name="$1"
    local repo_file="/etc/yum.repos.d/_copr:copr.fedorainfracloud.org:${copr_name//\//:}.repo"
    if [[ -f "$repo_file" ]]; then
        info "COPR already enabled: $copr_name"
        return 0
    fi
    ui_exec_quiet sudo dnf copr enable -y "$copr_name"
}

# shellcheck source=lib/installer-ui.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/installer-ui.sh"
