{ pkgs, ... }:
{
  environment.systemPackages = with pkgs; [
    mihomo
    clash-verge-rev
  ];

  # 未启用服务模式 / TUN（需配置 programs.clash-verge.serviceMode）。
  # 不要用 sudo 启动整个图形客户端来安装服务。
}
