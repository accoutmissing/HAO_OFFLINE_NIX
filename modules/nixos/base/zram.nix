_:
{
  # 内存压力兜底：zram(50%) + /tmp tmpfs(8G) 都吃物理内存，且没有磁盘 swap。
  # 让 systemd-oomd 监管用户会话 slice，内存持续高压时优先杀掉占用最大的
  # 用户进程（浏览器/构建/游戏），而不是让整机卡死到只能断电。
  systemd.oomd = {
    enable = true;
    enableUserSlices = true;
  };

  # zram 压缩内存交换
  zramSwap = {
    enable = true;
    memoryPercent = 50;
  };
}
