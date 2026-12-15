_:
{
  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      PermitRootLogin = "no";
      # 键盘交互式认证会绕过 PasswordAuthentication=false。
      KbdInteractiveAuthentication = false;
      AuthenticationMethods = "publickey";
      MaxAuthTries = 3;
      LoginGraceTime = 30;
      X11Forwarding = false;
    };
  };
}
