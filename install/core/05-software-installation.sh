#!/usr/bin/env bash
set -euo pipefail

# User software layer: acts on the answers collected by ui_collect_answers
# (dock / password manager / dev intent / web apps), plus the General Software
# categories.
# Answers are saved to ~/.config/fm-fedora/install.conf and sourced before
# every module, so they are always set by the time we get here.
#
# PKG: google-chrome-stable (Google RPM repo), opera-stable (Opera RPM repo),
#      firefoxpwa (upstream GitHub release RPM, pinned + SHA-256 verified),
#      obsidian (COPR: kmf/Obsidian), blip (official tarball installer — no RPM)
# REPO: Fedora default + vendor repos written by this module (left enabled),
#       plus the kmf/Obsidian COPR (left enabled — see ADR-007)
source "$FM_FEDORA_PATH/lib/helpers.sh"

# firefoxpwa: pinned install of the PWAsForFirefox tool that hosts the web
# apps, plus the private Firefox runtime its windows run on. The web-app
# logic itself — manifest, icons, index — lives in lib/pwa/ with it.
source "$FM_FEDORA_PATH/lib/pwa/webapp.sh"

STEP_LABEL="Installing user software"

# ── Hardcoded values (edit here, not inline) ──

# Chrome: Google's own RPM repo. Not in Fedora or RPM Fusion.
# Key: Google, Inc. (Linux Package Signing Authority)
#       EB4C 1BFD 4F04 2F6D DDCC EC91 7721 F63B D38B 4796
CHROME_REPO_ID="google-chrome"
CHROME_REPO_FILE="/etc/yum.repos.d/google-chrome.repo"
CHROME_BASEURL="https://dl.google.com/linux/chrome/rpm/stable/x86_64"
CHROME_GPGKEY="https://dl.google.com/linux/linux_signing_key.pub"
CHROME_KEY_FP="EB4C1BFD4F042F6DDDCCEC917721F63BD38B4796"
CHROME_PKG="google-chrome-stable"
CHROME_BIN="google-chrome"

# Opera: Opera's own RPM repo. Not in Fedora or RPM Fusion.
# Key: Opera Software Archive Automatic Signing Key 2025
#       6C86 BE21 4648 3766 80CA 957B 11EE 8C00 B693 A745
#       expires 2027-05-19 — re-pin here if Opera rotates it again.
OPERA_REPO_ID="opera"
OPERA_REPO_FILE="/etc/yum.repos.d/opera.repo"
OPERA_BASEURL="https://rpm.opera.com/rpm"
OPERA_GPGKEY="https://rpm.opera.com/rpmrepo.key"
OPERA_KEY_FP="6C86BE214648376680CA957B11EE8C00B693A745"
OPERA_PKG="opera-stable"
OPERA_BIN="opera"

# Obsidian: no official Fedora RPM exists. Terra shipped one for a few hours
# on 2026-08-09 and removed it the same day across every branch over
# redistribution terms, so the only RPM route left is the kmf COPR, which
# repackages the official GitHub tarball on Fedora's own build infrastructure
# (ADR-007). It ships the .desktop file itself, including the
# x-scheme-handler/obsidian registration, so there is nothing for us to write.
# Since 1.13.6-2 the basename matches the Wayland app_id
# (md.obsidian.Obsidian.desktop); older builds shipped obsidian.desktop.
OBSIDIAN_COPR="kmf/Obsidian"
OBSIDIAN_PKG="obsidian"
OBSIDIAN_BIN="obsidian"
OBSIDIAN_DESKTOP="/usr/share/applications/md.obsidian.Obsidian.desktop"
OBSIDIAN_DESKTOP_LEGACY="/usr/share/applications/obsidian.desktop"

# Blip: no Fedora RPM exists and no COPR builds one, so the only route the
# vendor supports on Fedora is its own installer script — the "Other" tab on
# blip.net/download/linux (ADR-008). The script runs as the normal user
# (it refuses root, so no sudo here), unpacks to ~/.local/opt/blip, symlinks
# ~/.local/bin/blip and writes the .desktop itself. It is idempotent: a re-run
# upgrades to the latest release and refuses to touch anything it does not own,
# so `fm upgrade` keeps Blip current without a repo of ours.
BLIP_INSTALL_URL="https://static.blip.net/linux/install.sh"
BLIP_VERSION_URL="https://static.blip.net/linux/latest.json"
BLIP_APP_DIR="$HOME/.local/opt/blip"
BLIP_BIN_LINK="$HOME/.local/bin/blip"
BLIP_DESKTOP="$HOME/.local/share/applications/net.blip.Blip.desktop"
# The version we last installed, written by us after a successful run so a
# re-run can compare without hitting the network. The vendor's own marker only
# says *that* it installed, not *which* version.
BLIP_VERSION_FILE="$BLIP_APP_DIR/.fm-blip-version"

# Web apps. The implementation lives in lib/pwa/ — the manifest, the icons,
# the index and the pinned tool, all in one place. This module only decides
# which apps to create and calls pwa_create.
#
# The host is Firefox, through PWAsForFirefox (firefoxpwa): it runs each site
# in its own window with no tab strip and no address bar, the same native
# feel Chromium's --app= gives. Firefox has no --app= of its own, and
# PWAsForFirefox is the mechanism Mozilla ships for exactly this (ADR-009).
# The everyday default browser stays Opera; the web apps are a separate
# thing.
#
# ONE SHARED PROFILE. The web apps do not get a profile each — they all land
# in a single dedicated profile (fm-webapps), so signing in to one signs in to
# all of them. That is the whole point of the setup. The profile is separate
# from PWAsForFirefox's default one because the address-bar preference is
# profile-wide: keeping it in its own profile is what hides the address bar in
# these apps and only these apps (ADR-009).
#
# A site that publishes a web app manifest is installed from it; one that
# does not is installed from a manifest built for it, with the site's own
# icon found on the page. Both end up as their own window.
#
# The apps created here are the ones selected by the installer's management
# and communication survey questions in lib/installer-ui.sh.

# name|url — created only for the entries selected by the installer's
# management and communication questions (FM_ANSWER_MGMT_APPS /
# FM_ANSWER_COMM_APPS). Add a line here to offer another app.
# No manifest URLs: the helper finds the manifest itself.
PWA_APPS=(
    "Notion|https://www.notion.so"
    "Linear|https://linear.app"
    "Discord|https://discord.com"
    "Slack|https://slack.com"
    "Pumble|https://pumble.com"
    "Twist|https://twist.com"
)

# ── Bookkeeping ──
# Parallel arrays: one entry per browser we actually tried to install.
# FM_FAILED_SOFTWARE holds just the names, for the end-of-run summary.
FM_SOFTWARE_PKGS=()
FM_SOFTWARE_KEYS=()
FM_SOFTWARE_BINS=()
FM_FAILED_SOFTWARE=()

# The firefoxpwa runtime did not download. Tracked apart from
# FM_FAILED_SOFTWARE: the web apps are installed and usable once the runtime
# is in place, and the runtime is a download that can fail on a flaky link.
# It is a warning, not a failed app.
FM_FIREFOXPWA_RUNTIME_FAILED=0

fm_record_failure() {
    FM_FAILED_SOFTWARE+=("$1")
    warn "Unable to install software: \"$1\""
}

# rpm_has_key <fingerprint>
#
# True when the vendor key is in rpm's keyring. rpm 6 (Fedora 45+) records the
# full fingerprint in the gpg-pubkey VERSION field; rpm 4 recorded only the
# last 8 hex digits. Match either form exactly — a substring grep would accept
# any fingerprint that merely happens to contain those digits.
rpm_has_key() {
    local fp versions
    fp="$(printf '%s' "$1" | tr 'A-F' 'a-f')"
    versions="$(rpm -q gpg-pubkey --qf '%{VERSION}\n' 2>/dev/null || true)"
    grep -qxF -- "$fp" <<<"$versions" \
        || grep -qxF -- "${fp: -8}" <<<"$versions"
}

# ── Vendor repo helper ──
#
# add_vendor_repo <name> <repo_file> <repo_id> <baseurl> <gpgkey_url>
#                 <key_fp> <pkg> <bin>
#
# Clean-source rules, applied to every vendor repo in this module:
#   * gpgcheck=1 always, with an explicit gpgkey= URL — never --nogpgcheck.
#   * An existing repo file with an explicit gpgcheck=0 is refused, not
#     patched: same gate module 02 puts on Terra. We do not silently trust a
#     repo someone else turned verification off on.
#   * No repo_gpgcheck. Neither Google nor Opera signs repodata, so enabling
#     it would fail every makecache — a key failure with no key at fault.
#   * The repo file is written only when absent, so local edits survive a
#     re-run and the step stays idempotent.
#   * Any failure records the app and returns; the run always continues.
add_vendor_repo() {
    local name="$1" repo_file="$2" repo_id="$3" baseurl="$4"
    local gpgkey_url="$5" key_fp="$6" pkg="$7" bin="$8"

    if [[ -f "$repo_file" ]] && grep -qE '^gpgcheck[[:space:]]*=[[:space:]]*0' "$repo_file"; then
        warn "$repo_file has gpgcheck=0 — refusing to install $name from it"
        fm_record_failure "$name"
        return 0
    fi

    if [[ ! -f "$repo_file" ]]; then
        if ! ui_exec sudo tee "$repo_file" <<EOF
[$repo_id]
name=$name packages
type=rpm-md
baseurl=$baseurl
enabled=1
gpgcheck=1
gpgkey=$gpgkey_url
EOF
        then
            warn "Could not write $repo_file"
            fm_record_failure "$name"
            return 0
        fi
        info "Added repository: $repo_file"
    else
        info "Repository already present: $repo_file"
    fi

    # Record before the install so a failure still lands in the verify pass.
    FM_SOFTWARE_PKGS+=("$pkg")
    FM_SOFTWARE_KEYS+=("$key_fp")
    FM_SOFTWARE_BINS+=("$bin")

    # -y lets dnf pull the key from gpgkey= without prompting; with
    # gpgcheck=1 a mismatched or unreadable key fails here, cleanly, and we
    # record it rather than aborting the install. The repo file above is always
    # written so updates keep arriving; the package install is skipped when it
    # is already present.
    if ! dnf_install_missing "$pkg"; then
        fm_record_failure "$name"
        return 0
    fi
}

# ── Web app helper ──
#
# add_webapp <name> <url>
#
# Thin wrapper over pwa_create — the single implementation in lib/pwa/ that
# finds the site's web app manifest and installs the app, so the installer
# and a hand-run of the helper cannot drift. The wrapper adds only
# install-run concerns: skip (and record) when the web-app host is absent,
# and record a failed creation instead of aborting the run.
#
# pwa_create prints the reason itself, including the tool's own output, so
# the wrapper does not repeat it.
add_webapp() {
    local name="$1" url="$2"

    if ! command -v "$FIREFOXPWA_BIN" >/dev/null 2>&1; then
        warn "firefoxpwa not installed — cannot create web app: \"$name\""
        fm_record_failure "$name"
        return 0
    fi

    if ! pwa_create "$url" "$name"; then
        warn "Web app creation failed: $name"
        fm_record_failure "$name"
    fi
}

# ── Answers ──
# ui_collect_answers runs before every module and exports these; the saved
# install.conf is sourced there, so they are always set (possibly to the
# default) by the time we get here.
FM_DOCK="${FM_ANSWER_DOCK:-no}"
FM_PASSWORD_MANAGER="${FM_ANSWER_PASSWORD_MANAGER:-Zoho Vault}"
# Set by ui_choose_multi; "Skip" when nothing was picked or the question was
# never asked (e.g. sourcing this module on its own). Comma-joined when
# several apps were selected, e.g. "Notion, Linear".
FM_WEB_APPS_MGMT="${FM_ANSWER_MGMT_APPS:-Skip}"
FM_WEB_APPS_COMM="${FM_ANSWER_COMM_APPS:-Skip}"

# ── 1. Dock ──
# TODO: implement per guidance. Skipped for now — the answer is only read
# and reported so the wiring is visible in the install log.
ui_step
info "Dock preference: $FM_DOCK (not yet applied)"

# ── 2. Password manager ──
# TODO: map FM_PASSWORD_MANAGER to a package / note. Warn-and-continue on
# any install failure; the verify step reports what is missing.
ui_step
info "Password manager preference: $FM_PASSWORD_MANAGER (not yet applied)"

# ── 3. Dev toolchain ──
# Moved to install/core/06-dev-tools.sh. The developer toolchain is a module
# of its own now, gated on the same FM_ANSWER_DEV answer.

# ==============================================================================
# General Software
#
# Categories below. Each one is a comment block naming what belongs there, so
# the module reads as a checklist rather than a pile of dnf lines.
#
#   a. Browsers
#   b. Web apps
#   c. Notes (Obsidian)
#   d. File sharing (Blip)
# ==============================================================================

# ── a. Browsers ──
# Google Chrome and Opera. Neither ships in Fedora's official repos or
# RPM Fusion, so each gets its own vendor RPM repository, left enabled so the
# browsers keep updating through a normal `dnf upgrade`.
# Firefox needs nothing: it is already on Fedora Workstation by default.
# A failure in any of them logs `Unable to install software: "<name>"`,
# is recorded, and the module moves on.
ui_step
add_vendor_repo "Google Chrome" "$CHROME_REPO_FILE" "$CHROME_REPO_ID" \
    "$CHROME_BASEURL" "$CHROME_GPGKEY" "$CHROME_KEY_FP" \
    "$CHROME_PKG" "$CHROME_BIN"

ui_step
add_vendor_repo "Opera" "$OPERA_REPO_FILE" "$OPERA_REPO_ID" \
    "$OPERA_BASEURL" "$OPERA_GPGKEY" "$OPERA_KEY_FP" \
    "$OPERA_PKG" "$OPERA_BIN"

# ── a. Default browser ──
# Straight after the Opera install, while we know it just landed. Opera is
# the default for the desktop and for the http/https handlers.
#
# The desktop file id is read from the installed package rather than
# hardcoded: the rpm ships more than one .desktop (main entry plus a
# launcher/menu duplicate), so we take the one whose filename matches the
# binary instead of the first line in the list.
ui_step
if ! rpm -q "$OPERA_PKG" >/dev/null 2>&1; then
    # Opera never installed — there is nothing to make default, and recording
    # it again here would only duplicate the failure add_vendor_repo logged.
    warn "Opera not installed — skipping default browser step"
else
    # `|| true` on both lookups: pipefail + grep finding nothing would
    # otherwise abort the whole install through an assignment.
    OPERA_DESKTOP="$(rpm -ql "$OPERA_PKG" | grep -E "/${OPERA_BIN}(-stable)?\.desktop$" | head -n1 || true)"
    if [[ -z "$OPERA_DESKTOP" ]]; then
        OPERA_DESKTOP="$(rpm -ql "$OPERA_PKG" | grep -E '\.desktop$' | head -n1 || true)"
    fi
    OPERA_DESKTOP_ID="$(basename "${OPERA_DESKTOP:-}")"

    if [[ -z "$OPERA_DESKTOP_ID" ]]; then
        warn "No .desktop file found in $OPERA_PKG — Opera not set as default"
        fm_record_failure "Opera (default browser)"
    elif ! command -v xdg-settings >/dev/null 2>&1; then
        warn "xdg-settings not available — Opera not set as default"
        fm_record_failure "Opera (default browser)"
    elif ! ui_exec xdg-settings set default-web-browser "$OPERA_DESKTOP_ID"; then
        warn "xdg-settings failed — Opera not set as default"
        fm_record_failure "Opera (default browser)"
    else
        info "Default browser: $OPERA_DESKTOP_ID"
    fi
fi

# ── b. Web apps ──
# The host: PWAsForFirefox (firefoxpwa), pinned and SHA-256 verified, from
# the upstream GitHub release — it is in no Fedora repository. The runtime it
# needs is a private, patched Firefox that firefoxpwa downloads from Mozilla
# into the user's data directory; no sudo is involved there.
#
# Both steps run on every install and every `fm upgrade`: the tool is a no-op
# when the pinned version is already there, and the runtime is reused.
ui_step
FM_FIREFOXPWA_OK=0
if firefoxpwa_install; then
    FM_FIREFOXPWA_OK=1
else
    fm_record_failure "firefoxpwa"
fi

ui_step
FM_FIREFOXPWA_RUNTIME_OK=0
if (( FM_FIREFOXPWA_OK )); then
    if firefoxpwa_runtime_install; then
        FM_FIREFOXPWA_RUNTIME_OK=1
    else
        # Not a failed software install: the tool itself is installed and the
        # web apps are created — only the runtime download did not complete.
        # It is reported as a warning and can be finished later with
        # `firefoxpwa runtime install`, so it stays out of the failure list.
        FM_FIREFOXPWA_RUNTIME_FAILED=1
    fi
else
    info "firefoxpwa not installed — skipping the runtime"
fi

# Only the apps selected in the management and communication survey questions
# are created. Each answer arrives comma-joined ("Notion, Linear") or as
# "Skip", so membership is tested against a padded copy of it rather than a
# substring match — otherwise "Notion" would also match inside an unrelated
# name. Both answers are padded into one haystack, so an app selected in both
# categories is created only once.
#
# One ui_step for the whole category: the loop is data-driven, and a step
# per app would make the total depend on how many the user picked.
ui_step
FM_WEB_APPS_ENABLED=0
for ans in "$FM_WEB_APPS_MGMT" "$FM_WEB_APPS_COMM"; do
    if [[ "$ans" != "Skip" ]]; then
        FM_WEB_APPS_ENABLED=1
        break
    fi
done
if (( FM_WEB_APPS_ENABLED == 0 )); then
    info "Web apps skipped (no apps selected)"
elif (( FM_FIREFOXPWA_OK == 0 )); then
    info "Web apps skipped (firefoxpwa not installed)"
else
    for entry in "${PWA_APPS[@]}"; do
        app_name="${entry%%|*}"
        app_url="${entry#*|}"
        case ", $FM_WEB_APPS_MGMT, $FM_WEB_APPS_COMM," in
            *", $app_name,"*)
                add_webapp "$app_name" "$app_url"
                ;;
            *)
                info "Web app not selected: $app_name"
                ;;
        esac
    done
fi

# ── c. Notes ──
# Obsidian. enable_copr_try rather than enable_copr: the COPR publishes one
# chroot per Fedora release and does not build for all of them, so a missing
# chroot degrades to a recorded failure instead of an abort — the same
# treatment Ghostty gets in module 04.
#
# The flag is what the verify pass keys off, so an unavailable COPR never
# makes the module fail on checks it never attempted.
ui_step
FM_OBSIDIAN_ATTEMPTED=0
if enable_copr_try "$OBSIDIAN_COPR"; then
    FM_OBSIDIAN_ATTEMPTED=1
    if ! dnf_install_missing "$OBSIDIAN_PKG"; then
        # Recorded before the verify pass so a failed install still lands in
        # the end-of-run summary, exactly like the browsers above.
        fm_record_failure "Obsidian"
    fi
else
    fm_record_failure "Obsidian"
fi

# ── d. File sharing ──
# Blip, from the vendor's own installer (ADR-008): no Fedora RPM, no COPR,
# and the store routes (Flatpak/Snap) were rejected in favour of the path
# blip.net/download/linux documents for "other" distros.
#
# Piping curl to bash is deliberate and mitigated upstream: HTTPS, a SHA-256
# check against latest.json before anything is extracted, and a hard refusal
# to overwrite an install or .desktop entry it does not own. The script dies
# if run as root, so it must NOT be wrapped in sudo.
#
# FM_BLIP_ATTEMPTED marks the category as run, so the verify pass reports a
# failed install instead of passing silently on a category that never ran.
ui_step
FM_BLIP_ATTEMPTED=1

# blip_latest_version — the version string from the vendor's latest.json.
# Prints nothing and returns non-zero when it cannot be read, so a broken
# network check falls through to the installer rather than skipping an upgrade.
blip_latest_version() {
    local json version
    json="$(curl -fsSL --max-time 20 "$BLIP_VERSION_URL" 2>/dev/null)" || return 1
    # The vendor publishes a plain version field; accept the common spellings
    # so a key rename does not silently disable updates.
    version="$(printf '%s\n' "$json" \
        | sed -nE 's/.*"(version|latest_version|tag)"[[:space:]]*:[[:space:]]*"[v]?([^"]+)".*/\2/p' \
        | head -n1)"
    [[ -n "$version" ]] || return 1
    printf '%s\n' "$version"
}

# Fetched once, for both the compare and the version we record after install.
# A failure here is harmless: blip_latest stays empty, the install runs, and
# the next run re-checks.
blip_latest="$(blip_latest_version || true)"

FM_BLIP_UP_TO_DATE=0
if [[ -f "$BLIP_VERSION_FILE" && -n "$blip_latest" ]]; then
    blip_installed_version="$(cat "$BLIP_VERSION_FILE" 2>/dev/null || true)"
    if [[ -n "$blip_installed_version" && "$blip_installed_version" == "$blip_latest" ]]; then
        FM_BLIP_UP_TO_DATE=1
        info "Blip already at latest version: $blip_latest"
    fi
fi

if (( FM_BLIP_UP_TO_DATE )); then
    :
else
    # bash -o pipefail: without it a failed curl leaves an empty script and bash
    # exits 0, so a dead network would read as a successful install.
    if ! ui_exec bash -o pipefail -c "curl -fsSL '$BLIP_INSTALL_URL' | bash"; then
        # Recorded before the verify pass so a failed install lands in the
        # end-of-run summary, exactly like the browsers and Obsidian above.
        fm_record_failure "Blip"
    else
        # Record the version we just installed. Best effort: the marker file is
        # a cache, not the source of truth — a failure only means the next run
        # re-checks and re-runs the installer.
        if [[ -n "${blip_latest:-}" ]]; then
            printf '%s\n' "$blip_latest" > "$BLIP_VERSION_FILE" 2>/dev/null || true
        fi
    fi
fi

# Best effort: the installer writes ~/.local/share/applications itself but
# does not refresh the desktop database, so the launcher entry can lag until
# the next session. The file is already on disk either way.
if command -v update-desktop-database >/dev/null 2>&1; then
    ui_exec update-desktop-database "$HOME/.local/share/applications" || true
fi

# ── Verification ──
# Reports only what a block above actually attempted, so an unimplemented
# block never fails the module. Warn-and-continue everywhere: a miss is a
# warning plus a named failure, never an abort.
#
# The routine always returns 0. A user app that would not install — a browser
# whose download failed, a runtime that timed out — must not take the whole
# workstation install down with it; the failures are reported, and the run
# continues. This is the same shape module 06's check has.
verify_software_installation() {
    local failed=0 i name

    for (( i = 0; i < ${#FM_SOFTWARE_PKGS[@]}; i++ )); do
        if ! rpm -q "${FM_SOFTWARE_PKGS[$i]}" >/dev/null 2>&1; then
            warn "Package missing: ${FM_SOFTWARE_PKGS[$i]}"
            failed=1
        fi
        if ! command -v "${FM_SOFTWARE_BINS[$i]}" >/dev/null 2>&1; then
            warn "Binary missing: ${FM_SOFTWARE_BINS[$i]}"
            failed=1
        fi
        # The vendor key must actually be in rpm's keyring, or the next
        # `dnf upgrade` trips over a NOKEY it has never seen before.
        if ! rpm_has_key "${FM_SOFTWARE_KEYS[$i]}"; then
            warn "Signing key missing: ${FM_SOFTWARE_KEYS[$i]}"
            failed=1
        fi
    done

    # firefoxpwa — the web-app host. Checked only when the install above
    # actually tried it, so a skipped step is not reported as a failure.
    if (( ${FM_FIREFOXPWA_OK:-0} )); then
        if [[ "$(firefoxpwa_installed_version)" != "$FIREFOXPWA_VERSION" ]]; then
            warn "firefoxpwa version mismatch: expected ${FIREFOXPWA_VERSION}, got $(firefoxpwa_installed_version)"
            failed=1
        fi
        if ! command -v "$FIREFOXPWA_BIN" >/dev/null 2>&1; then
            warn "Binary missing: $FIREFOXPWA_BIN"
            failed=1
        fi
    fi

    # The runtime the web app windows run on. The install step above is the
    # authoritative signal — `firefoxpwa runtime install` exits 0 when it
    # installs the runtime and reports "already installed" when it is there.
    # Nothing is probed for on disk: the tool's layout is its own business,
    # and guessing at it is how a working system gets reported as broken.
    if (( ${FM_FIREFOXPWA_RUNTIME_OK:-0} )); then
        info "firefoxpwa runtime ready"
    elif (( ${FM_FIREFOXPWA_RUNTIME_FAILED:-0} )); then
        # The web apps are in place; only the runtime they run on is missing.
        # A warning, not a failure — the download can be finished by hand.
        warn "firefoxpwa runtime is not installed — the web apps will not open yet"
        warn "  Run: firefoxpwa runtime install"
    fi

    # Web apps — each selected app must have an index entry of ours and a
    # desktop entry that launches it through firefoxpwa. The desktop entry is
    # written by firefoxpwa, not by us, so it is found by its Exec line
    # rather than by a file name we would have to guess.
    if [[ "$FM_WEB_APPS_MGMT" != "Skip" || "$FM_WEB_APPS_COMM" != "Skip" ]]; then
        local apps_dir="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
        local slug index_file site_id desktop
        for entry in "${PWA_APPS[@]}"; do
            app_name="${entry%%|*}"
            case ", $FM_WEB_APPS_MGMT, $FM_WEB_APPS_COMM," in
                *", $app_name,"*) ;;
                *) continue ;;
            esac

            slug="$(printf '%s' "$app_name" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9' '-')"
            slug="${slug%-}"
            index_file="$PWA_INDEX_DIR/${slug}.conf"

            if [[ ! -f "$index_file" ]]; then
                warn "Web app not recorded: $index_file"
                failed=1
                continue
            fi

            site_id="$(sed -n 's/^site_id=//p' "$index_file" | head -n1)"
            if [[ -z "$site_id" ]]; then
                warn "Web app has no id recorded: $index_file"
                failed=1
                continue
            fi

            desktop="$(grep -lF "site launch ${site_id}" "$apps_dir"/*.desktop 2>/dev/null | head -n1 || true)"
            if [[ -z "$desktop" ]]; then
                warn "Web app entry missing for: $app_name (id ${site_id})"
                failed=1
                continue
            fi

            # The launcher entry is the tool's own, not ours, and the tool
            # writes a few keys desktop-file-validate does not like
            # (Categories=GTK;;, Version=1.4, an empty Keywords). The desktop
            # loads the entry perfectly well, so validating the tool's
            # formatting is not our business.
            #
            # What is our business is that the entry really opens this web
            # app as a window — so that is what is checked: it is an
            # application, it launches this app's id, it carries the app's
            # icon, and it does not open a terminal.
            if ! grep -q '^Type=Application$' "$desktop"; then
                warn "Web app entry is not an application: $desktop"
                failed=1
            fi
            if ! grep -qF "site launch ${site_id}" "$desktop"; then
                warn "Web app entry does not launch the app: $desktop"
                failed=1
            fi
            if ! grep -q '^Terminal=false$' "$desktop"; then
                warn "Web app entry opens a terminal: $desktop"
                failed=1
            fi

            # The icon is written by PWAsForFirefox as a themed icon name
            # (Icon=FFPWA-<id>), not as a path, so the icon lives in the icon
            # theme. Checking that the file is really there is what tells us
            # the launcher will show the site's own logo.
            icon_ref="$(sed -n 's/^Icon=//p' "$desktop" | head -n1)"
            if [[ -z "$icon_ref" ]]; then
                warn "Web app entry has no icon: $app_name"
                failed=1
            elif ! pwa_icon_file_exists "$site_id"; then
                warn "Web app icon file missing for $app_name — the launcher will show a generic icon"
                failed=1
            fi
        done

        # One shared profile is still the whole point — a single sign-in
        # covers every app — but it is now the dedicated fm-webapps profile,
        # not the tool's default one. The address-bar preference is
        # profile-wide, so the dedicated profile is what scopes "never show
        # the address bar" to these apps and leaves the regular Firefox and
        # hand-installed PWAs on the tool's default behaviour (ADR-009).
        #
        # Checked against the tool's own store rather than the text of
        # `profile list`: the store says which profile holds which app, and
        # it is the record the tool itself works from.
        if (( ${FM_FIREFOXPWA_OK:-0} )); then
            local profile_id profile_sites

            profile_id="$(firefoxpwa_profile_id || true)"
            if [[ -z "$profile_id" ]]; then
                warn "firefoxpwa has no '${FIREFOXPWA_PROFILE_NAME}' profile — the web apps are not in a shared one"
                failed=1
            elif ! firefoxpwa_url_bar_hidden "$profile_id"; then
                warn "Address-bar preference missing in the '${FIREFOXPWA_PROFILE_NAME}' profile — web apps would show the address bar"
                failed=1
            elif ! profile_sites="$(firefoxpwa_store_sites "$profile_id")"; then
                warn "firefoxpwa's store is missing or unreadable — the web apps cannot be confirmed in the '${FIREFOXPWA_PROFILE_NAME}' profile"
                failed=1
            else
                for entry in "${PWA_APPS[@]}"; do
                    app_name="${entry%%|*}"
                    case ", $FM_WEB_APPS_MGMT, $FM_WEB_APPS_COMM," in
                        *", $app_name,"*) ;;
                        *) continue ;;
                    esac

                    slug="$(printf '%s' "$app_name" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9' '-')"
                    slug="${slug%-}"
                    index_file="$PWA_INDEX_DIR/${slug}.conf"

                    site_id="$(sed -n 's/^site_id=//p' "$index_file" 2>/dev/null | head -n1)"
                    if [[ -z "$site_id" ]]; then
                        continue
                    fi

                    # The index must name the dedicated profile, not the
                    # default one — an app left behind by a failed migration
                    # would otherwise pass on the site-id check alone.
                    if [[ "$(sed -n 's/^profile_id=//p' "$index_file" 2>/dev/null | head -n1)" != "$profile_id" ]]; then
                        warn "Web app not recorded in the '${FIREFOXPWA_PROFILE_NAME}' profile: $app_name"
                        failed=1
                    fi
                    if ! printf '%s\n' "$profile_sites" | grep -qxF "$site_id"; then
                        warn "Web app not in the '${FIREFOXPWA_PROFILE_NAME}' profile: $app_name"
                        failed=1
                    fi
                done
            fi
        fi
    fi

    # Obsidian — only checked when the Notes category above actually reached
    # the install, so a COPR that never enabled is reported once, by
    # fm_record_failure, and not again here.
    if (( ${FM_OBSIDIAN_ATTEMPTED:-0} )); then
        if ! rpm -q "$OBSIDIAN_PKG" >/dev/null 2>&1; then
            warn "Package missing: $OBSIDIAN_PKG"
            failed=1
        fi
        if ! command -v "$OBSIDIAN_BIN" >/dev/null 2>&1; then
            warn "Binary missing: $OBSIDIAN_BIN"
            failed=1
        fi
        # The RPM ships this itself — it is also what registers the
        # obsidian:// URI handler for the launcher. 1.13.6-2 renamed the file
        # to md.obsidian.Obsidian.desktop; accept the older name too.
        if [[ ! -f "$OBSIDIAN_DESKTOP" && ! -f "$OBSIDIAN_DESKTOP_LEGACY" ]]; then
            warn "Desktop entry missing: $OBSIDIAN_DESKTOP"
            failed=1
        fi
    fi

    # Blip — checked whenever the File sharing category above ran, which is
    # every install. Path checks rather than `command -v blip`: ~/.local/bin
    # only reaches PATH through the rc files install.sh appends to, so it may
    # not be exported in this shell yet.
    if (( ${FM_BLIP_ATTEMPTED:-0} )); then
        if [[ ! -x "$BLIP_APP_DIR/bin/blip" ]]; then
            warn "Binary missing: $BLIP_APP_DIR/bin/blip"
            failed=1
        fi
        # The PATH entry install.sh's rc additions rely on.
        if [[ ! -L "$BLIP_BIN_LINK" ]]; then
            warn "Launcher link missing: $BLIP_BIN_LINK"
            failed=1
        fi
        # Written by the installer; absent means the app dir is not its work.
        if [[ ! -f "$BLIP_APP_DIR/.blip-tarball-install" ]]; then
            warn "Install marker missing: $BLIP_APP_DIR/.blip-tarball-install"
            failed=1
        fi
        if [[ ! -f "$BLIP_DESKTOP" ]]; then
            warn "Desktop entry missing: $BLIP_DESKTOP"
            failed=1
        fi
    fi

    # TODO: per-block rpm -q / command -v checks for the answers above as
    # each block lands.

    if (( ${#FM_FAILED_SOFTWARE[@]} > 0 )); then
        printf '\n'
        for name in "${FM_FAILED_SOFTWARE[@]}"; do
            error "Unable to install software: \"$name\""
        done
        failed=1
    fi

    # Warn and continue, never abort. The module's own contract says so, and
    # it is what module 06 does: a missing user app — a browser that would
    # not download, a runtime whose download timed out — must not take the
    # whole workstation install down with it. The failures are already
    # reported above and in the summary; the run continues and the user can
    # finish the one broken piece by hand.
    if (( failed )); then
        ui_note "${c_warn}⚠${c_reset} Software layer: some user software did not install — see the warnings above"
        return 0
    fi
    success "Software layer verified."
}

ui_step
verify_software_installation
