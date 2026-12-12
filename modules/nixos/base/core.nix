{ lib, ... }:
{
  # 状态兼容版本：保留首次安装时的数据格式/默认值，不用于锁定软件版本。
  # 软件版本由 flake.lock 固定；升级 nixpkgs 时不要随意修改 stateVersion。
  system.stateVersion = lib.mkDefault "26.05";

  # ── systemd-boot 配置（用 mkDefault 允许 host 层覆盖，如切换 GRUB） ──
  boot.loader.systemd-boot = {
    enable = lib.mkDefault true;
    # 只保留最近 5 代内核/initrd：配合 installer 的 1G ESP；即便旧机器
    # 仍是 512M /boot（已装好的笔记本），也不会因代数过多撑爆 ESP。
    configurationLimit = lib.mkDefault 5;
    consoleMode = lib.mkDefault "keep"; # 0/keep 最兼容，避免 4K 屏无信号
    # 关闭启动菜单里的内核命令行编辑器：开着时任何人接触键盘都能加
    # init=/bin/sh 拿 root。救援改走 root 的 emergency shell（见 user-group.nix）
    # 或选择上一代系统启动。
    editor = lib.mkDefault false;
  };

  boot.loader.efi.canTouchEfiVariables = lib.mkDefault true; # VM 测试时 override 为 false
  boot.loader.timeout = lib.mkDefault 2;

  # ── journald 有界化 ──────────────────────────────────────────────────
  # 默认上限是根分区 10%（最多 4 GB）且不限留存时间；显式收紧并保留 1 个月，
  # 足够回溯偶发硬件故障（掉盘、GPU Xid、WiFi 固件崩溃）又不会长期占盘。
  services.journald.settings.Journal = {
    SystemMaxUse = "1G";
    SystemKeepFree = "4G";
    RuntimeMaxUse = "100M";
    MaxRetentionSec = "1month";
    Compress = true;
  };

  # ── tmpfs on /tmp（减少 NVMe 写入） ──────────────────────────────
  boot.tmp.useTmpfs = true;
  # 按百分比取 50% 会让 /tmp 与 zram 各占一半内存且都没有硬上限，
  # 大构建（ISO / Rust / Qt）容易触发 OOM；给一个绝对值上限。
  boot.tmp.tmpfsSize = "8G";
}
