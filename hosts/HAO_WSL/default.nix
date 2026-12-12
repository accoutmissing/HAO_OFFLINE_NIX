# Windows WSL2 上的 NixOS。NixOS 不在 `wsl --install` 列表里，须用 tarball 导入：
#   1) 从 https://github.com/nix-community/NixOS-WSL/releases 下载 nixos.wsl（校验 .sha256）
#   2) wsl --import HAO_WSL C:\Users\admin\wsl\HAO_WSL <nixos.wsl 路径> --version 2
#   3) wsl -d HAO_WSL
# 套用本 flake（镜像内没有 git 二进制，用 github: 形式即可）：
#   wsl -d HAO_WSL -u root -- \
#     nixos-rebuild switch --flake github:accoutmissing/HAO_OFFLINE_NIX#HAO_WSL
#
# Windows 宿主机侧设置（.wslconfig 的 instanceIdleTimeout=-1、保活脚本等）不在本仓库。

{ lib, myvars, pkgs, ... }:

{
  imports = [
    ./services/penpot.nix
    ./services/hindsight.nix
  ];

  wsl = {
    enable = true;
    defaultUser = "admin";
    startMenuLaunchers = true;

    interop.register = true;
  };

  networking.hostName = "HAO_WSL";

  time.timeZone = "Asia/Shanghai";
  i18n.defaultLocale = "zh_CN.UTF-8";

  users.users.admin = {
    description = "Admin";
    isNormalUser = true;
    # ⚠️ WSL 缺陷：另一发行版以 uid 1000 运行用户会话时，本发行版的 systemd 用户会话
    # 启动失败（"Failed to spawn executor: Device or resource busy"，NixOS-WSL#888）。
    uid = 1500;
    # 无登录会话时也启动 user@1500，供常驻 systemd 用户服务使用
    linger = true;
    extraGroups = [ "wheel" "docker" ];
    shell = pkgs.zsh;
  };
  programs.zsh = {
    enable = true;
    enableCompletion = false;
    promptInit = "";
  };

  environment.systemPackages = with pkgs; [
    git
    vim
    curl
    wget
    htop
    # 仅命令行工具，容器运行时由 services/penpot.nix 开启
    docker
    docker-compose
    python314 # Hindsight venv 解释器
    nodejs_22 # Hindsight 控制面
    rsync
    jq
  ];

  # Penpot 9001 / Hindsight 8888、9999（mirrored 网络，与 Windows 共享局域网 IP）。
  # 不开放 mailcatcher 1080：它无认证展示所有邮件（含密码重置链接），可借此接管账号。
  networking.firewall.allowedTCPPorts = [ 8888 9001 9999 ];

  # journald 有界化（本主机不导入 base/core.nix）
  services.journald.settings.Journal = {
    SystemMaxUse = "1G";
    SystemKeepFree = "4G";
    RuntimeMaxUse = "100M";
    MaxRetentionSec = "1month";
    Compress = true;
  };

  # 与桌面主机共用 home/linux，需保持 allowUnfree 一致
  nixpkgs.config.allowUnfree = true;

  # 本主机不导入 base/nix.nix，但 Home Manager 需要 nix-command
  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  nix.settings.substituters = lib.mkForce myvars.cachixSubstituters;
  nix.settings.trusted-public-keys = lib.mkForce myvars.cachixTrustedPublicKeys;

  # 同理 base/nix.nix 的 GC 也不生效，需在此显式开启
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 7d";
  };

  # admin 无登录密码，需免密 sudo，否则切换配置后无法管理系统
  security.sudo.wheelNeedsPassword = false;

  # mutableUsers = true 时 NixOS 不会把新 uid 写进 /etc/passwd，uid = 1500 不生效
  users.mutableUsers = false;
  # 刻意不设密码（`wsl -d` 不校验），否则 mutableUsers = false 会触发无密码断言
  users.allowNoPasswordLogin = true;

  # WSL 无 tty1，getty@tty1 必然失败，使 switch-to-configuration 退出码 4、系统 degraded
  systemd.services."getty@tty1".enable = false;

  # 须与初始安装镜像版本一致
  system.stateVersion = "26.05";
}
