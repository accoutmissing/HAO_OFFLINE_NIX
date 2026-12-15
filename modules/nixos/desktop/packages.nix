{ pkgs, ... }:
{
  environment.systemPackages = with pkgs; [
    qq
    wechat

    gimp
    inkscape
    krita
    blender
    font-manager

    obsidian

    nodejs
    python3
    podman-compose

    kitty

    adw-gtk3 # 供 Noctalia 同步 gtk-theme

    imv
    mpv
    pavucontrol

    localsend # 防火墙端口见 networking/localsend.nix

    thunar
    thunar-archive-plugin
    thunar-volman
    gvfs # 挂载/回收站
    tumbler # 缩略图

  ];
}
