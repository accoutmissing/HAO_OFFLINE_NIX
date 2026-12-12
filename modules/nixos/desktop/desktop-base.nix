{ config, lib, pkgs, myvars, ... }:
{
  # ── Display Manager（greetd 图形登录） ────────────────────────────
  services.greetd.enable = lib.mkDefault true;
  # Noctalia Greeter 作为原生 Wayland 登录器（自动填充 greetd.settings.default_session；
  # 替代旧版 cage + GTK4 ReGreet，消除空闲死锁并统一 Noctalia 视觉体系）
  services.displayManager.noctalia-greeter.enable = lib.mkDefault true;
  # greetd/greeter 异常退出后自动拉起，否则只能停在黑屏 tty 等 SSH 救援。
  # （用户会话正常退出由 greetd 自己回到 greeter，与这里的崩溃重启无关。）
  services.greetd.restart = true;

  # 防呆：wlroots 的 WLR_DRM_DEVICES 以冒号分隔，每段必须是 /dev 下的绝对
  # 路径；by-path 名称自带冒号，写进来会让 greeter 一个 GPU 都打不开。
  assertions =
    let
      drm = config.systemd.services.greetd.environment.WLR_DRM_DEVICES or null;
    in
    [
      {
        assertion = drm == null
          || lib.all (p: lib.hasPrefix "/dev/" p && !(lib.hasInfix "by-path" p))
          (lib.splitString ":" drm);
        message = "WLR_DRM_DEVICES is colon-separated; use a colon-free udev alias instead of ${toString drm}";
      }
    ];

  # greeter 用户需要 video/render 组权限以访问 DRM/GBM 设备节点
  users.users.greeter = {
    isSystemUser = true;
    extraGroups = [ "video" "render" ];
  };

  # ── 显示服务器 ──────────────────────────────────────────────────────
  programs.niri.enable = true; # Niri 窗口管理器
  # Niri 按需自动启动 Xwayland Satellite，供 Steam 等 X11 程序使用。
  environment.systemPackages = [ pkgs.xwayland-satellite ];

  # Wayland 必需
  programs.dconf.enable = true;
  xdg.portal = {
    enable = true;
    xdgOpenUsePortal = true;
    extraPortals = with pkgs; [
      xdg-desktop-portal-gnome # niri 官方推荐 screencast 后端
      xdg-desktop-portal-gtk # 文件选择器
      xdg-desktop-portal-wlr # wlroots screencast 备选
    ];
  };

  # ── polkit agent（GUI 提权弹窗，virt-manager/flatpak 等需要） ──
  systemd.user.services.polkit-niri = {
    description = "polkit agent for Niri";
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    serviceConfig.ExecStart = "${pkgs.lxqt.lxqt-policykit}/bin/lxqt-policykit-agent";
  };

  # ── 输入法（Fcitx5 + Rime） ────────────────────────────────────────
  i18n.inputMethod = {
    # 24.11 起 `enabled = "fcitx5"` 更名为 enable + type
    enable = true;
    type = "fcitx5";
    fcitx5.addons = with pkgs; [
      fcitx5-rime
      qt6Packages.fcitx5-chinese-addons
      fcitx5-material-color
    ];
  };

  # 输入法组：键盘 + 拼音（Ctrl+Space 切换）。
  # 安装器默认只生成 keyboard-us，这里用 Home Manager 固化中文输入法。
  home-manager.users.${myvars.username}.xdg.configFile."fcitx5/profile" = {
    force = true;
    text = ''
      [Groups/0]
      # Group Name
      Name=Default
      # Layout
      Default Layout=us
      # Default Input Method
      DefaultIM=keyboard-us

      [Groups/0/Items/0]
      # Name
      Name=keyboard-us
      # Layout
      # Layout=

      [Groups/0/Items/1]
      # Name
      Name=pinyin
      # Layout
      # Layout=

      [GroupOrder]
      0=Default
    '';
  };

  # ── 音频（PipeWire） ────────────────────────────────────────────────
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    wireplumber.enable = true;
  };
  security.rtkit.enable = true;

  # ── 蓝牙 ────────────────────────────────────────────────────────────
  hardware.bluetooth.enable = lib.mkDefault true;

  # ── 打印 ────────────────────────────────────────────────────────────
  services.printing.enable = lib.mkDefault true;

  # ── 电源管理 ────────────────────────────────────────────────────────
  powerManagement.enable = true;

  # ── 硬件维护 ────────────────────────────────────────────────────────
  services.fstrim.enable = true; # NVMe SSD 定期 TRIM
  # 两台主机都是单 NVMe + Btrfs：每月 scrub 校验数据/元数据校验和，
  # 尽早发现静默损坏（单盘无法自愈，但能在备份还有效时报警）。
  services.btrfs.autoScrub = {
    enable = true;
    interval = "monthly";
    fileSystems = [ "/" ];
  };
  # NVMe SMART 健康监控（介质错误、剩余寿命、温度告警写入 journal）。
  services.smartd = {
    enable = true;
    autodetect = true;
  };
  services.fwupd.enable = lib.mkDefault true; # LVFS 固件更新（主板/SSD）

  # ── Flatpak ─────────────────────────────────────────────────────────
  services.flatpak.enable = true;
}
