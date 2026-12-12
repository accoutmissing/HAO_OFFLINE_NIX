{ lib, myvars, pkgs, ... }:
{
  # ── 许可：允许 unfree 包（NVIDIA 驱动 / Steam / Proton / Wine） ──
  nixpkgs.config.allowUnfree = true;

  # Nix 自身设置
  nix = {
    settings = {
      # 二进制缓存（与 flake.nix nixConfig 共用 myvars 定义；mkForce 避免与 NixOS 默认 cache.nixos.org/ 重复叠加）
      substituters = lib.mkForce myvars.cachixSubstituters;
      trusted-public-keys = lib.mkForce myvars.cachixTrustedPublicKeys;

      # 保持 Nix 默认的关闭状态；开启会用硬链接去重 store 文件，节省磁盘，
      # 但也增加文件扫描开销，可按本机磁盘空间和构建耗时决定。
      auto-optimise-store = false;

      experimental-features = [ "nix-command" "flakes" ];
      # admin 是有意授权的系统调试 Agent 账户；Nix trusted-users 等同 root 权限。
      trusted-users = lib.mkForce [ "root" "@wheel" ];

      # 国内网络优化：超时缩短，避免因国际连接卡死
      download-attempts = 3;
      connect-timeout = 10;

      # 磁盘兜底：构建/下载过程中可用空间低于 5 GiB 时，Nix 自动回收
      # 不可达路径直到腾出 20 GiB，避免根分区写满导致系统激活失败。
      min-free = 5 * 1024 * 1024 * 1024;
      max-free = 20 * 1024 * 1024 * 1024;
    };

    # 不再按时间自动 GC：旧代由下方的容量触发服务统一管理，
    # 避免“7 天前”规则在容量仍有富余时提前删掉可回滚的版本。
  };

  # ── 按容量自动清理系统代 ────────────────────────────────────────────
  # 策略：/nix/store 未超过 50 GiB 时保留全部 generation（回滚深度优先）；
  # 超过后从最旧的 generation 开始删除并回收 dead paths，直到回到 50 GiB
  # 以内；始终保留当前代和上一代，且检测到 Nix 构建进行中时跳过。
  systemd.services.nixos-generation-prune = {
    description = "Prune old NixOS generations when the store exceeds 50 GiB";
    path = with pkgs; [ nix coreutils procps gawk gnused sqlite util-linux ];
    serviceConfig = {
      Type = "oneshot";
      Nice = 19;
      IOSchedulingClass = "idle";
    };
    script = ''
      set -euo pipefail
      profile=/nix/var/nix/profiles/system
      limit=$((50 * 1024 * 1024 * 1024))

      # 防止与其它清理实例并发执行
      exec 9>/run/nixos-generation-prune.lock
      if ! flock -n 9; then
        echo "Another prune instance is running; skipping"
        exit 0
      fi

      # 直接只读查询 Nix SQLite ValidPaths.narSize（~40ms，比 du 全盘扫 /nix/store 快 ~400x）
      store_size() {
        if [[ -r /nix/var/nix/db/db.sqlite ]]; then
          sqlite3 -readonly /nix/var/nix/db/db.sqlite 'SELECT COALESCE(SUM(narSize), 0) FROM ValidPaths;'
        else
          du -s --block-size=1 /nix/store | cut -f1
        fi
      }

      # 精确检测活跃 Nix 构建进程（覆盖 nix-build/nix-shell/nix-env 等，不误判查看日志命令）
      if pgrep -x 'nix|nix-build|nix-shell|nix-env|nix-instantiate|nix-store' >/dev/null         || pgrep -f '(^|/)nixos-rebuild([[:space:]]|$)' >/dev/null; then
        echo "Nix build in progress; skipping prune"
        exit 0
      fi

      size=$(store_size)
      echo "Current /nix/store narSize: $size bytes (limit $limit)"
      if (( size <= limit )); then
        echo "Under limit; keeping all generations"
        exit 0
      fi

      # Home Manager 每次系统激活都会产生一代用户 profile，它们同样是 GC root；
      # 不清理的话系统代删到只剩两代也降不下去。超限时只保留最近 5 代。
      for hm in /home/*/.local/state/nix/profiles/home-manager; do
        [[ -e $hm ]] || continue
        echo "Trimming Home Manager generations in $hm (keep last 5)"
        nix-env -p "$hm" --delete-generations +5 || true
      done
      nix-collect-garbage >/dev/null
      size=$(store_size)

      # 当前代（可能是回滚后的旧代）永远不能删；nix-env 会对它报错。
      current=$(readlink "$profile" | sed -E 's/^system-([0-9]+)-link$/\1/')
      mapfile -t gens < <(nix-env -p "$profile" --list-generations | awk '$1 ~ /^[0-9]+$/ { print $1+0 }')
      while (( size > limit && ''${#gens[@]} > 2 )); do
        oldest=''${gens[0]}
        gens=("''${gens[@]:1}")
        if [[ $oldest == "$current" ]]; then
          echo "Keeping current generation $oldest"
          continue
        fi
        echo "Deleting generation $oldest to free space"
        nix-env -p "$profile" --delete-generations "$oldest"
        nix-collect-garbage >/dev/null
        size=$(store_size)
        echo "Store narSize now: $size bytes"
      done

      if (( size > limit )); then
        echo "WARNING: still above limit with only ''${#gens[@]} generations; keeping current + previous for rollback"
      fi
    '';
  };

  systemd.timers.nixos-generation-prune = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnStartupSec = "3min";
      OnUnitActiveSec = "1h";
      Persistent = true;
      RandomizedDelaySec = "5m";
    };
  };

  # ── Nix daemon 代理（自动切换，不再硬依赖 Clash） ──────────────────
  # TUNA/USTC 镜像直连；回退到 cache.nixos.org、cachix 或 GitHub 时最好走本地
  # Clash Verge（mixed-port 7897），否则国际链路实测只有 20–30 KB/s。
  # 但 Clash Verge 是图形客户端，只在登录后运行：合盖服务器重启后无人登录，
  # 写死代理会让所有非镜像下载直接失败。因此代理改为运行时探测：
  #   * /run/nix-daemon-proxy.env 由下面的 nix-daemon-proxy-detect 生成；
  #     7897 可连 → 写入代理变量，不可连 → 写空文件（直连）。
  #   * 定时复查；状态变化且 daemon 空闲（没有客户端连接）时才重启 daemon，
  #     不会打断进行中的构建。繁忙时只留下 /run/nix-daemon-proxy.pending 标记，
  #     env 文件始终保持最新（daemon 因任何原因重启都会读到正确值）。
  #   * 首次 socket 激活早于本服务时 env 文件尚不存在，EnvironmentFile 的 "-"
  #     前缀使其按直连启动——开机阶段 Clash 必然未运行，结论与探测结果相同；
  #     若用 Before=nix-daemon.socket 强行排序，会与 basic.target 形成依赖环。
  systemd.services.nix-daemon.serviceConfig.EnvironmentFile = "-/run/nix-daemon-proxy.env";

  systemd.services.nix-daemon-proxy-detect = {
    description = "Select HTTP proxy for nix-daemon based on local Clash availability";
    before = [ "nix-daemon.service" ];
    wantedBy = [ "multi-user.target" ];
    path = with pkgs; [ coreutils procps systemd ];
    serviceConfig.Type = "oneshot";
    script = ''
      set -euo pipefail
      env_file=/run/nix-daemon-proxy.env
      proxy=http://127.0.0.1:7897
      no_proxy="localhost,127.0.0.1,::1,192.168.0.0/16,10.0.0.0/8,172.16.0.0/12,mirrors.tuna.tsinghua.edu.cn,mirrors.ustc.edu.cn"

      if timeout 1 ${pkgs.bash}/bin/bash -c 'exec 3<>/dev/tcp/127.0.0.1/7897' 2>/dev/null; then
        new="$(printf '%s\n' \
          "http_proxy=$proxy" "https_proxy=$proxy" "all_proxy=$proxy" \
          "HTTP_PROXY=$proxy" "HTTPS_PROXY=$proxy" "ALL_PROXY=$proxy" \
          "no_proxy=$no_proxy" "NO_PROXY=$no_proxy")"
      else
        new=""
      fi

      pending=/run/nix-daemon-proxy.pending
      old="$(cat "$env_file" 2>/dev/null || true)"
      if [[ ! -e $env_file || $new != "$old" ]]; then
        umask 022
        printf '%s\n' "$new" >"$env_file.tmp"
        mv -f "$env_file.tmp" "$env_file"
        touch "$pending"
        if [[ -n $new ]]; then
          echo "nix-daemon proxy: via $proxy"
        else
          echo "nix-daemon proxy: direct (Clash on 7897 not reachable)"
        fi
      fi

      [[ -e $pending ]] || exit 0
      # daemon 未运行：下次 socket 激活自然读取新文件，无需重启。
      if ! systemctl is-active --quiet nix-daemon.service; then
        rm -f "$pending"
        exit 0
      fi
      # 只有 daemon 主进程、没有任何客户端子进程时才重启，避免打断构建；
      # 繁忙时保留 pending 标记，静默等下一轮（不重复刷日志）。
      if (( $(pgrep -c -x nix-daemon || true) <= 1 )); then
        systemctl restart nix-daemon.service
        rm -f "$pending"
        echo "nix-daemon restarted to apply proxy setting"
      fi
    '';
  };

  systemd.timers.nix-daemon-proxy-detect = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "1min";
      OnUnitActiveSec = "1min";
      AccuracySec = "15s";
    };
  };
}
