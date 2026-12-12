{ lib, myvars, pkgs, ... }:
{
  imports =
    [
      ./hardware-configuration.nix
      ./optimus.nix
      ./windows-vm.nix
    ]
    # 本地未跟踪覆盖（hosts/<host>/local.nix，被 .gitignore 忽略）。
    # 用于只对这台机器生效、但不希望进仓库的调整（例如损坏硬件的规避）。
    # 注意：git 模式的 flake 不包含未跟踪文件，启用 local.nix 后重建请用
    # `--flake path:/etc/nixos#<主机>`，否则它会被静默忽略。
    ++ lib.optional (builtins.pathExists ./local.nix) ./local.nix;

  # ── 主机身份 ────────────────────────────────────────────────────────
  networking.hostName = myvars.hostname;

  # ── Intel CPU（Coffee Lake i7-8750H）与内核版本锁定 ─────────────────
  # 显式固定 6.18 LTS 内核：满足 6.14+ NTSYNC 需求，同时避免 nixpkgs 切换默认内核
  # 时与 GTX 1060（Pascal）闭源 legacy_580 驱动产生编译/兼容风险。
  boot.kernelPackages = pkgs.linuxPackages_6_18;
  boot.kernelModules = [ "kvm_intel" ];

  # ── Intel Wireless-AC 9462 (CNVi) 稳定性（仅本机网卡）────────────────
  # 该卡会在省电状态切换/漫游时反复出现 802.11 认证超时，严重时 iwlwifi
  # 固件 ADVANCED_SYSASSERT / NMI_INTERRUPT_LMAC_FATAL 崩溃（wlo1 直接
  # 消失，只能冷启动恢复）。9000 系列固件 API 46 已是最后一版、无法再
  # 升级，只能减少触发条件：关掉 NM 和驱动两层的 WiFi 省电，并让 iwlmvm
  # 常驻 active 电源档，避免固件反复进入低功耗状态。
  boot.extraModprobeConfig = ''
    options iwlwifi power_save=0 uapsd_disable=3
    options iwlmvm power_scheme=1
  '';

  environment.systemPackages = with pkgs; [
    powertop # 电源诊断
  ];

  services.thermald.enable = true; # Intel CPU 温度管理

  # ── TLP：常驻服务器化（电池保护 + 合盖不休眠） ────────────────
  services.tlp = {
    enable = true;
    settings = {
      # 目标：50% 开始充电、60% 停止。注意本机实测 `tlp-stat -b` 报
      # "Supported features: none available"，电池驱动不支持阈值，这两项
      # 目前是空操作（保留以便换电池或 BIOS 开放后再生效）。
      START_CHARGE_THRESH_BAT0 = 50;
      STOP_CHARGE_THRESH_BAT0 = 60;
      # 待机功耗优先（原为 balance_performance）
      CPU_ENERGY_PERF_POLICY_ON_AC = "power";
      CPU_ENERGY_PERF_POLICY_ON_BAT = "power";
      # 插电和电池供电时均禁用 USB 自动挂起，避免外接设备/USB 重定向异常。
      USB_AUTOSUSPEND = 0;
      # TLP 默认在电池模式下会打开 WiFi 省电，会加剧 9462 的认证超时/固件
      # 崩溃；与 NetworkManager、iwlwifi 模块参数保持一致，两种供电都关闭。
      WIFI_PWR_ON_AC = "off";
      WIFI_PWR_ON_BAT = "off";
    };
  };

  # 合盖与空闲/快捷键行为由 logind 管理；LID_CLOSE_ACTION 不是 TLP 的配置参数。
  services.logind.settings.Login = {
    HandleLidSwitch = "ignore";
    HandleLidSwitchExternalPower = "ignore";
    HandleLidSwitchDocked = "ignore";
    HandleSuspendKey = "ignore";
    HandleSuspendKeyLongPress = "ignore";
    HandleHibernateKey = "ignore";
    HandleHibernateKeyLongPress = "ignore";
    IdleAction = "ignore";
  };

  # 屏蔽全部睡眠/休眠 target，确保合盖、空闲、快捷键或上层调用均无法触发休眠。
  systemd.targets = {
    sleep.enable = false;
    suspend.enable = false;
    hibernate.enable = false;
    hybrid-sleep.enable = false;
    suspend-then-hibernate.enable = false;
  };

  # ── Noctalia 省电模式（笔记本） ─────────────────────────────────────
  home-manager.users.${myvars.username}.programs.noctalia.settings = {
    wallpaper.enabled = lib.mkForce false;
    desktop_widgets.enabled = lib.mkForce false;
  };

  # ── 模块开关 ─────────────────────────────────────────────────────────
  modules.desktop.hermes-access.enable = true;
  modules.desktop.ai-agent.enable = true;
  modules.desktop.first-run.enable = true;
  modules.desktop.noctalia.enable = true;
  modules.desktop.gaming.enable = true;

  # ── 内网访问放行：只允许 LAN 与 EasyTier 网段 ────────────────────
  # 服务本身仍监听 0.0.0.0（容器/主机网络各有各的原因），由防火墙
  # 限制来源；公网保持默认全拒（IPv6 未放行任何端口，同样全拒）。
  # 9001=Penpot，8888/9999=Hindsight：LAN + EasyTier。
  # 5900=wayvnc：VNC 协议默认明文，只放行 EasyTier（已加密的组网隧道）；
  # 局域网内请用 `ssh -L 5900:127.0.0.1:5900 admin@<笔记本>` 转发。
  networking.firewall.extraCommands = ''
    for net in 192.168.1.0/24 10.144.144.0/24; do
      for p in 9001 8888 9999; do
        iptables -A nixos-fw -p tcp -s "$net" --dport "$p" -j nixos-fw-accept
      done
    done
    iptables -A nixos-fw -p tcp -s 10.144.144.0/24 --dport 5900 -j nixos-fw-accept
  '';

  # ── 服务器模式用不到的常驻服务 ───────────────────────────────────
  # desktop-base 里是 mkDefault，主机层普通赋值即可覆盖。
  hardware.bluetooth.enable = false;
  services.printing.enable = false;
  services.fwupd.enable = false;
  networking.modemmanager.enable = false;

  # ── 低电量兜底：电池作 UPS，10% 且未接电时优雅停服务再关机 ────────
  # 睡眠 target 已全屏蔽，不能指望休眠；这里只做有序停机保护数据。
  systemd.services.battery-guard = {
    description = "Low-battery graceful shutdown for lid-closed server";
    serviceConfig.Type = "oneshot";
    script = ''
      # 电源设备名因机型而异（AC0/AC/ADP1/ACAD…），按 sysfs type 识别，
      # 避免名字对不上时脚本静默退出、保护形同虚设。
      cap=""
      for b in /sys/class/power_supply/*; do
        [ "$(cat "$b/type" 2>/dev/null)" = Battery ] || continue
        # 跳过无线鼠标/手柄等外设电池（scope=Device）
        [ "$(cat "$b/scope" 2>/dev/null)" = Device ] && continue
        cap=$(cat "$b/capacity" 2>/dev/null || echo "")
        break
      done
      online=""
      for a in /sys/class/power_supply/*; do
        [ "$(cat "$a/type" 2>/dev/null)" = Mains ] || continue
        online=$(cat "$a/online" 2>/dev/null || echo "")
        [ "$online" = 1 ] && break
      done
      case "$cap" in ""|*[!0-9]*) exit 0;; esac
      [ "$online" = "0" ] || exit 0
      [ "$cap" -le 10 ] || exit 0
      echo "battery ''${cap}% with AC offline: stopping user services"
      uid=$(${pkgs.coreutils}/bin/id -u ${myvars.username})
      ${pkgs.util-linux}/bin/runuser -u ${myvars.username} -- \
        env XDG_RUNTIME_DIR=/run/user/$uid \
            DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$uid/bus \
        systemctl --user stop penpot hindsight || true
      sleep 5
      systemctl poweroff
    '';
  };
  systemd.timers.battery-guard = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "2min";
      OnUnitActiveSec = "2min";
      AccuracySec = "30s";
    };
  };
}
