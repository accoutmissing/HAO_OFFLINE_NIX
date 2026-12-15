# Windows VM（KVM/QEMU）。参考 https://wiki.nixos.org/wiki/QEMU

{ pkgs, ... }:

{
  virtualisation.libvirtd = {
    enable = true;
    qemu = {
      package = pkgs.qemu_kvm;
      swtpm.enable = true; # Windows 11 强制要求 TPM 2.0
    };
  };

  # 固件的稳定入口（软链不是 GC root）。firmware / variables 已是完整文件路径，不能再追加文件名。
  # VARS 是只读模板：loader 指向 CODE，nvram template 指向 VARS，每台 VM 各有可写 NVRAM。
  systemd.tmpfiles.rules = [
    "L+ /var/lib/ovmf/OVMF_CODE.fd - - - - ${pkgs.OVMFFull.firmware}"
    "L+ /var/lib/ovmf/OVMF_VARS.fd - - - - ${pkgs.OVMFFull.variables}"
    "L+ /var/lib/ovmf/OVMF_VARS.ms.fd - - - - ${pkgs.OVMFFull.variablesMs}"
  ];

  virtualisation.spiceUSBRedirection.enable = true;

  # quickget windows 11 && quickemu --vm windows-11.conf
  environment.systemPackages = with pkgs; [
    quickemu
    spice-gtk
  ];
}
