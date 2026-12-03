# Excalidraw for Mac

把本地的 Excalidraw 打包成一个原生 macOS App，完全离线运行，方便分享给不懂技术的朋友。

## 架构

| 层 | 技术 | 说明 |
|---|---|---|
| 原生外壳 | Swift + AppKit + WKWebView（`mac/`） | 基于 NSDocument：多窗口、双击打开 `.excalidraw`、原生打开/保存/另存为、自动保存、版本历史、最近打开、关闭时提示保存 |
| 编辑器 | React + TypeScript（`web/`） | 直接从 `../excalidraw` 源码编译，只保留离线功能（去掉协作、分享链接、AI 和 Excalidraw+） |
| 二者之间 | `app://excalidraw/` 自定义协议 + JS 桥 | 不开端口，不依赖 Node；字体全部打进包里 |

- 素材库放在 `~/Library/Application Support/Excalidraw/library.json`，所有窗口实时共享
- 主题和语言偏好存在 UserDefaults 里；标题栏会跟随画布切换深色/浅色

## 常用命令

```bash
scripts/build.sh                  # Universal 发布包 → dist/Excalidraw.app、.dmg、.zip
VERSION=1.1.0 scripts/build.sh    # 指定版本号
ARCHS=arm64 scripts/build.sh      # 只构建 Apple 芯片版（更快）
scripts/selftest.sh               # 构建 debug 版并跑端到端自测（屏幕上会短暂弹出窗口）
```

构建需要：Xcode Command Line Tools（不需要完整 Xcode），以及 Node（脚本默认用 `~/.local/node-v24.19.0`）。
Excalidraw 源码默认在 `../excalidraw`，可以用 `EXCALIDRAW_REPO=...` 改到别的路径。

## 升级 Excalidraw

```bash
cd ../excalidraw && git pull && yarn install
cd ../excalidraw-mac && scripts/selftest.sh && VERSION=x.y.z scripts/build.sh
```

## 分享给朋友

把 `dist/Excalidraw-<版本>.dmg` 发给朋友就行。DMG 里附带一份《安装说明》（`docs/安装说明.txt`）。
因为用的是 ad-hoc 签名（没有 Apple 开发者账号），朋友第一次打开时需要去
「系统设置 → 隐私与安全性」点一次「仍要打开」。

## 调试

- debug 版（`CONFIG=debug scripts/build.sh`）支持右键 → 检查元素，打开 Safari Web Inspector
- 网页端报错会转发到系统日志，打开「控制台」App 搜索 `local.excalidraw-mac` 即可看到
