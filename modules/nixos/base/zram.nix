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

  # zram 专用 VM 调参（与 Fedora / Pop!_OS 的 zram 默认一致）：
  # * swappiness=180：换出到 zram 只是内存内压缩，远比丢弃文件页再从盘读回便宜，
  #   内核文档允许 zram 场景取 >100。
  # * page-cluster=0：zram 没有寻道开销，按页换入即可，预读多页只会放大延迟。
  # * watermark_boost_factor=0：避免内存碎片时突发大量回收导致卡顿。
  boot.kernel.sysctl = {
    "vm.swappiness" = 180;
    "vm.page-cluster" = 0;
    "vm.watermark_boost_factor" = 0;
  };
}
