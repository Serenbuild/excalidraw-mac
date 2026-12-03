# Excalidraw for Mac

在 Mac 上像普通 App 一样使用 [Excalidraw](https://github.com/excalidraw/excalidraw) 手绘风白板：双击打开，完全离线，画的东西只存在自己电脑上。

## 特点

- **开箱即用**：下载、拖进“应用程序”、双击打开，不需要浏览器，也不用装任何环境
- **完全离线**：不联网也能用，所有绘图和素材库都只保存在本机
- **原生的文件体验**：双击 `.excalidraw` 文件直接打开；支持 ⌘S 保存、另存为、自动保存、版本历史和“最近打开”
- **多窗口**：同时打开多张画布，素材库在所有窗口之间实时共享
- **导出图片**：一键导出 PNG / SVG，用系统的保存窗口选位置
- **跟随系统**：界面语言默认跟随系统（中文、英文等），支持深色模式
- **两种芯片都支持**：Apple 芯片（M 系列）和 Intel 芯片，macOS 12 及以上

## 安装

1. 打开 `Excalidraw-<版本>.dmg`，把 **Excalidraw** 拖到 **应用程序** 文件夹。
2. 第一次打开时 macOS 可能会提示“无法验证开发者”。这是因为这个 App 没有做 Apple 公证，只需处理一次：
   - 先点 **完成** 关掉提示；
   - 打开 **系统设置 → 隐私与安全性**，在页面下方找到 Excalidraw，点 **仍要打开**，按提示确认即可。

之后就能像其他 App 一样直接打开了。DMG 里也附带了一份图文说明。

## 常用快捷键

| 操作 | 快捷键 |
|---|---|
| 新建画布 | ⌘N |
| 打开文件 | ⌘O |
| 保存 / 另存为 | ⌘S / ⇧⌘S |
| 导出图片 | ⇧⌘E |
| 撤销 / 重做 | ⌘Z / ⇧⌘Z |
| 帮助与全部快捷键 | ⌘? |

切换深色模式和界面语言：点画布左上角的 ☰ 菜单。

双击 `.excalidrawlib` 素材库文件，会把里面的素材加入你的素材库。

## 与网页版的区别

这个 App 去掉了需要连接 excalidraw.com 服务器的功能：实时协作、分享链接、AI 生成和 Excalidraw+。其余编辑功能与网页版一致，包括 Mermaid 转图表。

---

## 从源码构建

需要：macOS、Xcode Command Line Tools（不需要完整 Xcode）、Node.js，以及一份 [excalidraw](https://github.com/excalidraw/excalidraw) 源码（已执行过 `yarn install`）。

```bash
# 默认从同级目录 ../excalidraw 读取编辑器源码
scripts/build.sh

# 常用选项
VERSION=1.1.0 scripts/build.sh                  # 指定版本号
EXCALIDRAW_REPO=/path/to/excalidraw scripts/build.sh
ARCHS=arm64 scripts/build.sh                    # 只构建 Apple 芯片版（更快）
```

产物在 `dist/` 下：`Excalidraw.app`，以及可以直接分发的 `.dmg` 和 `.zip`。

### 测试

```bash
scripts/selftest.sh
```

它会构建 debug 版，并用真实的键盘和鼠标事件把主要流程完整跑一遍：画图、撤销、保存、打开、素材库同步、导出、离线检查。运行期间屏幕上会短暂出现几个窗口。

### 升级 Excalidraw 版本

```bash
cd ../excalidraw && git pull && yarn install
cd -  && scripts/selftest.sh && VERSION=x.y.z scripts/build.sh
```

### 项目结构

```
mac/       Swift 原生外壳（AppKit + WKWebView，基于 NSDocument 的文档模型）
web/       编辑器页面（React + TypeScript），直接从 excalidraw 源码编译
scripts/   构建、自测、图标生成
docs/      随 DMG 分发的安装说明
```

编辑器通过 `app://excalidraw/` 自定义协议从 App 包内加载，不开本地端口，也不需要 Node 运行时。两边通过一个 JS 桥通信，负责打开/保存文件、素材库和偏好设置。

### 调试

- debug 版（`CONFIG=debug scripts/build.sh`）可以右键 → 检查元素，打开 Web Inspector。
- 网页端的报错会写入系统日志：打开 **控制台** App，搜索 `local.excalidraw-mac`。

## 许可

Excalidraw 采用 [MIT 许可证](https://github.com/excalidraw/excalidraw/blob/master/LICENSE)，版权归 Excalidraw 贡献者所有。本项目是非官方的 macOS 封装。
