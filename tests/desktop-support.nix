{ lib, pkgs, laptopConfig, desktopConfig }:

let
  firmwareRules = pkgs.writeText "ovmf-test.rules" ((lib.concatStringsSep "\n"
    (lib.filter (rule: lib.hasPrefix "L+ /var/lib/ovmf/" rule) laptopConfig.systemd.tmpfiles.rules)) + "\n");
  kernelConfigs = lib.unique (map (config: config.boot.kernelPackages.kernel.configfile)
    (lib.filter (config: config.modules.desktop.gaming.enable && config.modules.desktop.gaming.ntsync.enable) [ laptopConfig desktopConfig ]));
  laptopNvidiaOpen = laptopConfig.hardware.nvidia.open;
  laptopNvidiaBranch = laptopConfig.hardware.nvidia.branch;
  laptopNvidiaPkgName = laptopConfig.hardware.nvidia.package.name;
  laptopKernelVersion = laptopConfig.boot.kernelPackages.kernel.version;
in
pkgs.runCommand "desktop-support"
{ nativeBuildInputs = [ pkgs.gnugrep ]; }
  ''
    # Evaluation accepts invalid file/child paths; verify the actual inputs.
    for image in OVMF_CODE.fd OVMF_VARS.fd OVMF_VARS.ms.fd; do
      grep -Fq "L+ /var/lib/ovmf/$image " ${firmwareRules}
    done
    while read -r type target mode user group age source; do
      test "$type" = L+
      test -f "$source"
      test -r "$source"
    done < ${firmwareRules}

    # Enabling a module that the locked kernel did not build must fail CI.
    for kernel_config in ${lib.escapeShellArgs (map toString kernelConfigs)}; do
      grep -Eq '^CONFIG_NTSYNC=[ym]$' "$kernel_config"
    done
    # GTX 1060 (Pascal) must stay on proprietary kernel modules and the legacy_580 branch.
    test ${lib.escapeShellArg (lib.boolToString laptopNvidiaOpen)} = "false"
    test ${lib.escapeShellArg laptopNvidiaBranch} = "legacy_580"
    case ${lib.escapeShellArg laptopNvidiaPkgName} in
      nvidia-x11-580.*) ;;
      *)
        echo "Unexpected HAO_OFFLINE NVIDIA package: ${laptopNvidiaPkgName}" >&2
        exit 1
        ;;
    esac
    test ${lib.escapeShellArg (lib.boolToString (lib.versionAtLeast laptopKernelVersion "6.14"))} = "true"
    touch "$out"
  ''
