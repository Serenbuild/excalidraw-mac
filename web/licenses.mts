/**
 * Writes THIRD_PARTY_NOTICES.txt into the build: Excalidraw's license, the
 * bundled fonts' licenses, and the license of every npm package that ends
 * up in the bundle (main bundle and web workers), as their licenses require.
 */
import fs from "fs";
import path from "path";

import type { Plugin } from "vite";

const ROOT = __dirname;
const LICENSES = path.join(ROOT, "..", "docs", "licenses");

/** Shared by the main build and the worker builds. */
const moduleIds = new Set<string>();

const FONTS: { name: string; credit: string; license: "OFL-1.1" | "MIT" }[] = [
  { name: "Excalifont", credit: "Copyright (c) 2024 by Excalidraw", license: "OFL-1.1" },
  { name: "Virgil", credit: "Ellinor Rapp / Your Own Font Foundry", license: "OFL-1.1" },
  { name: "Xiaolai (CJK hand-drawn)", credit: "Copyright © 2020 LXGW", license: "OFL-1.1" },
  { name: "Nunito", credit: "The Nunito Project Authors", license: "OFL-1.1" },
  { name: "Lilita One", credit: "Juan Montoreano", license: "OFL-1.1" },
  { name: "Cascadia Code", credit: "Microsoft Corporation", license: "OFL-1.1" },
  { name: "Liberation Sans", credit: "Red Hat, Inc.", license: "OFL-1.1" },
  { name: "Assistant", credit: "The Assistant Project Authors", license: "OFL-1.1" },
  { name: "Comic Shanns", credit: "Shannon Miwa and contributors", license: "MIT" },
];

const LICENSE_FILE = /^(licen[cs]e|copying|notice)(\.(md|txt|markdown))?$/i;

/** "/…/node_modules/@scope/name/dist/x.js?url" -> "/…/node_modules/@scope/name" */
const packageDir = (id: string) => {
  const file = id.replace(/^\0/, "").split("?")[0];
  const marker = "/node_modules/";
  const index = file.lastIndexOf(marker);
  if (index === -1) {
    return null;
  }
  const rest = file.slice(index + marker.length).split("/");
  const name = rest[0].startsWith("@") ? `${rest[0]}/${rest[1]}` : rest[0];
  return file.slice(0, index + marker.length) + name;
};

const licenseOf = (pkg: any): string => {
  if (typeof pkg.license === "string") {
    return pkg.license;
  }
  if (pkg.license?.type) {
    return pkg.license.type;
  }
  if (Array.isArray(pkg.licenses)) {
    return pkg.licenses.map((l: any) => l.type ?? l).join(" OR ");
  }
  return "UNKNOWN";
};

const rule = (char = "-") => char.repeat(72);

const MIT_TEXT = `Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.`;

const authorOf = (pkg: any): string | null => {
  const author = typeof pkg.author === "string" ? pkg.author : pkg.author?.name;
  return author ? author.replace(/\s*[<(].*$/, "").trim() : null;
};

/**
 * Third-party code copied into Excalidraw's own sources (e.g. the HarfBuzz
 * and WOFF2 font tools), recognised by its license comment.
 */
const vendoredNotices = (ids: Iterable<string>) => {
  const notices = new Map<string, string>();
  for (const id of ids) {
    const file = id.replace(/^\0/, "").split("?")[0];
    if (file.includes("/node_modules/") || !file.includes("/packages/") || !/\.[jt]sx?$/.test(file)) {
      continue;
    }
    let source: string;
    try {
      source = fs.readFileSync(file, "utf8");
    } catch {
      continue;
    }
    for (const [comment] of source.matchAll(/\/\*[\s\S]*?\*\//g)) {
      if (!/copyright/i.test(comment) || /copyright[^\n]*excalidraw/i.test(comment)) {
        continue;
      }
      const text = comment
        .replace(/^\/\*+/, "")
        .replace(/\*+\/$/, "")
        .split("\n")
        .map((line) => line.replace(/^\s*\* ?/, ""))
        .join("\n")
        .trim();
      const where = file.slice(file.indexOf("/packages/") + 1);
      if (![...notices.values()].includes(text)) {
        notices.set(where, text);
      }
    }
  }
  return notices;
};

const buildNotices = () => {
  const packages = new Map<string, { version: string; license: string; text: string }>();
  for (const id of moduleIds) {
    const dir = packageDir(id);
    if (!dir) {
      continue;
    }
    let pkg: any;
    try {
      pkg = JSON.parse(fs.readFileSync(path.join(dir, "package.json"), "utf8"));
    } catch {
      continue;
    }
    if (!pkg.name || packages.has(pkg.name)) {
      continue;
    }
    const files = fs.readdirSync(dir).filter((f) => LICENSE_FILE.test(f)).sort();
    const text = files
      .map((f) => fs.readFileSync(path.join(dir, f), "utf8").trim())
      .join("\n\n");
    let license = licenseOf(pkg);
    if (license === "UNKNOWN" && /\bMIT License\b/i.test(text)) {
      license = "MIT";
    }
    packages.set(pkg.name, {
      version: pkg.version,
      license,
      text:
        text ||
        (license === "MIT"
          ? `MIT License\n\nCopyright (c) ${authorOf(pkg) ?? `the ${pkg.name} authors`}\n\n${MIT_TEXT}`
          : ""),
    });
  }

  const excalidrawLicense = fs
    .readFileSync(path.join(ROOT, "excalidraw-src", "LICENSE"), "utf8")
    .trim();
  const read = (file: string) => fs.readFileSync(path.join(LICENSES, file), "utf8").trim();

  const out: string[] = [
    "Excalidraw for Mac — Acknowledgements and Licenses",
    rule("="),
    "",
    "Excalidraw for Mac is an unofficial macOS app built on the open-source",
    "Excalidraw editor. It is not affiliated with or endorsed by Excalidraw.",
    "\"Excalidraw\" and the Excalidraw logo belong to Excalidraw.",
    "",
    "It includes the following software and fonts, under their licenses.",
    "",
    rule(),
    "Excalidraw — https://github.com/excalidraw/excalidraw",
    rule(),
    excalidrawLicense,
    "",
    rule(),
    "Fonts",
    rule(),
    ...FONTS.map((f) => `- ${f.name} — ${f.credit} — ${f.license === "MIT" ? "MIT License" : "SIL Open Font License 1.1"}`),
    "",
    "The fonts marked SIL Open Font License 1.1 are distributed under this license:",
    "",
    read("OFL-1.1.txt"),
    "",
    "Comic Shanns:",
    "",
    read("ComicShanns-MIT.txt"),
    "",
  ];
  const vendored = vendoredNotices(moduleIds);
  if (vendored.size) {
    out.push(rule(), "Third-party code included in Excalidraw's sources", rule());
    for (const [where, text] of vendored) {
      out.push("", `(${where})`, text);
    }
    out.push("");
  }
  out.push(rule(), `JavaScript packages (${packages.size})`, rule());
  for (const [name, info] of [...packages].sort(([a], [b]) => a.localeCompare(b))) {
    out.push("", `${name} ${info.version} — ${info.license}`, rule("·"));
    out.push(info.text || `Licensed under ${info.license} (no license file included in the package).`);
  }
  return `${out.join("\n")}\n`;
};

/** Records the modules of a build (use in both `plugins` and `worker.plugins`). */
export const collectModules = (): Plugin => ({
  name: "third-party-notices:collect",
  apply: "build",
  generateBundle() {
    for (const id of this.getModuleIds()) {
      moduleIds.add(id);
    }
  },
});

/** Writes THIRD_PARTY_NOTICES.txt next to the main build output. */
export const thirdPartyNotices = (): Plugin => ({
  name: "third-party-notices",
  apply: "build",
  generateBundle() {
    for (const id of this.getModuleIds()) {
      moduleIds.add(id);
    }
    this.emitFile({
      type: "asset",
      fileName: "THIRD_PARTY_NOTICES.txt",
      source: buildNotices(),
    });
  },
});
