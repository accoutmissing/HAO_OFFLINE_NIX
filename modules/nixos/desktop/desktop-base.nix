{ config, lib, pkgs, myvars, ... }:
{
  services.greetd.enable = lib.mkDefault true;
  services.displayManager.noctalia-greeter.enable = lib.mkDefault true;
  # 否则 greeter 崩溃后只能停在黑屏 tty 等 SSH 救援
  services.greetd.restart = true;

  # WLR_DRM_DEVICES 以冒号分隔，含冒号的 by-path 名会让 greeter 打不开任何 GPU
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

  users.users.greeter = {
    isSystemUser = true;
    extraGroups = [ "video" "render" ];
  };

  programs.niri.enable = true;
  # Niri 按需启动它，供 Steam 等 X11 程序使用
  environment.systemPackages = [ pkgs.xwayland-satellite ];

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

  # GUI 提权弹窗（virt-manager / flatpak 等需要）
  systemd.user.services.polkit-niri = {
    description = "polkit agent for Niri";
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    serviceConfig.ExecStart = "${pkgs.lxqt.lxqt-policykit}/bin/lxqt-policykit-agent";
  };

  i18n.inputMethod = {
    enable = true;
    type = "fcitx5";
    fcitx5.addons = with pkgs; [
      fcitx5-rime
      qt6Packages.fcitx5-chinese-addons
      fcitx5-material-color
    ];
  };

  # 默认只生成 keyboard-us，这里固化拼音（Ctrl+Space 切换）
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

  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    wireplumber.enable = true;
  };
  security.rtkit.enable = true;

  # 可选服务用 mkDefault，主机层可直接覆盖
  hardware.bluetooth.enable = lib.mkDefault true;
  services.printing.enable = lib.mkDefault true;

  powerManagement.enable = true;

  services.fstrim.enable = true;
  # 单盘 Btrfs 无法自愈，但能趁备份仍有效时发现静默损坏
  services.btrfs.autoScrub = {
    enable = true;
    interval = "monthly";
    fileSystems = [ "/" ];
  };
  services.smartd = {
    enable = true;
    autodetect = true;
  };
  services.fwupd.enable = lib.mkDefault true;

  services.flatpak.enable = true;
}
