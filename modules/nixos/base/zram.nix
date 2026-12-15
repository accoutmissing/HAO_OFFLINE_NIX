_:
{
  # zram 与 /tmp tmpfs 都吃内存且无磁盘 swap；高压时杀最大的用户进程，而不是整机卡死
  systemd.oomd = {
    enable = true;
    enableUserSlices = true;
  };

  zramSwap = {
    enable = true;
    memoryPercent = 50;
  };

  # zram 调参（同 Fedora / Pop!_OS）：换出到 zram 比从盘读回便宜，故 swappiness > 100；
  # 无寻道开销，不预读；关闭 watermark boost 避免突发回收卡顿。
  boot.kernel.sysctl = {
    "vm.swappiness" = 180;
    "vm.page-cluster" = 0;
    "vm.watermark_boost_factor" = 0;
  };
}
