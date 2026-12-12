{ myvars, ... }:
{
  networking.networkmanager.enable = true;
  users.users.${myvars.username}.extraGroups = [ "networkmanager" ];
  # 不让开机干等 DHCP；EasyTier 等服务会自动重连
  systemd.services.NetworkManager-wait-online.enable = false;

  # DHCP 下发的 DNS 偶发失效会让所有解析超时，在其之前插入公共 DNS
  networking.networkmanager.insertNameservers = [
    "223.5.5.5"
    "119.29.29.29"
  ];

  # 省电切换常导致认证超时；驱动层参数是网卡专属的，见 hosts/<host>/default.nix
  networking.networkmanager.wifi.powersave = false;
}
