{ myvars, ... }:
{
  # ── 内核安全基线（不影响游戏 / 虚拟化 / 容器的保守集合） ──────────────
  # admin sudo 需要密码；这些参数限制普通进程权限下能看到/做到的事情。
  boot.kernel.sysctl = {
    # 内核指针与内核日志只对 CAP_SYSLOG 可见（admin 在 systemd-journal 组，
    # `journalctl -k` 仍可读内核日志）。
    "kernel.kptr_restrict" = 1;
    "kernel.dmesg_restrict" = 1;
    # BPF JIT 加固，削弱 JIT spraying。
    "net.core.bpf_jit_harden" = 2;
    # 全局可写目录（/tmp 等）中的 FIFO / 普通文件不允许被其他用户 O_CREAT 劫持。
    "fs.protected_fifos" = 2;
    "fs.protected_regular" = 2;
    # 不接受 / 不发送 ICMP 重定向，不接受源路由（桌面机不是路由器；
    # libvirt/podman 的转发不依赖这些）。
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

  # ── SSH 登录白名单 ──────────────────────────────────────────────────
  # 只有 admin（及 hermes-access 追加的内网 hermes）能 SSH 登录。
  services.openssh.settings.AllowUsers = [ myvars.username ];
}
