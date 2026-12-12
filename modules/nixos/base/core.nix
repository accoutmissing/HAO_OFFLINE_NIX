{ lib, ... }:
{
  # 首次安装时的数据格式兼容版本，升级 nixpkgs 时不要改
  system.stateVersion = lib.mkDefault "26.05";

  boot.loader.systemd-boot = {
    enable = lib.mkDefault true;
    # 已装好的笔记本仍是 512M ESP，代数过多会撑爆
    configurationLimit = lib.mkDefault 5;
    consoleMode = lib.mkDefault "keep"; # 避免 4K 屏无信号
    # 否则接触键盘即可加 init=/bin/sh 拿 root；救援走 emergency shell（见 user-group.nix）
    editor = lib.mkDefault false;
  };

  boot.loader.efi.canTouchEfiVariables = lib.mkDefault true; # VM 测试时 override 为 false
  boot.loader.timeout = lib.mkDefault 2;

  # 默认不限留存时间；保留 1 个月足以回溯偶发硬件故障
  services.journald.settings.Journal = {
    SystemMaxUse = "1G";
    SystemKeepFree = "4G";
    RuntimeMaxUse = "100M";
    MaxRetentionSec = "1month";
    Compress = true;
  };

  boot.tmp.useTmpfs = true;
  # 默认 50% 与 zram 叠加无硬上限，大构建容易 OOM
  boot.tmp.tmpfsSize = "8G";
}
