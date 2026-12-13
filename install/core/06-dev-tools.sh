#!/usr/bin/env bash
set -euo pipefail

# Developer toolchain layer.
#
# Gated on the installer's "Do you intend to use this machine for crafting
# software?" answer — FM_ANSWER_DEV, saved to
# ~/.config/fm-fedora/install.conf by ui_collect_answers. Answer yes and the
# toolchain is installed; answer no and nothing is installed.
#
# The order matters: git lands first, Docker second, everything else after.
# Git and Docker are what a working setup needs before anything else can be
# cloned or run, and every group is its own dnf transaction, so a failure in a
# later group cannot take the earlier ones down with it.
#
# The package lists, the package-to-command mapping and the check routine
# live in lib/dev-toolchain.sh, which the standalone checker
# (bin/fm-devtools-check) reads as well. One list, two readers — the module
# and the checker can never disagree about what the toolchain contains.
#
# PKG: git git-lfs git-delta gh
#      docker-ce docker-ce-cli containerd.io docker-buildx-plugin
#      docker-compose-plugin   (Docker's own repository)
#      mise                    (jdxcode/mise COPR)
#      opencode                (installed by mise, user-level, not an RPM)
# REPO: Fedora default + Docker's official Fedora repository + jdxcode/mise COPR
#       (download.docker.com/linux/fedora — gpgcheck=1 with an explicit
#       gpgkey, the same trust shape module 05 uses for Chrome and Opera)
#
# FAIL-SOFT, ON PURPOSE. This module never aborts the install. The package
# list is broad and it moves with Fedora — a package renamed or dropped
# upstream must not fail an otherwise good workstation install. A package that
# cannot be installed is recorded, reported at the end of the module, and the
# run continues.
source "$FM_FEDORA_PATH/lib/helpers.sh"
source "$FM_FEDORA_PATH/lib/dev-toolchain.sh"

STEP_LABEL="Installing developer toolchain"

# ── Bookkeeping ──
# Packages that could not be installed, for the end-of-module summary.
FM_FAILED_DEV_PKGS=()

# ── The answer ──
#
# ui_collect_answers runs before every module and exports this; the saved
# install.conf is sourced there, so it is always set by the time we get here.
# The default matches ui_collect_answers' own default for the question.
FM_DEV="${FM_ANSWER_DEV:-yes}"
FM_DEV_ON=0
case "${FM_DEV,,}" in
    yes|y|true|1) FM_DEV_ON=1 ;;
esac

# One skip message for the whole module, not one per step.
FM_DEV_SKIP_NOTED=0
dev_skip_notice() {
    if (( FM_DEV_SKIP_NOTED )); then
        return 0
    fi
    FM_DEV_SKIP_NOTED=1
    # ui_note, not info: info is suppressed while the progress bar is active,
    # so the user would never see this.
    ui_note "Developer toolchain skipped (answer: no)"
}

# ── Helpers ──

# install_dev_group <label> <package>...
#
# One dnf transaction for the group. If that fails, every package is retried
# on its own, so a single package that is missing from the repository costs
# only that package and the rest of the group still lands. Whatever could not
# be installed is recorded and reported at the end of the module.
install_dev_group() {
    local label="$1"; shift
    local -a pkgs=("$@")
    local pkg

    if (( ${#pkgs[@]} == 0 )); then
        return 0
    fi

    if ui_exec sudo dnf install -y "${pkgs[@]}"; then
        return 0
    fi

    ui_note "$label: group install failed — retrying package by package"
    for pkg in "${pkgs[@]}"; do
        if ui_exec sudo dnf install -y "$pkg"; then
            :
        else
            FM_FAILED_DEV_PKGS+=("$pkg")
            warn "Package unavailable: $pkg"
        fi
    done
}

# enable_docker_repo
#
# Clean-source rules, the same ones module 05 applies to the Chrome and Opera
# vendor repositories:
#   * gpgcheck=1 always, with an explicit gpgkey= URL — never --nogpgcheck.
#   * An existing repo file with an explicit gpgcheck=0 is refused, not
#     patched: same gate module 02 puts on Terra. We do not silently trust a
#     repo someone else turned verification off on.
#   * No repo_gpgcheck. Docker does not sign repodata, so enabling it would
#     fail every makecache — a key failure with no key at fault.
#   * The repo file is written only when absent, so local edits survive a
#     re-run and the step stays idempotent.
#   * Any failure is reported and the run continues.
enable_docker_repo() {
    if [[ -f "$DOCKER_REPO_FILE" ]] \
        && grep -qE '^gpgcheck[[:space:]]*=[[:space:]]*0' "$DOCKER_REPO_FILE"; then
        warn "$DOCKER_REPO_FILE has gpgcheck=0 — refusing to install Docker from it"
        return 1
    fi

    if [[ ! -f "$DOCKER_REPO_FILE" ]]; then
        if ! ui_exec sudo tee "$DOCKER_REPO_FILE" <<EOF
[${DOCKER_REPO_ID}]
name=Docker CE Stable - \$basearch
type=rpm-md
baseurl=${DOCKER_BASEURL}
enabled=1
gpgcheck=1
gpgkey=${DOCKER_GPGKEY}
EOF
        then
            warn "Could not write $DOCKER_REPO_FILE"
            return 1
        fi
        ui_note "Added repository: $DOCKER_REPO_FILE"
    else
        ui_note "Repository already present: $DOCKER_REPO_FILE"
    fi

    return 0
}

# docker_post_install
#
# The daemon and the group membership, once the packages are in.
docker_post_install() {
    if ! command -v docker >/dev/null 2>&1; then
        return 0
    fi

    # The daemon. A container has no systemd, so a failure here is a warning
    # and not an install failure.
    if [[ -d /run/systemd/system ]]; then
        if ! ui_exec sudo systemctl enable --now docker; then
            warn "Could not enable the docker service"
        fi
    fi

    # Membership in the docker group is root-equivalent on the host: anyone in
    # it can mount the host filesystem through a container. It is the standard
    # way to use Docker without sudo, and it is done here deliberately rather
    # than silently — see ADR-010.
    local cur_user="${USER:-$(id -un)}"
    if ! id -nG "$cur_user" 2>/dev/null | tr ' ' '\n' | grep -qx docker; then
        if ui_exec sudo usermod -aG docker "$cur_user"; then
            ui_note "Added $cur_user to the docker group — log out and back in to pick it up"
        else
            warn "Could not add $cur_user to the docker group"
        fi
    fi
}

# install_mise_and_opencode
#
# mise comes from the project's own COPR. A COPR does not build on every Fedora
# release, so enable/install use the try path: a failure is a warning that costs
# this group and nothing else, the same shape module 04 gives Ghostty.
#
# opencode is installed through mise, user-level and without sudo. It is run
# with MISE_YES=1 so `mise use -g` does not wait on a confirmation prompt inside
# the installer's progress bar.
#
# The data directory is mise's own default, so the shims land where the shell
# activation expects them: mise puts $MISE_DATA_DIR/shims on the PATH when
# `mise activate` runs. Nothing here writes to the user's PATH by hand.
install_mise_and_opencode() {
    if ! command -v mise >/dev/null 2>&1; then
        FM_FAILED_DEV_PKGS+=("mise")
        warn "mise not installed — skipping $DEV_OPENCODE_TOOL"
        return 0
    fi

    ui_note "Installing $DEV_OPENCODE_TOOL via mise (user-level)"
    if ! ui_exec env MISE_YES=1 MISE_DATA_DIR="$DEV_MISE_DATA_DIR" \
        MISE_GLOBAL_CONFIG_FILE="$HOME/.config/mise/config.toml" \
        mise use -g "$DEV_OPENCODE_TOOL"; then
        FM_FAILED_DEV_PKGS+=("$DEV_OPENCODE_TOOL")
        warn "Could not install $DEV_OPENCODE_TOOL via mise"
    fi
}

# ── 1. Git ──
ui_step "Installing git tooling"
if (( FM_DEV_ON )); then
    install_dev_group "Git" "${DEV_GIT_PKGS[@]}"
else
    dev_skip_notice
fi

# ── 2. Docker ──
ui_step "Installing Docker CE"
if (( FM_DEV_ON )); then
    if enable_docker_repo; then
        install_dev_group "Docker" "${DEV_DOCKER_DEPS[@]}" "${DEV_DOCKER_PKGS[@]}"
        docker_post_install
    else
        FM_FAILED_DEV_PKGS+=("docker-ce")
        warn "Docker CE not installed — the repository could not be enabled"
    fi
else
    dev_skip_notice
fi

# ── 3. Compilers and build tools ──
ui_step "Installing compilers and build tools"
if (( FM_DEV_ON )); then
    install_dev_group "Build tools" "${DEV_BUILD_PKGS[@]}"
else
    dev_skip_notice
fi

# ── 4. Debugging ──
ui_step "Installing debugging tools"
if (( FM_DEV_ON )); then
    install_dev_group "Debugging tools" "${DEV_DEBUG_PKGS[@]}"
else
    dev_skip_notice
fi

# ── 5. Languages ──
ui_step "Installing language runtimes"
if (( FM_DEV_ON )); then
    install_dev_group "Language runtimes" "${DEV_LANG_PKGS[@]}"
else
    dev_skip_notice
fi

# ── 6. Command-line tooling ──
ui_step "Installing CLI tools"
if (( FM_DEV_ON )); then
    install_dev_group "CLI tools" "${DEV_CLI_PKGS[@]}"
else
    dev_skip_notice
fi

# ── 7. Editor ──
ui_step "Installing editor"
if (( FM_DEV_ON )); then
    install_dev_group "Editor" "${DEV_EDITOR_PKGS[@]}"
else
    dev_skip_notice
fi

# ── 8. mise and opencode ──
ui_step "Installing mise and opencode"
if (( FM_DEV_ON )); then
    if enable_copr_try "$DEV_MISE_COPR"; then
        install_dev_group "mise" "${DEV_MISE_PKGS[@]}"
    else
        FM_FAILED_DEV_PKGS+=("mise")
        warn "mise unavailable — the $DEV_MISE_COPR COPR could not be enabled"
    fi
    install_mise_and_opencode
else
    dev_skip_notice
fi

# ── Verification ──
#
# The same routine the standalone checker runs, so the install and a manual
# check can never disagree. The full report goes to the install log; the
# screen gets the failures and the summary, because a verification that
# only exists in a log file is a verification the user never sees.
verify_dev_toolchain() {
    devtoolchain_check

    devtoolchain_report >>"${FM_UI_LOG:-$PWD/install.log}" 2>/dev/null || true

    local line status message
    for line in "${DEV_CHECK_LINES[@]}"; do
        status="${line%%|*}"
        message="${line#*|}"
        case "$status" in
            fail) ui_note "${c_err}✖${c_reset} ${message}" ;;
            warn) ui_note "${c_warn}⚠${c_reset} ${message}" ;;
        esac
    done

    if (( ${#FM_FAILED_DEV_PKGS[@]} > 0 )); then
        for pkg in "${FM_FAILED_DEV_PKGS[@]}"; do
            error "Unable to install developer package: \"$pkg\""
        done
        # error writes to the log while the progress bar is up, so the same
        # fact goes on the screen as well — that is where the user reads it.
        ui_note "${c_warn}⚠${c_reset} Could not install: ${FM_FAILED_DEV_PKGS[*]}"
    fi

    if (( DEV_CHECK_FAIL )); then
        ui_note "${c_err}✖${c_reset} Developer toolchain: ${DEV_CHECK_FAIL} check(s) failed, ${DEV_CHECK_WARN} warning(s) — see the install log for the full report"
    else
        ui_note "${c_ok}✔${c_reset} Developer toolchain verified — ${DEV_CHECK_PASS} checks passed, ${DEV_CHECK_WARN} warning(s)"
    fi

    # Never fails the run: this module reports, it does not abort.
    return 0
}

ui_step "Verifying developer toolchain"
if (( FM_DEV_ON )); then
    # mise goes on the user's PATH only now, and only when mise is actually
    # installed. An activation line without mise prints "mise: command not
    # found" at every shell start, which is exactly what this module must
    # never do. It is written before the check, because the check looks for
    # it.
    devtoolchain_sync_rc "enabled"
    verify_dev_toolchain
else
    dev_skip_notice
    # The dev toolchain is skipped, but a stale activation line from an
    # earlier install would still break every shell.
    devtoolchain_sync_rc "disabled"
fi
