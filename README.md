<div align="center">
</div>

**A professional Linux workstation setup — secure, fast, and productive.** Strong opinionated defaults, extensible modules. Not just for developers — for anyone who demands more from their system.

## Philosophy

fm-fedora is built on three pillars:

**Speed —** Every default is tuned for performance. DNF parallel downloads, fastest mirror selection, minimal boot services, GPU-accelerated compositor (Hyprland), and a native Wayland terminal (Vicinae). No bloat, no waiting.

**Mesmerizing —** The experience should feel alive. Smooth animations, consistent theming, instant terminal spawn, responsive tiling. The desktop disappears; only your work remains.

**Strong Defaults, Extensible Boundaries —** Opinionated out of the box (Fedora + Hyprland + Vicinae + Waybar + modern CLI tools), but every layer is replaceable. Modules run in order, config lives in plain files, no framework lock-in. Fork one script or the whole thing.

## Inspiration & Credit

This project is inspired by **[Omakub](https://github.com/basecamp/omakub)** and **[Omarchy](https://github.com/basecamp/omarchy)** — excellent opinionated workstation setups for Ubuntu and Arch respectively. fm-fedora takes a different direction based on personal preferences and experience with those projects. No affiliation; full credit to the original creators for pioneering the "opinionated workstation installer" concept. Both projects are MIT-licensed.

## Quick Start

```bash
# One-liner (clones to ~/.local/share/fm-fedora and runs installer)
curl -fsSL https://raw.githubusercontent.com/pnpancholi/fm-fedora/main/boot.sh | bash

# Or manually
git clone https://github.com/pnpancholi/fm-fedora.git ~/.local/share/fm-fedora
bash ~/.local/share/fm-fedora/boot.sh
```

> Runs as your normal user. Asks for `sudo` once, then handles the rest.

## What It Does (So Far)

- ✅ Tunes DNF for faster parallel downloads (`max_parallel_downloads=10`, `fastestmirror`)
- ✅ Enables RPM Fusion (free + nonfree repositories)
- ✅ Fully upgrades system packages
- ✅ Installs Obsidian from the kmf COPR (no official Fedora RPM exists)
- ✅ Installs Blip from the vendor's official installer — File sharing category (no RPM, no Flatpak, no Snap)
- ✅ Turns websites into standalone app windows on Firefox (Notion, Linear, Slack, …) — no tabs, no address bar, one shared profile, so you sign in once
- ✅ Installs a developer toolchain — git, Docker CE, compilers, debuggers, language runtimes and the command-line tools a workstation needs — gated on the "crafting software?" question, and verifies itself afterwards
- 🚧 Extensible — add your own modules in `install/core/`

## Checking the developer toolchain

The installer verifies the toolchain at the end of the dev tools module and
prints the report. The same check runs on demand:

```bash
fm-devtools-check          # full report
fm-devtools-check --quiet  # only the failures
```

It checks every package, every command on the `PATH`, Docker's repository and
signing key, the daemon, the `docker` group and the `mise` wiring in your
shell. It exits non-zero when something is missing, so it also works as a
smoke test.

## Architecture

```
boot.sh          →  Bootstrap: clones repo, installs git, keeps sudo alive
install.sh       →  Main entry: runs all scripts in install/core/ in order
install/core/    →  Numbered modules (01-dnf-setup.sh, 02-*, etc.)
lib/helpers.sh   →  Shared logging (info/success/warn/error) + banner
lib/dev-toolchain.sh → Developer toolchain: package lists, package→command
                        mapping, and the check routine
```

Each core module is sourced in lexical order. See `DECISIONS.md` for design rationale.

## Project Structure

```
fm-fedora/
├── boot.sh                 # Bootstrap entry point
├── install.sh              # Main installer
├── lib/
│   ├── helpers.sh          # Logging + banner utilities
│   └── dev-toolchain.sh    # Developer toolchain: packages, mapping, checks
├── install/
│   └── core/
│       └── 01-dnf-setup.sh # DNF tuning, RPM Fusion, system upgrade
├── bin/                    # User-facing CLI tools (fm, fm-devtools-check, …)
├── config/                 # Reserved: future config files (user overrides)
└── docs/                   # Documentation (architecture, adding modules, etc.)
```

## Requirements

- Fedora Linux (current release recommended)
- `bash` (GNU Bash 4+)
- `git`
- `sudo` access

## Extending

Add new modules as `install/core/NN-name.sh` (e.g., `02-packages.sh`, `03-flatpaks.sh`). They run automatically in order. See `docs/adding-modules.md` (coming soon) for conventions.

## License

MIT — see [LICENSE](LICENSE) (to be added).
