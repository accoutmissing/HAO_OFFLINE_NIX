{ config, lib, pkgs, inputs, myvars, ... }:
let
  inherit (lib) mkEnableOption mkIf;
  cfg = config.modules.desktop.noctalia;
  system = pkgs.stdenv.hostPlatform.system;
  # V5 是 meson 编译的原生二进制（C++），不再依赖 quickshell；
  # 原来为 Qt 6.12 打的两处补丁（quickshellQt612 / noctaliaShellQt612）整段移除，
  # 旧绑定仍引用已不存在 input 会导致 eval 失败。
  noctaliaPkg = inputs.noctalia.packages.${system}.default;
  # 登录页背景：与 Noctalia 壁纸同源，构建时预模糊并轻微压暗，
  # 让 ReGreet 的半透明卡片更清晰（GTK 本身不支持实时背景模糊）。
  greeterWallpaper = pkgs.runCommand "noctalia-greeter-wallpaper.png"
    {
      nativeBuildInputs = [ pkgs.imagemagick ];
    } ''
    magick ${noctaliaPkg}/share/noctalia/assets/noctalia-wallpaper.png \
      -resize 2560x1440^ -gravity center -extent 2560x1440 \
      -blur 0x28 -brightness-contrast -8x0 "$out"
  '';
in
{
  options.modules.desktop = {
    noctalia = {
      enable = mkEnableOption "Noctalia 桌面壳层（bar、dock、通知、锁屏、启动器）";
    };
  };

  config = mkIf cfg.enable {
    # ── 安装 Noctalia 包 + swayidle（空闲锁屏） ──────────────────────
    environment.systemPackages = with pkgs; [
      noctaliaPkg
      swayidle # 空闲检测 → 自动锁屏
      tmux # HAO AI 面板的持久会话（收起面板不丢 agent）
    ];

    # ── Noctalia 依赖的服务 ─────────────────────────────────────────────
    services.upower.enable = true;

    # ── 登录界面（ReGreet）对齐 Noctalia 锁屏 ──────────────────────────
    # 背景复用 Noctalia 的壁纸；配色/圆角取自 Noctalia 默认方案
    # （mSurface/mPrimary/mOutline），让登录页与锁屏观感一致。
    services.displayManager.regreet = {
      theme = {
        name = "adw-gtk3-dark";
        package = pkgs.adw-gtk3;
      };
      font = {
        name = "Noto Sans CJK SC";
        size = 15;
      };
      settings = {
        # 单用户 + 唯一 Niri 会话：跳过用户名/会话选择，只留密码框。
        # ReGreet 会沿用 /var/lib/regreet/state.toml 里记录的 admin/Niri。
        skip_selection = true;

        background = {
          path = "${greeterWallpaper}";
          fit = "Cover";
        };
        GTK.application_prefer_dark_theme = true;
      };
      extraCss = ''
        /* Noctalia 锁屏配色：surface #070722 / primary #fff59b / outline #21215F */
        window { background-color: #070722; }

        frame.background, frame.background > border {
          background-color: rgba(7, 7, 34, 0.74);
          border: 1px solid rgba(33, 33, 95, 0.85);
          border-radius: 20px;
          box-shadow: 0 24px 64px rgba(0, 0, 0, 0.45);
        }

        label { color: rgba(243, 237, 247, 0.92); }

        /* 按钮内的 label 会覆盖按钮 color，这里按按钮类型单独指定 */
        button label { color: #f3edf7; }
        button.suggested-action label { color: #0e0e43; }
        button.destructive-action label { color: #fd4663; }

        entry, passwordentry {
          background-color: rgba(17, 17, 45, 0.55);
          border: 1px solid rgba(33, 33, 95, 0.80);
          border-radius: 12px;
          min-height: 40px;
          padding: 8px 14px;
          color: #f3edf7;
          caret-color: #fff59b;
        }
        entry:focus-within, passwordentry:focus-within {
          border: 2px solid #fff59b;
          box-shadow: 0 0 0 1px rgba(255, 245, 155, 0.30);
        }
        entry selection, passwordentry selection {
          background-color: #fff59b;
          color: #0e0e43;
        }

        button, comboboxtext button, button.toggle {
          background-color: rgba(17, 17, 45, 0.55);
          border: 1px solid rgba(33, 33, 95, 0.80);
          border-radius: 12px;
          min-height: 40px;
          padding: 8px 18px;
          color: #f3edf7;
        }
        button:hover, comboboxtext button:hover, button.toggle:hover {
          background-color: rgba(155, 254, 206, 0.12);
          border-color: rgba(155, 254, 206, 0.40);
        }
        button.suggested-action {
          background-color: #fff59b;
          border-color: #fff59b;
          color: #0e0e43;
          font-weight: 700;
        }
        button.suggested-action:hover {
          background-color: #fffa9f;
        }
        button.destructive-action {
          background-color: rgba(253, 70, 99, 0.14);
          border-color: rgba(253, 70, 99, 0.55);
          color: #fd4663;
        }
        button.destructive-action:hover {
          background-color: rgba(253, 70, 99, 0.24);
        }
      '';
    };


    # ── Home Manager 集成 ────────────────────────────────────────────────
    home-manager.users.${myvars.username} = {
      programs.noctalia.package = noctaliaPkg;

      imports = [
        inputs.noctalia.homeModules.default
      ];

      # ── Niri 配置（直接写 KDL，兼容不支持 programs.niri.settings 的版本）
      # ⚠／存在用户配置时 niri 不会合并默认键位，必须自带完整键位：
      # 终端/关窗/焦点/工作区/退出缺一不可，否则登录后无法操作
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

      # ── HAO AI 面板的 tmux 会话配置 ──────────────────────────────────
      # 只给 AI 面板用（kitty 启动时通过 -f 指定），不影响普通终端。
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

        # V5 配置：V4 的 7 个顶层键按官方 example.toml(v5.6.0) 重新表达。
        # 壁纸 / 桌面组件默认开，笔记本由 hosts/HAO_OFFLINE 用 mkForce 关掉，
        # 台式机 HAO_DESKTOP 不受影响。
        settings = {
          shell = {
            # 界面语言（对应 V4 的 general.language）
            lang = "zh-CN";
          };

          theme = {
            mode = "dark"; # V4 colorSchemes.darkMode
            source = "builtin";
            builtin = "Noctalia"; # V4 "Noctalia (default)"
            templates = {
              enable_builtin_templates = true;
              builtin_ids = [ "gtk" ]; # GTK 应用跟随主题（V4 templates.activeTemplates）
            };
          };

          wallpaper = {
            enabled = lib.mkDefault true; # V4 disableWallpaper=false
            fill_mode = "crop"; # V4 wallpaper.fillMode
          };

          desktop_widgets = {
            enabled = lib.mkDefault true; # V4 disableDesktopWidgets=false
          };

          # ── Dock：关掉 ────────────────────────────────────────────────────
          # V5 的 dock 即使 auto_hide 也会在屏底留一条"背景 + 模糊"的浮层；
          # 我们 pinned = []（没有任何固定应用），显示出来只是一条空的磨砂带，
          # 会被误看成"屏底贴了一块透明板"。niri 上用 Mod+Space 启动器即可。
          # 想恢复：enabled = true 并从 example.toml 配 pinned。
          dock = {
            enabled = false;
            position = "bottom";
            auto_hide = true; # V4 displayMode = "auto_hide"
          };

          bar.main = {
            position = "top";
            # ── A+B 视觉升级（v5.6.0 example.toml 的 [bar.main] 键名）──────────
            thickness = 28;
            margin_edge = 8;
            margin_ends = 12;
            padding = 12;
            widget_spacing = 8;
            radius = 12;
            background_opacity = 0.85;
            compositor_blur = true;
            shadow = true;
            # 胶囊（A 的"悬浮感"主体；capsule_* 在 example.toml 里是注释示例键，同属 V5）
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

          # 面板背后的模糊背板（example.toml [backdrop]；默认 enabled=false，必须显式打开）
          backdrop = {
            enabled = true;
            blur_intensity = 0.5;
            tint_intensity = 0.3;
          };

          # HAO AI 入口：由本地 Luau 插件 hao/ai-agent 提供（见 noctalia-plugins/ai-agent/）。
          # 显示当前默认 Agent 名，窗口开关事件驱动高亮；左键/右键由插件脚本的
          # onClick / onRightClick 处理 —— 这里不能再写 actions，绑定会盖掉回调。
          widget = {
            "hao-agent" = {
              type = "hao/ai-agent:bar";
            };
          };

          # 本地插件源：Nix store 里的只读目录（scan 规则 <dir>/<plugin>/plugin.toml）。
          # 放在 /etc/nixos/assets/ 下：modules/nixos/desktop 用 mylib.scanPaths 自动导入
          # 一切 .nix 与子目录，插件数据放在那里会被当模块导入。
          # enabled 里的 id 来自 plugin.toml 的 id 字段（hao/ai-agent）。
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
