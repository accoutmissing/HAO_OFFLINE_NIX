# ── NVIDIA RTX 4070 Super 配置 ─────────────────────────────────
# 台式机直出模式（无 Optimus），显示器直接插显卡
# 默认独显全时工作，不需要 prime-offload 省电模式

{ pkgs, ... }:

{
  environment.systemPackages = with pkgs; [
    nvtop # GPU 监控（支持全系 GPU）
    # nvidia-prime 包已在 nixos-unstable 中移除，prime-run 由
    # hardware.nvidia.prime.offload.enableOffloadCmd 内置提供
  ];

  # ── NVIDIA 驱动 ─────────────────────────────────────────────────────
  hardware.nvidia = {
    # 显式锁定生产分支：不随 nixpkgs 把 stable 指向新大版本而被动升级，
    # 升级驱动大版本变成一次有意的改动（CI 会针对锁定内核编译该模块）。
    branch = "production";
    modesetting.enable = true;
    powerManagement.enable = true;
    powerManagement.finegrained = false;

    # RTX 4070 Super 是 Ada Lovelace 架构，支持 open kernel module
    # 若遇到稳定性问题，改为 open = false 切回 proprietary
    open = true;

    nvidiaSettings = true; # nvidia-settings GUI
  };

  # ── 图形栈（24.11 起 hardware.opengl 更名为 hardware.graphics） ────
  hardware.graphics = {
    enable = true;
    enable32Bit = true; # Steam 需要 32 位 GL
    # VA-API 硬解：4070S 无核显，只能走 NVIDIA 的 NVDEC 后端
    extraPackages = with pkgs; [
      nvidia-vaapi-driver
    ];
  };

  # 让 libva 走 NVIDIA 后端，并直接用 NVDEC（不经 EGL/GL 中转）。
  # 需要 hardware.nvidia.modesetting.enable = true（已在上面开启）。
  environment.sessionVariables = {
    LIBVA_DRIVER_NAME = "nvidia";
    NVD_BACKEND = "direct";
  };

  # ── 挂起时显存转存位置 ───────────────────────────────────────────────
  # powerManagement.enable 会打开 NVreg_PreserveVideoMemoryAllocations，挂起时把
  # 显存内容写到 NVreg_TemporaryFilePath；未设置时落在 /tmp，而 /tmp 是 8G 的
  # tmpfs（core.nix），12 GB 显存吃满时转存失败 → 挂起失败或唤醒后花屏/黑屏。
  # 改到磁盘上的 /var/tmp（Btrfs 根分区，空间充足）。
  boot.extraModprobeConfig = ''
    options nvidia NVreg_TemporaryFilePath=/var/tmp
  '';

  # ── niri（Wayland 合成器）+ NVIDIA 显存占用 ─────────────────────────
  # NVIDIA 驱动默认为合成器保留很大的空闲缓冲池，niri 会因此长期多占
  # 1 GB 左右显存（12 GB 卡上直接挤占游戏可用量）。按 niri 官方 wiki 给
  # niri 进程套用应用 profile，把 GLVidHeapReuseRatio 设为 0。
  environment.etc."nvidia/nvidia-application-profiles-rc.d/50-limit-free-buffer-pool-in-wayland-compositors.json".text =
    builtins.toJSON {
      rules = [
        {
          pattern = {
            feature = "procname";
            matches = "niri";
          };
          profile = "Limit Free Buffer Pool On Wayland Compositors";
        }
      ];
      profiles = [
        {
          name = "Limit Free Buffer Pool On Wayland Compositors";
          settings = [
            {
              key = "GLVidHeapReuseRatio";
              value = 0;
            }
          ];
        }
      ];
    };

  # 驱动列表
  services.xserver.videoDrivers = [ "nvidia" ];
}
