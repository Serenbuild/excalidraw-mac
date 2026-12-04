#!/usr/bin/env python3
"""End-to-end test of `Excalidraw --mcp`, speaking MCP over stdio like an AI
tool would. Used by scripts/mcp-selftest.sh (which starts the debug app).

usage: mcp_selftest.py <path to Excalidraw executable> <scratch folder>
"""
import base64
import json
import os
import socket
import subprocess
import sys
import time

EXE, WORK = sys.argv[1], sys.argv[2]
failures = 0


def check(name, condition, detail=""):
    global failures
    print(("PASS " if condition else "FAIL ") + name + ("" if condition else f"  -- {detail}"))
    if not condition:
        failures += 1


# AI tools are configured with the launcher the app writes on startup.
LAUNCHER = os.path.join(os.environ["EXCALIDRAW_DATA_DIR"], "excalidraw-mcp")
check("launcher written by the app", os.access(LAUNCHER, os.X_OK), LAUNCHER)
check("launcher points at this app", os.path.dirname(os.path.dirname(os.path.dirname(EXE))) in open(LAUNCHER).read())

server = subprocess.Popen(
    [LAUNCHER],
    stdin=subprocess.PIPE,
    stdout=subprocess.PIPE,
    cwd=WORK,
    env=os.environ,
)
next_id = 0


def send(message):
    server.stdin.write((json.dumps(message) + "\n").encode())
    server.stdin.flush()


def rpc(method, params=None):
    global next_id
    next_id += 1
    send({"jsonrpc": "2.0", "id": next_id, "method": method, "params": params or {}})
    while True:
        line = server.stdout.readline()
        if not line:
            raise SystemExit("server closed stdout")
        message = json.loads(line)
        if message.get("id") == next_id:
            return message


def debug(method, params=None):
    """Debug-build hooks, straight to the app's socket."""
    sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    sock.connect(os.path.join(os.environ["EXCALIDRAW_DATA_DIR"], "agent.sock"))
    sock.sendall((json.dumps({"method": method, "params": params or {}}) + "\n").encode())
    data = b""
    while not data.endswith(b"\n"):
        chunk = sock.recv(65536)
        if not chunk:
            break
        data += chunk
    sock.close()
    return json.loads(data)


def call(tool, arguments=None):
    response = rpc("tools/call", {"name": tool, "arguments": arguments or {}})
    result = response.get("result", {})
    content = result.get("content", [])
    text = next((c["text"] for c in content if c["type"] == "text"), "")
    data = None
    if not result.get("isError") and tool != "view_canvas":
        data = json.loads(text)
    return result, data, text


# ---- handshake -------------------------------------------------------------
init = rpc("initialize", {
    "protocolVersion": "2025-06-18",
    "capabilities": {},
    "clientInfo": {"name": "claude-code", "version": "test"},
})["result"]
check("initialize", init["serverInfo"]["name"] == "excalidraw" and init["protocolVersion"] == "2025-06-18", init)
check("instructions", "view_canvas" in init.get("instructions", ""))
send({"jsonrpc": "2.0", "method": "notifications/initialized"})
check("ping", rpc("ping")["result"] == {})
tools = {t["name"]: t for t in rpc("tools/list")["result"]["tools"]}
check("tools/list", len(tools) == 11 and "add_elements" in tools, sorted(tools))
check("unknown tool is a protocol error", "error" in rpc("tools/call", {"name": "nope", "arguments": {}}))

# ---- drawing ---------------------------------------------------------------
_, canvas, _ = call("new_canvas")
check("new_canvas", isinstance(canvas.get("canvas"), int), canvas)

result, added, text = call("add_elements", {"elements": [
    {"type": "text", "id": "title", "x": 0, "y": -90, "text": "登录流程", "fontSize": 32},
    {"type": "rectangle", "id": "a", "x": 0, "y": 0, "label": "打开 App", "backgroundColor": "#a5d8ff"},
    {"type": "diamond", "id": "b", "x": 0, "y": 180, "width": 220, "height": 120, "label": "已登录？", "backgroundColor": "#ffec99"},
    {"type": "ellipse", "id": "c", "x": 320, "y": 200, "width": 180, "height": 80, "label": "首页", "backgroundColor": "#b2f2bb"},
    {"type": "arrow", "id": "ab", "start": "a", "end": "b"},
    {"type": "arrow", "id": "bc", "start": {"id": "b"}, "end": {"id": "c"}, "label": "是"},
]})
check("add_elements", not result.get("isError") and len(added["added"]) == 6, text)
ids = {e["id"]: e for e in added["added"]}
check("labelled box sized to text", ids["a"]["width"] > 20 and ids["a"]["label"] == "打开 App", ids.get("a"))
check("routed arrow connects", ids["ab"].get("start") == "a" and ids["ab"].get("end") == "b", ids.get("ab"))
check("arrow label", ids["bc"].get("label") == "是", ids.get("bc"))

result, added2, text = call("add_elements", {"elements": [
    {"type": "rectangle", "id": "d", "x": 320, "y": 400, "width": 180, "height": 80, "label": "登录页"},
    {"type": "arrow", "id": "bd", "start": "b", "end": "d", "label": "否", "strokeStyle": "dashed"},
]})
check("arrow to existing element", not result.get("isError") and added2["added"][1].get("start") == "b", text)

# One tool call = one undo step.
debug("debug_undo")
_, scene, _ = call("read_canvas")
check("undo removes the whole last call", sorted(e["id"] for e in scene["elements"]) == sorted(["title", "a", "b", "c", "ab", "bc"]), [e["id"] for e in scene["elements"]])
debug("debug_redo")

# Elements appear progressively, with the "drawing" badge, while a call runs.
next_id += 1
send({"jsonrpc": "2.0", "id": next_id, "method": "tools/call", "params": {"name": "add_elements", "arguments": {"elements": [
    {"type": "rectangle", "id": f"n{i}", "x": 700 + (i % 4) * 160, "y": 400 + (i // 4) * 100, "label": f"步骤 {i + 1}"}
    for i in range(12)
]}}})
time.sleep(0.9)
shot = os.path.join(WORK, "drawing.png")
debug("debug_snapshot", {"path": shot})
pending = json.loads(server.stdout.readline())
check("progressive add", pending["id"] == next_id and not pending["result"].get("isError"), pending)
check("mid-draw snapshot", os.path.exists(shot))
call("delete_elements", {"ids": [f"n{i}" for i in range(12)]})

_, scene, _ = call("read_canvas")
elements = {e["id"]: e for e in scene["elements"]}
check("read_canvas", set(elements) == {"title", "a", "b", "c", "ab", "bc", "d", "bd"}, sorted(elements))
check("read text", elements["title"].get("text") == "登录流程" and elements["title"].get("fontSize") == 32, elements.get("title"))
check("read styles", elements["bd"].get("strokeStyle") == "dashed", elements.get("bd"))

before = elements["ab"]
result, updated, text = call("update_elements", {"elements": [
    {"id": "a", "x": -200, "label": "启动 App", "backgroundColor": "#d0bfff"},
    {"id": "title", "text": "登录流程（v2）"},
]})
check("update_elements", not result.get("isError") and len(updated["updated"]) == 2, text)
_, scene, _ = call("read_canvas", {"ids": ["a", "ab", "title"]})
elements = {e["id"]: e for e in scene["elements"]}
check("moved with new label", elements["a"]["x"] == -200 and elements["a"]["label"] == "启动 App", elements.get("a"))
check("arrow followed the shape", elements["ab"]["x"] != before["x"] and elements["ab"].get("start") == "a", (before, elements.get("ab")))
check("text re-measured", elements["title"]["text"] == "登录流程（v2）", elements.get("title"))

result, mermaid, text = call("add_mermaid", {"definition": "flowchart LR\n  A[Idea] --> B{Good?}\n  B -->|yes| C[Ship]\n  B -->|no| A"})
check("add_mermaid", not result.get("isError") and len(mermaid["added"]) >= 4, text)

result, _, text = call("view_canvas", {"maxSize": 1200})
image = next((c for c in result.get("content", []) if c["type"] == "image"), None)
png = base64.b64decode(image["data"]) if image else b""
check("view_canvas returns a PNG", png[:8] == b"\x89PNG\r\n\x1a\n", text)
with open(os.path.join(WORK, "view.png"), "wb") as f:
    f.write(png)

result, deleted, text = call("delete_elements", {"ids": ["c"]})
check("delete_elements", not result.get("isError") and deleted["deleted"] == ["c"], text)
_, scene, _ = call("read_canvas", {"ids": ["bc"]})
check("arrow detached from deleted shape", "end" not in scene["elements"][0], scene)

# ---- files -----------------------------------------------------------------
result, saved, text = call("save_canvas", {"path": "flow"})
path = os.path.join(WORK, "flow.excalidraw")
check("save_canvas", not result.get("isError") and saved["file"] in (path, os.path.realpath(path)), text)
with open(path) as f:
    document = json.load(f)
check("saved file is a drawing", document["type"] == "excalidraw" and len([e for e in document["elements"] if not e.get("isDeleted")]) > 8)
result, _, text = call("save_canvas", {"path": "flow.excalidraw", "canvas": canvas["canvas"]})
check("re-save to same file", not result.get("isError"), text)

result, exported, text = call("export_image", {"path": "flow.svg"})
check("export svg", not result.get("isError") and open(os.path.join(WORK, "flow.svg")).read().startswith("<svg"), text)
result, exported, text = call("export_image", {"path": "flow.png", "scale": 1})
check("export png", not result.get("isError") and exported.get("width", 0) > 100, text)
result, _, text = call("export_image", {"path": "flow.png"})
check("export refuses to overwrite", result.get("isError") and "overwrite" in text, text)

result, opened, text = call("open_file", {"path": path})
check("open_file (already open)", not result.get("isError") and opened["canvas"] == canvas["canvas"], text)

_, second, _ = call("new_canvas")
check("second canvas", second["canvas"] != canvas["canvas"], second)
result, _, _ = call("add_elements", {"elements": [{"type": "rectangle", "x": 0, "y": 0, "label": "second"}]})
_, listing, text = call("list_canvases")
counts = {c["canvas"]: c.get("elementCount") for c in listing["canvases"]}
check("list_canvases", counts.get(second["canvas"]) == 1 and counts.get(canvas["canvas"], 0) > 8, text)

# ---- errors ----------------------------------------------------------------
result, _, text = call("update_elements", {"elements": [{"id": "missing", "x": 1}]})
check("unknown id is a tool error", result.get("isError") and "missing" in text, text)
result, _, text = call("add_elements", {"canvas": canvas["canvas"], "elements": [{"type": "rectangle", "id": "a", "x": 0, "y": 0}]})
check("duplicate id rejected", result.get("isError") and "already exists" in text, text)
result, _, text = call("add_elements", {"elements": [{"type": "rectangle"}]})
check("missing coordinates rejected", result.get("isError") and "x and y" in text, text)
result, _, text = call("read_canvas", {"canvas": 999})
check("unknown canvas rejected", result.get("isError") and "No canvas 999" in text, text)

# ---- connecting AI tools (in the throwaway EXCALIDRAW_AGENT_HOME) ----------
AGENT_HOME = os.environ["EXCALIDRAW_AGENT_HOME"]


def agent_tools(tool=None, action="status"):
    result = debug("debug_agent_tools", {"tool": tool, "action": action})["result"]
    return result, {s["tool"]: s for s in result["states"]}


def break_config(tool):
    """Point the tool's config at a missing program, like a moved app."""
    if tool == "claudeCode":
        path = os.path.join(AGENT_HOME, ".claude.json")
        config = json.load(open(path))
        config["mcpServers"]["excalidraw"]["command"] = "/missing/Excalidraw"
        json.dump(config, open(path, "w"))
    else:
        path = os.path.join(AGENT_HOME, ".codex" if tool == "codex" else ".grok", "config.toml")
        lines = open(path).read().split("\n")
        lines = ['command = "/missing/Excalidraw"' if l.startswith("command = ") and LAUNCHER in l else l for l in lines]
        open(path, "w").write("\n".join(lines))


_, states = agent_tools()
check("agent tools listed", set(states) == {"claudeCode", "codex", "grok"}, states)
for tool, state in states.items():
    if not state["cli"]:
        print(f"SKIP {tool}: not installed on this Mac")
        continue
    check(f"{tool}: not connected in a fresh home", state["status"] == "notConnected", state)
    result, states = agent_tools(tool, "connect")
    check(f"{tool}: connect", "error" not in result and states[tool]["status"] == "connected"
          and states[tool]["command"] == LAUNCHER, result)
    break_config(tool)
    _, states = agent_tools()
    check(f"{tool}: moved app needs repair", states[tool]["status"] == "needsRepair", states[tool])
    result, states = agent_tools(tool, "connect")
    check(f"{tool}: repair", "error" not in result and states[tool]["status"] == "connected"
          and states[tool]["command"] == LAUNCHER, result)
    result, states = agent_tools(tool, "disconnect")
    check(f"{tool}: disconnect", "error" not in result and states[tool]["status"] == "notConnected"
          and states[tool]["command"] is None, result)

server.stdin.close()
server.wait(timeout=10)
check("server exits on EOF", server.returncode == 0, server.returncode)
print(f"MCP SELFTEST {'OK' if failures == 0 else f'FAILED ({failures})'}")
sys.exit(1 if failures else 0)
