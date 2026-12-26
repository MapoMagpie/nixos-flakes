{
  pkgs,
  lib,
  host,
  ...
}:
{
  imports = [
    host.hardware
    ./network.nix
    ./fonts.nix
    ./xdgmime.nix
    ./portal.nix
    ../pkgs/overlays.nix
    ./programs
    ../home
  ]
  ++ (if host.enable_server then [ ./server ] else [ ]);

  users.users."${host.username}" = {
    isNormalUser = true;
    description = host.userDesc;
    initialPassword = host.userInitPass;
    shell = pkgs.bash;
    extraGroups = [
      "networkmanager"
      "wheel"
      "i2c"
      "libvirtd"
    ];
    openssh.authorizedKeys.keys = host.openssh.authorizedKeys.normal;
  }
  # 无头主机没有图形登录会话，只有用户登录过才用户级 systemd manager 才会运行，
  # 否则 systemd.user.services（如 dotfiles-activation）既不会开机启动，
  # nixos-rebuild switch --target-host 也会因为 manager 不在而跳过它们。
  # 开启 linger 让 user@.service 开机即启动。
  // lib.optionalAttrs (!host.enable_ui) {
    linger = true;
  };

  # root 的 ssh 公钥: 未显式配置 rootOpensshKeys 时回退到普通用户的 keys
  users.users.root.openssh.authorizedKeys.keys = host.openssh.authorizedKeys.root;

  environment = {
    variables = {
      EDITOR = "hx";
      PAGER = "bat";
      TERMINAL = "kitty";
    };
  };

  nix.settings = {
    trusted-users = [ host.username ];
    experimental-features = [
      "nix-command"
      "flakes"
    ];
    auto-optimise-store = true;
    substituters = [
      "https://mirror.sjtu.edu.cn/nix-channels/store"
      "https://cache.nixos.org"
    ];
    trusted-public-keys = [
      "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
    ];
  };

  hardware.i2c.enable = true;

  boot.kernelPackages = pkgs.linuxPackages_7_3;

  # Bootloader
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # /tmp on tmpfs (in-memory, auto-cleared on reboot, faster SSD-less writes)
  boot.tmp.useTmpfs = true;

  # Time zone
  time.timeZone = "Asia/Shanghai";

  # Internationalisation
  i18n.defaultLocale = "en_US.UTF-8";
  i18n.extraLocales = [
    "zh_CN.UTF-8/UTF-8"
    "zh_CN/GB2312"
    "zh_TW.UTF-8/UTF-8"
    "zh_TW.EUC-TW/EUC-TW"
    "zh_TW/BIG5"
    "ja_JP.UTF-8/UTF-8"
  ];

  # Keymap in X11
  services.xserver.xkb = {
    layout = "us";
    variant = "";
  };

  security.polkit.enable = true;

  # PAM service used by the astal auth library (astal-auth CLI / gi://AstalAuth)
  security.pam.services.astal-auth = { };

  nixpkgs.config.allowUnfree = true;

  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  services.upower.enable = host.upowerEnable;
  services.power-profiles-daemon.enable = host.upowerEnable;

  hardware.bluetooth.enable = true;

  hardware.amdgpu = {
    initrd.enable = true;
    opencl.enable = true;
  };

  # 无头机器上用不到的独显驱动会在 probe 阶段污染启动日志，甚至（命中驱动 bug 时）
  # 直接挂死，例如 nouveau 6.18.64+ 的 devinit 回归。用 host flag 显式拉黑。
  boot.blacklistedKernelModules = lib.optionals (host.blacklistNouveau or false) [ "nouveau" ];

  boot.extraModprobeConfig =
    if host.hostname == "maponixos" then
      ''
        options hid_apple fnmode=0
      ''
    else
      "";

  system.stateVersion = "24.11";
}
