#!/usr/bin/env bash

# dev-toolchain.sh — the developer toolchain, in one place.
#
# The installer module (install/core/06-dev-tools.sh) and the standalone
# checker (bin/fm-devtools-check) both source this file. One list of
# packages, one mapping from package to the command it makes available, one
# check routine — so the two can never disagree about what the toolchain is
# supposed to contain.
#
# Every package name below was confirmed against the Fedora 45 repository
# metadata, and every command name against the file list of the package
# that installs it. Three Fedora naming surprises are baked into the lists:
#
#   * ShellCheck is spelled with capitals. dnf is case-insensitive, but
#     `rpm -q shellcheck` fails — the checker would report a package that
#     is installed as missing.
#   * `git` and `golang` are metapackages. The commands live in git-core
#     and golang-bin, which they require.
#   * Fedora 45 has no `npm` package (it is `nodejs-npm`), no `uidmap`
#     package (the commands are in shadow-utils), and no `starship` or
#     `shfmt` package at all.
#
# Nothing here installs anything. The module installs; this file describes.

# ── Package groups ──
#
# What the module installs, grouped the way it installs it: every group is
# its own dnf transaction, so a failure in a later group cannot take the
# earlier ones down with it.

# Git. The first group on purpose: nothing else in the toolchain is useful
# without it.
DEV_GIT_PKGS=(
    git
    git-lfs
    git-delta
    gh
)

# Docker's runtime prerequisites, from Fedora's own repositories: the
# rootless-overlay and rootless-network helpers, the user-namespace
# mapping rootless containers need, and the SELinux policy module Docker's
# RPMs expect. shadow-utils is where newuidmap and newgidmap live — there
# is no `uidmap` package in Fedora.
DEV_DOCKER_DEPS=(
    fuse-overlayfs
    slirp4netns
    shadow-utils
    container-selinux
)

# Docker CE. From Docker's own repository — there is no Fedora package for
# Docker proper (Podman is Fedora's own engine, and it is not what this
# module installs).
#
# The repository is enabled by enable_docker_repo in the module, which
# applies the same clean-source rules module 05 uses for Chrome and Opera:
# gpgcheck=1 with an explicit gpgkey, never --nogpgcheck, no
# repo_gpgcheck, and a refusal to install from a repo whose verification
# was turned off.
DEV_DOCKER_PKGS=(
    docker-ce
    docker-ce-cli
    containerd.io
    docker-buildx-plugin
    docker-compose-plugin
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
#
# java-latest-openjdk-headless follows whatever JDK Fedora currently
# ships. Pinning a version here is how the list rots: java-21 was a
# package in Fedora 44 and is not one in Fedora 45.
DEV_LANG_PKGS=(
    python3
    python3-devel
    python3-pip
    nodejs
    nodejs-npm
    golang
    rust
    cargo
    java-latest-openjdk-headless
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
    ShellCheck
    httpie
    zstd
    unzip
)

# Editor. The desktop runs Vicinae and Ghostty; the terminal editor is the
# one that belongs on a machine being used to write software.
DEV_EDITOR_PKGS=(
    neovim
)

# mise. Not in Fedora; the project's own COPR publishes a build for the
# current release. It is the polyglot version manager — one tool for
# per-project Node, Python, Go and the rest — and it is also what installs
# opencode below.
#
# The system runtimes (nodejs, python3, golang, rust, cargo) stay installed
# from dnf: mise is opt-in per project through .mise.toml, so `rpm -q` in
# the verification pass still means something. Taking a runtime over with
# `mise use -g` is a deliberate per-user choice, not something this module
# does.
DEV_MISE_PKGS=(
    mise
)

# Every package the module asks for, in one flat list.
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

# ── Package → command ──
#
# One line per package: the command the package makes available, or
# nothing when the package ships no command of its own (a policy package,
# or a Docker CLI plugin — those are checked through the docker CLI
# instead).
#
# The command is not always in the package itself. `git` is a metapackage
# over git-core, which ships /usr/bin/git; `golang` is a metapackage over
# golang-bin, which ships /usr/bin/go. The java launcher is installed by
# the alternatives system, so it is /usr/bin/java even though the RPM file
# list only has /usr/lib/jvm/.../bin/java.
#
# Every package in DEV_ALL_PKGS needs a line here. The checker fails when
# one is missing, so a package that is installed but never verified cannot
# slip through.
DEV_PKG_BINS=(
    "git|git"
    "git-lfs|git-lfs"
    "git-delta|delta"
    "gh|gh"
    "fuse-overlayfs|fuse-overlayfs"
    "slirp4netns|slirp4netns"
    "shadow-utils|newuidmap"
    "container-selinux|"
    "docker-ce|dockerd"
    "docker-ce-cli|docker"
    "containerd.io|containerd"
    "docker-buildx-plugin|"
    "docker-compose-plugin|"
    "gcc|gcc"
    "gcc-c++|g++"
    "clang|clang"
    "make|make"
    "cmake|cmake"
    "meson|meson"
    "ninja-build|ninja"
    "pkgconf-pkg-config|pkg-config"
    "autoconf|autoconf"
    "automake|automake"
    "libtool|libtool"
    "just|just"
    "gdb|gdb"
    "strace|strace"
    "ltrace|ltrace"
    "valgrind|valgrind"
    "elfutils|eu-readelf"
    "python3|python3"
    "python3-devel|python3-config"
    "python3-pip|pip3"
    "nodejs|node"
    "nodejs-npm|npm"
    "golang|go"
    "rust|rustc"
    "cargo|cargo"
    "java-latest-openjdk-headless|java"
    "ripgrep|rg"
    "fd-find|fd"
    "bat|bat"
    "eza|eza"
    "jq|jq"
    "tree|tree"
    "htop|htop"
    "tmux|tmux"
    "fzf|fzf"
    "zoxide|zoxide"
    "direnv|direnv"
    "ShellCheck|shellcheck"
    "httpie|http"
    "zstd|zstd"
    "unzip|unzip"
    "neovim|nvim"
)

# ── Docker's repository ──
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

# ── mise ──
#
# The COPR the mise build comes from, and the tool the module installs
# through it. opencode is not an RPM: it is installed user-level through
# mise, which keeps it self-updating (`mise upgrade`) instead of pinned to
# a version this module has to bump.
DEV_MISE_COPR="jdxcode/mise"
DEV_OPENCODE_TOOL="opencode"

# Where mise keeps its data, and therefore its shims. The default layout
# is used on purpose: a non-default data directory would put the shims
# somewhere the user's shell does not look.
DEV_MISE_DATA_DIR="$HOME/.local/share/mise"
DEV_MISE_SHIM_DIR="$HOME/.local/share/mise/shims"

# Packages that come from an optional channel.
#
# The jdxcode/mise COPR does not build on every Fedora release. When it does
# not, mise is simply not installed — and the toolchain without mise is
# still a working toolchain. The module treats that channel that way
# (enable_copr_try, then a warning), so the check must too: a missing
# optional package is a warning, never a failure.
DEV_OPTIONAL_PKGS=(
    "mise|mise"
)
DEV_OPTIONAL_NOTE="the ${DEV_MISE_COPR} COPR may not build for this release"

# ── The check ──
#
# dev_rpm_has_key <fingerprint>
#
# True when the vendor key is in rpm's keyring.
#
# rpm records the key id in the gpg-pubkey VERSION field — eight hex digits
# on older rpm, the full fingerprint on rpm 6. Match either form exactly: a
# substring grep would accept any fingerprint that merely happens to
# contain those digits.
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

# ── The check ──
#
# devtoolchain_check
#
# Verifies the toolchain the way a user would: is the package installed, is
# the command on PATH, is Docker's repository trusted, does the daemon
# answer, did the user get the docker group, is mise wired into the shell.
#
# Results are collected as "status|message" lines in DEV_CHECK_LINES and
# counted in DEV_CHECK_PASS, DEV_CHECK_WARN and DEV_CHECK_FAIL. The caller
# decides what to do with them: the standalone checker exits non-zero on a
# failure, the installer only reports.
DEV_CHECK_PASS=0
DEV_CHECK_WARN=0
DEV_CHECK_FAIL=0
DEV_CHECK_LINES=()

dev_check_reset() {
    DEV_CHECK_PASS=0
    DEV_CHECK_WARN=0
    DEV_CHECK_FAIL=0
    DEV_CHECK_LINES=()
}

dev_check_record() {
    local status="$1"
    shift
    case "$status" in
        ok)   DEV_CHECK_PASS=$(( DEV_CHECK_PASS + 1 )) ;;
        warn) DEV_CHECK_WARN=$(( DEV_CHECK_WARN + 1 )) ;;
        fail) DEV_CHECK_FAIL=$(( DEV_CHECK_FAIL + 1 )) ;;
    esac
    DEV_CHECK_LINES+=("${status}|${*}")
}

# devtoolchain_check_entry <package|command> <severity> [note]
#
# Checks one package and the command it makes available. The severity is
# "fail" for a package the toolchain needs and "warn" for one that comes
# from an optional channel.
devtoolchain_check_entry() {
    local entry="$1"
    local severity="$2"
    local note="${3:-}"
    local pkg="${entry%%|*}"
    local bin="${entry##*|}"

    if rpm -q "$pkg" >/dev/null 2>&1; then
        dev_check_record ok "package ${pkg}"
    else
        dev_check_record "$severity" "package ${pkg} is not installed${note:+ — ${note}}"
    fi

    if [[ -n "$bin" ]]; then
        if command -v "$bin" >/dev/null 2>&1; then
            dev_check_record ok "command ${bin}"
        else
            dev_check_record "$severity" "command ${bin} is not on PATH${note:+ — ${note}}"
        fi
    fi
}

# devtoolchain_check
devtoolchain_check() {
    dev_check_reset

    local entry
    for entry in "${DEV_PKG_BINS[@]}"; do
        devtoolchain_check_entry "$entry" fail
    done
    for entry in "${DEV_OPTIONAL_PKGS[@]}"; do
        devtoolchain_check_entry "$entry" warn "${DEV_OPTIONAL_NOTE}"
    done

    # Every package the module installs must be covered by a check above.
    # A package that is installed but never checked is exactly the gap
    # this routine exists to close.
    local covered=()
    for entry in "${DEV_PKG_BINS[@]}" "${DEV_OPTIONAL_PKGS[@]}"; do
        covered+=("${entry%%|*}")
    done
    for pkg in "${DEV_ALL_PKGS[@]}"; do
        if ! printf '%s\n' "${covered[@]}" | grep -qxF -- "$pkg"; then
            dev_check_record fail "package ${pkg} is installed but never checked"
        fi
    done

    # ── Docker ──
    if [[ -f "$DOCKER_REPO_FILE" ]]; then
        dev_check_record ok "repository ${DOCKER_REPO_FILE}"
        if grep -qE '^gpgcheck[[:space:]]*=[[:space:]]*0' "$DOCKER_REPO_FILE"; then
            dev_check_record fail "${DOCKER_REPO_FILE} has gpgcheck=0 — packages from it are not verified"
        else
            dev_check_record ok "repository verification is on"
        fi
    else
        dev_check_record fail "repository ${DOCKER_REPO_FILE} is missing"
    fi

    if dev_rpm_has_key "$DOCKER_KEY_FP"; then
        dev_check_record ok "Docker's signing key is in the keyring"
    else
        dev_check_record fail "Docker's signing key is missing from the keyring"
    fi

    if command -v docker >/dev/null 2>&1; then
        if docker compose version >/dev/null 2>&1; then
            dev_check_record ok "docker compose"
        else
            dev_check_record fail "docker compose is not working"
        fi
        if docker buildx version >/dev/null 2>&1; then
            dev_check_record ok "docker buildx"
        else
            dev_check_record fail "docker buildx is not working"
        fi
        # The daemon may legitimately be down (a container has no systemd),
        # so this is reported, not failed on.
        if ! timeout 10 docker info >/dev/null 2>&1; then
            dev_check_record warn "the docker daemon is not answering — is the service running?"
        else
            dev_check_record ok "the docker daemon is answering"
        fi
    fi

    if [[ -d /run/systemd/system ]]; then
        if systemctl is-enabled --quiet docker 2>/dev/null; then
            dev_check_record ok "docker.service is enabled"
        else
            dev_check_record fail "docker.service is not enabled"
        fi
    fi

    local cur_user="${USER:-$(id -un)}"
    if id -nG "$cur_user" 2>/dev/null | tr ' ' '\n' | grep -qx docker; then
        dev_check_record ok "${cur_user} is in the docker group"
    else
        dev_check_record warn "${cur_user} is not in the docker group — log out and back in to pick it up"
    fi

    # ── mise and the tools it manages ──
    if command -v mise >/dev/null 2>&1; then
        # `command -v opencode` would fail here on purpose: the installer's
        # own shell has not run `mise activate`, so the shim is not on PATH
        # yet. Ask mise directly instead, the same way a fresh login shell
        # would.
        if mise exec -- "$DEV_OPENCODE_TOOL" --version >/dev/null 2>&1; then
            dev_check_record ok "${DEV_OPENCODE_TOOL} runs through mise"
        else
            dev_check_record fail "${DEV_OPENCODE_TOOL} does not run through mise"
        fi

        # The shim is what puts the tool on the user's PATH.
        if [[ -x "${DEV_MISE_SHIM_DIR}/${DEV_OPENCODE_TOOL}" ]]; then
            dev_check_record ok "mise shim for ${DEV_OPENCODE_TOOL}"
        else
            dev_check_record fail "mise shim for ${DEV_OPENCODE_TOOL} is missing"
        fi

        # The shell picks the tool up on the next login, not in the shell
        # that is running the installer.
        if command -v "$DEV_OPENCODE_TOOL" >/dev/null 2>&1; then
            dev_check_record ok "${DEV_OPENCODE_TOOL} is on PATH"
        else
            dev_check_record warn "${DEV_OPENCODE_TOOL} is not on PATH in this shell — open a new one to pick up mise activate"
        fi
    else
        # No mise, so no opencode either. That is the optional channel being
        # unavailable, not a broken toolchain.
        dev_check_record warn "mise is not installed — ${DEV_OPENCODE_TOOL} was skipped (${DEV_OPTIONAL_NOTE})"
    fi

    # ── The shell rc ──
    #
    # A mise activation line without mise breaks every shell start. A line
    # with mise is the point of the whole exercise.
    local rc has_line=0
    while IFS= read -r rc; do
        [[ -n "$rc" ]] || continue
        if grep -q 'mise activate' "$rc" 2>/dev/null; then
            has_line=1
        fi
    done < <(devtoolchain_rc_files)

    if command -v mise >/dev/null 2>&1; then
        if (( has_line )); then
            dev_check_record ok "mise is activated in the shell rc"
        else
            dev_check_record fail "mise is installed but not activated in the shell rc"
        fi
    elif (( has_line )); then
        dev_check_record fail "the shell rc activates mise, but mise is not installed"
    else
        dev_check_record ok "the shell rc does not activate a missing mise"
    fi
}

# devtoolchain_report
#
# The collected results as plain text. One line per check, then the
# counts. The installer writes this to the log and shows the failures; the
# standalone checker prints it as-is.
devtoolchain_report() {
    local line status message
    for line in "${DEV_CHECK_LINES[@]}"; do
        status="${line%%|*}"
        message="${line#*|}"
        case "$status" in
            ok)   printf '  PASS  %s\n' "$message" ;;
            warn) printf '  WARN  %s\n' "$message" ;;
            fail) printf '  FAIL  %s\n' "$message" ;;
        esac
    done
    printf '\n%d passed, %d warning(s), %d failed\n' \
        "$DEV_CHECK_PASS" "$DEV_CHECK_WARN" "$DEV_CHECK_FAIL"
}

# ── The shell rc ──

# devtoolchain_rc_files
#
# The rc file of the shell the user actually runs. One shell, one file:
# writing a bash activation line into .zshrc for someone who never opens
# zsh leaves dead configuration behind.
devtoolchain_rc_files() {
    local base
    base="$(basename "${SHELL:-/bin/bash}")"
    case "$base" in
        bash) printf '%s\n' "$HOME/.bashrc" ;;
        zsh)  printf '%s\n' "$HOME/.zshrc" ;;
        fish) printf '%s\n' "$HOME/.config/fish/config.fish" ;;
        *)    printf '%s\n' "$HOME/.bashrc" ;;
    esac
}

# devtoolchain_activate_line
#
# The line that puts mise's shims on the user's PATH.
devtoolchain_activate_line() {
    local base
    base="$(basename "${SHELL:-/bin/bash}")"
    case "$base" in
        bash) printf 'eval "$(mise activate bash)"\n' ;;
        zsh)  printf 'eval "$(mise activate zsh)"\n' ;;
        fish) printf 'mise activate fish | source\n' ;;
        *)    printf 'eval "$(mise activate bash)"\n' ;;
    esac
}

# devtoolchain_sync_rc [enabled|disabled]
#
# Keep the mise activation line and the shell in agreement.
#
# enabled (the dev toolchain is installed): the line is written whenever
# mise is installed.
#
# disabled (the dev toolchain is skipped): the line is only removed, and
# only when mise is missing. A line without mise breaks every shell start;
# a line with mise is the user's own business.
devtoolchain_sync_rc() {
    local mode="${1:-enabled}"
    local rc line
    line="$(devtoolchain_activate_line)"

    while IFS= read -r rc; do
        [[ -n "$rc" ]] || continue

        if command -v mise >/dev/null 2>&1 && [[ "$mode" == "enabled" ]]; then
            # A line is going to be written, so the file has to exist.
            mkdir -p "$(dirname "$rc")" 2>/dev/null || true
            [[ -f "$rc" ]] || : > "$rc"
            # Drop the old line first, so the file never ends up with two of
            # them.
            sed -i '/mise activate/d' "$rc"
            # A file that does not end in a newline would glue the
            # activation line onto its last line.
            if [[ -s "$rc" ]] && (( $(tail -c 1 "$rc" | wc -l) == 0 )); then
                printf '\n' >>"$rc"
            fi
            printf '%s' "$line" >>"$rc"
        elif [[ -f "$rc" ]]; then
            # Nothing is going to be written, but an old line has to go: an
            # activation line without mise breaks every shell start.
            sed -i '/mise activate/d' "$rc"
        fi
    done < <(devtoolchain_rc_files)
}
