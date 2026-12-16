{ config, myvars, pkgs, ... }:
{
  virtualisation = {
    podman = {
      enable = true;
      dockerCompat = true;
      defaultNetwork.settings.dns_enabled = true;
      # 不加 --all：保留有标签的镜像
      autoPrune = {
        enable = true;
        dates = "weekly";
      };
    };

    libvirtd = {
      enable = true;
      onShutdown = "shutdown";
      # 不恢复上次运行的 VM；显式设置 autostart 的 VM 仍会启动。
      onBoot = "ignore";
    };
  };

  programs.virt-manager.enable = true;
  # kvm 供 quickemu 直接访问 /dev/kvm。
  # 不放 libvirtd 组：nixpkgs 的 polkit 规则对该组直接放行 qemu:///system，
  # 等价免密 root（定义挂载 / 的 domain 即可）；不在组内时 virt-manager 会走
  # polkit-niri 密码弹窗，与 sudo 对齐。
  users.users.${myvars.username}.extraGroups = [ "podman" "kvm" ];

  # 只管理已经定义的 default 网络，不覆盖用户自定义网络或创建新网段。
  systemd.services.libvirt-default-network = {
    description = "Autostart the existing libvirt default network";
    after = [ "libvirtd.service" ];
    requires = [ "libvirtd.service" ];
    partOf = [ "libvirtd.service" ];
    wantedBy = [ "libvirtd.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    path = [ config.virtualisation.libvirtd.package pkgs.gnugrep ];
    script = ''
      set -eu
      networks=$(virsh --connect qemu:///system net-list --all --name)
      if ! grep -Fxq default <<< "$networks"; then
        exit 0
      fi

      virsh --connect qemu:///system net-autostart default
      inactive_networks=$(virsh --connect qemu:///system net-list --inactive --name)
      if grep -Fxq default <<< "$inactive_networks"; then
        virsh --connect qemu:///system net-start default
      fi
    '';
  };

  # ARM 容器 / 交叉编译
  boot.binfmt.emulatedSystems = [ "aarch64-linux" ];
}
