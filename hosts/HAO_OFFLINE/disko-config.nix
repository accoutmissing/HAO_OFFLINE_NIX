# 复用 installer/disko-full-disk.nix（单 NVMe 盘 UEFI + Btrfs；按需用 --argstr device 覆盖）
import ../../installer/disko-full-disk.nix { }
