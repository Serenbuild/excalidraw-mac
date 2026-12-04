/**
 * Message bridge between the web editor and the native Swift shell.
 *
 * JS -> Swift: `native(message)` posts to the `native` WKScriptMessageHandler
 * (with reply), so every call returns a Promise of Swift's answer.
 *
 * Swift -> JS: Swift calls the functions installed on `window.desktop`
 * (see `DesktopAPI`) through `callAsyncJavaScript`.
 */

import type { AgentResult } from "./agent";

export type ThemePreference = "light" | "dark" | "system";

export type BootPayload = {
  /** Raw .excalidraw file contents, or null for a new drawing. */
  content: string | null;
  /** Document display name without extension, used for exports. */
  name: string;
  theme: ThemePreference;
  /** Saved language preference, null = follow the system. */
  lang: string | null;
  /** `Locale.preferredLanguages` from macOS, e.g. ["zh-Hans-CN", "en-US"]. */
  preferredLanguages: string[];
};

export type ToNative =
  | { type: "ready" }
  | { type: "editorReady" }
  | { type: "changed" }
  | { type: "getLibrary" }
  | { type: "saveLibrary"; json: string }
  | { type: "setPreference"; key: "theme" | "lang"; value: string }
  | { type: "command"; name: NativeCommand }
  | { type: "log"; level: "error" | "warn"; message: string };

export type NativeCommand =
  | "open"
  | "save"
  | "saveAs"
  | "newWindow"
  | "connectAgents";

export type EditorCommand =
  | "undo"
  | "redo"
  | "selectAll"
  | "help"
  | "exportImage";

export interface DesktopAPI {
  serialize(): { json: string };
  load(content: string): Promise<void>;
  setName(name: string): void;
  setLibrary(json: string | null): Promise<void>;
  /** Merge an .excalidrawlib file into the library and show it. */
  importLibrary(content: string): Promise<void>;
  setPreferences(prefs: { theme?: ThemePreference; lang?: string }): void;
  perform(command: EditorCommand): void;
  /** Drawing operations requested by an AI agent (see agent.ts). */
  agent(method: string, params: Record<string, unknown>): Promise<AgentResult>;
  /** Shows "<agent> is drawing…" on the canvas; null hides it. */
  setAgentActivity(label: string | null): void;
}

declare global {
  interface Window {
    desktop?: Partial<DesktopAPI>;
    webkit?: {
      messageHandlers?: {
        native?: { postMessage(message: ToNative): Promise<unknown> };
      };
    };
  }
}

export const isNative = () => !!window.webkit?.messageHandlers?.native;

export function native(message: { type: "ready" }): Promise<BootPayload>;
export function native(message: { type: "getLibrary" }): Promise<string | null>;
export function native(message: ToNative): Promise<unknown>;
export function native(message: ToNative): Promise<unknown> {
  const handler = window.webkit?.messageHandlers?.native;
  if (handler) {
    return handler.postMessage(message);
  }
  // Plain browser (`vite dev`): minimal stand-in so the UI can be developed.
  switch (message.type) {
    case "ready":
      return Promise.resolve<BootPayload>({
        content: null,
        name: "Untitled",
        theme: "system",
        lang: null,
        preferredLanguages: [...navigator.languages],
      });
    case "getLibrary":
      return Promise.resolve(localStorage.getItem("dev-library"));
    case "saveLibrary":
      localStorage.setItem("dev-library", message.json);
      return Promise.resolve(null);
    default:
      console.info("[native stub]", message);
      return Promise.resolve(null);
  }
}

export const installDesktopAPI = (api: Partial<DesktopAPI>) => {
  window.desktop = { ...window.desktop, ...api };
};

/** Forward uncaught errors to the native log (visible in Console.app). */
export const installErrorForwarding = () => {
  if (!isNative()) {
    return;
  }
  const send = (message: string) =>
    native({ type: "log", level: "error", message }).catch(() => {});
  window.addEventListener("error", (event) =>
    send(`${event.message} @ ${event.filename}:${event.lineno}`),
  );
  window.addEventListener("unhandledrejection", (event) =>
    send(`Unhandled rejection: ${String(event.reason?.stack || event.reason)}`),
  );
  const consoleError = console.error.bind(console);
  console.error = (...args: unknown[]) => {
    consoleError(...args);
    send(
      args
        .map((arg) =>
          arg instanceof Error ? arg.stack || arg.message : String(arg),
        )
        .join(" "),
    );
  };
};
