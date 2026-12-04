import path from "path";

import react from "@vitejs/plugin-react";
import { defineConfig } from "vite";

import { collectModules, thirdPartyNotices } from "./licenses.mts";

// `excalidraw-src` is a symlink to the excalidraw monorepo checkout, created
// by scripts/build.sh. We compile the editor straight from its sources (same
// as excalidraw-app does) so the desktop app runs exactly that version.
const SRC = path.resolve(__dirname, "excalidraw-src");
const pkg = (p: string) => path.join(SRC, "packages", p);

export default defineConfig({
  // Served by the Swift shell from app://excalidraw/
  base: "/",
  envDir: __dirname,
  resolve: {
    alias: [
      { find: /^@excalidraw\/common$/, replacement: pkg("common/src/index.ts") },
      { find: /^@excalidraw\/common\/(.*?)/, replacement: pkg("common/src/$1") },
      { find: /^@excalidraw\/element$/, replacement: pkg("element/src/index.ts") },
      { find: /^@excalidraw\/element\/(.*?)/, replacement: pkg("element/src/$1") },
      { find: /^@excalidraw\/excalidraw$/, replacement: pkg("excalidraw/index.tsx") },
      { find: /^@excalidraw\/excalidraw\/(.*?)/, replacement: pkg("excalidraw/$1") },
      { find: /^@excalidraw\/math$/, replacement: pkg("math/src/index.ts") },
      { find: /^@excalidraw\/math\/(.*?)/, replacement: pkg("math/src/$1") },
      { find: /^@excalidraw\/utils$/, replacement: pkg("utils/src/index.ts") },
      { find: /^@excalidraw\/utils\/(.*?)/, replacement: pkg("utils/src/$1") },
      {
        find: /^@excalidraw\/fractional-indexing$/,
        replacement: pkg("fractional-indexing/src/index.ts"),
      },
      {
        find: /^@excalidraw\/laser-pointer$/,
        replacement: pkg("laser-pointer/src/index.ts"),
      },
    ],
  },
  build: {
    outDir: "dist",
    emptyOutDir: true,
    // Fonts must stay separate files so they can be served locally.
    assetsInlineLimit: 0,
    sourcemap: false,
    chunkSizeWarningLimit: 6000,
    rollupOptions: {
      onwarn(warning, warn) {
        // Harmless noise from dependencies' "use client" directives.
        if (warning.code !== "MODULE_LEVEL_DIRECTIVE") {
          warn(warning);
        }
      },
      output: {
        assetFileNames(info) {
          if (info.name?.endsWith(".woff2")) {
            return `fonts/${info.name.split("-")[0]}/[name][extname]`;
          }
          return "assets/[name]-[hash][extname]";
        },
        manualChunks(id) {
          if (
            id.includes("packages/excalidraw/locales") &&
            !/en\.json|percentages\.json/.test(id)
          ) {
            return `locales/${id.substring(id.indexOf("locales/") + 8)}`;
          }
          if (id.includes("@excalidraw/mermaid-to-excalidraw")) {
            return "mermaid-to-excalidraw";
          }
        },
      },
    },
  },
  plugins: [react(), thirdPartyNotices()],
  worker: {
    plugins: () => [collectModules()],
  },
});
