{ myvars, ... }:
{
  # 保守的内核加固，不影响游戏 / 虚拟化 / 容器
  boot.kernel.sysctl = {
    # admin 在 systemd-journal 组，`journalctl -k` 仍可读内核日志
    "kernel.kptr_restrict" = 1;
    "kernel.dmesg_restrict" = 1;
    "net.core.bpf_jit_harden" = 2;
    "fs.protected_fifos" = 2;
    "fs.protected_regular" = 2;
    # libvirt/podman 的转发不依赖重定向与源路由
    "net.ipv4.conf.all.accept_redirects" = 0;
    "net.ipv4.conf.default.accept_redirects" = 0;
    "net.ipv4.conf.all.secure_redirects" = 0;
    "net.ipv4.conf.default.secure_redirects" = 0;
    "net.ipv4.conf.all.send_redirects" = 0;
    "net.ipv4.conf.default.send_redirects" = 0;
    "net.ipv4.conf.all.accept_source_route" = 0;
    "net.ipv6.conf.all.accept_redirects" = 0;
    "net.ipv6.conf.default.accept_redirects" = 0;
    "net.ipv6.conf.all.accept_source_route" = 0;
  };

  # hermes-access 会追加 hermes
  services.openssh.settings.AllowUsers = [ myvars.username ];
}
