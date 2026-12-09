{
  pkgs,
  host,
  ...
}:
let
  sddm-astronaut = (
    pkgs.sddm-astronaut.override {
      embeddedTheme = "post-apocalyptic_hacker"; # or any other theme
      themeConfig = {
        # Customize colors and settings
        HeaderTextColor = "#d5c4a1";
        Background = "/home/${host.username}/nixos/external/assets/medias/white-tree-sunset.mp4";
        # ... other theme configuration options
      };
    }
  );
in
{
  imports = [
    # Verbatim copy of upstream's `nix/nixos-module.nix` (the flake's
    # `nixosModules.default`) at the rev pinned in pkgs/shojiwm/package.nix;
    # refreshed by pkgs/shojiwm/update.sh. Its `{ self }:` head takes the flake's
    # own `self`, which the module never reads — pass null instead of reaching for
    # `pkgs` here, which would recurse while `imports` is collected.
    (import ../../pkgs/shojiwm/nixos-module.nix { self = null; })
    # Our own systemd session layer on top of it (upstream execs the compositor
    # directly, which leaves graphical-session.target inactive and breaks portals).
    ./shojiwm-session.nix
  ];

  programs.niri.enable = false;

  programs.shojiwm = {
    enable = true;
    # pkgs.shojiwm is built from the same nixpkgs as the system (the overlay is
    # applied to it) and additionally has xwayland on the compositor's PATH.
    package = pkgs.shojiwm;
    portal.enable = true;
    xwaylandSatellite.enable = true;
    initConfig = {
      enable = true;
      users = [ host.username ];
    };
  };
  services.displayManager.sddm = {
    enable = true;
    wayland.enable = true;
    package = pkgs.kdePackages.sddm;
    extraPackages = with pkgs; [
      kdePackages.qtmultimedia # Required for video backgrounds/audio
    ];
    theme = "sddm-astronaut-theme";
  };
  programs.gpu-screen-recorder.enable = true;

  environment.systemPackages = with pkgs; [
    imagemagick
    mpv
    showmethekey
    hyprpolkitagent
    grim
    xwayland-satellite
    sddm-astronaut
    qgnomeplatform-qt6
    ags
    amdgpu_top
  ];

}
