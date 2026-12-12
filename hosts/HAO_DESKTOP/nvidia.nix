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

  # 驱动列表
  services.xserver.videoDrivers = [ "nvidia" ];
}
