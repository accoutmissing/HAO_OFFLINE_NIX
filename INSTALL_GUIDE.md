# HAO NixOS 安装指南

本仓库提供 **桌面台式机 (`HAO_DESKTOP`)** 与 **笔记本 (`HAO_OFFLINE`)** 的完整安装方案（WSL2 部署见 [hosts/HAO_WSL/default.nix](hosts/HAO_WSL/default.nix)）。

---

## 一、推荐：HAO Installer 五步安装

1. 到 GitHub Actions 或 Releases 下载安装镜像：
   - **联网版**：`hao-installer-x86_64.iso`（约 1 GB，安装时自动测速选择国内镜像源）
   - **离线版**：`hao-installer-offline-desktop` / `hao-installer-offline-laptop`（含目标主机完整 closure，断网可装）
2. 若下载的是分卷离线镜像（`*.part-*` + `.sha256`），先合并并校验：
   - **Windows PowerShell**：`pwsh -File installer/windows/Join-Installer.ps1 -Directory <下载目录>`
   - **Linux / macOS**：`cat <前缀>.part-* > <镜像>.iso && sha256sum -c <镜像>.iso.sha256`
3. 用 [Ventoy](https://www.ventoy.net/) 或 Rufus 把 `.iso` 写入 U 盘，BIOS 关闭 Secure Boot 并从 U 盘启动。
4. 进入 Live 环境后安装向导会自动启动（未自启可运行 `hao-installer`），按提示选择机型、目标磁盘、密码及可选缓存镜像。
5. 安装完成后拔出 U 盘重启，进入 `noctalia-greeter` 图形登录界面，输入密码登录 Niri 桌面。

---

## 二、高级手动安装

仅当需要自定义分区或保留 Windows 双系统时使用官方 NixOS `graphical` (`x86_64-linux`) ISO 手动安装。

### 1. 准备网络与查看磁盘

```bash
nmcli device wifi list
nmcli device wifi connect "<WiFi名>" password "<密码>"
lsblk -o NAME,SIZE,TYPE,FSTYPE,LABEL,MOUNTPOINT
```

### 2. 方案 A：单系统整盘（Disko 自动分区）

```bash
git clone https://github.com/accoutmissing/HAO_OFFLINE_NIX.git ~/nixos-config
cd ~/nixos-config

# 生成用户密码哈希（暂存在仓库外的 ~/.config/hao-secrets，不会进入 Git / Nix store）
bash scripts/setup.sh
mkpasswd -m yescrypt > ~/.config/hao-secrets/admin-password-hash   # 交互输入登录密码

# 自动分区并挂载到 /mnt（按需用 --argstr device 替换 /dev/nvme0n1）
sudo nix --extra-experimental-features 'nix-command flakes' run .#disko -- \
  --mode disko --argstr device /dev/nvme0n1 installer/disko-full-disk.nix

# 写入 root-only 密码文件到目标根目录 /mnt（目标根目录是位置参数）
sudo bash scripts/install-secrets.sh /mnt

# 安装系统（台式机改为 .#HAO_DESKTOP）
sudo nixos-install --flake .#HAO_OFFLINE --no-root-passwd
reboot
```

### 3. 方案 B：双系统（保留 Windows）

1. 先在 Windows「磁盘管理」中压缩出至少 100 GB 未分配空间。
2. 从 NixOS ISO 启动，用 `lsblk` 找到 Windows 的 EFI 分区（`vfat`，如 `/dev/nvme0n1p1`），在未分配空间用 `cfdisk` 新建 Linux 分区（如 `/dev/nvme0n1p5`）。
3. 格式化 Btrfs 并创建与仓库一致的子卷布局：

```bash
sudo mkfs.btrfs -L NIXOS /dev/nvme0n1p5
sudo mount /dev/nvme0n1p5 /mnt
sudo btrfs subvolume create /mnt/@
sudo btrfs subvolume create /mnt/@home
sudo btrfs subvolume create /mnt/@nix
sudo umount /mnt

sudo mount -o subvol=@,compress=zstd,noatime /dev/nvme0n1p5 /mnt
sudo mkdir -p /mnt/{home,nix,boot}
sudo mount -o subvol=@home,compress=zstd,noatime /dev/nvme0n1p5 /mnt/home
sudo mount -o subvol=@nix,compress=zstd,noatime /dev/nvme0n1p5 /mnt/nix
sudo mount /dev/nvme0n1p1 /mnt/boot
```

> 手动分区额外建了 `@nix` 子卷，与自动分区（`installer/disko-full-disk.nix`，仅 `@` / `@home`）不同；
> 因此第 4 步必须用 `nixos-generate-config` 重新生成 `hardware-configuration.nix`，让 `/nix` 挂载写进配置。
> 共用 Windows 的 EFI 分区时请确认其容量 ≥ 1 GB（systemd-boot 保留 5 代内核与 initrd）。

4. 克隆仓库、生成并写入密码、生成本机硬件配置并安装：

```bash
git clone https://github.com/accoutmissing/HAO_OFFLINE_NIX.git ~/nixos-config
cd ~/nixos-config
bash scripts/setup.sh
mkpasswd -m yescrypt > ~/.config/hao-secrets/admin-password-hash   # 交互输入登录密码
sudo bash scripts/install-secrets.sh /mnt

# 生成真实分区映射（注意检查 /boot 对应 Windows EFI 分区 UUID）
sudo nixos-generate-config --root /mnt --show-hardware-config \
  > hosts/HAO_DESKTOP/hardware-configuration.nix
git add -f hosts/HAO_DESKTOP/hardware-configuration.nix

sudo nixos-install --flake .#HAO_DESKTOP --no-root-passwd
reboot
```

---

## 三、装好之后

1. **拉取配置到 `/etc/nixos`**（若使用 HAO Installer 已自动完成）：
   ```bash
   sudo git clone https://github.com/accoutmissing/HAO_OFFLINE_NIX.git /etc/nixos
   ```
2. **日常重建与维护**：
   ```bash
   sudo nixos-rebuild switch --flake /etc/nixos#HAO_OFFLINE   # 或 HAO_DESKTOP
   # 不要用 path: 前缀：它会把目录里的所有文件（包括未跟踪文件）复制进全员可读的
   # /nix/store。只有临时启用未跟踪的 hosts/<主机>/local.nix 时才需要 path:，
   # 且必须确认目录里没有任何密钥文件。
   sudo nix flake check --no-write-lock-file /etc/nixos
   ```
3. **常见问题**：
   - **启动黑屏 / 登录界面异常**：确认 BIOS 已关闭 Secure Boot；笔记本（Pascal GTX 1060）由仓库自动锁定 Linux 6.18 LTS + 580 闭源驱动并将 `greetd` 固定在 Intel 核显渲染。
   - **安装失败重来**：`sudo umount -R /mnt` 后重新分区执行即可。
   - **详细架构、快捷键与维护说明**：见 [README.md](README.md)。
