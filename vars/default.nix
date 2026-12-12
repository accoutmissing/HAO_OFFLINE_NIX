_:
let
  # 须与 flake.nix 的 nixConfig 同步。Nix 按缓存的 Priority 选源，不只看列表顺序。
  cachixSubstituters = [
    "https://mirrors.tuna.tsinghua.edu.cn/nix-channels/store"
    "https://mirrors.ustc.edu.cn/nix-channels/store"
    "https://cache.nixos.org"
    "https://nix-community.cachix.org"
    "https://noctalia.cachix.org"
  ];

  cachixTrustedPublicKeys = [
    "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
    "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
    "noctalia.cachix.org-1:pCOR47nnMEo5thcxNDtzWpOxNFQsBRglJzxWPp3dkU4="
  ];

in
{
  username = "admin";
  userfullname = "Admin";
  # 公开仓库不写真实邮箱，本机用 git config --global user.email 覆盖
  useremail = "admin@example.com";

  # 由 mkSystem 注入
  hostname = null;

  # 运行时才读取，不能作为 Nix 值进入全员可读的 store；由 scripts/install-secrets.sh 安装
  passwordHashFile = "/var/lib/hao-secrets/admin-password-hash";
  easytierEnvironmentFile = "/var/lib/hao-secrets/easytier.env";

  mainSshAuthorizedKeys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHJG2tED+PbY4FNF1Og36ITsOiiRiQ1Zjta5xk8n6w6z"
  ];

  backupSshAuthorizedKeys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIO23SY/1mwLZK75D6WBGK2Em1/aVl4T9Puwgm1VlVKxz"
  ];

  # 登录 hermes 用户，仅限 EasyTier 内网；留空则云端无法接入（fail-closed）
  hermesSshAuthorizedKeys = [
    # "ssh-ed25519 AAAA...hermes-cloud-key"
  ];

  inherit cachixSubstituters cachixTrustedPublicKeys;
}
