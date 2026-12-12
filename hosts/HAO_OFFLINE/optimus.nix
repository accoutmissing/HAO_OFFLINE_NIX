# ── NVIDIA Optimus 配置（GTX 1060 6GB） ───────────────────────────
# 方案：PRIME Offload — 默认用 Intel 核显省电，游戏/渲染时按需调用独显
# 用法：nvidia-offload <程序>

{ config, lib, pkgs, ... }:

{
  # ── 系统包 ──────────────────────────────────────────────────────────
  environment.systemPackages = with pkgs; [
    nvtop # GPU 监控（支持 Intel + NVIDIA 全系 GPU）
    # nvidia-offload 由 hardware.nvidia.prime.offload 内置提供
    # nvidia-prime 独立包已在 nixos-unstable 中移除
  ];

  # ── NVIDIA 驱动 ─────────────────────────────────────────────────────
  hardware.nvidia = {
    # Pascal GPUs are no longer supported by the current production branch.
    branch = "legacy_580";
    modesetting.enable = true;
    # 本机屏蔽了全部 sleep/suspend/hibernate target（合盖服务器），NVIDIA 的
    # 挂起保存/恢复单元与 PreserveVideoMemoryAllocations 永远用不上，关掉。
    powerManagement.enable = false;
    # Pascal 架构不支持 fine-grained PM 和 Dynamic Boost
    powerManagement.finegrained = false;
    open = false; # GTX 1060 Pascal 不支持 nvidia-open
    nvidiaSettings = true; # 提供 nvidia-settings GUI

    prime = {
      offload = {
        enable = true;
        enableOffloadCmd = true; # 提供 nvidia-offload 命令
      };

      # ⚠️ Bus ID 装好系统后用 lspci 确认：
      #   lspci | grep -E "VGA|3D|Display"
      # Intel → 00:02.0 → PCI:0:2:0
      # NVIDIA → 01:00.0 → PCI:1:0:0
      intelBusId = "PCI:0:2:0";
      nvidiaBusId = "PCI:1:0:0";
    };
  };

  # ── 图形栈（24.11 起 hardware.opengl 更名为 hardware.graphics） ────
  hardware.graphics = {
    enable = true;
    enable32Bit = true; # Steam 需要 32 位 GL
  };

  # 仅让 Gamescope 及其子进程使用独显，日常 Niri 桌面仍用核显。
  # 不固定 NVIDIA-G0：X11 provider 名称可能随机器和会话变化。
  programs.gamescope.env = lib.mkIf config.modules.desktop.gaming.enable {
    __NV_PRIME_RENDER_OFFLOAD = "1";
    __GLX_VENDOR_LIBRARY_NAME = "nvidia";
    __VK_LAYER_NV_optimus = "NVIDIA_only";
  };

  # 笔记本内屏物理直连 Intel UHD 630；让登录合成器（noctalia-greeter，基于
  # wlroots）只打开核显 KMS 节点，不去碰 GTX 1060。
  # ⚠ WLR_DRM_DEVICES 是「冒号分隔」的列表（wlroots: strtok_r(..., ":")），
  # 不能直接写 /dev/dri/by-path/pci-0000:00:02.0-card——它会被拆成三段、
  # 一个设备都打不开，greeter 起不来。这里用 udev 生成不含冒号的稳定别名。
  # 不让 greetd 依赖 dev-dri-igpu.device：设备单元默认要等 90 秒才超时，
  # 别名失效时会先黑屏 90 秒。改由包装脚本最多轮询 5 秒，仍缺失就退回
  # wlroots 自动探测，而不是带着无效设备列表黑屏。
  services.udev.extraRules = ''
    SUBSYSTEM=="drm", KERNEL=="card[0-9]*", KERNELS=="0000:00:02.0", SYMLINK+="dri/igpu"
  '';
  services.greetd.settings.default_session.command =
    let
      greeterCfg = config.services.displayManager.noctalia-greeter;
      session = lib.getExe' greeterCfg.package "noctalia-greeter-session";
    in
    "${pkgs.writeShellScript "noctalia-greeter-session-igpu" ''
      for _ in 1 2 3 4 5 6 7 8 9 10; do
        [ -e /dev/dri/igpu ] && break
        ${pkgs.coreutils}/bin/sleep 0.5
      done
      if [ -e /dev/dri/igpu ]; then
        export WLR_DRM_DEVICES=/dev/dri/igpu
      fi
      exec ${session} ${lib.escapeShellArgs greeterCfg.extraArgs}
    ''}";

  # ── 核显 Early KMS ───────────────────────────────────────────────────
  # i915 放进 initrd：核显 card 节点与 /dev/dri/igpu 别名在 stage 1 就就绪，
  # greeter 不必等待；启动全程同一分辨率不闪屏。实测 initrd 44 → 50 MB，
  # 5 代 × (50 + 14 内核) ≈ 320 MB，512 MB ESP 仍有余量。
  # 独显 NVIDIA 模块不放进 initrd（服务器档不需要它参与早期显示）。
  boot.initrd.kernelModules = [ "i915" ];

  # ── 核显硬件视频解码（UHD 630 / Gen9.5 → iHD） ─────────────────────
  # Mesa 不含 Intel 的 VA-API 驱动；不装 intel-media-driver 时浏览器/mpv
  # 只能软解或唤醒独显。日常桌面跑在核显上，所以 libva 默认走 iHD。
  hardware.graphics.extraPackages = [ pkgs.intel-media-driver ];
  environment.sessionVariables.LIBVA_DRIVER_NAME = "iHD";

  # 驱动列表（nvidia 驱动同时处理 NVIDIA 和 Intel）
  services.xserver.videoDrivers = [ "nvidia" ];
}
