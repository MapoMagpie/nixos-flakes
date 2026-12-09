{
  config,
  lib,
  pkgs,
  ...
}:

# Session plumbing for ShojiWM, layered on top of the upstream module
# (pkgs/shojiwm/nixos-module.nix). Upstream's session entry execs `shoji_wm --tty`
# straight from the display manager, which leaves `graphical-session.target`
# inactive. xdg's portal frontend (`org.freedesktop.portal.Desktop`) ships
# `Requisite=graphical-session.target`, so it then refuses to start and every
# portal request fails — e.g. `FileChooser = termfilechooser` silently falls back
# to the app's own dialog.
#
# Starting the compositor as `shojiwm.service` with
# `BindsTo=graphical-session.target` (the niri pattern; `RefuseManualStart=yes` on
# systemd >= 254 forbids starting that target manually) activates the target and
# makes portals work again.

let
  cfg = config.programs.shojiwm;

  # Same derivation upstream's module installs: it folds the xwayland and
  # xwayland-satellite choices into `.override`, and the unit below must run
  # exactly that wrapper (the external satellite is wired in through its env).
  shojiPackage =
    if cfg.package ? override then
      cfg.package.override {
        xwayland = pkgs.xwayland or (pkgs.xorg.xwayland or null);
        xwaylandSatellite = if cfg.xwaylandSatellite.enable then cfg.xwaylandSatellite.package else null;
      }
    else
      cfg.package;

  sessionScript = pkgs.writeShellScript "shojiwm-session" ''
    if [ -n "$SHELL" ] &&
       grep -q "$SHELL" /etc/shells &&
       ! (echo "$SHELL" | grep -q "false") &&
       ! (echo "$SHELL" | grep -q "nologin"); then
      if [ "$1" != '-l' ]; then
        exec bash -c "exec -l '$SHELL' -c 'exec $0 -l $*'"
      else
        shift
      fi
    fi

    if hash systemctl >/dev/null 2>&1; then
      # Make sure there's no already running session.
      if systemctl --user -q is-active shojiwm.service; then
        echo 'A ShojiWM session is already running.'
        exit 1
      fi

      # Reset failed state of all user units.
      systemctl --user reset-failed 2>/dev/null || true

      # Import the login manager environment (PATH, WAYLAND_DISPLAY, ...) into
      # the user systemd manager, so spawned commands and dbus-activated
      # services see it.
      systemctl --user import-environment

      if hash dbus-update-activation-environment 2>/dev/null; then
        dbus-update-activation-environment --all
      fi

      # Start the compositor and wait for it to terminate.
      systemctl --user --wait start shojiwm.service

      # Force stop of graphical-session.target.
      systemctl --user start --job-mode=replace-irreversibly shojiwm-shutdown.target

      # Unset session environment so a re-login starts clean.
      systemctl --user unset-environment WAYLAND_DISPLAY XDG_SESSION_TYPE XDG_CURRENT_DESKTOP
    else
      echo "No systemd user manager detected, exec'ing ShojiWM directly."
      exec ${shojiPackage}/bin/shoji_wm --tty
    fi
  '';

  # Replacement wayland-session entry so the display manager starts
  # shojiwm-session instead of upstream's `shoji_wm --tty`.
  sessionPackage =
    (pkgs.writeTextFile {
      name = "shojiwm-wayland-session";
      destination = "/share/wayland-sessions/shojiwm.desktop";
      text = ''
        [Desktop Entry]
        Name=ShojiWM
        Comment=Start the ShojiWM Wayland compositor
        Exec=${sessionScript}
        Type=Application
        DesktopNames=ShojiWM
      '';
    })
    // {
      providedSessions = [ "shojiwm" ];
    };
in
{
  config = lib.mkIf cfg.enable {
    # Replace upstream's direct-exec entry (`mkForce`: the module defines the
    # same list, and two entries would show up twice in the display manager).
    services.displayManager.sessionPackages = lib.mkForce [ sessionPackage ];

    # `BindsTo=` pulls in `graphical-session.target`, satisfying the
    # `Requisite=graphical-session.target` that xdg-desktop-portal >= 1.22 and its
    # backend services carry.
    systemd.user.services.shojiwm = {
      description = "ShojiWM Wayland compositor";
      bindsTo = [ "graphical-session.target" ];
      before = [
        "graphical-session.target"
        "xdg-desktop-autostart.target"
      ];
      wants = [
        "graphical-session-pre.target"
        "xdg-desktop-autostart.target"
      ];
      after = [ "graphical-session-pre.target" ];
      restartIfChanged = false;
      # Don't clobber the login PATH imported by shojiwm-session; shoji_wm
      # spawns user commands (fcitx5, swayidle, ags, ...) from its config.
      enableDefaultPath = false;
      serviceConfig = {
        Type = "simple";
        ExecStart = "${shojiPackage}/bin/shoji_wm --tty";
        Slice = "session.slice";
      };
    };

    systemd.user.targets.shojiwm-shutdown = {
      description = "Shutdown running ShojiWM session";
      conflicts = [
        "graphical-session.target"
        "graphical-session-pre.target"
      ];
      after = [
        "graphical-session.target"
        "graphical-session-pre.target"
      ];
      unitConfig = {
        DefaultDependencies = "no";
        StopWhenUnneeded = "true";
      };
    };
  };
}
