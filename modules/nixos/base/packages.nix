{ pkgs, ... }:
{
  environment.systemPackages = with pkgs; [
    git
    curl
    wget
    vim
    htop
    btop
    fastfetch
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
      # 系统级 compinit 无缓存，交给 Home Manager 的 24h 缓存
      enableCompletion = false;
      promptInit = "";
    };
    mtr.enable = true;
  };
}
