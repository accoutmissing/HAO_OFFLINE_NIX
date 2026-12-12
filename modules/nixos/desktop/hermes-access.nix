{ config, lib, myvars, ... }:
let
  inherit (lib) mkEnableOption mkIf;
  cfg = config.modules.desktop.hermes-access;

  # hermes 只能从 EasyTier 网段登录
  intranetPattern = "10.144.144.*";
in
{
  options.modules.desktop.hermes-access = {
    enable = mkEnableOption "云端 Hermes 远程接管（仅限 EasyTier 内网）";
  };

  config = mkIf cfg.enable {
    # 唯一免密 root 的账户，使本机以 admin 运行的 Agent 无法提权。
    # 三道门：密钥 from=、sshd AllowUsers、账户无密码（只能公钥登录）。
    users.users.hermes = {
      isNormalUser = true;
      description = "Hermes remote agent (intranet only)";
      extraGroups = [ "systemd-journal" ];
      openssh.authorizedKeys.keys =
        map (k: ''from="${intranetPattern}" ${k}'') myvars.hermesSshAuthorizedKeys;
    };

    services.openssh.settings.AllowUsers = [ "hermes@${intranetPattern}" ];

    security.sudo.extraRules = [
      {
        users = [ "hermes" ];
        commands = [{ command = "ALL"; options = [ "NOPASSWD" ]; }];
      }
    ];

    nix.settings.trusted-users = [ "hermes" ];

    # 密钥与 peer 由 root-only EnvironmentFile 注入；文件缺失时服务不启动
    services.easytier = {
      enable = true;

      instances.hao_link = {
        environmentFiles = [ myvars.easytierEnvironmentFile ];
        settings = {
          network_name = "hao_link";
          dhcp = true;
          inherit (myvars) hostname;

          listeners = [
            "tcp://0.0.0.0:11010"
            "udp://0.0.0.0:11010"
          ];
        };
      };
    };

    systemd.services.easytier-hao_link.unitConfig.ConditionPathExists =
      myvars.easytierEnvironmentFile;

    networking.firewall = {
      allowedTCPPorts = [ 11010 ];
      allowedUDPPorts = [ 11010 ];
    };
  };
}
