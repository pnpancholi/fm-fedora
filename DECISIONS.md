# Architecture Decision Records (ADRs)

*Last updated: 2026-12-06*

Each record follows: **Context → Decision → Consequences**

---

## ADR-001: Compositor — Sway over Hyprland

**Date:** 2026-09-27

**Status:** Superseded by ADR-003 (compositor moved to mango).

**Context:** Hyprland required a COPR repository (`solopasha/hyprland`) for Fedora, adding external dependency and potential instability. Hyprland's config syntax is proprietary and not portable.

**Decision:** Switch to Sway (i3-compatible Wayland compositor) available in official Fedora repositories. Sway uses i3-compatible config syntax, has universal GPU support (Intel/AMD/NVIDIA) via wlroots, and requires no external repos.

**Consequences:**
- ✅ No COPR dependency — all packages from Fedora official repos
- ✅ Universal GPU support with auto-detection (Intel/AMD/NVIDIA)
- ✅ i3-compatible config syntax — portable, well-documented
- ✅ Stable, mature codebase with long-term support
- ⚠️ No dynamic tiling (dwindle/master) — manual layout only
- ⚠️ No built-in animations/blur — requires external tools if desired
- ⚠️ Separate tools needed: swaybg, swayidle, swaylock-effects, swayimg, slurp, grim
- 📦 Modules updated: `02-hyprland.sh` → `02-sway.sh`, `config/hypr/` → `config/sway/`
- 🔧 Waybar module updated: `hyprland/workspaces` → `sway/workspaces`

---

## ADR-002: Control Center — SwayNC

**Date:** 2026-10-04

**Context:** Need quick toggles for DND, Wi-Fi, Bluetooth, power, and battery mode on SwayFX.

**Decision:** Use SwayNotificationCenter (official Fedora package) with a Tokyo Night CSS theme, plus power-profiles-daemon for battery modes.

**Consequences:**
- ✅ Official Fedora repos, no COPR
- ✅ GTK layer-shell panel built for Sway/wlroots
- ✅ DND, Wi-Fi, Bluetooth, power menu, volume/backlight in one panel
- ⚠️ Becomes the system notification daemon (popups enabled; DND governs them)

---

## ADR-003: Compositor — SwayFX to mango

**Date:** 2026-10-25

**Context:** The complaint driving this change was purely motion/polish, not layout or stability. SwayFX's entire animation surface is one global knob — `animation_duration_ms` — applying to window open/close only, with no curves, no per-event control, and no tag-transition animation. That ceiling is structural, not a tuning problem.

Requirements: discrete workspaces (a scrollable model was explicitly rejected), real per-event animation control, universal GPU support, and the project stays a curated tiling setup rather than a desktop environment.

Options rejected:
- **niri** — scroll replaces discrete workspaces.
- **Hyprland** — retired from Fedora after F42; a lockstep chain of seven `hypr*` packages must move together, its plugin ABI breaks each release, and it has no offline config validator.
- **Wayfire** — pre-1.0 with a weaker animation config surface.
- **Plasma / COSMIC** — full DEs; would discard the Waybar + SwayNC module work.
- **qtile / labwc / i3** — no Wayland-native animation engine.
- **awesome** — X11-only, last release 2019.

**Decision:** Replace SwayFX with **mango (mangowm)**, installed from the Terra repo, version-pinned, with scenefx effects and per-event bezier animations.

**Consequences:**
- ✅ Per-event animation control: durations and curves for move/open/close/tag/focus, `zoom`/`slide`/`fade` types, layer-surface animations, animated tag transitions
- ✅ Same graphics stack (wlroots + **scenefx**, the library SwayFX already used) — lowest GPU risk of any candidate
- ✅ Discrete tags with `dwindle` default; `scroller` exists but is not the model
- ✅ Native XWayland, `.conf` hot-reload, Waybar `mango/*` modules, SwayNC unchanged
- ✅ Offline config validation via `mango -c … -p` (replaces `sway -c … -C`)
- ⚠️ Terra is a third-party repo — no Fedora package and no first-party COPR. Mitigated by enabling it only for install (`enabled=0`), a hard `gpgcheck=1` gate, and a pinned `MANGO_VERSION`
- ⚠️ Pre-1.0 and largely single-maintainer — pinned deliberately; SwayFX stays revertable in git
- ⚠️ **9 tags**, not 10 workspaces. `SUPER+0` becomes `toggleoverview`, `SUPER+Shift+0` becomes `tag_special_tag`
- ⚠️ `swaymsg` has no equivalent: idle DPMS now uses `wlopm`, exit uses `quit`
- 📦 Modules updated: `02-swayfx.sh` → `02-mango.sh`, `config/sway/` → `config/mango/`
- 🔧 Waybar modules updated: `sway/workspaces`/`sway/window` → `mango/workspaces`/`mango/window` (+ `mango/layout`)
- 🗑️ `bin/fm-create-sway-desktop` removed — mango ships its own `/usr/share/wayland-sessions/mango.desktop`

---
## ADR-004: `fm upgrade` never upgrades a live session; the bar is session-owned

**Date:** 2026-11-01

**Context:** `fm upgrade` runs `install/core/01-dnf-setup.sh`, which did a full `sudo dnf upgrade --refresh` from inside the running Mango session. Replacing GTK/GLib/mangowm underneath a live bar and compositor kills them mid-redraw. Waybar is started by a bare `exec_once=waybar`, so a dead bar is never respawned and the session is left without a status bar until logout.

The obvious alternative — supervise the bar with a restart loop or systemd user unit — was rejected: it hides real crashes and adds a moving part for a failure that only occurs when the installer mutates live libraries.

**Decision:** Module 01 skips the full system upgrade whenever `WAYLAND_DISPLAY` or `DISPLAY` is set, and points the user at a TTY. `boot.sh` first installs are unaffected (no session yet). RPM Fusion is enabled *before* the upgrade so a cold install also gets those packages.

**Consequences:**
- ✅ `fm upgrade` only re-applies config and installs packages; it never swaps libraries under a running session
- ✅ A missing bar is now a crash symptom, not an installer side effect — logout/login is a valid recovery
- ✅ `fm upgrade` prints the skip and the TTY command, so it isn't silently doing less
- ⚠️ `fm upgrade` alone no longer brings system packages up to date; system updates are a separate, deliberate step
- ⚠️ A Waybar crash from any other cause still needs a logout. Accepted: the bar is part of the session, not a supervised daemon

---

## ADR-005: Panel switches are one helper; airplane state is derived, not stored

**Date:** 2026-11-01

**Context:** The Quick Settings panel needs Airplane and Do Not Disturb as real switches — state visible in the panel, mirrored on the bar, and a notification for every flip. DND already belongs to SwayNC and is readable from it. Airplane has no unprivileged switch on Linux: `/dev/rfkill` is root-only, so `rfkill block all` means either `sudo` (unusable from a panel click) or a `pkexec` password prompt for what is meant to be a one-click toggle.

**Decision:** One helper, `bin/fm-toggle`, with three modes — flip, `state` (prints `true`/`false` for SwayNC's `update-command`), and `bar` (one JSON line for Waybar). DND is `swaync-client -dn`/`-df`; airplane is `nmcli radio all on|off` plus `bluetoothctl power on|off`, both allowed by polkit for the active session with no prompt. Airplane state is *derived* — on means every radio we can switch is already off — rather than stored in a file of our own.

Two upstream behaviours shaped this and are worth not rediscovering: SwayNC's `buttons-grid` runs `update-command` every time the panel opens (so no polling loop), and it exports `SWAYNC_TOGGLE_STATE` to `command` after flipping the button (so the helper applies the requested state instead of flipping again).

**Consequences:**
- ✅ No password prompt, no stored state file that can drift from the system
- ✅ Panel, bar and any future keybind all read the same helper — one source of truth
- ✅ Failures are visible: a `critical` notification plus `journalctl -t fm-toggle`
- ⚠️ Derived state: turning Wi-Fi and Bluetooth off by hand also reads as "airplane on". Honest — all radios *are* off — but it can look like the switch acted on its own
- ⚠️ Switching airplane off turns every radio on; it does not restore the previous mix. GNOME remembers, we do not
- ⚠️ The "Do Not Disturb on" confirmation needs the `SWAYNC_BYPASS_DND` hint, or DND suppresses its own toast

---

## ADR-006: Compositor — mango to Umbriel

**Date:** 2026-11-08

**Context:** mango's animation and workspace model were the reason it replaced SwayFX (ADR-003), but its development path is independent of the shell work this setup is moving toward. Umbriel comes from the same project family as Noctalia (`noctalia-dev`), pairs with it as a first-class shell, and is built on the same stack mango already used: wlroots 0.20 + a SceneFX fork (`umbrielfx`). Its config is live-reloaded TOML with an offline validator, it has per-output workspaces, and its IPC is `umbriel msg …`.

Options rejected:
- **Stay on mango** — works today, but no first-class Noctalia pairing and a tag model that the shell has to translate.
- **niri** — scrolling is only one Umbriel layout; niri's scrollable model was already rejected in ADR-003.
- **Hyprland** — retired from Fedora after F42 (ADR-003).
- **SwayFX** — motion ceiling documented in ADR-003.

**Decision:** Replace mango with **Umbriel**, installed from Terra as `umbriel-nightly` plus `xdg-desktop-portal-umbriel-nightly`. The module is parked alongside the still-installed `mangowm`, and `~/.config/mango/` is left untouched, so a revert is a one-line change in `install.sh`.

**Consequences:**
- ✅ Same graphics stack (wlroots 0.20 + SceneFX fork), so GPU risk stays low
- ✅ TOML config at `~/.config/umbriel/config.toml`, live reload, `umbriel config validate` replaces `mango -c … -p`
- ✅ First-class path to adopting Noctalia surface by surface (bar, dock, notifications, OSD, lock, wallpaper, clipboard) — each has its own config switch
- ⚠️ Umbriel has **no upstream releases or tags** (`VERSION` 0.1.0); every Fedora build is a nightly git snapshot. Terra stays `enabled=0` outside the module, so the compositor only moves when the installer runs, but there is no `MANGO_VERSION`-style pin to hold
- ⚠️ Workspace semantics change: `Mod+Shift+N` moves the focused window **and follows it**, where mango's `tag` kept focus on the current tag
- ⚠️ `Mod+0` is bound to the overview because Umbriel has no 10th workspace; `Mod+O` is kept as a synonym
- ⚠️ Waybar/SwayNC/Vicinae/gtklock/swaybg are deliberately unchanged in this pass; they are the next layers to replace with Noctalia
- 📦 Modules updated: `02-mango.sh` → `02-umbriel.sh`, `config/mango/` → `config/umbriel/`
- 🔧 `bin/fm-power` logout now calls `umbriel msg session-quit skip-confirmation`
- 🗑️ `xdg-desktop-portal-wlr` is no longer installed; Umbriel's own portal backend handles ScreenCast/Screenshot

---
## ADR-007: Obsidian comes from the kmf COPR, not Terra, Flatpak or an AppImage

**Date:** 2026-11-22

**Context:** Obsidian ships no official Fedora RPM — the supported Linux formats are AppImage, Snap, Flatpak and DEB. The project wants Obsidian installed by the normal module path, updating through `dnf`, with a launcher entry and an `obsidian://` handler.

Terra looked like the answer: PR #15067 added `obsidian` on 2026-08-09, building the official `obsidianmd/obsidian-releases` tarball unmodified, with an `update.rhai` bump script. It was **removed the same day** — #15149, backported to el10/f43/f44/f45 — over Obsidian's terms prohibiting redistribution. So there is no Terra RPM to install, and none to pin to.

Options rejected:
- **Flatpak (`md.obsidian.Obsidian`)** — the only channel marked "verified by the Obsidian team", but it adds a second package channel to a project that otherwise installs only RPMs, and it needs a filesystem override before a vault outside the XDG paths is visible.
- **AppImage** — the official upstream build, but updates are a manual re-download, and it ships no `.desktop` or icon, so the launcher entry would have to be written and maintained by this project.

**Decision:** Install `obsidian` from the **kmf/Obsidian COPR** via `enable_copr_try`, as category "c. Notes" in `install/core/05-software-installation.sh`, leaving the COPR enabled so updates arrive through a normal `dnf upgrade`.

**Consequences:**
- ✅ Fedora's own build infrastructure; the RPM is signed by Copr's key, so `gpgcheck` stays on with no `--nogpgcheck` anywhere
- ✅ Updates are CI-driven — the repo auto-bumps on each upstream release (1.15.1 landed 2026-11-12) and follows Fedora branching, so the f45 chroot tracks the release
- ✅ Same pattern the project already trusts: module 04 installs Vicinae and Ghostty from COPRs
- ✅ The RPM ships `/usr/bin/obsidian`, a `.desktop` with `MimeType=x-scheme-handler/obsidian;` and a 512px icon — no config or desktop entry for us to write
- ⚠️ Single maintainer. If the COPR goes stale the package stops updating but keeps working, and nothing in the installer would notice — `enable_copr_try` only reports a missing chroot, not a frozen one
- ⚠️ The same redistribution claim that removed the Terra package could remove this one. Fallback if that happens: Flatpak, which Obsidian's own team verifies
- ⚠️ `dnf copr` needs `dnf-plugins-core`; already required by module 04, so this adds no new dependency
- 📦 `install/core/05-software-installation.sh` gains category "c. Notes" plus an Obsidian block in `verify_software_installation`, gated on `FM_OBSIDIAN_ATTEMPTED`

---

## ADR-008: Blip comes from the vendor's own installer, not Flatpak, Snap or an RPM

**Date:** 2026-11-23

**Context:** Blip (blip.net) has no Fedora RPM — nothing in Fedora, RPM Fusion, Terra or any COPR. The vendor's Linux page offers exactly four routes: Flathub (`net.blip.Blip`, verified by blip.net), Snap Store, an AUR package, a Nix flake, and an "Other" tab whose install command is `curl -fsSL https://static.blip.net/linux/install.sh | bash`.

Options rejected:
- **Flatpak** — the verified channel and what the project would pick if an RPM existed, but it is the first non-RPM package source in an otherwise RPM-only installer (ADR-007 rejected Flatpak for Obsidian on exactly this ground), and a Flatpaked Blip needs a filesystem override before a vault outside the XDG paths is visible.
- **Snap** — needs `snapd` plus the classic `/snap` symlink on Fedora, a heavyweight addition for one app.
- **Hand-rolled tarball logic in the module** — re-implements what the vendor's script already does (download, SHA-256 check, staging, rollback) and would have to be maintained against upstream layout changes.

**Decision:** Install Blip as category "d. File sharing" in `install/core/05-software-installation.sh` by running the vendor's script directly, unprivileged, on every install and every `fm upgrade`.

**Consequences:**
- ✅ The official path for distros without a store package: unpacks to `~/.local/opt/blip`, symlinks `~/.local/bin/blip`, writes `net.blip.Blip.desktop` and icons itself — nothing for the installer to author
- ✅ Idempotent and self-verifying: re-run upgrades to the latest release, a SHA-256 from `latest.json` is checked before extraction, and it refuses to overwrite an install or `.desktop` it does not own — so `fm upgrade` keeps Blip current with no repo of ours
- ✅ No sudo, no new repo, no new package channel: the module stays RPM-only for everything else
- ⚠️ `curl | bash` from a third-party origin: mitigated by HTTPS, the script's own checksum/staging/rollback logic, and its refusal to replace unmanaged installs — but trust rests on `static.blip.net` being intact
- ⚠️ Updates arrive through `fm upgrade` (network required), not `dnf upgrade`; a stale Blip is invisible to any package query — `rpm -q` finds nothing, so the verify pass keys off the marker file and `.desktop` instead
- ⚠️ Uninstall is the script's own `--uninstall` flag; `fm uninstall` is still unimplemented, so Blip is not on its removal list yet
- 📦 `install/core/05-software-installation.sh` gains category "d. File sharing" plus a Blip block in `verify_software_installation`, gated on `FM_BLIP_ATTEMPTED`

---

## ADR-009: Web apps run on Firefox via PWAsForFirefox, not on a Chromium browser

**Date:** 2026-12-06

**Context:** The workstation turns websites into standalone apps — Notion, Linear, Slack, Discord — each in its own window with no tab strip and no address bar, the way a native app behaves. So far this was done with Chromium's `--app=URL`, first with Google Chrome, then with Brave, each web app getting its own browser profile so it could be tracked as a named process.

Two things were wrong with that. Brave was installed purely to host the web apps, which made a third browser on a desktop that already had Chrome and Opera, and a per-app profile per app meant signing in to six sites separately.

The user wants the web apps on Firefox. Firefox has no `--app=` of its own, so the question is what runs the app windows.

Options rejected:
- **Plain Firefox, `firefox --new-window <url>`** — no extra dependency at all, but the window keeps the tab strip and the address bar. That is a browser window with a website in it, not an app window, which is the whole point of the feature.
- **Chromium `--app=` (Chrome, Brave, or ungoogled-chromium)** — works, but it is the thing being moved away from, and ungoogled-chromium in particular is another third-party browser to install and keep updated.
- **GNOME Web / Epiphany** — a real app mode (`--application-mode`), but it is not Firefox, and it is the Flatpak/Snap-shaped route ADR-007 and ADR-008 both rejected for this project.

**Decision:** Host the web apps on **PWAsForFirefox** (`firefoxpwa`), Mozilla's own mechanism for running a site as a standalone app on Linux. It ships a private, patched Firefox runtime whose windows have no tab strip and no address bar, and it installs **all web apps into one shared profile** — now a dedicated `fm-webapps` profile rather than the tool's default one — so a single sign-in covers every app.

The dedicated profile exists for one reason: the tool's `firefoxpwa.displayUrlBar` preference is **profile-wide**, not per-site. Values are `0` = show when a link leaves the app's scope (the tool's default), `1` = never show, `2` = always show. (The public docs say "2 = never"; the docs are stale and the tool's own UserChrome — `browser.sys.mjs` / `chrome.sys.mjs` — is authoritative: `displayBar = false` when the value is `1`.) Setting `1` in the default profile would hide the address bar for every PWA on the system, including ones installed by the PWAsForFirefox browser extension or by hand, so the script-managed apps get a profile of their own (`lib/pwa/firefoxpwa.sh`, `firefoxpwa_url_bar_hide`). The regular Firefox never loads that UserChrome at all, so it is unaffected either way.

The pref is written into the profile's `user.js` inside a marked, managed block (`// fm-fedora: web-app address bar …`), which is rewritten in place on every run — any other `user.js` content is left untouched. The pref is read with the *default* branch in the tool's own code, so a `user.js` value wins.

An app created before this change has no `profile_id` recorded in our index (`lib/pwa/index.sh`), which is the marker for the migration: on the next `fm upgrade` (or `fm webapp add` for the same URL) the app is reinstalled into `fm-webapps` and then removed from the default profile. When the new profile is created it is seeded from the default one with `--template`, so existing cookies and logins carry across — unless a web app is running at that moment, in which case copying the live profile is unsafe, so the profile is created fresh and the sign-in is lost instead (the app is still migrated). The old app and its index entry are left intact if any step fails, so a failed migration never leaves an app half-moved or removed.

`firefoxpwa` is packaged in no Fedora repository, so it comes from the upstream GitHub release as a **pinned RPM verified by SHA-256** before dnf sees the file (`lib/pwa/firefoxpwa.sh`). The RPM, not just the binary, is required: it also ships the `/usr/share/firefoxpwa/` UserChrome data that is copied into the web app profiles when they are created.

Because `firefoxpwa` installs a web app from the site's *web app manifest*, and sites do not advertise that URL consistently, `lib/pwa/manifest.sh` finds it: the page's `<link rel="manifest">` first, then the usual well-known paths (`/manifest.json`, `/site.webmanifest`, `/manifest.webmanifest`), accepting the first candidate that really is a JSON manifest.

A manifest is a nicety, not a requirement: most of the sites in this list publish none (Notion, Discord, Slack and Twist have no manifest at all; only Linear and Pumble do). `firefoxpwa site install` takes the manifest URL as a **required** positional argument, and in 2.20.1 it cannot be left out — so for a site with no manifest, `lib/pwa/manifest.sh` builds a minimal one itself and passes it as a `data:application/manifest+json,…` URL, which the tool decodes instead of downloading. That is the form the tool uses for non-PWA sites, and the form Firefox's own "Install site as app" uses for them.

The built manifest carries the site's URL as `start_url` — absolute, because a data-URL manifest is resolved against the document URL — and the site's own icon, found on the page (`apple-touch-icon` first) and checked before it goes in. So a site without a manifest still gets its real logo rather than a generated one.

**Consequences:**
- ✅ Real app windows on Firefox — no tab strip, no address bar — the same feel Chromium's `--app=` gave, from the browser the user actually wants
- ✅ A re-run of the installer is safe: a web app that is already installed is left alone. `site update` would re-download the manifest and every icon in it and fail the whole update if any one request failed, which turns a transient network error into a broken app
- ✅ No duplicates: the app is keyed by URL in our own index, and an app whose launcher entry was removed by hand is cleaned up and created again rather than installed twice
- ✅ The verification checks the right things. The launcher entry is the tool's, and the tool writes `Categories=GTK;;`, `Version=1.4` and an empty `Keywords` — `desktop-file-validate` rejects it every time, so the entry is not validated. What is checked is that it is an application, that it launches this app's id, that it carries the app's icon and that it opens no terminal; that the app's icon file is really in the icon theme; that the runtime is installed (the tool's own answer, not a probe of its directory layout); and that the tool's store holds exactly one profile with every app in it
- ✅ One sign-in for every web app: they share the dedicated `fm-webapps` profile, so signing in to one signs in to all
- ✅ The address bar never shows in the script-managed apps: `firefoxpwa.displayUrlBar = 1` in `fm-webapps`, kept there by the installer and verified on every run. The regular Firefox and any PWA installed by hand or by the extension keep the default profile and its default out-of-scope behaviour
- ✅ Existing installs migrate themselves: an app with no `profile_id` in the index is reinstalled into `fm-webapps` and removed from the default profile, seeded with the old profile as a template so the sign-in survives. A failed migration leaves the old app untouched
- ⚠️ The `fm-webapps` profile is ours to keep in sync with the tool, not the tool's default. Its `user.js` carries a managed block, and the migration depends on the profile-name lookup and on `site install --profile` — all of which are the tool's documented surface, but they are ours to watch on a version bump
- ✅ The icon is the site's own, taken from the manifest, or found on the page when there is no manifest — every icon the page offers, best first, so the tool has somewhere to fall back to when one of them cannot be fetched
- ✅ The tool is given a browser user agent (`--user-agent`), so it fetches the manifest and the icons the way a browser would. Notion is Cloudflare-fronted and refused the tool's own client, which is why it ended up with an icon generated from its first letter
- ✅ The icons go into the icon theme (`$XDG_DATA_HOME/icons/hicolor/…`), where the desktop looks for them, not into the tool's own directory
- ✅ `fm webapp add|list|remove` gives the feature a CLI, so a web app is no longer something only the installer can create
- ⚠️ A second Firefox. PWAsForFirefox downloads and patches its own runtime into the user's data directory; it is not the system Firefox, and it does not share its profile with it. Updates to it arrive through `fm upgrade`, not `dnf upgrade`
- ⚠️ The tool is upstream, not Fedora: pinned by version and verified by SHA-256, but it is a single-maintainer project and the pin has to be bumped by hand
- ⚠️ A site with no web app manifest and no icon link of its own gets an icon generated from the app name. It still installs and still opens in an app window — it is installed from a manifest built for it — but the launcher will not look like Notion's or Slack's
- ⚠️ `firefoxpwa` installs are not covered by the `firefoxpwa` rpm's own updates — the runtime Mozilla serves is what the PWAs run on, and it is not the system's Firefox
- 📦 `lib/pwa/` holds the web-app code in one place: `webapp.sh` is the entry point, `manifest.sh` the discovery and the built manifest, `links.py` the HTML parsing, `icons.sh` the icon, `index.sh` the record of what is installed, `firefoxpwa.sh` the pin and the install
- 📦 An app created before the icon fix is created again once, so it picks up the icons and the user agent. The index records how many icons were found; an entry with no such field is one of the old ones
- 📦 `install/core/05-software-installation.sh` gains the firefoxpwa install and the runtime install, and its web-app verification now checks that the dedicated `fm-webapps` profile exists, that it carries the address-bar preference, that every app is recorded in it, and that each `site launch <id>` desktop entry is present and launches the app

---

## ADR-010: Developer toolchain — Fedora repositories, with Docker CE from Docker's own repo

**Date:** 2026-12-06

**Status:** Accepted.

**Context:** The installer's survey has asked "Do you intend to use this machine for crafting software?" since the first run, and the answer was saved to `~/.config/fm-fedora/install.conf` as `FM_ANSWER_DEV` — but nothing read it except a log line in module 05 that said "not yet applied". A workstation that claims to be for developers installed no compiler, no git, and no container runtime.

The question was never *what* to install, only *whether*. The answer is binary, so the toolchain has to be one curated list rather than a per-language picker.

Three routes for the toolchain were considered:

- **A version manager (mise, asdf) plus on-demand downloads** — one tool that installs every language at whatever version the project asks for. It is the ergonomic answer, and it is the reason most developer setups reach for Nix. Against it: it is a new package channel that bypasses dnf entirely, it fetches from the network at every project switch, and it puts a tool outside the system's update path.
- **Fedora's own packages only** — every tool arrives through `dnf`, updates come with `dnf upgrade`, and the RPM set is signed and verifiable by the same machinery as the rest of the system.
- **A vendor repository** — the same shape module 05 already accepts for Google Chrome and Opera.

Docker is the one tool with no Fedora package: `moby-engine` was retired, and Podman — Fedora's own engine — is a different daemon with a different CLI. The user asked for Docker, so Podman was not the answer.

**Decision:** Install the toolchain from **Fedora's own repositories**, with one exception: **Docker CE comes from Docker's official Fedora repository** (`download.docker.com/linux/fedora`), enabled with `gpgcheck=1` and an explicit `gpgkey=` — the same trust shape as the Chrome and Opera repositories in module 05, and the same clean-source rules: a repo file with `gpgcheck=0` is refused rather than patched, `repo_gpgcheck` is off because Docker does not sign repodata, and the repo file is written only when absent so local edits survive a re-run.

The order is deliberate: **git first, Docker second, everything else after.** Each group is its own dnf transaction, so a failure in a later group cannot take an earlier one down with it, and the two things a developer reaches for first are in place before the long tail downloads.

The module never aborts the install. A package that is missing from the repository is recorded, reported at the end of the module, and the run continues: the list is broad and it moves with Fedora, so one renamed package must not fail an otherwise good workstation install.

**Consequences:**
- ✅ Git, Docker and a polyglot toolchain in one place, gated on an answer the installer was already collecting
- ✅ One package channel for everything but Docker — updates arrive through plain `dnf upgrade`, and the RPMs are signed and verifiable by rpm
- ✅ Docker CE is the real Docker, from the vendor's own repository, with the signing key fingerprint pinned and checked in the keyring after install
- ✅ Fail-soft by construction: a group transaction that fails is retried package by package, so one unavailable package costs only that package
- ✅ No shell rc changes are needed — every binary comes from a system package and lands in `/usr/bin`
- ⚠️ Membership in the `docker` group is root-equivalent on the host: anyone in it can mount the host filesystem through a container. The module adds the user deliberately and says so, rather than leaving a `sudo docker` habit in place
- ⚠️ Docker builds Fedora packages per release, and a new Fedora release can lag behind. If Docker does not publish for the target release, the Docker group degrades to a warning by design — the fallback is pinning the newest published release directory, or switching the group to Podman
- ⚠️ `java-21-openjdk-headless` is by far the largest item in the list, and it is a single line in the group array if the machine should stay lean
- ⚠️ The toolchain is polyglot, not per-language selectable. The groups are one editable array at the top of the module, so narrowing them is a one-place edit — but the installer's binary question does not grow into a picker
- 📦 `install/core/06-dev-tools.sh` is the module; `install/core/05-software-installation.sh` keeps a pointer to it and drops its stub

