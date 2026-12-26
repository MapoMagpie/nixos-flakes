{
  host,
  lib,
  pkgs,
  ...
}@input:
let
  homeDir = "/home/${host.username}";
  currDir = "${homeDir}/nixos/home";
  mkLinkCommands =
    links:
    lib.concatMapStringsSep "\n" (
      { target, source }:
      "mkdir -p $(dirname ${homeDir}/${target}) && ln -sfn ${source} ${homeDir}/${target}"
    ) links;

  base = import ./base.nix (
    input
    // {
      inherit homeDir currDir mkLinkCommands;
    }
  );
  ui =
    if host.enable_ui then
      import ./ui.nix (
        input
        // {
          inherit homeDir currDir mkLinkCommands;
        }
      )
    else
      "";
  activationScript = pkgs.writeShellScriptBin "dotfiles-activate" ''
    set -e
    ${base}
    ${ui}
  '';
in
{
  programs.dconf.enable = true;

  systemd.user.services.dotfiles-activation = {
    wantedBy = [ "default.target" ];
    # 只有图形主机才存在 graphical-session-pre.target；无头主机上这个 ordering
    # 指向一个永远不会被拉起的 target，没有意义。
    before = lib.optionals host.enable_ui [ "graphical-session-pre.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${activationScript}/bin/dotfiles-activate";
    };
    restartTriggers = [ activationScript ];
    restartIfChanged = true;
  };
}
