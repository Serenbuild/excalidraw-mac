import { StrictMode } from "react";
import { createRoot } from "react-dom/client";

import { App, parseScene } from "./App";
import { installErrorForwarding, native } from "./bridge";

import "./desktop.css";

import type { ExcalidrawInitialDataState } from "@excalidraw/excalidraw/types";

installErrorForwarding();

// No browser context menu ("Reload", "Back"...) outside of text fields; the
// editor's own canvas context menu is unaffected.
window.addEventListener("contextmenu", (event) => {
  const target = event.target as HTMLElement | null;
  if (!target?.closest("textarea, input, [contenteditable='true']")) {
    event.preventDefault();
  }
});

const start = async () => {
  // Ask the native document for its contents and the user's preferences.
  const boot = await native({ type: "ready" });

  let initialData: ExcalidrawInitialDataState | null = null;
  if (boot.content) {
    try {
      initialData = await parseScene(boot.content);
    } catch (error: any) {
      initialData = {
        appState: { errorMessage: String(error?.message ?? error) },
      };
    }
  }

  createRoot(document.getElementById("root")!).render(
    <StrictMode>
      <App boot={boot} initialData={initialData} />
    </StrictMode>,
  );
};

start();
