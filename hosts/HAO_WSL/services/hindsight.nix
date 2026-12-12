# Hindsight 记忆服务 + 控制面。上游不在 nixpkgs（PyPI hindsight-all + npm 控制面），
# 运行时按上游方式装在 venv / node_modules，这里只生成 systemd 单元。
#
# 一次性初始化（HAO_WSL 内，root 执行）：
#   install -d -o hindsight -g hindsight /var/lib/hindsight /var/lib/hindsight-cp
#   sudo -u hindsight /run/current-system/sw/bin/python3.14 -m venv /var/lib/hindsight/venv
#   sudo -u hindsight /var/lib/hindsight/venv/bin/pip install \
#     -i https://pypi.tuna.tsinghua.edu.cn/simple hindsight-all==0.9.1
#   sudo -u hindsight npm install --prefix /var/lib/hindsight-cp \
#     --registry=https://registry.npmmirror.com @vectorize-io/hindsight-control-plane@0.9.1
#
# 密钥及 HINDSIGHT_* / HF_* / PORT 等变量放 /etc/hindsight.env（root:root 0600，不入 Git）。
#
# ⚠️ 还原 pg_dump 时不要导入应用已建好表的库：除 “relation already exists” 外，
#   这些表的 COPY 数据会被静默丢弃。应先重建空库再导入：
#     systemctl stop hindsight hindsight-cp
#     sudo -u postgres psql -c 'DROP DATABASE hindsight WITH (FORCE);'
#     sudo -u postgres psql -c 'CREATE DATABASE hindsight OWNER hindsight;'
#     sudo -u postgres psql -X -d hindsight -v ON_ERROR_STOP=1 -f <dump.sql>

{ config, lib, pkgs, ... }:

let
  stateDir = "/var/lib/hindsight";
  cpDir = "/var/lib/hindsight-cp";
  envFile = "/etc/hindsight.env";

  # 上游预编译产物需要的库：dlopen 的 Python wheels 靠 LD_LIBRARY_PATH（nix-ld 对其无效），
  # 被 exec 的预编译二进制靠 nix-ld。
  nativeLibs = with pkgs; [
    stdenv.cc.cc.lib
    icu70
    zlib
    zstd
    lz4
    xz
    bzip2
    openssl
    krb5
    libxml2
    readline
    ncurses
  ];
  nativeLibPath = lib.makeLibraryPath nativeLibs;

  # 密钥文件必须是 root:root 0600 的普通文件，否则拒绝启动（同 penpot）。
  checkEnvFile = pkgs.writeShellScript "hindsight-check-env" ''
    if [ ! -f ${envFile} ] || [ -L ${envFile} ]; then
      echo "${envFile} missing (see hosts/HAO_WSL/services/hindsight.nix header)" >&2
      exit 1
    fi
    if [ "$(${pkgs.coreutils}/bin/stat -c '%a:%U:%G' ${envFile})" != "600:root:root" ]; then
      echo "${envFile} must be root:root 0600" >&2
      exit 1
    fi
  '';

  # 不改变运行语义的轻量沙箱。
  sandbox = {
    NoNewPrivileges = true;
    PrivateTmp = true;
    ProtectSystem = "full";
    ProtectKernelTunables = true;
    ProtectKernelModules = true;
    ProtectControlGroups = true;
    RestrictSUIDSGID = true;
    LockPersonality = true;
  };
in
{
  users.groups.hindsight.gid = 1510;
  users.users.hindsight = {
    isSystemUser = true;
    group = "hindsight";
    uid = 1510;
    home = stateDir;
    description = "Hindsight 记忆服务";
  };

  # 用系统 PostgreSQL 而非上游内嵌的 pg0：后者在 NixOS 上需一串兼容层，
  # 且返回的连接 URI 为 None，应用拿不到数据库地址。
  services.postgresql = {
    enable = true;
    package = pkgs.postgresql_18; # 大版本须与现有数据一致
    extensions = ps: [ ps.pgvector ];
    ensureDatabases = [ "hindsight" ];
    ensureUsers = [
      {
        name = "hindsight";
        ensureDBOwnership = true;
      }
    ];
  };

  # NixOS 只安装扩展文件，CREATE EXTENSION 需在库内执行
  systemd.services.hindsight-db-init = {
    description = "确保 hindsight 库存在 pgvector 扩展";
    after = [ "postgresql.service" ];
    requires = [ "postgresql.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      User = "postgres";
    };
    script = ''
      # 首次激活时数据库可能还没建好（ensureDatabases 在 postgresql.service 的激活阶段完成），
      # 直接 psql 会报 database "hindsight" does not exist；这里自带重试，避免首启失败。
      for attempt in $(seq 1 30); do
        if ${config.services.postgresql.package}/bin/psql -d hindsight \
          -c 'CREATE EXTENSION IF NOT EXISTS vector;'; then
          exit 0
        fi
        echo "hindsight 库尚未就绪（第 $attempt 次重试），2 秒后继续..."
        sleep 2
      done
      echo "hindsight 库 60 秒内未就绪" >&2
      exit 1
    '';
  };

  systemd.tmpfiles.rules = [
    "d ${stateDir} 0750 hindsight hindsight -"
    "d ${cpDir} 0750 hindsight hindsight -"
    # 供预编译二进制按通用 Linux 布局查找时区库
    "d /usr/share 0755 root root -"
    "L+ /usr/share/zoneinfo - - - - /etc/zoneinfo"
  ];

  programs.nix-ld = {
    enable = true;
    libraries = nativeLibs;
  };

  # API，8888
  systemd.services.hindsight = {
    description = "Hindsight Agent Memory Server";
    after = [
      "network.target"
      "postgresql.service"
      "hindsight-db-init.service"
    ];
    wants = [ "hindsight-db-init.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = sandbox // {
      User = "hindsight";
      Group = "hindsight";
      WorkingDirectory = stateDir;
      ExecStartPre = "+${checkEnvFile}";
      ExecStart = "${stateDir}/venv/bin/hindsight-api";
      Restart = "always";
      RestartSec = 5;
      EnvironmentFile = envFile;
      Environment = [
        "LD_LIBRARY_PATH=${nativeLibPath}"
        # unix socket + peer 认证（系统用户与角色同名）
        "HINDSIGHT_API_DATABASE_URL=postgresql://hindsight@/hindsight?host=/run/postgresql"
        # 无 GPU 直通，强制 CPU 以免 CUDA 探测
        "HINDSIGHT_API_EMBEDDINGS_LOCAL_FORCE_CPU=true"
      ];
    };
  };

  # 控制面 Web UI，9999
  systemd.services.hindsight-cp = {
    description = "Hindsight Control Plane (Web UI)";
    after = [ "network.target" "hindsight.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = sandbox // {
      User = "hindsight";
      Group = "hindsight";
      ExecStartPre = "+${checkEnvFile}";
      WorkingDirectory = "${cpDir}/node_modules/@vectorize-io/hindsight-control-plane";
      ExecStart = "${pkgs.nodejs_22}/bin/node standalone/server.js";
      Restart = "always";
      RestartSec = 5;
      EnvironmentFile = envFile;
      Environment = [ "PATH=${pkgs.nodejs_22}/bin" ];
    };
  };
}
