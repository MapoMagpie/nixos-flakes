# 旁路网关：mihomo TProxy + 策略路由 + DNS 接管（文档：nixos-gateway/README.md）
# 前提：单网卡（LAN/WAN 同口），局域网客户端的「网关」和「DNS」都指向本机。
#
# 相对参考实现（nixos-gateway/mihomo-gateway.nix）的差异：
#   1. 同时代理 IPv4 / IPv6（inet 表天然覆盖两族，v6 用独立策略路由表 101）。
#   2. mihomo 配置放在 ~/.config/mihomo/config.yaml，不进 nix store：
#      改配置只要 `systemctl restart mihomo`，不用 rebuild。
#   3. 不用 services.mihomo：它的 PrivateUsers / RestrictAddressFamilies 会让
#      IP_TRANSPARENT 拿不到 host netns 的 CAP_NET_ADMIN，TProxy 起不来。
#   4. 额外发 IPv6 RA（radvd，默认路由 high 优先级 + RDNSS），让只能静态配 v4
#      的设备（Android）也能把 v6 网关/DNS 指向本机，见第 8 节。只用 unicast
#      发给 raClients 里登记过的客户端（光猫的有线口会吞掉组播 RA）。
#
# 下面 let 里的常量必须与 config.yaml 对齐（tproxy-port / routing-mark /
# fake-ip-range / fake-ip-range6 / ipv6 / dns.listen），否则规则和 mihomo 对不上。

{
  config,
  pkgs,
  lib,
  host,
  ...
}:

let
  # ===== 按实际情况修改 =====
  lanIfaces = [ "enp2s0" ]; # 局域网网卡；[] = 不限制接口
  # RA 用的固定 link-local：radvd 的 RA 源地址和 RDNSS 都用它，所以客户端的
  # 默认路由（via）和 DNS 地址也都指向它 —— 必须稳定。
  # 不取接口上的第一个 ll：那是 NM 生成的 RFC 7217 隐私地址，NM secret_key
  # 丢失 / 重装系统就会变，写死在别处的网关/DNS 会静默失效（这次踩的坑）。
  # 避开光猫的 fe80::1，也避开 fe80::2 / fe80::1:1 这类设备默认值。
  lanLl = "fe80::b1";
  # 只向这些客户端发 RA（radvd 的 clients{}：不再组播，改为逐个单播）。
  # 光猫的 RA 仍旧组播、仍负责分配前缀/地址；本机只负责「高优先级默认路由 + DNS」。
  # 不在列表里的设备不会断网，只是继续走光猫（medium 路由），即不经过代理。
  # 注意：这里写的是客户端的 link-local，必须稳定；设备重装/重置网络/NM
  # secret_key 丢失后会变（手机会因「随机 MAC」而变），变了就得改这里。
  raClients = [
    "fe80::b76a:a753:398b:797d"
    "fe80::ecf2:49ff:feeb:6d69"
    "fe80::f582:a6a5:8882:61cc"
    "fe80::9ed1:45f6:a3db:c5f7"
  ];
  # clients{} 块：只单播给 raClients 里的地址、**不再组播**。
  # 空列表时整块省略 → 退回普通的组播 RA。
  raClientsConf = lib.optionalString (raClients != [ ]) ("  clients {\n" + lib.concatMapStringsSep "\n" (c: "    ${c};") raClients + "\n  };\n");
  # radvd 配置是静态的（lanLl / raClients 都是编译期常量），所以直接进 store；
  # 想知道实际通告了什么，cat 一下这个路径就行，journal 里也会打印它。
  raConf = pkgs.writeText "radvd.conf" ''
    interface ${lib.head lanIfaces} {
      AdvSendAdvert on;
      AdvDefaultPreference high;
      AdvDefaultLifetime 300;
      AdvManagedFlag off;
      AdvOtherConfigFlag off;
      AdvHomeAgentFlag off;
      AdvSourceLLAddress on;
      AdvRASolicitedUnicast on;
      AdvRASrcAddress {
        ${lanLl};
      };
      AdvLinkMTU 0;
      MinRtrAdvInterval 40;
      MaxRtrAdvInterval 100;
      RDNSS ${lanLl} {
        AdvRDNSSLifetime 300;
      };
    ${raClientsConf}};
  '';
  lanSubnets = [
    "192.168.1.0/24"
    "192.168.10.0/24"
  ]; # 局域网 v4 网段；[] = 不限制源地址
  # 局域网 v6 前缀刻意留 null：光猫 PD 的前缀会变（首选期 2 天），写死后一旦换
  # 前缀，v6 规则会静默失效（客户端 v6 全部绕过代理）。单网卡下靠 lanIfaces 即可。
  lanSubnet6 = null;

  tproxyPort = 7893; # TProxy（TCP+UDP，v4/v6 共用）
  dnsPort = 1053; # mihomo DNS（避开 systemd-resolved 的 53）
  # apiPort = 9090; # 面板 / RESTful API
  # httpPort = 7890; # mixed-port，给不便改网关的设备手动填代理

  tproxyMark = "0x162"; # TProxy 标记（配合 ip rule），= 354
  routingMark = "0x164"; # mihomo 自身出站标记（防回环），= 356
  routeTable = 100; # v4 策略路由表
  routeTable6 = 101; # v6 策略路由表（必须与 v4 分开）

  fakeIpRange = "198.18.0.0/15"; # = config.yaml 的 fake-ip-range
  fakeIpRange6 = "2001:2::/48"; # = config.yaml 的 fake-ip-range6

  # 端口白名单：目的地址不在 fake-ip 段内时，只有这些端口才进 mihomo。
  # 想让 IP 直连的应用（游戏/语音/P2P）也走代理，就扩大或清空这个列表。
  extraPorts = [
    80
    443
    8080
    8443
  ];

  bypassMacs = [ ]; # 完全不走代理的设备 MAC（如 "aa:bb:cc:dd:ee:ff"，不加引号）

  # 是否也劫持 v6:53。开启前必须把 config.yaml 的 dns.listen 改成双栈（":1053"），
  # 否则 v6 客户端 DNS 会被 RST。
  hijackDns6 = true;

  # ===== 配置路径 =====
  userHome = config.users.users.${host.username}.home;
  configFile = "${userHome}/.config/mihomo/config.yaml";

  # ===== 规则片段 =====
  ifaceRule = lib.optionalString (lanIfaces != [ ]) (lib.concatMapStringsSep "\n  " (i: "iifname != \"${i}\" return") lanIfaces);

  lanRule4 = lib.optionalString (lanSubnets != [ ]) "meta nfproto ipv4 ip saddr != { ${lib.concatStringsSep ", " lanSubnets} } return";

  lanRule6 = lib.optionalString (lanSubnet6 != null) "meta nfproto ipv6 ip6 saddr != { ${lanSubnet6} } return";

  bypassMacRule = lib.optionalString (bypassMacs != [ ]) ("ether saddr { ${lib.concatStringsSep ", " bypassMacs} } return");

  portList = "{ " + lib.concatStringsSep ", " (map toString extraPorts) + " }";
  portRule = lib.optionalString (extraPorts != [ ]) (
    lib.concatStringsSep "\n  " [
      "# fake-ip 目的地址无条件进 mihomo；否则必须端口在白名单内"
      "ip daddr != { ${fakeIpRange} } tcp dport != ${portList} return"
      "ip daddr != { ${fakeIpRange} } udp dport != ${portList} return"
      "ip6 daddr != { ${fakeIpRange6} } tcp dport != ${portList} return"
      "ip6 daddr != { ${fakeIpRange6} } udp dport != ${portList} return"
    ]
  );

  dns6Rule = lib.optionalString (!hijackDns6) "meta nfproto ipv6 return";

  # 开了 v6 转发后内核不再处理 RA，accept_ra=2 才能拿到 v6 地址 / 默认路由
  acceptRa = lib.listToAttrs (map (i: lib.nameValuePair "net.ipv6.conf.${i}.accept_ra" 2) lanIfaces);

  mihomoRuleset = ''
    # 链 1：决定「谁进 mihomo」。priority mangle(-150) 早于 dstnat(-100)，先跑。
    # 规则顺序即优先级，命中 return 就回到内核转发路径（直连）。
    # 注意：'tproxy' 是 nft 保留字，所以链名用 tp_in。
    chain tp_in {
      type filter hook prerouting priority mangle; policy accept;

      udp dport 53 return # DNS 交给下面的 dns 链
      tcp dport 53 return

      meta mark ${routingMark} return # mihomo 自己的出站，防回环

      ip daddr { 0.0.0.0/8, 10.0.0.0/8, 127.0.0.0/8, 100.64.0.0/10,
                 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16,
                 224.0.0.0/4, 240.0.0.0/4 } return # 保留地址直连

      # v6 保留地址直连；ULA 直连，但若 fake-ip6 取在 ULA 内仍要豁免（当前
      # fakeIpRange6 不在 fc00::/7 里，这条 != 恒真，等价于 ULA 全部直连）
      ip6 daddr { ::1/128, fe80::/10, ff00::/8 } return
      ip6 daddr fc00::/7 ip6 daddr != { ${fakeIpRange6} } return

      ${lanRule4}
      ${lanRule6}
      ${ifaceRule}
      ${bypassMacRule}
      ${portRule}

      meta l4proto { tcp, udp } meta mark set ${tproxyMark} tproxy to :${toString tproxyPort} accept
    }

    # 链 2：把客户端发往任意地址的 53 重定向到 mihomo DNS
    chain dns {
      type nat hook prerouting priority dstnat; policy accept;

      udp dport != 53 return
      tcp dport != 53 return
      meta mark ${routingMark} return
      ${lanRule4}
      ${ifaceRule}
      ${dns6Rule}

      # redirect 必须紧跟在 L4 协议匹配之后（nft 静态检查要求）
      udp dport 53 redirect to :${toString dnsPort}
      tcp dport 53 redirect to :${toString dnsPort}
    }
  '';
in
{
  boot.kernelModules = [
    "nft_tproxy"
    "nf_conntrack"
  ];

  boot.kernel.sysctl = {
    # 旁路网关必须转发，否则被 return 掉的流量会被直接丢弃
    "net.ipv4.ip_forward" = 1;
    "net.ipv6.conf.all.forwarding" = 1;

    # TProxy socket 绑定非本机地址，strict rp_filter 会丢包
    "net.ipv4.conf.all.rp_filter" = 2;
    "net.ipv4.conf.default.rp_filter" = 2;
  }
  // acceptRa;

  networking.nftables.enable = lib.mkDefault true;

  networking.firewall = {
    enable = true; # 保留 input 保护（挡住来自 WAN 的 7890/9090）
    checkReversePath = false; # 避免 nixos-fw 的 rpfilter 误丢 tproxy 包
    filterForward = false; # 旁路网关必须放行全部转发

    # 关键（尤其 v6）：被 tproxy 接管的包、以及被 dns 链 redirect 到 :1053 的包，
    # 最后都会走 input 链。network.nix 里的放行规则只写了 `ip saddr`（v4），
    # v6 会被 nixos-fw 默认策略丢掉 —— 表现为「v6 DNS 静默超时 / v6 代理不通」。
    # 这里按接口信任整个 LAN（v4/v6 同时生效），也避免依赖会变的 v6 前缀。
    trustedInterfaces = lanIfaces;
  };

  environment.systemPackages = with pkgs; [
    mihomo # 方便本机用 `mihomo -t` 校验配置
    nftables
    iproute2
    conntrack-tools
    bind.dnsutils
    radvd # radvdump：看光猫和本机发的 RA
    tcpdump
  ];

  networking.nftables.tables.mihomo = {
    family = "inet";
    content = mihomoRuleset;
  };

  # TProxy 不改包，目标地址不是本机时正常 FIB 只会转发出去；
  # 打上 fwmark 后用 local 路由让内核把它当作 input 交给 socket。
  systemd.services.mihomo-tproxy-route = {
    description = "Policy routing for mihomo TPROXY (fwmark ${tproxyMark} -> table ${toString routeTable}/${toString routeTable6})";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [
      "network-online.target"
      "nftables.service"
    ];

    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };

    script = ''
      set -e
      ${pkgs.iproute2}/bin/ip -4 rule del fwmark ${tproxyMark} table ${toString routeTable} 2>/dev/null || true
      ${pkgs.iproute2}/bin/ip -4 rule add fwmark ${tproxyMark} table ${toString routeTable}
      ${pkgs.iproute2}/bin/ip -4 route replace local default dev lo table ${toString routeTable}

      ${pkgs.iproute2}/bin/ip -6 rule del fwmark ${tproxyMark} table ${toString routeTable6} 2>/dev/null || true
      ${pkgs.iproute2}/bin/ip -6 rule add fwmark ${tproxyMark} table ${toString routeTable6}
      ${pkgs.iproute2}/bin/ip -6 route replace local default dev lo table ${toString routeTable6}
    '';

    preStop = ''
      ${pkgs.iproute2}/bin/ip -4 rule del fwmark ${tproxyMark} table ${toString routeTable} 2>/dev/null || true
      ${pkgs.iproute2}/bin/ip -4 route flush table ${toString routeTable} 2>/dev/null || true
      ${pkgs.iproute2}/bin/ip -6 rule del fwmark ${tproxyMark} table ${toString routeTable6} 2>/dev/null || true
      ${pkgs.iproute2}/bin/ip -6 route flush table ${toString routeTable6} 2>/dev/null || true
    '';
  };

  users.groups.mihomo = { };
  users.users.mihomo = {
    isSystemUser = true;
    group = "mihomo";
    home = "/var/lib/mihomo";
  };

  # 注意三条约束：
  #   - IP_TRANSPARENT 需要 CAP_NET_ADMIN，所以不能设 NoNewPrivileges = true；
  #   - 不能设 PrivateUsers = true，否则拿不到 host netns 的 capability；
  #   - 配置文件在家目录，ProtectHome 只能 read-only（且靠 LoadCredential 读取）。
  systemd.services.mihomo = {
    description = "mihomo (Clash.Meta) transparent proxy for bypass gateway";
    wants = [ "network-online.target" ];
    after = [
      "network-online.target"
      "nftables.service"
      "mihomo-tproxy-route.service"
    ];
    requires = [ "mihomo-tproxy-route.service" ];
    wantedBy = [ "multi-user.target" ];

    serviceConfig = {
      Type = "simple";
      User = "mihomo";
      Group = "mihomo";

      # 配置由 PID1 读取后以 credential 交给服务，所以 0600 也能用；
      # 改完配置执行：systemctl restart mihomo
      LoadCredential = "config.yaml:${configFile}";
      ExecStart = "${pkgs.mihomo}/bin/mihomo -d /var/lib/mihomo -f %d/config.yaml -ext-ui ${pkgs.metacubexd}";
      ExecStartPre = "${pkgs.coreutils}/bin/mkdir -p /var/lib/mihomo/ruleset /var/lib/mihomo/providers";

      Restart = "always";
      RestartSec = 3;
      LimitNOFILE = 65535;

      AmbientCapabilities = [
        "CAP_NET_ADMIN"
        "CAP_NET_RAW"
      ];
      CapabilityBoundingSet = [
        "CAP_NET_ADMIN"
        "CAP_NET_RAW"
      ];
      StateDirectory = "mihomo";
      StateDirectoryMode = "0750";

      ProtectSystem = "strict";
      ProtectHome = "read-only";
      PrivateTmp = true;
      ProtectClock = true;
      ProtectControlGroups = true;
      ProtectKernelLogs = true;
      ProtectKernelModules = true;
      ProtectKernelTunables = true;
      ProtectHostname = true;
      RestrictRealtime = true;
      RestrictSUIDSGID = true;
      LockPersonality = true;
      RestrictAddressFamilies = [
        "AF_INET"
        "AF_INET6"
        "AF_UNIX"
        "AF_NETLINK"
      ];
      SystemCallArchitectures = "native";
      UMask = "0077";
    };
  };

  # 面板：http://<本机 LAN IP>:${toString apiPort}/ui（external-controller 见 config.yaml）
  # 本机进程走 output，不会被劫持；想代理本机流量见 README 附录 B，或设
  # http_proxy=http://127.0.0.1:${toString httpPort}。

  # ================= 7. 本机自身的 DNS：DoT 防污染 =================
  # 旁路网关自己的解析走 systemd-resolved + DoT（TCP 853），既不经过 mihomo、
  # 也不受运营商对明文 53 的投毒影响 —— github.com / githubusercontent.com
  # 这类常被解析到错误 IP 的域名，在本机上直接拿到真实地址，git / curl 无需代理。
  # （局域网客户端的 DNS 仍由 mihomo:1053 接管，见上面的 chain dns）
  services.resolved = {
    enable = true;
    settings.Resolve = {
      DNS = [
        "223.5.5.5#dns.alidns.com"
        "1.12.12.12#dot.pub"
        "1.1.1.1#cloudflare-dns.com"
      ];
      # 严格模式：绝不退回到明文 53（否则等于没防污染）。
      # 三个服务器都不可达时本机完全无法解析 —— 这比静默被投毒更好排查。
      DNSOverTLS = "yes";
      # 全局默认路由：所有域名都走上面三个 DoT，不用链路下发的域名
      Domains = [ "~." ];
      # 想开 DNSSEC 就取消注释；个别国内域名 DNSSEC 配错会导致解析失败
      # DNSSEC = "allow-downgrade";
    };
  };

  # 坑：services.resolved 默认把 NM 的 DNS 模式设成 systemd-resolved，
  # 但 NM 仍会把 DHCP 下发的（可能被污染的）DNS 作为「链路级默认路由」交给
  # resolved，而链路级设置优先于上面的全局 DoT —— 结果就是投毒照样生效。
  # 强制 "none" 后 NM 不再触碰 DNS，本机解析只认 resolved.conf 里的 DoT。
  networking.networkmanager.dns = lib.mkForce "none";

  # ================= 8. IPv6 旁路网关：RA（默认路由 + RDNSS） =================
  # Android 只能静态配 v4，没法指定 v6 网关/DNS。所以由本机用 radvd 广播：
  #   - AdvDefaultPreference high：RFC 4191 的 Prf 字段，比光猫（通常 medium）高，
  #     支持该扩展的设备会优先把本机当 v6 默认路由；
  #   - RDNSS：把本机的 link-local 作为 v6 DNS 广告出去（Android 只认 RA 里的
  #     DNS，不支持 DHCPv6）；
  #   - 不发 PIO：地址前缀仍由光猫的 RA 分配，本机只接管「路由 + DNS」，
  #     光猫换前缀 / 本机重启都不需要同步任何东西。
  #
  # 两套 RA 共存（多路由器是 RFC 4861 的正常场景）。
  # `systemctl stop mihomo-ipv6-ra` 即整体回退到光猫当网关。
  #
  # clients{} = 只单播给 raClients 里那几个地址，**不再发组播**。
  # 这么做的原因：光猫的有线 LAN 口会吞掉从有线口进来的 RA（组播），PC 一直
  # 收不到本机的 RA；而单播这条路实测完全通。
  # 代价：新设备默认拿不到高优先级路由（仍从光猫拿到地址 + medium 路由，能上网，
  # 只是不走代理）；想允许未登记设备「主动问就回」，加 UnrestrictedUnicast on。
  #
  # RDNSS / RA 源地址用**固定的** link-local（lanLl），不用全局地址、也不依赖
  # 接口上那个由 NM 生成的隐私 ll：全局地址随 PD 前缀变；隐私 ll 随 NM 的
  # secret_key 变。两者都会让「客户端已学到/写死的网关和 DNS」静默失效。
  # 接口上会同时有两个 ll，所以必须显式 AdvRASrcAddress，否则 radvd 取
  # 「第一个 ll」的顺序不可控，而 RA 的源地址就是客户端默认路由的网关。
  # 配置本身是静态的（见 raConf），要确认实际通告内容直接 cat store 里那份。
  #
  # 注意：服务是「等待就绪 → 开始广告」的循环，**缺条件时不会失败退出**：
  # 一个非关键服务失败会让 `nixos-rebuild switch` 整体回退（switch-to-configuration
  # 返回 4），而光猫的 RA 又常常比 multi-user.target 晚，所以宁可挂着等。
  # 固定 ll 靠 timer 定期 replace 兜底：NM 重连、内核清理、手滑删地址都可能让
  # 它消失，而它一没，radvd 就会禁用该接口（客户端的 high 优先级默认路由
  # 和 RDNSS 跟着失效，静默）。replace 幂等，已存在时是无操作。
  systemd.services.ipv6-lan-link-local = lib.mkIf (lanIfaces != [ ]) {
    description = "Fixed IPv6 link-local ${lanLl} on the LAN interface";
    wantedBy = [ "multi-user.target" ];
    after = [ "network.target" ];
    serviceConfig = {
      Type = "oneshot";
      ExecStart = pkgs.writeShellScript "ipv6-lan-link-local" ''
        set -u
        ll=${lib.escapeShellArg "${lanLl}/64"}
        ip=${pkgs.iproute2}/bin/ip
        for iface in ${lib.escapeShellArgs lanIfaces}; do
          $ip -6 addr replace "$ll" dev "$iface" noprefixroute || true
          $ip -6 -o addr show dev "$iface" scope link | ${pkgs.gnugrep}/bin/grep -F "$ll" || true
        done
      '';
    };
  };
  systemd.timers.ipv6-lan-link-local = lib.mkIf (lanIfaces != [ ]) {
    description = "Keep ${lanLl} on the LAN interface";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "20s";
      OnUnitActiveSec = "5min";
      Unit = "ipv6-lan-link-local.service";
    };
  };

  systemd.services.mihomo-ipv6-ra = lib.mkIf (lanIfaces != [ ]) {
    description = "IPv6 RA for the LAN (high-preference default route + RDNSS)";
    wantedBy = [ "multi-user.target" ];
    wants = [
      "network-online.target"
      "ipv6-lan-link-local.service" # 先有 lanLl，radvd 才能把它当源地址
    ];
    # 等 mihomo（DNS）与 nftables（dns 重定向）就绪，否则客户端切过来会解析失败
    after = [
      "network-online.target"
      "ipv6-lan-link-local.service"
      "mihomo.service"
      "nftables.service"
    ];

    serviceConfig = {
      Type = "simple";
      RuntimeDirectory = "radvd"; # 放 radvd.pid
      # 地址/默认路由都来自光猫的 RA，可能晚于 network-online.target；
      # 没就绪就循环等待（不 exit，否则激活会失败），就绪后再开始广告。
      ExecStart = pkgs.writeShellScript "gateway-radvd" ''
        set -u
        iface=${lib.escapeShellArg (lib.head lanIfaces)}
        ip=${pkgs.iproute2}/bin/ip
        ll=${lib.escapeShellArg lanLl}
        conf=${raConf}

        getaddr() {
          $ip -6 -o addr show dev "$iface" scope "$1" 2>/dev/null \
            | ${pkgs.gnused}/bin/sed -n 's|.*inet6 \([^/]*\)/.*|\1|p' \
            | ${pkgs.coreutils}/bin/head -n1 || true
        }
        getconf() {
          ${pkgs.coreutils}/bin/cat "/proc/sys/net/ipv6/conf/$iface/$1" 2>/dev/null || echo "?"
        }
        # 固定 ll 是否已在且已通过 DAD（tentative 时 radvd 会拒绝用它当源）
        ll_ready() {
          $ip -6 -o addr show dev "$iface" 2>/dev/null \
            | ${pkgs.gnugrep}/bin/grep -E "inet6 $ll/64 " \
            | ${pkgs.gnugrep}/bin/grep -qv tentative
        }

        # 内核在 forwarding=1 时默认忽略 RA（accept_ra<2 就拿不到全局地址），
        # 而 NetworkManager 每次重连都可能把 accept_ra 改回 0/1，所以每轮重校一次。
        tries=0
        while :; do
          if [ -w "/proc/sys/net/ipv6/conf/$iface/accept_ra" ]; then
            echo 2 > "/proc/sys/net/ipv6/conf/$iface/accept_ra" 2>/dev/null || true
          fi
          # 兜底：ipv6-lan-link-local.timer 会周期补，这里保证 radvd 起来前一定有
          $ip -6 addr replace "$ll"/64 dev "$iface" noprefixroute 2>/dev/null || true

          glob=$(getaddr global)
          route=$($ip -6 route show default 2>/dev/null || true)
          if [ -n "$glob" ] && ll_ready && [ -n "$route" ]; then
            break
          fi

          tries=$((tries + 1))
          if [ -n "$glob" ]; then a="global ok"; else a="NO global address"; fi
          if ll_ready; then b="ll $ll ok"; else b="ll $ll NOT ready"; fi
          if [ -n "$route" ]; then c="default ok"; else c="NO default route"; fi
          echo "mihomo-ipv6-ra: waiting on $iface (#$tries): $a, $b, $c, accept_ra=$(getconf accept_ra) forwarding=$(getconf forwarding) disable_ipv6=$(getconf disable_ipv6)" >&2
          if [ "$tries" -le 2 ]; then
            $ip -6 addr show dev "$iface" >&2 2>/dev/null || true
            $ip -6 route show default >&2 2>/dev/null || true
          fi
          ${pkgs.coreutils}/bin/sleep 15
        done

        echo "advertising to ${toString (lib.length raClients)} client(s): default route via $ll (global $glob), RDNSS $ll; conf=$conf" >&2
        exec ${pkgs.radvd}/bin/radvd -n -C "$conf" -m stderr -p /run/radvd/radvd.pid
      '';
      Restart = "always";
      RestartSec = 15;
    };
  };
}
