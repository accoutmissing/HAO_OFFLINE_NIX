{ config, lib, pkgs, inputs, myvars, ... }:
let
  inherit (lib) mkEnableOption mkIf;
  cfg = config.modules.desktop.noctalia;
  system = pkgs.stdenv.hostPlatform.system;
  noctaliaPkg = inputs.noctalia.packages.${system}.default;
in
{
  options.modules.desktop = {
    noctalia = {
      enable = mkEnableOption "Noctalia 桌面壳层（bar、dock、通知、锁屏、启动器）";
    };
  };

  config = mkIf cfg.enable {
    environment.systemPackages = with pkgs; [
      noctaliaPkg
      swayidle
      tmux # HAO AI 面板的持久会话（收起面板不丢 agent）
    ];

    services.upower.enable = true;

    # 外观/壁纸经 passwordlessSyncUsers 从桌面 Noctalia 同步
    services.displayManager.noctalia-greeter = {
      enable = true;
      passwordlessSyncUsers = [ myvars.username ];
      cursorTheme = {
        package = pkgs.bibata-cursors;
        name = "Bibata-Modern-Ice";
      };
      settings = {
        session.default = "Niri";
        user.default = myvars.username;
        keyboard = {
          layout = "us";
          numlock = true;
        };
      };
    };

    home-manager.users.${myvars.username} = {
      programs.noctalia.package = noctaliaPkg;

      imports = [
        inputs.noctalia.homeModules.default
      ];

      # ⚠ 有用户配置时 niri 不合并默认键位，必须自带完整键位，否则登录后无法操作
      xdg.configFile."niri/config.kdl".text = ''
        // 立即拉起 Noctalia（离线 0s 阻塞）；若开机瞬间 DNS 尚未就绪，后台异步等待并在联网后刷新一次配置。
        spawn-at-startup "noctalia"
        spawn-at-startup "sh" "-c" "getent hosts api.open-meteo.com >/dev/null 2>&1 && exit 0; for _ in $(seq 1 30); do sleep 1; if getent hosts api.open-meteo.com >/dev/null 2>&1; then noctalia msg config-reload >/dev/null 2>&1 || true; exit 0; fi; done"
        spawn-at-startup "swayidle" "-w" "timeout" "300" "noctalia msg session lock" "before-sleep" "noctalia msg session lock"

        prefer-no-csd

        // A+B：niri 26.04 原生背景模糊（Noctara-Dots 实测参数，本机 niri validate 通过）
        blur {
            passes 2
            offset 3.0
            noise 0.03
            saturation 1.0
        }

        // A+B：Noctalia V5.6.0 的 layer namespace 实测值（niri msg layers）：
        //   noctalia-bar-main / noctalia-dock（当前会话已存在）
        //   源码 src/shell/*：noctalia-panel / noctalia-attached-panel /
        //   noctalia-notification / noctalia-osd（打开面板/通知/OSD 时才出现）
        // xray false = 模糊"背后的内容"，而不是模糊层自己。
        // ⚠ 不要加 blur true：dock.auto_hide=true 会常驻一个不可见的底部 dock 层，
        // 加上 blur 后隐藏态 dock 也照样被糊，屏底会出现一条永久置顶的磨砂带。
        // 可见区的模糊由 Noctalia 自己的 compositor_blur 请求，这里只定 xray 模式。
        layer-rule {
            match namespace=r#"^noctalia-(bar-[^"]+|dock|panel|attached-panel|notification|osd)$"#
            background-effect {
                xray false
            }
        }

        // A+B：壁纸层压到 backdrop（笔记本 wallpaper=false 时不生效，台式机才有意义）
        layer-rule {
            match namespace="^noctalia-wallpaper$"
            place-within-backdrop true
        }

        // V5：通知动作与窗口激活在无效 serial 时也能正常工作
        debug {
            honor-xdg-activation-with-invalid-serial
        }

        // V5：设置窗口浮起（1080x920），不要被当作普通窗口平铺
        window-rule {
            match app-id=r#"^dev\.noctalia\.Noctalia$"#
            open-floating true
            default-column-width { fixed 1080; }
            default-window-height { fixed 920; }
        }

        // V5：overview 用纯色背景（笔记本关闭壁纸，避免依赖 backdrop layer）
        overview {
            backdrop-color "#181825"
        }

        input {
            keyboard {
                xkb {
                }
            }
            touchpad {
                tap
                natural-scroll
            }
        }

        // 光标：与 Home Manager 的 home.pointerCursor 保持一致
        cursor {
            xcursor-theme "Bibata-Modern-Ice"
            xcursor-size 24
            hide-when-typing
            hide-after-inactive-ms 2000
        }

        ${lib.optionalString config.modules.desktop.ai-agent.enable ''
          // AI 工作区保留原名（当前就是主工作区），面板不再固定打开到这里
          workspace "AI" {}
        ''}

        // A+B：所有窗口统一 12px 圆角 + 半透 + 背景模糊（焦点环/边框保留 1px）
        window-rule {
            geometry-corner-radius 12
            clip-to-geometry true
            draw-border-with-background false
            opacity 0.975
            background-effect {
                blur true
                xray false
            }
        }

        ${lib.optionalString config.modules.desktop.ai-agent.enable ''
          // HAO AI 面板：右侧悬浮卡片，外观对齐 Noctalia 面板
          // （Noctalia radiusL = 20、backgroundOpacity = 0.93、默认开启模糊）
          // 必须放在上面的 8px 通配规则之后：后定义的同名属性才会覆盖先定义的。
          window-rule {
              match app-id=r#"^hao-ai$"#
              open-floating true
              default-floating-position x=13 y=13 relative-to="top-right"
              default-column-width { fixed 720; }
              default-window-height { proportion 0.9; }
              geometry-corner-radius 20
              clip-to-geometry true
              opacity 0.93
              background-effect { blur true; }
              focus-ring { off; }
              border { off; }
              shadow { off; }
          }
        ''}

        layout {
            // A+B：间距 10，薰衣草强调色焦点环 2px；边框保留 1px
            gaps 10
            focus-ring {
                width 2
                active-color "#ddb9f7"
                inactive-color "#2e2a38"
            }
            border {
                width 1
            }
            // A：保守阴影（hoenn 实测值）
            shadow {
                on
                draw-behind-window true
                softness 30
                spread 5
                offset x=0 y=5
                color "#0007"
            }
        }

        // 打开/关闭动画对齐 Noctalia 面板的节奏（全局生效）
        animations {
            window-open {
                duration-ms 220
                curve "cubic-bezier" 0.05 0.7 0.1 1
            }
            window-close {
                duration-ms 150
                curve "ease-out-quad"
            }
        }

        // hotkey-overlay-title 决定快捷键提示浮层里显示的文字；
        // 未自定义时 niri 会用英文动作名，这里统一改成中文。
        binds {
            // ── 基础 ──
            Mod+Shift+Slash hotkey-overlay-title="显示快捷键提示" { show-hotkey-overlay; }
            Mod+Return hotkey-overlay-title="打开终端" { spawn "kitty"; }
            Mod+T hotkey-overlay-title="打开终端（备用键）" { spawn "kitty"; }
            Mod+Q hotkey-overlay-title="关闭窗口" { close-window; }
            Mod+Shift+E hotkey-overlay-title="退出 niri" { quit; }

            // ── Noctalia ──
            Mod+Space hotkey-overlay-title="打开应用启动器" { spawn-sh "noctalia msg panel-toggle launcher"; }
            Mod+Alt+L hotkey-overlay-title="锁屏" { spawn-sh "noctalia msg session lock"; }
            ${lib.optionalString config.modules.desktop.ai-agent.enable ''
              Mod+grave hotkey-overlay-title="呼出 / 收起 AI Agent" { spawn "hao-agent-toggle"; }
              Mod+Shift+Ctrl+A hotkey-overlay-title="AI Agent（备用键）" { spawn "hao-agent-toggle"; }
            ''}

            // ── 焦点移动 ──
            Mod+Left  hotkey-overlay-title="焦点左移" { focus-column-left; }
            Mod+Right hotkey-overlay-title="焦点右移" { focus-column-right; }
            Mod+Up    hotkey-overlay-title="焦点上移" { focus-window-up; }
            Mod+Down  hotkey-overlay-title="焦点下移" { focus-window-down; }
            Mod+H hotkey-overlay-title="焦点左移（备用键）" { focus-column-left; }
            Mod+L hotkey-overlay-title="焦点右移（备用键）" { focus-column-right; }
            Mod+K hotkey-overlay-title="焦点上移（备用键）" { focus-window-up; }
            Mod+J hotkey-overlay-title="焦点下移（备用键）" { focus-window-down; }

            // ── 窗口移动 ──
            Mod+Shift+Left  hotkey-overlay-title="当前列左移" { move-column-left; }
            Mod+Shift+Right hotkey-overlay-title="当前列右移" { move-column-right; }
            Mod+Shift+Up    hotkey-overlay-title="窗口上移" { move-window-up; }
            Mod+Shift+Down  hotkey-overlay-title="窗口下移" { move-window-down; }
            Mod+Shift+H hotkey-overlay-title="当前列左移（备用键）" { move-column-left; }
            Mod+Shift+L hotkey-overlay-title="当前列右移（备用键）" { move-column-right; }
            Mod+Shift+K hotkey-overlay-title="窗口上移（备用键）" { move-window-up; }
            Mod+Shift+J hotkey-overlay-title="窗口下移（备用键）" { move-window-down; }

            // ── 工作区 ──
            Mod+Page_Up   hotkey-overlay-title="上一个工作区" { focus-workspace-up; }
            Mod+Page_Down hotkey-overlay-title="下一个工作区" { focus-workspace-down; }
            Mod+U hotkey-overlay-title="下一个工作区（备用键）" { focus-workspace-down; }
            Mod+I hotkey-overlay-title="上一个工作区（备用键）" { focus-workspace-up; }
            Mod+1 hotkey-overlay-title="切换到工作区 1" { focus-workspace 1; }
            Mod+2 hotkey-overlay-title="切换到工作区 2" { focus-workspace 2; }
            Mod+3 hotkey-overlay-title="切换到工作区 3" { focus-workspace 3; }
            Mod+4 hotkey-overlay-title="切换到工作区 4" { focus-workspace 4; }
            Mod+5 hotkey-overlay-title="切换到工作区 5" { focus-workspace 5; }
            Mod+6 hotkey-overlay-title="切换到工作区 6" { focus-workspace 6; }
            Mod+7 hotkey-overlay-title="切换到工作区 7" { focus-workspace 7; }
            Mod+8 hotkey-overlay-title="切换到工作区 8" { focus-workspace 8; }
            Mod+9 hotkey-overlay-title="切换到工作区 9" { focus-workspace 9; }
            Mod+Shift+1 hotkey-overlay-title="当前列移到工作区 1" { move-column-to-workspace 1; }
            Mod+Shift+2 hotkey-overlay-title="当前列移到工作区 2" { move-column-to-workspace 2; }
            Mod+Shift+3 hotkey-overlay-title="当前列移到工作区 3" { move-column-to-workspace 3; }
            Mod+Shift+4 hotkey-overlay-title="当前列移到工作区 4" { move-column-to-workspace 4; }
            Mod+Shift+5 hotkey-overlay-title="当前列移到工作区 5" { move-column-to-workspace 5; }
            Mod+Shift+6 hotkey-overlay-title="当前列移到工作区 6" { move-column-to-workspace 6; }
            Mod+Shift+7 hotkey-overlay-title="当前列移到工作区 7" { move-column-to-workspace 7; }
            Mod+Shift+8 hotkey-overlay-title="当前列移到工作区 8" { move-column-to-workspace 8; }
            Mod+Shift+9 hotkey-overlay-title="当前列移到工作区 9" { move-column-to-workspace 9; }

            // ── 布局 ──
            Mod+R hotkey-overlay-title="切换预设列宽" { switch-preset-column-width; }
            Mod+F hotkey-overlay-title="最大化当前列" { maximize-column; }
            Mod+Shift+F hotkey-overlay-title="窗口全屏" { fullscreen-window; }
            Mod+Minus hotkey-overlay-title="列宽 -10%" { set-column-width "-10%"; }
            Mod+Equal hotkey-overlay-title="列宽 +10%" { set-column-width "+10%"; }
            // 窗口高度调整：同一列里堆叠多个窗口时才有效
            Mod+Shift+Minus hotkey-overlay-title="窗口高度 -10%" { set-window-height "-10%"; }
            Mod+Shift+Equal hotkey-overlay-title="窗口高度 +10%" { set-window-height "+10%"; }
            Mod+Ctrl+Shift+R hotkey-overlay-title="切换预设窗口高度" { switch-preset-window-height; }
            Mod+Ctrl+R hotkey-overlay-title="重置窗口高度" { reset-window-height; }
            Mod+Comma  hotkey-overlay-title="把窗口并入当前列" { consume-window-into-column; }
            Mod+Period hotkey-overlay-title="把窗口移出当前列" { expel-window-from-column; }

            // ── 截图 ──
            Print hotkey-overlay-title="截图" { screenshot; }
            Ctrl+Print hotkey-overlay-title="全屏截图" { screenshot-screen; }
            Alt+Print hotkey-overlay-title="窗口截图" { screenshot-window; }

            // ── 音量 / 亮度（Noctalia OSD） ──
            XF86AudioLowerVolume hotkey-overlay-title="音量 -" allow-when-locked=true { spawn-sh "noctalia msg volume-down"; }
            XF86AudioRaiseVolume hotkey-overlay-title="音量 +" allow-when-locked=true { spawn-sh "noctalia msg volume-up"; }
            XF86AudioMute        hotkey-overlay-title="静音" allow-when-locked=true { spawn-sh "noctalia msg volume-mute"; }
            XF86MonBrightnessDown hotkey-overlay-title="亮度 -" allow-when-locked=true { spawn-sh "noctalia msg brightness-down"; }
            XF86MonBrightnessUp   hotkey-overlay-title="亮度 +" allow-when-locked=true { spawn-sh "noctalia msg brightness-up"; }
        }
      '';

      # 仅 AI 面板用（kitty 通过 -f 指定），不影响普通终端
      xdg.configFile."tmux/hao-ai.conf".text = ''
        # 面板形态：不要底部状态栏，保留鼠标与真彩色
        set -g status off
        set -g mouse on
        set -g escape-time 0
        set -g focus-events on
        set -g allow-passthrough on
        set -g history-limit 10000
        set -g default-terminal "tmux-256color"
        set -sg terminal-features ",*:RGB"
      '';

      programs.noctalia = {
        enable = true;

        # 键名见官方 example.toml (v5.6.0)；壁纸/桌面组件由 HAO_OFFLINE 用 mkForce 关掉
        settings = {
          shell = {
            lang = "zh-CN";
          };

          theme = {
            mode = "dark";
            source = "builtin";
            builtin = "Noctalia";
            templates = {
              enable_builtin_templates = true;
              builtin_ids = [ "gtk" ];
            };
          };

          wallpaper = {
            enabled = lib.mkDefault true;
            fill_mode = "crop";
          };

          desktop_widgets = {
            enabled = lib.mkDefault true;
          };

          # 关闭：即使 auto_hide 也会在屏底留一条空的磨砂带；用 Mod+Space 启动器即可
          dock = {
            enabled = false;
            position = "bottom";
            auto_hide = true;
          };

          bar.main = {
            position = "top";
            thickness = 28;
            margin_edge = 8;
            margin_ends = 12;
            padding = 12;
            widget_spacing = 8;
            radius = 12;
            background_opacity = 0.85;
            compositor_blur = true;
            shadow = true;
            capsule = true;
            capsule_fill = "surface_container";
            capsule_opacity = 0.92;
            capsule_border = "outline_variant";
            capsule_border_width = 1.0;
            start = [ "launcher" "clock" "workspaces" ];
            center = [ ];
            end = [
              "hao-agent"
              "tray"
              "volume"
              "brightness"
              "battery"
              "control-center"
            ];
          };

          backdrop = {
            enabled = true;
            blur_intensity = 0.5;
            tint_intensity = 0.3;
          };

          # 点击由插件的 onClick / onRightClick 处理，这里不能写 actions，否则会覆盖回调
          widget = {
            "hao-agent" = {
              type = "hao/ai-agent:bar";
            };
          };

          # 插件放在 assets/ 而非 modules/nixos/desktop：后者经 scanPaths 会被当模块导入
          plugins = {
            auto_update = "none";
            enabled = [ "hao/ai-agent" ];
            source = [
              {
                name = "hao-local";
                kind = "path";
                location = "${../../../assets/noctalia-plugins}";
                enabled = true;
              }
            ];
          };
        };
      };
    };
  };
}
