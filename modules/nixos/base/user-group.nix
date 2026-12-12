{ myvars, pkgs, ... }:
{
  users.mutableUsers = false;

  # 密码哈希必须从 root-only 文件读取，不能进入 Nix store
  assertions = [
    {
      assertion = myvars.passwordHashFile != "";
      message = ''
        ⛔ 安全阻止：passwordHashFile 未设置，且 mutableUsers = false。

        → 请运行 scripts/setup.sh 生成密码哈希，随后以 root 执行
          scripts/install-secrets.sh；安装环境使用目标根目录 /mnt。
      '';
    }
  ];

  users.users.${myvars.username} = {
    description = myvars.userfullname;
    hashedPasswordFile = myvars.passwordHashFile;
    home = "/home/${myvars.username}";
    isNormalUser = true;
    # 服务相关的组由启用对应服务的模块自行追加
    extraGroups = [
      "wheel"
      "systemd-journal"
    ];
    shell = pkgs.zsh;

    openssh.authorizedKeys.keys =
      myvars.mainSshAuthorizedKeys ++ myvars.backupSshAuthorizedKeys;
  };

  users.users.root = {
    # 不能锁死 root：emergency 模式的 sulogin 只认 root 密码。复用 admin 口令不扩大权限。
    hashedPasswordFile = myvars.passwordHashFile;
  };
}
