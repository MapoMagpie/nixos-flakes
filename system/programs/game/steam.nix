{ pkgs, ... }:
let
  steam-gamescope-desktop = pkgs.makeDesktopItem {
    name = "steam-gamescope";
    desktopName = "Steam Gamescope";
    exec = "steam-gamescope";
    icon = "steam";
    terminal = false;
    categories = [
      "Game"
      "Application"
    ];
  };
  lutris = pkgs.lutris.override {
    steamSupport = false;
    # 只装进 64 位 FHS 的程序
    extraPkgs =
      pkgs: with pkgs; [
        gamescope
        winetricks
      ];
    # multiPkgs 会同时安装 64 位和 32 位版本，适合 MangoHud/GameMode 的预加载库
    extraLibraries =
      pkgs: with pkgs; [
        mangohud
        gamemode
      ];
  };
in
{
  environment.systemPackages = [
    steam-gamescope-desktop
    lutris
  ];
  # Lutris 每款游戏可勾选 GameMode；需要用户级 gamemoded 和 cap_sys_nice。
  programs.gamemode.enable = true;
  programs.steam = {
    enable = true;
    gamescopeSession = {
      enable = true;
      env = {
        "LANG" = "zh_CN.utf8";
        "LC_ALL" = "zh_CN.utf8";
      };
      args = [
        "-W"
        "2560"
        "-H"
        "1440"
        "-w"
        "1920"
        "-h"
        "1080"
        "-e"
        "-f"
      ];
      steamArgs = [
        "-tenfoot"
        "-pipewire-dmabuf"
      ];
    };
  };

}
