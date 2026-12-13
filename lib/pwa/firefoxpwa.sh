#!/usr/bin/env bash

# firefoxpwa.sh — pinned install of the PWAsForFirefox tool.
#
# firefoxpwa is Mozilla's official mechanism for running a site as a
# standalone app on Linux. It ships a private, patched Firefox runtime whose
# windows have no tab strip and no address bar — the same native feel that
# Chromium's --app= gives — and it keeps every web app in one profile, so a
# single sign-in covers all of them.
#
# The apps this project creates all live in a dedicated profile
# (FIREFOXPWA_PROFILE_NAME) rather than the tool's default one. The reason is
# the address-bar preference below: it is profile-wide, so scoping "never show
# the address bar" to the script-managed apps means putting them in their own
# profile. The regular Firefox and any PWA installed by hand or by the
# PWAsForFirefox extension keep the default profile and its default behaviour.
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

# The dedicated profile every script-managed web app is installed into. One
# shared profile, so a single sign-in still covers every app (ADR-009).
FIREFOXPWA_PROFILE_NAME="fm-webapps"
FIREFOXPWA_PROFILE_DESC="fm-fedora web apps"

# The tool's default profile. Every app used to land here, and an index entry
# with no profile_id is one of those older ones — the marker the migration
# keys off.
FIREFOXPWA_DEFAULT_PROFILE_ID="00000000000000000000000000"

# The managed block in the profile's user.js that hides the address bar.
#
# firefoxpwa.displayUrlBar is an integer: 0 = show when out of scope (the
# tool's default), 1 = never show, 2 = always show. The public docs say "2 =
# never"; the docs are stale and the tool's own UserChrome (browser.sys.mjs /
# chrome.sys.mjs) is authoritative: 1 is the value we want. The pref is read
# only by the tool's UserChrome, which is loaded into firefoxpwa profiles
# only, so a regular Firefox profile can never be affected.
FIREFOXPWA_URL_BAR_PREF="firefoxpwa.displayUrlBar"
FIREFOXPWA_URL_BAR_HIDDEN="1"
FIREFOXPWA_URL_BAR_MARKER="// fm-fedora: web-app address bar (managed block — do not edit)"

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
#
# The download is retried. It is a whole Firefox tarball from Mozilla over a
# link that can be slow or briefly down, and one timed-out request must not
# decide the outcome — the tool gives up on its own after ~30s. Each attempt
# is a fresh request, so a retry costs a timeout and nothing else.
#
# A runtime that never lands is a warning, not a failure: the web apps can be
# created and the runtime installed later with
# `firefoxpwa runtime install`. The caller decides how to report it.
firefoxpwa_runtime_install() {
    local output rc=0 attempt
    local -a attempts=(1 2 3)

    if ! command -v "$FIREFOXPWA_BIN" >/dev/null 2>&1; then
        warn "firefoxpwa not found — cannot install the runtime"
        return 1
    fi

    for attempt in "${attempts[@]}"; do
        # rc is reset every attempt: it is the status of *this* attempt, and a
        # success after a failure must not be read as a failure.
        rc=0
        output="$("$FIREFOXPWA_BIN" runtime install 2>&1)" || rc=$?
        if [[ -n "$output" ]]; then
            printf '\n=== runtime install attempt %s ===\n%s\n' \
                "$attempt" "$output" >> "${FM_UI_LOG:-$PWD/install.log}" 2>/dev/null || true
        fi

        if (( rc == 0 )) || [[ "$output" == *"already installed"* ]]; then
            info "firefoxpwa runtime ready"
            return 0
        fi

        # Only a network failure is worth retrying. Anything else — a missing
        # profile, a broken install, a rejected request — will fail the same
        # way three times, and three slow failures help nobody.
        if [[ "$output" != *"timed out"* && "$output" != *"error sending request"* \
              && "$output" != *"connection"* && "$output" != *"Failed to download"* ]]; then
            break
        fi

        if (( attempt < ${#attempts[@]} )); then
            warn "firefoxpwa runtime download failed — retrying (${attempt}/${#attempts[@]})"
            sleep 5
        fi
    done

    warn "firefoxpwa runtime install failed:"
    warn "  ${output}"
    warn "  The web apps are installed; run 'firefoxpwa runtime install' to finish the runtime."
    return 1
}

# ── Profiles ──
#
# Every script-managed web app is installed into one dedicated profile,
# FIREFOXPWA_PROFILE_NAME, rather than the tool's default profile. The
# address-bar preference is profile-wide, so a profile of our own is what
# scopes "never show the address bar" to the apps we create and leaves the
# regular Firefox and hand-installed PWAs alone (ADR-009).
#
# firefoxpwa profile list is block-formatted; the number of = is a fill, so
# the name is whatever sits between them:
#
#   ========================= fm-webapps =========================
#   Description: fm-fedora web apps
#   ID: 01J...
#
# so the id of a profile is the ID: line under its ===== name ===== header.

# firefoxpwa_profile_id — the id of the profile called FIREFOXPWA_PROFILE_NAME.
# Prints nothing and returns non-zero when the profile does not exist.
firefoxpwa_profile_id() {
    local id

    if ! command -v "$FIREFOXPWA_BIN" >/dev/null 2>&1; then
        return 1
    fi

    id="$("$FIREFOXPWA_BIN" profile list 2>/dev/null | awk -v want="$FIREFOXPWA_PROFILE_NAME" '
        /^=+ .+ =+$/ {
            name = $0
            sub(/^=+[[:space:]]+/, "", name)
            sub(/[[:space:]]+=+$/, "", name)
            next
        }
        /^ID: / {
            if (name == want) {
                print substr($0, 5)
                exit
            }
        }
    ' || true)"

    [[ -n "$id" ]] || return 1
    printf '%s\n' "$id"
}

# firefoxpwa_profile_dir <id> — the profile's directory under the tool's data
# home. Prints the path only; it does not create it (see ensure below), so it
# is safe to use on a profile that may not be there.
firefoxpwa_profile_dir() {
    printf '%s\n' "${XDG_DATA_HOME:-$HOME/.local/share}/firefoxpwa/profiles/$1"
}

# firefoxpwa_profile_dir_ensure <id> — the profile's directory, created if it
# is not there yet.
#
# `profile create` does not create the directory — the tool only makes it when
# the profile is patched, which happens at the first web-app launch, or when a
# `--template` is copied in. Creating it here means the user.js that hides the
# address bar is already in place when the tool first patches the profile.
firefoxpwa_profile_dir_ensure() {
    local dir
    dir="$(firefoxpwa_profile_dir "$1")"
    mkdir -p "$dir"
    printf '%s\n' "$dir"
}

# firefoxpwa_profile_ensure — the id of FIREFOXPWA_PROFILE_NAME, created if it
# does not exist yet.
#
# An optional template directory may be passed as the first argument; when it
# is given, `profile create` copies its contents into the new profile, which
# is how an existing install carries its cookies and logins across during the
# migration. The template is only used when the profile is actually created.
#
# Prints only the id, so the caller can capture it; it logs nothing itself.
# Returns non-zero when the profile cannot be found or created.
firefoxpwa_profile_ensure() {
    local template="${1:-}"
    local id output rc=0

    id="$(firefoxpwa_profile_id || true)"
    if [[ -n "$id" ]]; then
        printf '%s\n' "$id"
        return 0
    fi

    if [[ -n "$template" ]]; then
        output="$("$FIREFOXPWA_BIN" profile create \
            --name "$FIREFOXPWA_PROFILE_NAME" \
            --description "$FIREFOXPWA_PROFILE_DESC" \
            --template "$template" 2>&1)" || rc=$?
    else
        output="$("$FIREFOXPWA_BIN" profile create \
            --name "$FIREFOXPWA_PROFILE_NAME" \
            --description "$FIREFOXPWA_PROFILE_DESC" 2>&1)" || rc=$?
    fi

    if (( rc != 0 )); then
        warn "Could not create the firefoxpwa profile: $FIREFOXPWA_PROFILE_NAME"
        [[ -n "$output" ]] && warn "  $output"
        return 1
    fi

    # `profile create` prints the new id, but its exact shape is the tool's
    # business. Read the id back from `profile list` first, and only fall back
    # to scraping the create output when the profile is not listed yet.
    id="$(firefoxpwa_profile_id || true)"
    if [[ -z "$id" ]]; then
        id="$(printf '%s\n' "$output" | grep -oE '[0-9A-HJKMNP-TV-Z]{26}' | head -n1 || true)"
    fi
    if [[ -z "$id" ]]; then
        warn "Created the firefoxpwa profile but could not determine its id"
        return 1
    fi

    # The template copy (when there is one) has already made the directory;
    # without a template, make it now so the pref has somewhere to live.
    firefoxpwa_profile_dir_ensure "$id" >/dev/null

    # Logged through the caller, not here: stdout carries the return value.
    printf '%s\n' "$id"
}

# firefoxpwa_url_bar_hide <id> — hide the address bar in the profile <id>.
#
# Writes (or updates) a marked block in the profile's user.js. The pref lives
# in the *default* branch of firefoxpwa's own code (xPref.set with the default
# flag), so a user.js value wins. Only the managed block is rewritten; any
# other user.js content is left alone, so a re-run is idempotent.
firefoxpwa_url_bar_hide() {
    local id="$1" dir user_js kept wanted

    [[ -n "$id" ]] || return 1
    dir="$(firefoxpwa_profile_dir_ensure "$id")" || return 1
    user_js="$dir/user.js"

    # Drop any previous copy of the managed block — the marker line together
    # with the single user_pref line under it — and keep the rest verbatim, so
    # a user.js the user has edited is not disturbed.
    kept=""
    if [[ -f "$user_js" ]]; then
        kept="$(awk -v marker="$FIREFOXPWA_URL_BAR_MARKER" '
            $0 == marker { skip = 1; next }
            skip == 1 { skip = 0; next }
            { print }
        ' "$user_js" 2>/dev/null || true)"
    fi

    wanted="$(printf '%s\nuser_pref("%s", %s);\n' \
        "$FIREFOXPWA_URL_BAR_MARKER" "$FIREFOXPWA_URL_BAR_PREF" "$FIREFOXPWA_URL_BAR_HIDDEN")"
    if [[ -n "$kept" ]]; then
        wanted="${kept}"$'\n'"${wanted}"
    fi

    # Nothing to do when the file is already exactly what we would write, so a
    # re-run does not touch the mtime. Command substitution drops the trailing
    # newline it reads, so compare against the same form.
    if [[ -f "$user_js" && "$(cat "$user_js")" == "$wanted" ]]; then
        return 0
    fi

    printf '%s\n' "$wanted" > "$user_js"
    return 0
}

# firefoxpwa_url_bar_hidden <id> — true when the managed block is present with
# the hidden value. Used by the verification pass.
firefoxpwa_url_bar_hidden() {
    local id="$1" user_js

    [[ -n "$id" ]] || return 1
    user_js="$(firefoxpwa_profile_dir "$id")/user.js"
    [[ -f "$user_js" ]] || return 1

    grep -qF "user_pref(\"${FIREFOXPWA_URL_BAR_PREF}\", ${FIREFOXPWA_URL_BAR_HIDDEN});" "$user_js" 2>/dev/null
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

# firefoxpwa_store_sites <profile_id> — every web app id the tool records in
# that profile, one per line.
#
# Returns non-zero (printing nothing) when the store is missing or unreadable,
# so a broken store is not mistaken for a profile with no apps. An empty
# profile prints nothing and returns 0 — the caller can tell that apart from a
# store it could not read.
firefoxpwa_store_sites() {
    local store
    store="$(firefoxpwa_store_path)"

    "$PWA_PYTHON" -c '
import json, sys

profile_id = sys.argv[1]
try:
    with open(sys.argv[2]) as handle:
        store = json.load(handle)
except Exception:
    sys.exit(1)

profiles = store.get("profiles") or {}
profile = profiles.get(profile_id) or {}
for site in profile.get("sites") or []:
    print(site)
' "$1" "$store" 2>/dev/null
}
