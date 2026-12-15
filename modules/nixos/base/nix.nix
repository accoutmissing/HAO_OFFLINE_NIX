{ lib, myvars, pkgs, ... }:
{
  nixpkgs.config.allowUnfree = true;

  nix = {
    settings = {
      # mkForce 避免与 NixOS 默认的 cache.nixos.org/ 重复叠加
      substituters = lib.mkForce myvars.cachixSubstituters;
      trusted-public-keys = lib.mkForce myvars.cachixTrustedPublicKeys;

      auto-optimise-store = false;

      experimental-features = [ "nix-command" "flakes" ];
      # 不设 trusted-users：它等同 root，wheel 加入会让 admin 的 Agent 借此提权

      # 缩短超时，避免国际连接卡死
      download-attempts = 3;
      connect-timeout = 10;

      # 防止根分区写满导致激活失败
      min-free = 5 * 1024 * 1024 * 1024;
      max-free = 20 * 1024 * 1024 * 1024;
    };

    # 不按时间 GC，以免容量富余时也删掉可回滚的版本；由下方按容量清理
  };

  # store 超过 50 GiB 时从最旧的系统代删起，始终保留当前代和上一代，构建进行中则跳过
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

  # nix-daemon 代理按运行时探测：Clash Verge 是图形客户端，无人登录时不运行，写死代理会让非镜像下载全失败。
  # 首次 socket 激活时 env 文件可能还不存在，"-" 前缀让其按直连启动（开机时 Clash 本就未运行）；
  # 不能用 Before=nix-daemon.socket 排序，会与 basic.target 形成依赖环。
  systemd.services.nix-daemon.serviceConfig.EnvironmentFile = "-/run/nix-daemon-proxy.env";

  systemd.services.nix-daemon-proxy-detect = {
    description = "Select HTTP proxy for nix-daemon based on local Clash availability";
    before = [ "nix-daemon.service" ];
    wantedBy = [ "multi-user.target" ];
    path = with pkgs; [ coreutils procps systemd ];
    serviceConfig = {
      Type = "oneshot";
      # oneshot 默认无启动超时；探测异常时会永久拖住 multi-user.target 和
      # nixos-rebuild switch。
      TimeoutStartSec = "15s";
    };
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
      # pending 里记录排队时 daemon 的 MainPID：PID 变了才算重启生效。若排队的
      # 重启被后来的事务取消，标记会保留，下一轮重试。
      current_pid="$(systemctl show -p MainPID --value nix-daemon.service)"
      if [[ -s $pending && "$(cat "$pending")" != "$current_pid" ]]; then
        rm -f "$pending"
        exit 0
      fi
      if (( $(pgrep -c -x nix-daemon || true) <= 1 )); then
        # 必须 --no-block：同步 restart 会等待 nix-daemon 的 job，而该 job 因本单元的
        # Before= 正在等本单元退出，同一事务内互相死锁（switch-to-configuration 挂起）。
        # 排队后 daemon 无论何时启动都会读到上面已写入的 env 文件。
        printf '%s\n' "$current_pid" >"$pending"
        systemctl restart --no-block nix-daemon.service
        echo "nix-daemon restart queued to apply proxy setting"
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
