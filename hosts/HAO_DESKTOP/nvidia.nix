# RTX 4070 Super 直出（无 Optimus）

{ pkgs, ... }:

{
  environment.systemPackages = with pkgs; [
    nvtop
  ];

  hardware.nvidia = {
    # 不随 nixpkgs 的 stable 被动升级大版本
    branch = "production";
    modesetting.enable = true;
    powerManagement.enable = true;
    powerManagement.finegrained = false;

    # Ada 支持 open 模块；不稳定时改回 false
    open = true;

    nvidiaSettings = true;
  };

  hardware.graphics = {
    enable = true;
    enable32Bit = true; # Steam 需要 32 位 GL
    # 无核显，VA-API 只能走 NVDEC
    extraPackages = with pkgs; [
      nvidia-vaapi-driver
    ];
  };

  # 需要 modesetting
  environment.sessionVariables = {
    LIBVA_DRIVER_NAME = "nvidia";
    NVD_BACKEND = "direct";
  };

  # 挂起时显存转存默认落在 /tmp（8G tmpfs），12 GB 显存会转存失败导致唤醒花屏/黑屏
  boot.extraModprobeConfig = ''
    options nvidia NVreg_TemporaryFilePath=/var/tmp
  '';

  # 驱动默认为合成器保留大缓冲池，niri 会多占约 1 GB 显存（见 niri wiki）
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

  services.xserver.videoDrivers = [ "nvidia" ];
}
