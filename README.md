# Excalidraw for Mac

[![Release](https://img.shields.io/github/v/release/Serenbuild/excalidraw-mac?include_prereleases&style=flat&label=release)](https://github.com/Serenbuild/excalidraw-mac/releases)
[![License: MIT](https://img.shields.io/badge/license-MIT-green?style=flat)](LICENSE)
![macOS 12+](https://img.shields.io/badge/macOS-12%2B-30383c?style=flat&logo=apple&logoColor=white)
![Apple Silicon | Intel](https://img.shields.io/badge/universal-Apple_Silicon_%7C_Intel-456a76?style=flat)
![Swift · AppKit](https://img.shields.io/badge/Swift-AppKit-e05a35?style=flat&logo=swift&logoColor=white)
![React · TypeScript](https://img.shields.io/badge/React-TypeScript-087ea4?style=flat&logo=react&logoColor=white)
![MCP server](https://img.shields.io/badge/MCP-server-6965db?style=flat)

**English** · [简体中文](README.zh-CN.md)

Use the hand-drawn [Excalidraw](https://github.com/excalidraw/excalidraw) whiteboard like any other Mac app: double-click to open, work completely offline, and keep your drawings on your own computer. AI can draw for you too: tell it a story and watch it put the story on the canvas.

**[⬇ Download Excalidraw for Mac 1.0.1 (DMG)](https://github.com/Serenbuild/excalidraw-mac/releases/download/v1.0.1/Excalidraw.dmg)**　·　[Download ZIP](https://github.com/Serenbuild/excalidraw-mac/releases/download/v1.0.1/Excalidraw.zip)　·　macOS 12 or later, universal for Apple silicon and Intel　·　[All releases](https://github.com/Serenbuild/excalidraw-mac/releases)

<p align="center">
  <img src="docs/images/home-en.png" width="900" alt="Excalidraw for Mac with a sample sign-in flowchart on the canvas">
  <br>
  <sub>Main canvas with a sample drawing</sub>
</p>

![AI drawing a login flowchart in Excalidraw](docs/demo.gif)

<sub>The demo above was recorded with the Chinese interface.</sub>

> This is an **unofficial** macOS build of the open-source Excalidraw editor. It is not affiliated with Excalidraw.

## Features

- **Ready to use**: download, drag to Applications and double-click. No browser and no runtime to install.
- **Fully offline**: works without a network. Drawings and libraries are stored only on your Mac.
- **Native file handling**: double-click a `.excalidraw` file to open it, with ⌘S, Save As, autosave, version history and Open Recent.
- **Multiple windows**: keep several canvases open, sharing one library that updates live across windows.
- **Image export**: export PNG or SVG in one step and pick the location in the system save panel.
- **Follows the system**: the interface uses your system language by default (English, Chinese and others), with dark mode support.
- **AI drawing**: Claude Code, Codex, Grok and other AI tools can draw directly on the canvas, one shape at a time as you watch.
- **Both architectures**: Apple silicon (M series) and Intel, on macOS 12 or later.

## Installation

1. [Download `Excalidraw.dmg`](https://github.com/Serenbuild/excalidraw-mac/releases/download/v1.0.1/Excalidraw.dmg), open it and drag **Excalidraw** to the **Applications** folder.
2. On first launch macOS may say it cannot verify the developer. The app is not notarized by Apple, so you need to allow it once:
   - Click **Done** to dismiss the warning.
   - Open **System Settings → Privacy & Security**, find Excalidraw near the bottom of the page, click **Open Anyway** and confirm.

After that it opens like any other app. The DMG also includes these instructions as a text file (in Chinese).

## Keyboard shortcuts

| Action | Shortcut |
|---|---|
| New canvas | ⌘N |
| Open file | ⌘O |
| Save / Save As | ⌘S / ⇧⌘S |
| Export image | ⇧⌘E |
| Undo / Redo | ⌘Z / ⇧⌘Z |
| Help and all shortcuts | ⌘? |

To switch dark mode or the interface language, open the ☰ menu in the top-left corner of the canvas.

Double-clicking a `.excalidrawlib` file adds its items to your library.

## Let AI draw in Excalidraw

The app has a built-in MCP server. Connect it to your AI tool, then say something like "Draw our login flow in Excalidraw". The shapes appear in the window one by one, and you can keep editing them by hand afterwards.

**Connect in a few clicks:**

1. Move the app to the Applications folder and open it. If Claude Code, Codex or Grok is installed on this Mac, the AI connection window appears on first launch.
2. Click **Connect** next to your AI tool, then restart that tool.
3. Ask it to "draw … in Excalidraw".

You can reopen the window at any time: **Let AI Draw for Me…** in the middle of an empty canvas, the ☰ menu in the top-left corner, or **Excalidraw → Connect AI Tools…** in the menu bar. The window shows the status of each tool (connected, not connected or needs repair) and lets you **Disconnect** in one click. If the app has been moved or deleted, it offers **Repair**.

To connect, the app runs each tool's own `mcp add` command (click **Show command** to see it). It does not edit their configuration files by hand. You can also run the command yourself in Terminal:

```bash
claude mcp add --scope user excalidraw -- "$HOME/Library/Application Support/Excalidraw/excalidraw-mcp"
codex mcp add excalidraw -- "$HOME/Library/Application Support/Excalidraw/excalidraw-mcp"
grok mcp add --scope user excalidraw "$HOME/Library/Application Support/Excalidraw/excalidraw-mcp"
```

For other tools that support MCP, click **Copy Config** in the window and paste it into the tool's MCP settings.

`excalidraw-mcp` is a launcher script that the app refreshes every time it opens. It records where the app currently is, and if that location stops working it also searches the Applications folder and Spotlight. Moving or upgrading the app therefore needs no reconfiguration.

What the AI can do:

- Draw rectangles, ellipses, diamonds, text, arrows and frames. Arrows bind to shapes and follow them when they move.
- Read what is already on the canvas, then change or delete elements.
- Convert Mermaid (flowcharts, sequence diagrams and so on) into editable shapes.
- Take screenshots to check its own drawing, and fix overlaps or crowding.
- Save as `.excalidraw`, export PNG or SVG, or open a `.excalidraw` file you name.
- Choose which window to draw in when several are open.

Each AI call is a single step that ⌘Z can undo. If the app is not running, the AI starts it. AI tools talk directly to the app on your Mac, and the app itself still does not go online.

## Differences from the web version

Features that need the excalidraw.com servers are removed: live collaboration, share links, AI generation and Excalidraw+. All other editing features match the web version, including Mermaid to diagram.

---

## Build from source

You need macOS, Xcode Command Line Tools (full Xcode is not required), Node.js and a checkout of [excalidraw](https://github.com/excalidraw/excalidraw) with `yarn install` already run.

```bash
# Reads the editor source from the sibling directory ../excalidraw by default
scripts/build.sh

# Common options
VERSION=1.1.0 scripts/build.sh                  # set the version number
EXCALIDRAW_REPO=/path/to/excalidraw scripts/build.sh
ARCHS=arm64 scripts/build.sh                    # Apple silicon only (faster)
```

Output goes to `dist/`: a distributable `.dmg` and `.zip`, plus `app.noindex/Excalidraw.app` (debug builds go to `debug.noindex/`). The app sits in a `.noindex` folder so that Spotlight does not list build output next to the installed release.

### Tests

```bash
scripts/selftest.sh
```

This builds a debug version and runs the main flows with real keyboard and mouse events: drawing, undo, save, open, library sync, export and an offline check. A few windows appear briefly. Do not use the computer while it runs, or keystrokes may land in another window and fail the test.

```bash
scripts/mcp-selftest.sh      # KEEP=1 keeps the generated images and files
```

This starts the debug app and calls every MCP tool through `Excalidraw --mcp`, the way an AI tool would: drawing, arrow binding, editing, deleting, Mermaid, screenshots, saving, export, multiple windows and error handling. It also checks that drawing appears progressively and that each call takes exactly one undo step.

### Upgrade Excalidraw

```bash
cd ../excalidraw && git pull && yarn install
cd -  && scripts/selftest.sh && VERSION=x.y.z scripts/build.sh
```

### Project layout

```
mac/       Native Swift shell (AppKit + WKWebView, NSDocument-based document model)
web/       Editor page (React + TypeScript), compiled directly from the excalidraw source
scripts/   Build, self-tests, icon generation
docs/      Installation notes shipped in the DMG
```

The editor loads from inside the app bundle through the custom `app://excalidraw/` scheme, with no local port and no Node runtime. The two sides talk over a JavaScript bridge that handles opening and saving files, the library and preferences.

The AI drawing path: the AI tool starts the `excalidraw-mcp` launcher (generated by `MCPLauncher.swift`) → the script finds the app and runs `Excalidraw --mcp` (`MCPServer.swift`, a stdio MCP service) → requests go to the running app (`AgentServer.swift`) over a Unix socket that only the current user can access (`~/Library/Application Support/Excalidraw/agent.sock`) → `web/src/agent.ts` in the editor page draws through the Excalidraw scene API.

### Debugging

- In a debug build (`CONFIG=debug scripts/build.sh`), right-click and choose Inspect Element to open Web Inspector.
- Errors from the web side are written to the system log: open the **Console** app and search for `local.excalidraw-mac`.

## License

- This project (the macOS shell and scripts) is under the [MIT License](LICENSE).
- The Excalidraw editor is under the [MIT License](https://github.com/excalidraw/excalidraw/blob/master/LICENSE), copyright Excalidraw.
- The fonts shipped with the app (Excalifont, Xiaolai and others) use the SIL Open Font License 1.1 or the MIT License. Bundled JavaScript dependencies use permissive licenses such as MIT, ISC, Apache-2.0 and BSD. The full list and license texts are under **Help → Acknowledgements** in the app, generated at build time by `web/licenses.mts`.
- The "Excalidraw" name and logo belong to Excalidraw. This is an unofficial macOS build, not affiliated with or endorsed by Excalidraw.
