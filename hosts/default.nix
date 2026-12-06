hostname:
if hostname == "maponixos" then
  {
    screen = {
      w = 2560;
      h = 1440;
    };
    username = "mapomagpie";
    hostname = "maponixos";
    userDesc = "Mapo Magpie";
    userInitPass = "changepassword";
    openssh.authorizedKeys = {
      normal = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHujke7fBecvwbiBDr2FgV6clGXFDCxSeHxvK5Z0tQjv mapomagpie@kamonixos"
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMywQMgLZyIAOXH6iP0htnmIiyyT3/VOLyFkam2gULs3 mapomagpie@slavenixostwo"
      ];
      root = [ ];
    };
    git = {
      userName = "MapoMagpie";
      userEmail = "zsyjk@live.cn";
    };
    hardware = ./hardware-mapo.nix;
    upowerEnable = false;
    enable_ui = true;
    enable_ui_master = true;
    enable_game = true;
    enable_server = false;
  }
else if hostname == "slavenixos" then
  {
    screen = {
      w = 1920;
      h = 1080;
    };
    username = "mapomagpie";
    hostname = "slavenixos";
    userDesc = "Mapo Magpie Slave";
    userInitPass = "changepassword";
    openssh.authorizedKeys = {
      normal = [ "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHujke7fBecvwbiBDr2FgV6clGXFDCxSeHxvK5Z0tQjv mapomagpie@kamonixos" ];
      root = [ "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHujke7fBecvwbiBDr2FgV6clGXFDCxSeHxvK5Z0tQjv mapomagpie@kamonixos" ];
    };
    git = {
      userName = "MapoMagpie";
      userEmail = "zsyjk@live.cn";
    };
    hardware = ./hardware-slave.nix;
    upowerEnable = true;
    enable_ui = true;
    enable_ui_master = false;
    enable_game = false;
    enable_server = false;
  }
else if hostname == "slavenixostwo" then
  {
    screen = {
      w = 1920;
      h = 1080;
    };
    username = "mapomagpie";
    hostname = "slavenixostwo";
    userDesc = "Mapo Magpie Slave Two";
    userInitPass = "changepassword";
    openssh.authorizedKeys = {
      normal = [ "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHujke7fBecvwbiBDr2FgV6clGXFDCxSeHxvK5Z0tQjv mapomagpie@kamonixos" ];
      root = [ "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHujke7fBecvwbiBDr2FgV6clGXFDCxSeHxvK5Z0tQjv mapomagpie@kamonixos" ];
    };
    git = {
      userName = "MapoMagpie";
      userEmail = "zsyjk@live.cn";
    };
    hardware = ./hardware-slavetwo.nix;
    upowerEnable = true;
    # 无头服务器，唯一的 GPU 是没人用的 NVIDIA 卡。nouveau 在 6.18.64/6.18.65
    # 有 devinit 回归（gf100 preinit 在无显示引擎的 GPU 上读 VGA 寄存器 fault，
    # probe 阶段整机挂死），直接拉黑，不依赖内核版本。
    blacklistNouveau = true;
    enable_ui = false;
    enable_ui_master = false;
    enable_game = false;
    enable_server = true;
    enable_gateway = true;
  }
else
  { }
