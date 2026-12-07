{ pkgs, ... }:
{
  environment.systemPackages = with pkgs; [
    # 系统工具
    git
    curl
    wget
    vim
    htop
    btop
    fastfetch # 系统信息概览
    tree
    unzip
    zip
    fd
    jq
    yq
    file
    pciutils
    usbutils

    # 网络诊断（dnsutils 已提供 dig/nslookup，无需 bind）
    iperf3
    mtr
    dnsutils
  ];

  programs = {
    git.enable = true;
    zsh = {
      enable = true;
      # 关闭系统级 /etc/zshrc 无缓存 compinit，统一由 Home Manager 24h 缓存接管
      enableCompletion = false;
      promptInit = "";
    };
    mtr.enable = true;
  };
}
