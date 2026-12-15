# HAO_DESKTOP：i5-13600KF（无核显）/ Z790M AORUS ELITE AX / DDR5-6000 2×16G XMP /
# WD SN770 2TB（无 DRAM）/ RTX 4070 SUPER 12G
{ myvars, pkgs, ... }:

{
  imports = [
    ./hardware-configuration.nix
    ./nvidia.nix
  ];

  networking.hostName = myvars.hostname;

  # 固定 6.18 LTS：需要 6.14+ 的 NTSYNC，且保护 NVIDIA 驱动兼容性
  boot.kernelPackages = pkgs.linuxPackages_6_18;

  # 双系统需要更长的选择时间
  boot.loader.timeout = 10;

  # 默认 auto × 0 可达 20×20 个编译进程，远超 32 GB；5×6 略超 20 线程，峰值内存仍在范围内
  nix.settings = {
    max-jobs = 5;
    cores = 6;
  };

  # split-lock 惩罚会让部分 Proton 游戏严重掉帧；与 SteamOS 一致关闭（仍记日志）
  boot.kernel.sysctl."kernel.split_lock_mitigate" = 0;

  # WD SN770 有 APST 切换后控制器掉线（CSTS=0xffffffff）的报告，掉盘会让 Btrfs 只读甚至损坏
  boot.kernelParams = [ "nvme_core.default_ps_max_latency_us=0" ];

  # DDR5-6000 XMP 稳定性存疑时，改 BIOS 后可直接从启动菜单跑 Memtest86+
  boot.loader.systemd-boot.memtest86.enable = true;

  # 13 代 Vmin Shift 修复要求微码 ≥ 0x12F；即使早期加载了微码，BIOS 也应更新，不达标时在 journal 告警
  systemd.services.raptor-lake-microcode-check = {
    description = "Warn if Raptor Lake microcode is older than 0x12F";
    wantedBy = [ "multi-user.target" ];
    serviceConfig.Type = "oneshot";
    path = [ pkgs.gawk ];
    script = ''
      model=$(awk -F': ' '/^model\t/ { print $2; exit }' /proc/cpuinfo)
      rev=$(awk -F': ' '/^microcode/ { print $2; exit }' /proc/cpuinfo)
      [ "$model" = 183 ] || exit 0   # 0xB7 = Raptor Lake-S B0
      [ -n "$rev" ] || exit 0         # 虚拟化等环境可能不暴露 microcode 字段
      if [ $((rev)) -lt $((0x12f)) ]; then
        echo "<4>CPU microcode $rev < 0x12f: update the Z790M AORUS ELITE AX BIOS (Vmin Shift fix)"
      else
        echo "CPU microcode $rev OK (>= 0x12f)"
      fi
    '';
  };

  modules.desktop.hermes-access.enable = true;
  modules.desktop.ai-agent.enable = true;
  modules.desktop.first-run.enable = true;
  modules.desktop.noctalia.enable = true;
  modules.desktop.gaming.enable = true;
}
