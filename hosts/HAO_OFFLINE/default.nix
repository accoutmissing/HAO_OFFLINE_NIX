{ lib, myvars, pkgs, ... }:
{
  imports =
    [
      ./hardware-configuration.nix
      ./optimus.nix
      ./windows-vm.nix
    ]
    # 未跟踪的本机覆盖。git 模式的 flake 会静默忽略它，须用 `--flake path:/etc/nixos#<主机>` 重建。
    ++ lib.optional (builtins.pathExists ./local.nix) ./local.nix;

  networking.hostName = myvars.hostname;

  # 固定 6.18 LTS：需要 6.14+ 的 NTSYNC，且避免默认内核变动与 Pascal legacy_580 驱动不兼容
  boot.kernelPackages = pkgs.linuxPackages_6_18;
  boot.kernelModules = [ "kvm_intel" ];

  # Wireless-AC 9462 在省电切换时认证超时乃至固件崩溃（wlo1 消失，需冷启动），
  # 固件已无更新，只能在驱动/NM/TLP 各层关闭 WiFi 省电。
  boot.extraModprobeConfig = ''
    options iwlwifi power_save=0 uapsd_disable=3
    options iwlmvm power_scheme=1
  '';

  environment.systemPackages = with pkgs; [
    powertop # 电源诊断
  ];

  services.thermald.enable = true; # Intel CPU 温度管理

  services.tlp = {
    enable = true;
    settings = {
      # 本机电池驱动不支持阈值，目前为空操作；保留以备换电池或 BIOS 开放
      START_CHARGE_THRESH_BAT0 = 50;
      STOP_CHARGE_THRESH_BAT0 = 60;
      CPU_ENERGY_PERF_POLICY_ON_AC = "power";
      CPU_ENERGY_PERF_POLICY_ON_BAT = "power";
      # 避免外接设备 / USB 重定向异常
      USB_AUTOSUSPEND = 0;
      # TLP 默认电池模式开 WiFi 省电，会触发上面的 9462 问题
      WIFI_PWR_ON_AC = "off";
      WIFI_PWR_ON_BAT = "off";
    };
  };

  # 合盖常驻服务器：合盖行为由 logind 管理，不是 TLP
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

  systemd.targets = {
    sleep.enable = false;
    suspend.enable = false;
    hibernate.enable = false;
    hybrid-sleep.enable = false;
    suspend-then-hibernate.enable = false;
  };

  # Noctalia 省电
  home-manager.users.${myvars.username}.programs.noctalia.settings = {
    wallpaper.enabled = lib.mkForce false;
    desktop_widgets.enabled = lib.mkForce false;
  };

  modules.desktop.hermes-access.enable = true;
  modules.desktop.ai-agent.enable = true;
  modules.desktop.first-run.enable = true;
  modules.desktop.noctalia.enable = true;
  modules.desktop.gaming.enable = true;

  # 服务监听 0.0.0.0，由防火墙按来源放行（9001 Penpot，8888/9999 Hindsight）。
  # VNC 默认明文，5900 只放行加密的 EasyTier；局域网请用 ssh -L 转发。
  networking.firewall.extraCommands = ''
    for net in 192.168.1.0/24 10.144.144.0/24; do
      for p in 9001 8888 9999; do
        iptables -A nixos-fw -p tcp -s "$net" --dport "$p" -j nixos-fw-accept
      done
    done
    iptables -A nixos-fw -p tcp -s 10.144.144.0/24 --dport 5900 -j nixos-fw-accept
  '';

  # 服务器模式用不到
  hardware.bluetooth.enable = false;
  services.printing.enable = false;
  services.fwupd.enable = false;
  networking.modemmanager.enable = false;

  # 电池当 UPS：睡眠已屏蔽，低于 10% 且断电时有序停服务再关机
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
