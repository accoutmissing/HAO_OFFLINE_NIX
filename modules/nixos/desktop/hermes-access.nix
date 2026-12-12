{ config, lib, myvars, ... }:
let
  inherit (lib) mkEnableOption mkIf;
  cfg = config.modules.desktop.hermes-access;

  # EasyTier hao_link 网段。hermes 只能从这里登录，内网断开即无任何权限。
  intranetPattern = "10.144.144.*";
in
{
  options.modules.desktop.hermes-access = {
    enable = mkEnableOption "云端 Hermes 远程接管（仅限 EasyTier 内网）";
  };

  config = mkIf cfg.enable {
    # ── hermes：唯一拥有免密 root 的账户 ────────────────────────────
    # admin（以及本机以 admin 运行的 Agent）sudo 需要密码；root 权限只能经
    # 内网 SSH 登录 hermes 获得。三道门：密钥 from=、sshd AllowUsers、
    # 账户本身无密码（只能公钥登录）。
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

    # ── EasyTier 组网 ───────────────────────────────────────────────
    # 密钥与 peer 由 root-only EnvironmentFile 注入；文件缺失时服务不启动。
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
