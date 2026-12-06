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
# PKG: git git-lfs git-delta gh
#      docker-ce docker-ce-cli containerd.io docker-buildx-plugin
#      docker-compose-plugin   (Docker's own repository)
#      mise                    (jdxcode/mise COPR)
#      fuse-overlayfs slirp4netns uidmap container-selinux
#      gcc gcc-c++ clang make cmake meson ninja-build pkgconf-pkg-config
#      autoconf automake libtool just
#      gdb strace ltrace valgrind elfutils
#      python3 python3-devel python3-pip nodejs npm golang rust cargo
#      java-21-openjdk-headless
#      ripgrep fd-find bat eza jq tree htop tmux fzf zoxide direnv shellcheck
#      shfmt starship httpie neovim zstd unzip
#      mise (COPR: jdxcode/mise)
#      opencode (installed by mise, user-level, not an RPM)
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

STEP_LABEL="Installing developer toolchain"

# ── Hardcoded values (edit here, not inline) ──

# Git. The first group on purpose: nothing else in the toolchain is useful
# without it.
DEV_GIT_PKGS=(
    git
    git-lfs
    git-delta
    gh
)

# Docker CE. From Docker's own repository — there is no Fedora package for
# Docker proper (Podman is Fedora's own engine, and it is not what this
# module installs).
#
# The repository is enabled by enable_docker_repo below, which applies the
# same clean-source rules module 05 applies to Chrome and Opera: gpgcheck=1
# with an explicit gpgkey, never --nogpgcheck, no repo_gpgcheck, and a refusal
# to install from a repo whose verification was turned off.
DEV_DOCKER_PKGS=(
    docker-ce
    docker-ce-cli
    containerd.io
    docker-buildx-plugin
    docker-compose-plugin
)

# Docker's runtime prerequisites, from Fedora's own repositories: the
# rootless-overlay and rootless-network helpers, the uid mapping needed for
# rootless containers, and the SELinux policy module Docker's RPMs expect.
DEV_DOCKER_DEPS=(
    fuse-overlayfs
    slirp4netns
    uidmap
    container-selinux
)

# Compilers and build systems.
DEV_BUILD_PKGS=(
    gcc
    gcc-c++
    clang
    make
    cmake
    meson
    ninja-build
    pkgconf-pkg-config
    autoconf
    automake
    libtool
    just
)

# Debugging and inspection.
DEV_DEBUG_PKGS=(
    gdb
    strace
    ltrace
    valgrind
    elfutils
)

# Language runtimes. Everything here is packaged by Fedora itself, so no
# version manager and no third-party channel is involved.
DEV_LANG_PKGS=(
    python3
    python3-devel
    python3-pip
    nodejs
    npm
    golang
    rust
    cargo
    java-21-openjdk-headless
)

# Terminal and command-line tooling.
DEV_CLI_PKGS=(
    ripgrep
    fd-find
    bat
    eza
    jq
    tree
    htop
    tmux
    fzf
    zoxide
    direnv
    shellcheck
    shfmt
    starship
    httpie
    # mise unpacks downloaded toolchains with these; without them a backend
    # that ships a .zip or .tar.zst fails after the download.
    zstd
    unzip
)

# Editor. The desktop runs Vicinae and Ghostty; the terminal editor is the
# one that belongs on a machine being used to write software.
DEV_EDITOR_PKGS=(
    neovim
)

# mise. Not in Fedora; the project's own COPR publishes a build for the current
# release. It is the polyglot version manager — one tool for per-project Node,
# Python, Go and the rest — and it is also what installs opencode below.
#
# The system runtimes (nodejs, python3, golang, rust, cargo) stay installed from
# dnf: mise is opt-in per project through .mise.toml, so `rpm -q` in the
# verification pass still means something. Taking a runtime over with
# `mise use -g` is a deliberate per-user choice, not something this module does.
DEV_MISE_PKGS=(
    mise
)

# opencode, the coding agent. The upstream project supports mise as a first
# class install method, and installing it through mise keeps it user-level and
# self-updating (`mise upgrade`) rather than pinned to a version this module
# has to bump. Not an RPM, so it is not in DEV_ALL_PKGS.
DEV_OPENCODE_TOOL="opencode"
DEV_MISE_COPR="jdxcode/mise"

# Every package the module asked for, for the verification pass.
DEV_ALL_PKGS=(
    "${DEV_GIT_PKGS[@]}"
    "${DEV_DOCKER_DEPS[@]}"
    "${DEV_DOCKER_PKGS[@]}"
    "${DEV_BUILD_PKGS[@]}"
    "${DEV_DEBUG_PKGS[@]}"
    "${DEV_LANG_PKGS[@]}"
    "${DEV_CLI_PKGS[@]}"
    "${DEV_EDITOR_PKGS[@]}"
    "${DEV_MISE_PKGS[@]}"
)

# The binaries a developer actually types. The package names and the binary
# names do not always match — fd-find provides fd, git-delta provides delta —
# so both checks are needed in the verification pass.
DEV_KEY_BINS=(
    git
    delta
    gh
    mise
    gcc
    g++
    clang
    make
    cmake
    meson
    ninja
    pkg-config
    python3
    pip3
    node
    npm
    go
    cargo
    rustc
    java
    gdb
    strace
    valgrind
    rg
    fd
    bat
    eza
    jq
    tmux
    fzf
    zoxide
    nvim
    docker
    containerd
)

# Docker's official Fedora repository.
#
# $releasever and $basearch are left for dnf to expand, so the same file
# works on every Fedora release Docker publishes for. Single-quoted on
# purpose: a double-quoted value would expand them to nothing here.
DOCKER_REPO_FILE="/etc/yum.repos.d/docker-ce.repo"
DOCKER_REPO_ID="docker-ce-stable"
DOCKER_BASEURL='https://download.docker.com/linux/fedora/$releasever/$basearch/stable'
DOCKER_GPGKEY="https://download.docker.com/linux/fedora/gpg"
# Docker, Inc. (Linux Signing Key)
DOCKER_KEY_FP="060A61C51B558A7F742B77AAC52FEB6B621E9F35"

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

# dev_rpm_has_key <fingerprint>
#
# True when the vendor key is in rpm's keyring. rpm 6 (Fedora 45+) records
# the full fingerprint in the gpg-pubkey VERSION field; rpm 4 recorded only
# the last 8 hex digits. Match either form exactly — a substring grep would
# accept any fingerprint that merely happens to contain those digits.
#
# Module 05 has a copy of this in its own file; it is not shared, so this one
# carries its own name rather than replacing that one.
dev_rpm_has_key() {
    local fp versions
    fp="$(printf '%s' "$1" | tr 'A-F' 'a-f')"
    versions="$(rpm -q gpg-pubkey --qf '%{VERSION}\n' 2>/dev/null || true)"
    grep -qxF -- "$fp" <<<"$versions" \
        || grep -qxF -- "${fp: -8}" <<<"$versions"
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
# the installer's progress bar, and with the shims directory pointed at
# ~/.local/bin so the opencode symlink lands somewhere already on PATH instead
# of ~/.local/share/mise/shims (which would need a second rc line).
install_mise_and_opencode() {
    if ! command -v mise >/dev/null 2>&1; then
        FM_FAILED_DEV_PKGS+=("mise")
        warn "mise not installed — skipping opencode"
        return 0
    fi

    ui_note "Installing opencode via mise (user-level)"
    if ! ui_exec env MISE_YES=1 MISE_DATA_DIR="$HOME/.local/share/mise" \
        MISE_GLOBAL_CONFIG_FILE="$HOME/.config/mise/config.toml" \
        MISE_SHIM_DIR="$HOME/.local/bin" \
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

# ── 3. Compilers and build systems ──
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
verify_dev_toolchain() {
    local failed=0 pkg bin cur_user

    for pkg in "${DEV_ALL_PKGS[@]}"; do
        if ! rpm -q "$pkg" >/dev/null 2>&1; then
            warn "Package missing: $pkg"
            failed=1
        fi
    done

    for bin in "${DEV_KEY_BINS[@]}"; do
        if ! command -v "$bin" >/dev/null 2>&1; then
            warn "Binary missing: $bin"
            failed=1
        fi
    done

    # Docker-specific checks. The repository file and the key have to be
    # right, or the next `dnf upgrade` trips over a NOKEY it has never seen.
    if ! [[ -f "$DOCKER_REPO_FILE" ]]; then
        warn "Docker repository missing: $DOCKER_REPO_FILE"
        failed=1
    fi

    if ! dev_rpm_has_key "$DOCKER_KEY_FP"; then
        warn "Signing key missing: $DOCKER_KEY_FP"
        failed=1
    fi

    if command -v docker >/dev/null 2>&1; then
        if ! docker --version >/dev/null 2>&1; then
            warn "docker --version failed"
            failed=1
        fi
        if ! docker compose version >/dev/null 2>&1; then
            warn "docker compose version failed"
            failed=1
        fi
        # The daemon may legitimately be down (a container has no systemd), so
        # this is reported, not failed on.
        if ! timeout 10 docker info >/dev/null 2>&1; then
            warn "The docker daemon is not responding — is the service running?"
        fi
    fi

    if [[ -d /run/systemd/system ]]; then
        if ! systemctl is-enabled --quiet docker 2>/dev/null; then
            warn "docker.service is not enabled"
            failed=1
        fi
    fi

    cur_user="${USER:-$(id -un)}"
    if ! id -nG "$cur_user" 2>/dev/null | tr ' ' '\n' | grep -qx docker; then
        warn "$cur_user is not in the docker group — log out and back in to pick it up"
    fi

    # opencode comes from mise, not an RPM. `command -v opencode` would fail
    # here on purpose: the installer's own shell has not run `mise activate`,
    # so the shim is not on PATH yet. Ask mise directly instead, the same way a
    # fresh login shell would.
    if command -v mise >/dev/null 2>&1; then
        if ! mise exec -- "$DEV_OPENCODE_TOOL" --version >/dev/null 2>&1; then
            warn "opencode is not runnable through mise (mise exec -- $DEV_OPENCODE_TOOL --version)"
            failed=1
        fi
    fi

    if (( ${#FM_FAILED_DEV_PKGS[@]} > 0 )); then
        printf '\n'
        for pkg in "${FM_FAILED_DEV_PKGS[@]}"; do
            error "Unable to install developer package: \"$pkg\""
        done
    fi

    if (( failed )); then
        error "Developer toolchain verification failed. Check warnings above."
    else
        success "Developer toolchain verified."
    fi

    # Never fails the run: this module reports, it does not abort.
    return 0
}

ui_step "Verifying developer toolchain"
if (( FM_DEV_ON )); then
    verify_dev_toolchain
else
    dev_skip_notice
fi
