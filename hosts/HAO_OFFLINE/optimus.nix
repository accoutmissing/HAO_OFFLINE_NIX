# NVIDIA Optimus（GTX 1060）：PRIME Offload，默认核显，`nvidia-offload <程序>` 调用独显

{ config, lib, pkgs, ... }:

{
  environment.systemPackages = with pkgs; [
    nvtop
  ];

  hardware.nvidia = {
    # 当前 production 分支已不支持 Pascal
    branch = "legacy_580";
    modesetting.enable = true;
    # 本机已屏蔽全部睡眠 target，挂起相关单元用不上
    powerManagement.enable = false;
    # Pascal 不支持
    powerManagement.finegrained = false;
    open = false; # GTX 1060 Pascal 不支持 nvidia-open
    nvidiaSettings = true;

    prime = {
      offload = {
        enable = true;
        enableOffloadCmd = true;
      };

      # 用 lspci | grep -E "VGA|3D|Display" 确认（01:00.0 → PCI:1:0:0）
      intelBusId = "PCI:0:2:0";
      nvidiaBusId = "PCI:1:0:0";
    };
  };

  hardware.graphics = {
    enable = true;
    enable32Bit = true; # Steam 需要 32 位 GL
  };

  # 仅 Gamescope 用独显。不固定 NVIDIA-G0：X11 provider 名称可能随会话变化。
  programs.gamescope.env = lib.mkIf config.modules.desktop.gaming.enable {
    __NV_PRIME_RENDER_OFFLOAD = "1";
    __GLX_VENDOR_LIBRARY_NAME = "nvidia";
    __VK_LAYER_NV_optimus = "NVIDIA_only";
  };

  # 内屏直连核显，greeter 只打开核显 KMS 节点。
  # ⚠ WLR_DRM_DEVICES 以冒号分隔，不能用含冒号的 by-path 路径，故用 udev 别名。
  # 不依赖 dev-dri-igpu.device（超时 90 秒会黑屏），脚本轮询 5 秒后退回自动探测。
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

  # 核显 Early KMS：greeter 不必等 /dev/dri/igpu，且不闪屏（initrd +6 MB，ESP 有余量）
  boot.initrd.kernelModules = [ "i915" ];

  # Mesa 不含 Intel VA-API 驱动，否则只能软解或唤醒独显
  hardware.graphics.extraPackages = [ pkgs.intel-media-driver ];
  environment.sessionVariables.LIBVA_DRIVER_NAME = "iHD";

  services.xserver.videoDrivers = [ "nvidia" ];
}
