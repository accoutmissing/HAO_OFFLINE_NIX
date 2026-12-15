# Penpot，由官方 docker compose 翻译为 oci-containers。
#   * 容器名沿用 compose 的 service 名，在同名 docker network 内互相解析。
#   * assets 卷文件属主为 1001:1001，tar 还原时须保留数字属主。
#   * oci-containers 不支持 healthcheck，靠单元顺序 + 重启策略，后端会自行重试连库。
#   * 机密文件由 scripts/install-secrets.sh 安装为 root:root 0600。
#     改 POSTGRES_PASSWORD 不会轮换已有库的角色密码，轮换步骤见 README。
#
# 证书不入 Git：缺失时 penpot-certs.service 以探测到的局域网 IP 自签，需导入信任存储。

{ lib, pkgs, ... }:

let
  version = "2.17.1";
  mirror = "docker.m.daocloud.io"; # 国内可达的镜像前缀
  penpotImage = name: "${mirror}/penpotapp/${name}:${version}";

  # 按摘要锁定，防止上游重推同名标签；标签仅供阅读。
  # 升级：docker pull <镜像>:<新标签> 后用 docker image inspect 取 RepoDigests。
  pinned = {
    postgres = "${mirror}/library/postgres:15@sha256:7e2070cf6ad06fb3cbbd141b1bafbb7fd5bb63e2b6001e6daf34448eb555e4b3";
    valkey = "${mirror}/valkey/valkey:8.1@sha256:640c5e62cea04b6d6f2084232651d0cc70362d31f4f805e7be94dbed6855e8f2";
    mailcatcher = "${mirror}/sj26/mailcatcher@sha256:572048324658d2198e0a96785cca4f0260f2c4cadb2cb057bd837b9ee0c60533";
    traefik = "${mirror}/traefik:v3.7.14@sha256:b588cb566045e1ebb185948a8e2456f9705cb915b5f0fb5ee698184233997817";
  };

  network = "penpot";
  netOpt = "--network=${network}";

  certsDir = "/var/lib/penpot/certs";
  penpotSecretsFile = "/var/lib/hao-secrets/penpot.env";
  postgresSecretsFile = "/var/lib/hao-secrets/penpot-postgres.env";

  # 运行时探测生成，避免把某台机器的局域网 IP 硬编码进仓库
  publicUriEnvFile = "/run/penpot-public-uri.env";
  publicUriOpt = "--env-file=${publicUriEnvFile}";

  # 容器 preStart 也引用此脚本：探测逻辑变化会让单元变化，切换时自动重启相关容器。
  # 按 IP 网段而非接口名识别：WSL 镜像网络会把 Windows 适配器改名为 ethN。
  detectLanIp = pkgs.writeShellScript "penpot-detect-lan-ip" ''
    ip=
    # 1) EasyTier 组网网段的本机地址（各机器的稳定组网地址，按机器自动适配）
    ip="$(${pkgs.iproute2}/bin/ip -4 -o addr show scope global 2>/dev/null | ${pkgs.gawk}/bin/awk '$4 ~ /^10\.144\.144\./ { sub(/\/.*/, "", $4); print $4; exit }')" || ip=
    if [ -z "$ip" ]; then
      # 2) 默认路由源地址，仅接受 RFC1918 私网（排除 198.18.x TUN 与公网）
      ip="$(${pkgs.iproute2}/bin/ip -4 route get 1.1.1.1 2>/dev/null | ${pkgs.gawk}/bin/awk '{ for (i = 1; i <= NF; i++) if ($i == "src") { print $(i + 1); exit } }')" || ip=
      case "$ip" in
        10.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*) ;;
        *) ip= ;;
      esac
    fi
    if [ -z "$ip" ]; then
      # 3) 首个私网全局地址（跳过 lo/docker/bridge）
      ip="$(${pkgs.iproute2}/bin/ip -4 -o addr show scope global 2>/dev/null | ${pkgs.gawk}/bin/awk '$2 !~ /^(lo|docker|br-|veth)/ && ($4 ~ /^10\./ || $4 ~ /^192\.168\./ || $4 ~ /^172\.(1[6-9]|2[0-9]|3[01])\./) { sub(/\/.*/, "", $4); print $4; exit }')" || ip=
    fi
    if [ -z "$ip" ]; then
      ip=127.0.0.1
    fi
    echo "PENPOT_PUBLIC_URI=https://''${ip}:9001" > ${publicUriEnvFile}
    echo "penpot-detect-lan-ip: ''${ip}"
  '';

  # docker 在 -v 源路径缺失时会创建目录占位，须先清理再判断证书是否存在
  ensurePenpotCerts = pkgs.writeShellScript "ensure-penpot-certs" ''
    crt=${certsDir}/penpot.crt
    key=${certsDir}/penpot.key
    for f in "$crt" "$key"; do
      if [ -d "$f" ]; then
        echo "penpot-certs: removing docker-created directory placeholder ''${f}"
        rm -rf "$f"
      fi
    done
    if [ -f "$crt" ] && [ -f "$key" ]; then
      echo "penpot-certs: using existing certificate"
      exit 0
    fi
    ip="$(sed -n 's|^PENPOT_PUBLIC_URI=https://\([0-9.]*\):9001$|\1|p' ${publicUriEnvFile})"
    if [ -z "$ip" ]; then
      ip=127.0.0.1
    fi
    echo "penpot-certs: generating self-signed certificate for ''${ip}"
    ${pkgs.openssl}/bin/openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
      -keyout "$key" -out "$crt" \
      -subj "/CN=''${ip}" \
      -addext "subjectAltName=IP:''${ip},IP:127.0.0.1,DNS:localhost"
    chmod 600 "$key"
    chmod 644 "$crt"
  '';

  assetsMount = "--mount=type=volume,src=penpot_penpot_assets,dst=/opt/data/assets";
  postgresMount = "--mount=type=volume,src=penpot_penpot_postgres_v15,dst=/var/lib/postgresql/data";

  penpotFlags = {
    # 遥测在国内网络下易超时重试、占用后台 worker
    PENPOT_FLAGS =
      "disable-email-verification enable-smtp enable-prepl-server disable-secure-session-cookies enable-mcp disable-telemetry";
    # PENPOT_PUBLIC_URI 由 detectLanIp 写入 env 文件注入
    PENPOT_HTTP_SERVER_MAX_BODY_SIZE = "367001600";
    PENPOT_HTTP_SERVER_MAX_MULTIPART_BODY_SIZE = "367001600";
  };

  containers = {
    penpot-postgres = {
      image = pinned.postgres;
      environment = {
        POSTGRES_INITDB_ARGS = "--data-checksums";
        POSTGRES_DB = "penpot";
        POSTGRES_USER = "penpot";
      };
      environmentFiles = [ postgresSecretsFile ];
      extraOptions = [ netOpt "--stop-signal=SIGINT" postgresMount ];
    };

    penpot-valkey = {
      image = pinned.valkey;
      environment.VALKEY_EXTRA_FLAGS = "--maxmemory 128mb --maxmemory-policy volatile-lfu";
      extraOptions = [ netOpt ];
    };

    penpot-mailcatch = {
      image = pinned.mailcatcher;
      ports = [ "127.0.0.1:1080:1080" ]; # 仅本机；见 hosts/HAO_WSL/default.nix 防火墙说明
      extraOptions = [ netOpt ];
    };

    penpot-backend = {
      image = penpotImage "backend";
      dependsOn = [ "penpot-postgres" "penpot-valkey" ];
      environment = penpotFlags // {
        PENPOT_DATABASE_URI = "postgresql://penpot-postgres/penpot";
        PENPOT_DATABASE_USERNAME = "penpot";
        PENPOT_REDIS_URI = "redis://penpot-valkey/0";
        PENPOT_OBJECTS_STORAGE_BACKEND = "fs";
        PENPOT_OBJECTS_STORAGE_FS_DIRECTORY = "/opt/data/assets";
        # 须与 PENPOT_FLAGS 的 disable-telemetry 一致
        PENPOT_TELEMETRY_ENABLED = "false";
        PENPOT_SMTP_DEFAULT_FROM = "no-reply@example.com";
        PENPOT_SMTP_DEFAULT_REPLY_TO = "no-reply@example.com";
        PENPOT_SMTP_HOST = "penpot-mailcatch";
        PENPOT_SMTP_PORT = "1025";
        PENPOT_SMTP_TLS = "false";
        PENPOT_SMTP_SSL = "false";
      };
      environmentFiles = [ penpotSecretsFile ];
      extraOptions = [ netOpt assetsMount publicUriOpt ];
    };

    penpot-exporter = {
      image = penpotImage "exporter";
      dependsOn = [ "penpot-valkey" ];
      environment = {
        PENPOT_INTERNAL_URI = "http://penpot-frontend:8080";
        PENPOT_REDIS_URI = "redis://penpot-valkey/0";
      };
      environmentFiles = [ penpotSecretsFile ];
      extraOptions = [ netOpt publicUriOpt ];
    };

    penpot-mcp = {
      image = penpotImage "mcp";
      extraOptions = [ netOpt ];
    };

    penpot-frontend = {
      image = penpotImage "frontend";
      dependsOn = [ "penpot-backend" "penpot-exporter" "penpot-mcp" ];
      environment = penpotFlags;
      extraOptions = [ netOpt assetsMount publicUriOpt ];
    };

    traefik = {
      # 只用 file provider，不挂载 docker.sock：它等同宿主 root，traefik 被攻破即可接管整机
      image = pinned.traefik;
      dependsOn = [ "penpot-frontend" ];
      cmd = [
        "--providers.file.filename=/etc/traefik/dynamic.yml"
        "--providers.file.watch=true"
        "--entryPoints.websecure.address=:9001"
      ];
      volumes = [
        "${certsDir}/penpot.crt:/certs/penpot.crt:ro"
        "${certsDir}/penpot.key:/certs/penpot.key:ro"
        "/etc/penpot/traefik-dynamic.yml:/etc/traefik/dynamic.yml:ro"
      ];
      ports = [ "9001:9001" ];
      extraOptions = [ netOpt ];
    };
  };
in
{
  virtualisation.docker.enable = true;

  # 容器日志有界，防止撑满根分区
  virtualisation.docker.daemon.settings = {
    log-driver = "json-file";
    log-opts = {
      max-size = "10m";
      max-file = "3";
    };
  };
  # 不加 --all/--volumes：保留有标签的镜像和 Penpot 命名卷
  virtualisation.docker.autoPrune = {
    enable = true;
    dates = "weekly";
  };

  # traefik 静态路由 + 默认证书（非机密）
  environment.etc."penpot/traefik-dynamic.yml".text = ''
    http:
      routers:
        penpot:
          rule: "PathPrefix(`/`)"
          entryPoints:
            - websecure
          service: penpot
          tls: {}
      services:
        penpot:
          loadBalancer:
            servers:
              - url: "http://penpot-frontend:8080"
    tls:
      stores:
        default:
          defaultCertificate:
            certFile: /certs/penpot.crt
            keyFile: /certs/penpot.key
  '';

  systemd.tmpfiles.rules = [
    "d /var/lib/penpot 0755 root root -"
    "d ${certsDir} 0755 root root -"
  ];

  virtualisation.oci-containers = {
    backend = "docker";
    inherit containers;
  };

  systemd.services = {
    penpot-network = {
      description = "创建 Penpot 容器网络";
      after = [ "docker.service" ];
      requires = [ "docker.service" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        ${pkgs.docker}/bin/docker network inspect ${network} >/dev/null 2>&1 \
          || ${pkgs.docker}/bin/docker network create ${network}
      '';
    };
    penpot-public-uri = {
      description = "Detect LAN IP and generate Penpot PUBLIC_URI env file";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = detectLanIp;
        RemainAfterExit = true;
      };
    };

    penpot-certs = {
      description = "Ensure Penpot traefik TLS certificate (self-signed fallback)";
      after = [ "network-online.target" "penpot-public-uri.service" ];
      wants = [ "network-online.target" "penpot-public-uri.service" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = ensurePenpotCerts;
        RemainAfterExit = true;
      };
    };
  } // lib.genAttrs (map (name: "docker-${name}") (lib.attrNames containers)) (unitName:
    let
      cname = lib.removePrefix "docker-" unitName;
    in
    {
      after = [ "penpot-network.service" "penpot-public-uri.service" "penpot-certs.service" ];
      wants = [ "penpot-network.service" "penpot-public-uri.service" "penpot-certs.service" ];
    }
    // lib.optionalAttrs (builtins.elem cname [ "penpot-postgres" "penpot-backend" "penpot-frontend" "penpot-exporter" ]) {
      preStart = ''
        ${lib.optionalString (builtins.elem cname [ "penpot-postgres" "penpot-backend" "penpot-exporter" ]) ''
          secrets_file=${if cname == "penpot-postgres" then postgresSecretsFile else penpotSecretsFile}
          if [ ! -f "$secrets_file" ] || [ -L "$secrets_file" ]; then
            echo "Penpot secrets missing: run bash scripts/setup.sh --penpot, then sudo bash scripts/install-secrets.sh --penpot (use --rotate-penpot-db for an existing database)." >&2
            exit 1
          fi
          if [ "$(${pkgs.coreutils}/bin/stat -c '%a:%U:%G' "$secrets_file")" != "600:root:root" ]; then
            echo "Penpot secrets must be owned by root:root with mode 0600: $secrets_file" >&2
            exit 1
          fi
        ''}
        ${lib.optionalString (builtins.elem cname [ "penpot-backend" "penpot-frontend" "penpot-exporter" ]) "exec ${detectLanIp}"}
      '';
    });
}
