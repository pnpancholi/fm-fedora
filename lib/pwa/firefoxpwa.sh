#!/usr/bin/env bash

# firefoxpwa.sh — pinned install of the PWAsForFirefox tool.
#
# firefoxpwa is Mozilla's official mechanism for running a site as a
# standalone app on Linux. It ships a private, patched Firefox runtime whose
# windows have no tab strip and no address bar — the same native feel that
# Chromium's --app= gives — and it keeps every web app in one shared
# profile, so a single sign-in covers all of them.
#
# The tool is not packaged in Fedora (nothing in Fedora, RPM Fusion, Terra or
# any COPR), so it is installed from the upstream GitHub release: pinned by
# version, verified by SHA-256 before dnf ever sees the file, and then handed
# to dnf like any other package.
#
# The RPM (not just the binary) is required: it also ships
# /usr/share/firefoxpwa/, the UserChrome data that gets copied into the web
# app profiles when they are created.
#
# This file is a library. It expects lib/helpers.sh to be sourced first
# (for info/warn/ui_exec).

# ── Hardcoded values (edit here, not inline) ──

FIREFOXPWA_VERSION="2.20.1"
FIREFOXPWA_TAG="v${FIREFOXPWA_VERSION}"
FIREFOXPWA_REPO="filips123/PWAsForFirefox"
FIREFOXPWA_BASE_URL="https://github.com/${FIREFOXPWA_REPO}/releases/download/${FIREFOXPWA_TAG}"
FIREFOXPWA_PKG="firefoxpwa"
FIREFOXPWA_BIN="firefoxpwa"

# SHA-256 of the upstream RPM, per architecture. An architecture that is not
# listed here is refused rather than installed unverified. Bumping the version
# means bumping this map in the same commit.
FIREFOXPWA_SHA256_x86_64="48a81225c87e3052dd817c3207e3b65fe126057e324eedeca02abad6d9ab30c5"
FIREFOXPWA_SHA256_aarch64=""

# ── Helpers ──

# The architecture we have a pinned RPM for. Empty when there is none.
firefoxpwa_arch() {
    case "$(uname -m)" in
        x86_64)  echo "x86_64" ;;
        aarch64) echo "aarch64" ;;
        *)       echo "" ;;
    esac
}

firefoxpwa_rpm_name() {
    echo "${FIREFOXPWA_PKG}-${FIREFOXPWA_VERSION}-1.${1}.rpm"
}

# The version dnf has installed, or nothing when the package is absent.
firefoxpwa_installed_version() {
    rpm -q --qf '%{VERSION}' "$FIREFOXPWA_PKG" 2>/dev/null || true
}

# The pinned SHA-256 for an architecture, or nothing when it is not pinned.
firefoxpwa_expected_sha256() {
    case "$1" in
        x86_64)  echo "$FIREFOXPWA_SHA256_x86_64" ;;
        aarch64) echo "$FIREFOXPWA_SHA256_aarch64" ;;
        *)       echo "" ;;
    esac
}

# ── Install ──

# firefoxpwa_install
#
# Downloads the pinned RPM, verifies its SHA-256 and installs it with dnf.
# Returns non-zero on any failure; the caller decides what that means.
# Never aborts the run on its own — a missing web-app host is a recorded
# failure, not a broken install.
firefoxpwa_install() {
    local arch rpm_name url expected tmp_dir actual

    arch="$(firefoxpwa_arch)"
    if [[ -z "$arch" ]]; then
        warn "No firefoxpwa RPM for this architecture: $(uname -m)"
        return 1
    fi

    expected="$(firefoxpwa_expected_sha256 "$arch")"
    if [[ -z "$expected" ]]; then
        warn "No pinned SHA-256 for firefoxpwa on $arch — refusing to install unverified"
        return 1
    fi

    # Already at the pinned version: nothing to download.
    if [[ "$(firefoxpwa_installed_version)" == "$FIREFOXPWA_VERSION" ]]; then
        info "firefoxpwa ${FIREFOXPWA_VERSION} already installed"
        return 0
    fi

    rpm_name="$(firefoxpwa_rpm_name "$arch")"
    url="${FIREFOXPWA_BASE_URL}/${rpm_name}"

    tmp_dir="$(mktemp -d)"
    if ! ui_exec curl -fsSL --max-time 300 -o "$tmp_dir/$rpm_name" "$url"; then
        warn "Could not download $url"
        rm -rf "$tmp_dir"
        return 1
    fi

    actual="$(sha256sum "$tmp_dir/$rpm_name" | awk '{print $1}')"
    if [[ "$actual" != "$expected" ]]; then
        warn "SHA-256 mismatch for ${rpm_name}"
        warn "  expected: ${expected}"
        warn "  actual:   ${actual}"
        rm -rf "$tmp_dir"
        return 1
    fi

    if ! ui_exec sudo dnf install -y "$tmp_dir/$rpm_name"; then
        warn "dnf could not install ${rpm_name}"
        rm -rf "$tmp_dir"
        return 1
    fi

    rm -rf "$tmp_dir"

    if ! command -v "$FIREFOXPWA_BIN" >/dev/null 2>&1; then
        warn "firefoxpwa binary not found after install"
        return 1
    fi

    info "Installed firefoxpwa ${FIREFOXPWA_VERSION}"
    return 0
}

# ── Runtime ──

# firefoxpwa_runtime_install
#
# The web app windows come from a private, patched Firefox that firefoxpwa
# downloads from Mozilla and patches in place. Without it the apps install but
# cannot launch. The runtime lives entirely under the user's data directory,
# so no sudo is involved.
#
# "already installed" counts as success: the runtime is installed once and
# reused by every web app, including on later `fm upgrade` runs.
firefoxpwa_runtime_install() {
    local output rc=0

    if ! command -v "$FIREFOXPWA_BIN" >/dev/null 2>&1; then
        warn "firefoxpwa not found — cannot install the runtime"
        return 1
    fi

    # The runtime is a full Firefox download that gets patched in place, so
    # this takes a while. Its output goes to the install log.
    output="$("$FIREFOXPWA_BIN" runtime install 2>&1)" || rc=$?
    if [[ -n "$output" ]]; then
        printf '%s\n' "$output" >> "${FM_UI_LOG:-$PWD/install.log}" 2>/dev/null || true
    fi

    if (( rc == 0 )) || [[ "$output" == *"already installed"* ]]; then
        info "firefoxpwa runtime ready"
        return 0
    fi

    warn "firefoxpwa runtime install failed:"
    warn "  ${output}"
    return 1
}

# ── The tool's own store ──
#
# firefoxpwa keeps its record of the profiles and the web apps in a JSON file
# in its data directory — the same place it writes the launcher entries and
# the icons. That is a documented location (the `directories` crate resolves
# it), not a guess at a private one, so it is safe to read.

# firefoxpwa_store_path — the tool's store.
firefoxpwa_store_path() {
    printf '%s\n' "${XDG_DATA_HOME:-$HOME/.local/share}/firefoxpwa/config.json"
}

# firefoxpwa_store_summary — "profile_count<TAB>site_id…" for the shared
# profile, one line.
#
# The profile count is -1 when the store is missing or unreadable, so that a
# broken store is not mistaken for a store with no profiles.
firefoxpwa_store_summary() {
    local store
    store="$(firefoxpwa_store_path)"

    "$PWA_PYTHON" -c '
import json, sys

try:
    with open(sys.argv[1]) as handle:
        store = json.load(handle)
except Exception:
    print(-1)
    sys.exit(0)

profiles = store.get("profiles") or {}
print(len(profiles), end="\t")

# The shared profile is the only one there should be. If there is more than
# one, the apps are split and there is no single list of their ids.
if len(profiles) == 1:
    for profile in profiles.values():
        for site in profile.get("sites") or []:
            print(site)
' "$store" 2>/dev/null
}
