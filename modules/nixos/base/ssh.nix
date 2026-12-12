_:
{
  # 启用 SSH（远程管理与部署用）
  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      PermitRootLogin = "no";
      # 键盘交互式认证会绕过 PasswordAuthentication=false。
      KbdInteractiveAuthentication = false;
      # 只允许公钥认证；限制暴力尝试与半开连接占用。
      AuthenticationMethods = "publickey";
      MaxAuthTries = 3;
      LoginGraceTime = 30;
      X11Forwarding = false;
    };
  };
}
