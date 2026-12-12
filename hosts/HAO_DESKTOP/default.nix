# ── HAO_DESKTOP 硬件清单（2026-12 用户确认） ──────────────────────────
#   CPU   Intel i5-13600KF（Raptor Lake B0，6P+8E/20T，无核显）
#   主板  技嘉 Z790M AORUS ELITE AX（Realtek 2.5GbE r8169、Wi-Fi 6/BT、ITE Super I/O）
#   内存  金士顿 FURY 16G DDR5-6000 ×2（双通道 32 GB，XMP）
#   SSD   WD SN770 2TB（PCIe 4.0，无 DRAM / HMB）
#   GPU   技嘉 RTX 4070 SUPER WINDFORCE OC 12G（AD104，Ada）
#   电源  航嘉 MVP K850 金牌；散热 利民 Frozen Horizon 360 一体水冷
{ myvars, pkgs, ... }:

{
  imports = [
    ./hardware-configuration.nix # 磁盘、内核模块（by-label，跟踪在 git）
    ./nvidia.nix # RTX 4070 Super 驱动
  ];

  # ── 主机身份 ────────────────────────────────────────────────────────
  networking.hostName = myvars.hostname; # 由 mkSystem 注入，与 flake.nix 单一来源

  # 显式固定 6.18 LTS 内核：满足 6.14+ NTSYNC 需求并保护 NVIDIA 驱动兼容性。
  boot.kernelPackages = pkgs.linuxPackages_6_18;

  # kvm_intel 已在 hardware-configuration.nix 中声明，此处不重复
  environment.systemPackages = with pkgs; [
    powertop
  ];

  # ── 构建并发（20 线程 / 32 GB 内存） ────────────────────────────────
  # 原先 max-jobs=auto + cores=0 意味着最多 20 个任务 × 每个 20 线程（400 个
  # 编译进程），编 Rust/C++/Qt 时按每线程 1–2 GB 估算会远超 32 GB
  # （zram 与 8G /tmp 也在抢同一份内存）。
  # 5 个并发任务 × 每个 6 线程 = 30：略超 20 线程以掩盖 I/O 等待，峰值内存
  # 仍落在 32 GB 以内，桌面保持可用。
  nix.settings = {
    max-jobs = 5;
    cores = 6;
  };

  # ── Raptor Lake：游戏场景的 split-lock 惩罚 ─────────────────────────
  # 13 代支持 split-lock 检测，内核默认对触发者强制 sleep，部分 Windows 游戏
  # （Proton）会因此严重掉帧。与 SteamOS 一致关闭惩罚（仍会记录到日志）。
  boot.kernel.sysctl."kernel.split_lock_mitigate" = 0;

  # ── WD SN770（无 DRAM、HMB）：关闭 NVMe APST 最深省电态 ────────────
  # 这块盘在 Linux 上有 APST 状态切换后控制器掉线（CSTS=0xffffffff）的报告，
  # 掉盘会导致 Btrfs 只读甚至损坏。台式机不在乎那点待机功耗，直接关掉 APST。
  boot.kernelParams = [ "nvme_core.default_ps_max_latency_us=0" ];

  # ── DDR5-6000 XMP 稳定性验证入口 ─────────────────────────────────────
  # 双条 DDR5 跑 XMP 6000 对内存控制器和主板训练要求更高；启动菜单常驻 Memtest86+，
  # 改 BIOS/XMP 后可直接跑一轮，排除内存导致的随机崩溃和 Btrfs 校验错误。
  boot.loader.systemd-boot.memtest86.enable = true;

  # ── 13 代 Vmin Shift 微码基线检查 ───────────────────────────────────
  # Intel 对 13/14 代桌面 65W+ 处理器的电压漂移修复要求微码 ≥ 0x12F。
  # 系统会早期加载 nixpkgs 的微码，但主板 BIOS 仍应更新到带 0x12F 的版本
  # （并使用 Intel Default Settings）。这里每次开机核对实际生效的修订号，
  # 不达标时在 journal 里留下 warning，方便巡检。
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

  # ── 模块开关（与笔记本共用 desktop/base 模块） ────────────────────
  modules.desktop.hermes-access.enable = true;
  modules.desktop.ai-agent.enable = true;
  modules.desktop.first-run.enable = true;
  modules.desktop.noctalia.enable = true;
  modules.desktop.gaming.enable = true;
}
