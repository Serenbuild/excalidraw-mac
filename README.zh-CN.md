# Excalidraw for Mac

[![Release](https://img.shields.io/github/v/release/Serenbuild/excalidraw-mac?include_prereleases&style=flat&label=release)](https://github.com/Serenbuild/excalidraw-mac/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-green?style=flat)](LICENSE)
![macOS 12+](https://img.shields.io/badge/macOS-12%2B-30383c?style=flat&logo=apple&logoColor=white)
![Apple Silicon | Intel](https://img.shields.io/badge/universal-Apple_Silicon_%7C_Intel-456a76?style=flat)
![Swift · AppKit](https://img.shields.io/badge/Swift-AppKit-e05a35?style=flat&logo=swift&logoColor=white)
![React · TypeScript](https://img.shields.io/badge/React-TypeScript-087ea4?style=flat&logo=react&logoColor=white)
![MCP server](https://img.shields.io/badge/MCP-server-6965db?style=flat)

[English](README.md) · **简体中文**

在 Mac 上像普通 App 一样使用 [Excalidraw](https://github.com/excalidraw/excalidraw) 手绘风白板：双击打开，完全离线，画的东西只存在自己电脑上。还能让 AI 帮你画：你讲个故事，它把它画出来。

**[⬇ 下载 Excalidraw for Mac 1.0.1（DMG）](https://github.com/Serenbuild/excalidraw-mac/releases/download/v1.0.1/Excalidraw.dmg)**　·　[下载 ZIP](https://github.com/Serenbuild/excalidraw-mac/releases/download/v1.0.1/Excalidraw.zip)　·　支持 macOS 12 及以上，Apple 芯片和 Intel 芯片通用　·　[所有版本](https://github.com/Serenbuild/excalidraw-mac/releases)

<p align="center">
  <img src="docs/images/home-zh-CN.png" width="900" alt="Excalidraw for Mac 画布上的示例登录流程图">
  <br>
  <sub>首页画布 · 示意数据</sub>
</p>

![AI 正在 Excalidraw 里画一张登录流程图](docs/demo.gif)

> 本项目是基于开源 Excalidraw 编辑器的**非官方** macOS 版，与 Excalidraw 官方无关。

## 特点

- **开箱即用**：下载、拖进“应用程序”、双击打开，不需要浏览器，也不用装任何环境
- **完全离线**：不联网也能用，所有绘图和素材库都只保存在本机
- **原生的文件体验**：双击 `.excalidraw` 文件直接打开；支持 ⌘S 保存、另存为、自动保存、版本历史和“最近打开”
- **多窗口**：同时打开多张画布，素材库在所有窗口之间实时共享
- **导出图片**：一键导出 PNG / SVG，用系统的保存窗口选位置
- **跟随系统**：界面语言默认跟随系统（中文、英文等），支持深色模式
- **让 AI 帮你画**：Claude Code、Codex、Grok 等 AI 工具可以直接在画布上作画，你看着图一笔一笔出现
- **两种芯片都支持**：Apple 芯片（M 系列）和 Intel 芯片，macOS 12 及以上

## 安装

1. [下载 `Excalidraw.dmg`](https://github.com/Serenbuild/excalidraw-mac/releases/download/v1.0.1/Excalidraw.dmg)，打开它，把 **Excalidraw** 拖到 **应用程序** 文件夹。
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

## 让 AI 在 Excalidraw 里画图

App 内置了一个 MCP 服务器。把它连到你常用的 AI 工具上，再对 AI 说一句“在 Excalidraw 里画一下我们的登录流程”，就能在窗口里看着图形一个个画出来，画完还可以接着手动修改。

**连接方法（点一下就好）：**

1. 把 App 放进“应用程序”文件夹，打开它。如果这台 Mac 上装了 Claude Code、Codex 或 Grok，第一次打开时会自动弹出“让 AI 帮你画图”窗口。
2. 在你用的 AI 工具旁边点 **连接**，然后重启这个 AI 工具。
3. 对它说“在 Excalidraw 里画……”。

这个窗口随时都能再打开：空白画布中间的 **让 AI 帮我画图…**、画布左上角的 ☰ 菜单，或者菜单栏的 **Excalidraw → 连接 AI 工具…**。窗口里会显示每个工具的状态（已连接 / 未连接 / 需要修复），可以一键 **断开**；App 被挪走或删掉过时会提示 **修复**。

连接时，App 调用的是各工具官方的 `mcp add` 命令（点“查看命令”能看到具体内容），不会手动改它们的配置文件。也可以自己在终端里运行：

```bash
claude mcp add --scope user excalidraw -- "$HOME/Library/Application Support/Excalidraw/excalidraw-mcp"
codex mcp add excalidraw -- "$HOME/Library/Application Support/Excalidraw/excalidraw-mcp"
grok mcp add --scope user excalidraw "$HOME/Library/Application Support/Excalidraw/excalidraw-mcp"
```

其他支持 MCP 的工具：在窗口里点 **拷贝配置**，粘贴到它的 MCP 设置里。

`excalidraw-mcp` 是 App 每次打开时自动更新的启动脚本，里面记着 App 当前的位置；万一记录的位置失效，它还会到“应用程序”文件夹和 Spotlight 里找。所以以后 App 换位置、升级新版本，都不用重新配置。

AI 能做的事：

- 画矩形、椭圆、菱形、文字、箭头和分组框；箭头会自动连接到形状上，移动形状时箭头跟着走
- 读取画布上已有的内容，修改或删除元素
- 把 Mermaid（流程图、时序图等）转换成可编辑的图形
- 截图查看自己画的效果，发现重叠或拥挤会自己调整
- 保存为 `.excalidraw` 文件、导出 PNG / SVG，或打开你指定的 `.excalidraw` 文件
- 同时开了多个窗口时，AI 可以指定画在哪一个上

AI 每调用一次就是一步操作，按 ⌘Z 可以撤回。如果 App 还没打开，AI 会自动启动它。AI 工具直接和本机上的 App 通信，App 本身仍然不联网。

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

产物在 `dist/` 下：可以直接分发的 `.dmg` 和 `.zip`，以及 `app.noindex/Excalidraw.app`（debug 版在 `debug.noindex/`）。App 放在 `.noindex` 文件夹里，是为了不让 Spotlight 把构建产物收进启动台、和装好的正式版混在一起。

### 测试

```bash
scripts/selftest.sh
```

它会构建 debug 版，并用真实的键盘和鼠标事件把主要流程完整跑一遍：画图、撤销、保存、打开、素材库同步、导出、离线检查。运行期间屏幕上会短暂出现几个窗口，请不要操作电脑，否则按键可能发到别的窗口而导致失败。

```bash
scripts/mcp-selftest.sh      # KEEP=1 保留生成的图片和文件
```

它会启动 debug 版 App，再像 AI 工具一样通过 `Excalidraw --mcp` 把每个 MCP 工具都调用一遍：画图、箭头连接、修改、删除、Mermaid、截图、保存、导出、多窗口、出错处理，并检查绘制过程是逐步出现的、每次调用只占一步撤销。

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

AI 绘图的链路：AI 工具启动 `excalidraw-mcp` 启动脚本（`MCPLauncher.swift` 生成）→ 脚本找到 App 并运行 `Excalidraw --mcp`（`MCPServer.swift`，基于 stdio 的 MCP 服务）→ 通过只有当前用户能访问的 Unix socket（`~/Library/Application Support/Excalidraw/agent.sock`）把请求转给正在运行的 App（`AgentServer.swift`）→ 由编辑器页面里的 `web/src/agent.ts` 调用 Excalidraw 的场景 API 完成绘制。

### 调试

- debug 版（`CONFIG=debug scripts/build.sh`）可以右键 → 检查元素，打开 Web Inspector。
- 网页端的报错会写入系统日志：打开 **控制台** App，搜索 `local.excalidraw-mac`。

## 许可

- 本项目（macOS 外壳和脚本）采用 [MIT 许可证](LICENSE)。
- Excalidraw 编辑器采用 [MIT 许可证](https://github.com/excalidraw/excalidraw/blob/master/LICENSE)，版权归 Excalidraw 所有。
- 随 App 一起分发的字体（Excalifont、小赖等）采用 SIL Open Font License 1.1 或 MIT 许可证；打包进来的 JavaScript 依赖都是 MIT、ISC、Apache-2.0、BSD 等宽松许可证。完整清单和许可证全文在 App 的 **帮助 → 致谢与开源许可证** 里，构建时由 `web/licenses.mts` 自动生成。
- “Excalidraw”名称和图标归 Excalidraw 所有。本项目是非官方的 macOS 版，与 Excalidraw 官方无关，也未获得其认可。
