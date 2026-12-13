# PKG: (system packages: dnf config, rpmfusion-free-release, rpmfusion-nonfree-release)

STEP_LABEL="Preparing system packages"

ui_step
if ! grep -q "max_parallel_downloads" /etc/dnf/dnf.conf 2>/dev/null; then
  if ! ui_exec sudo tee -a /etc/dnf/dnf.conf <<'EOF'
max_parallel_downloads=10
fastestmirror=True
EOF
  then
    warn "Could not write /etc/dnf/dnf.conf — see the install log"
    FM_MODULE_FAILED+=(DNF tuning)
  fi
fi

# RPM Fusion first: these are repo files only, safe to add in any session.
# Doing this before the upgrade means the upgrade also sees RPM Fusion packages.
ui_step
if ! rpm -q rpmfusion-free-release >/dev/null 2>&1; then
  if ! ui_exec sudo dnf install -y \
    "https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-$(rpm -E %fedora).noarch.rpm" \
    "https://mirrors.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-$(rpm -E %fedora).noarch.rpm"
  then
    warn "Could not enable RPM Fusion — see the install log"
    FM_MODULE_FAILED+=(RPM Fusion)
  fi
fi

# Full upgrade only outside a graphical session.
#
# `fm upgrade` runs this module from a terminal inside Umbriel. Upgrading there
# replaces GTK/GLib/umbriel underneath the running bar and compositor, which
# kills them mid-redraw — and the autostart entry for waybar never respawns the
# bar, so the session loses it until the next login.
#
# boot.sh is unaffected: a first install has no session, so the upgrade runs.
ui_step
if [[ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]]; then
  # Silent by design: upgrading live kills the bar/compositor (ADR-004).
  :
elif ! ui_exec sudo dnf upgrade -y --refresh; then
  # A failed system upgrade — a flaky link, a broken mirror — must not take
  # the whole install down. The rest of the workstation is still worth
  # setting up, and the upgrade can be re-run.
  warn "System upgrade failed — see the install log"
  warn "  Run 'sudo dnf upgrade' later to finish it"
  FM_MODULE_FAILED+=(System upgrade)
fi
