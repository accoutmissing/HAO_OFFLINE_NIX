{ myvars, ... }:
{
  # 网络管理（桌面环境用 NetworkManager）
  networking.networkmanager.enable = true;
  users.users.${myvars.username}.extraGroups = [ "networkmanager" ];
  # 不让开机 graphical.target 干等 DHCP 6 秒；EasyTier 等网络服务具备自动重连。
  systemd.services.NetworkManager-wait-online.enable = false;

  # DHCP 下发的 10.198.1.1 偶发失效时，所有 HTTPS 都会在解析阶段超时
  # （curl/git 报 "Resolving timed out"）。由 NM 统一插入公共 DNS，
  # 放在 DHCP 下发的服务器之前，避免再次被上游 DNS 拖死。
  networking.networkmanager.insertNameservers = [
    "223.5.5.5"
    "119.29.29.29"
  ];

  # ── WiFi 省电（通用） ───────────────────────────────────────────────
  # 关闭 NetworkManager 这一层的 WiFi 省电：漫游/省电切换常导致 802.11
  # 认证超时，个别网卡（如 Intel 9462）还会触发固件崩溃。驱动层的模块
  # 参数是网卡专属的，不放在全局桌面模块里，见 hosts/<host>/default.nix。
  networking.networkmanager.wifi.powersave = false; # false = 禁用省电（nixpkgs 26.11 起为布尔）
}
