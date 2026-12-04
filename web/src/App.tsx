import {
  CaptureUpdateAction,
  Excalidraw,
  MainMenu,
  MIME_TYPES,
  THEME,
  WelcomeScreen,
  hashElementsVersion,
  isElementLink,
  languages,
  loadFromBlob,
  serializeAsJSON,
  useHandleLibrary,
  useI18n,
} from "@excalidraw/excalidraw";
import {
  ExportIcon,
  LoadIcon,
  MagicIcon,
  saveAs as saveAsIcon,
} from "@excalidraw/excalidraw/components/icons";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";

import type { LibraryPersistenceAdapter } from "@excalidraw/excalidraw/data/library";
import type {
  AppState,
  BinaryFiles,
  ExcalidrawImperativeAPI,
  ExcalidrawInitialDataState,
} from "@excalidraw/excalidraw/types";
import type {
  OrderedExcalidrawElement,
  Theme,
} from "@excalidraw/element/types";

import { createAgent, setAgentActivity } from "./agent";
import { installDesktopAPI, native } from "./bridge";
import { resolveLangCode } from "./language";

import type { BootPayload, EditorCommand, ThemePreference } from "./bridge";

// ---------------------------------------------------------------------------
// Scene <-> file
// ---------------------------------------------------------------------------

export const parseScene = async (
  content: string,
): Promise<ExcalidrawInitialDataState> => {
  const blob = new Blob([content], { type: MIME_TYPES.excalidraw });
  const { elements, appState, files } = await loadFromBlob(blob, null, null);
  return { elements, appState, files, scrollToContent: true };
};

/** What counts as "the document changed" (selection, zoom etc. don't). */
const documentSignature = (
  elements: readonly OrderedExcalidrawElement[],
  appState: AppState,
) =>
  `${hashElementsVersion(elements)}|${appState.viewBackgroundColor}|${
    appState.gridModeEnabled
  }`;

// ---------------------------------------------------------------------------
// Small helpers
// ---------------------------------------------------------------------------

const darkQuery = () => window.matchMedia("(prefers-color-scheme: dark)");

const useResolvedTheme = (pref: ThemePreference): Theme => {
  const [systemDark, setSystemDark] = useState(() => darkQuery().matches);
  useEffect(() => {
    const query = darkQuery();
    const onChange = (event: MediaQueryListEvent) => setSystemDark(event.matches);
    query.addEventListener("change", onChange);
    return () => query.removeEventListener("change", onChange);
  }, []);
  if (pref === "system") {
    return systemDark ? THEME.DARK : THEME.LIGHT;
  }
  return pref;
};

type FileLabels = {
  save: string;
  open: string;
  saveAs: string;
  ai: string;
  /** Welcome screen text (the web version's talks about browser storage). */
  welcome: string[];
};

const FILE_LABELS: Record<string, FileLabels> = {
  "zh-CN": {
    open: "打开…",
    save: "保存",
    saveAs: "另存为…",
    ai: "让 AI 帮我画图…",
    welcome: ["画的东西都只保存在这台 Mac 上。", "按 ⌘S 存成文件，或者让 AI 帮你画。"],
  },
  "zh-TW": {
    open: "開啟…",
    save: "儲存",
    saveAs: "另存新檔…",
    ai: "讓 AI 幫我畫圖…",
    welcome: ["畫的東西都只儲存在這台 Mac 上。", "按 ⌘S 存成檔案，或者讓 AI 幫你畫。"],
  },
  "zh-HK": {
    open: "開啟…",
    save: "儲存",
    saveAs: "另存新檔…",
    ai: "讓 AI 幫我畫圖…",
    welcome: ["畫的東西都只儲存在這台 Mac 上。", "按 ⌘S 存成檔案，或者讓 AI 幫你畫。"],
  },
  en: {
    open: "Open…",
    save: "Save",
    saveAs: "Save As…",
    ai: "Let AI Draw for Me…",
    welcome: [
      "Everything you draw stays on this Mac.",
      "Press ⌘S to save it as a file, or let AI draw for you.",
    ],
  },
};

const useFileLabels = () => {
  const { t, langCode } = useI18n();
  return (
    FILE_LABELS[langCode] ?? {
      open: t("buttons.load"),
      save: t("buttons.save"),
      saveAs: t("buttons.saveAs"),
      ai: FILE_LABELS.en.ai,
      welcome: FILE_LABELS.en.welcome,
    }
  );
};

const isTextInput = (el: Element | null): el is HTMLElement =>
  !!el &&
  (el instanceof HTMLTextAreaElement ||
    el instanceof HTMLInputElement ||
    (el as HTMLElement).isContentEditable);

/** Replays a shortcut into the editor (used by the native Edit menu). */
const dispatchShortcut = (key: string, shiftKey = false) => {
  document.dispatchEvent(
    new KeyboardEvent("keydown", {
      key,
      code: `Key${key.toUpperCase()}`,
      metaKey: true,
      shiftKey,
      bubbles: true,
      cancelable: true,
    }),
  );
};

// ---------------------------------------------------------------------------
// Menus
// ---------------------------------------------------------------------------

const LanguageSelect = ({ onChange }: { onChange: (code: string) => void }) => {
  const { t, langCode } = useI18n();
  return (
    <select
      className="dropdown-select dropdown-select__language"
      style={{ width: "100%" }}
      value={langCode}
      aria-label={t("buttons.selectLanguage")}
      onChange={(event) => onChange(event.target.value)}
    >
      {languages.map((lang) => (
        <option key={lang.code} value={lang.code}>
          {lang.label}
        </option>
      ))}
    </select>
  );
};

const AppMainMenu = ({
  themePref,
  onLangChange,
}: {
  themePref: ThemePreference;
  onLangChange: (code: string) => void;
}) => {
  const labels = useFileLabels();
  return (
    <MainMenu>
      <MainMenu.Item
        icon={LoadIcon}
        shortcut="⌘O"
        onSelect={() => native({ type: "command", name: "open" })}
      >
        {labels.open}
      </MainMenu.Item>
      <MainMenu.Item
        icon={ExportIcon}
        shortcut="⌘S"
        onSelect={() => native({ type: "command", name: "save" })}
      >
        {labels.save}
      </MainMenu.Item>
      <MainMenu.Item
        icon={saveAsIcon}
        shortcut="⇧⌘S"
        onSelect={() => native({ type: "command", name: "saveAs" })}
      >
        {labels.saveAs}
      </MainMenu.Item>
      <MainMenu.DefaultItems.SaveAsImage />
      <MainMenu.Item
        icon={MagicIcon}
        onSelect={() => native({ type: "command", name: "connectAgents" })}
      >
        {labels.ai}
      </MainMenu.Item>
      <MainMenu.DefaultItems.CommandPalette className="highlighted" />
      <MainMenu.DefaultItems.SearchMenu />
      <MainMenu.DefaultItems.Help />
      <MainMenu.DefaultItems.ClearCanvas />
      <MainMenu.Separator />
      <MainMenu.DefaultItems.Preferences />
      <MainMenu.DefaultItems.ToggleTheme allowSystemTheme theme={themePref} />
      <MainMenu.ItemCustom>
        <LanguageSelect onChange={onLangChange} />
      </MainMenu.ItemCustom>
      <MainMenu.DefaultItems.ChangeCanvasBackground />
    </MainMenu>
  );
};

const AppWelcomeScreen = () => {
  const { t } = useI18n();
  const labels = useFileLabels();
  return (
    <WelcomeScreen>
      <WelcomeScreen.Hints.MenuHint>
        {t("welcomeScreen.app.menuHint")}
      </WelcomeScreen.Hints.MenuHint>
      <WelcomeScreen.Hints.ToolbarHint />
      <WelcomeScreen.Hints.HelpHint />
      <WelcomeScreen.Center>
        <WelcomeScreen.Center.Logo />
        <WelcomeScreen.Center.Heading>
          {labels.welcome[0]}
          <br />
          {labels.welcome[1]}
        </WelcomeScreen.Center.Heading>
        <WelcomeScreen.Center.Menu>
          <WelcomeScreen.Center.MenuItem
            icon={LoadIcon}
            shortcut="⌘O"
            onSelect={() => native({ type: "command", name: "open" })}
          >
            {labels.open}
          </WelcomeScreen.Center.MenuItem>
          <WelcomeScreen.Center.MenuItem
            icon={MagicIcon}
            onSelect={() => native({ type: "command", name: "connectAgents" })}
          >
            {labels.ai}
          </WelcomeScreen.Center.MenuItem>
          <WelcomeScreen.Center.MenuItemHelp />
        </WelcomeScreen.Center.Menu>
      </WelcomeScreen.Center>
    </WelcomeScreen>
  );
};

// ---------------------------------------------------------------------------
// App
// ---------------------------------------------------------------------------

export const App = ({
  boot,
  initialData,
}: {
  boot: BootPayload;
  initialData: ExcalidrawInitialDataState | null;
}) => {
  const [api, setAPI] = useState<ExcalidrawImperativeAPI | null>(null);
  const [name, setName] = useState(boot.name);
  const [themePref, setThemePref] = useState<ThemePreference>(boot.theme);
  const [langCode, setLangCode] = useState(
    () => boot.lang ?? resolveLangCode(boot.preferredLanguages),
  );
  const theme = useResolvedTheme(themePref);

  // ---- change tracking ----------------------------------------------------
  // `null` until the editor finished loading, so restoring the file does not
  // count as an edit.
  const signatureRef = useRef<string | null>(null);

  const onChange = useCallback(
    (
      elements: readonly OrderedExcalidrawElement[],
      appState: AppState,
      _files: BinaryFiles,
    ) => {
      if (appState.isLoading) {
        return;
      }
      const signature = documentSignature(elements, appState);
      if (signatureRef.current === null) {
        signatureRef.current = signature;
      } else if (signature !== signatureRef.current) {
        signatureRef.current = signature;
        native({ type: "changed" });
      }
    },
    [],
  );

  // ---- library (shared by all windows, stored by the native app) ---------
  const lastLibraryJSON = useRef<string | null>(null);
  const libraryAdapter = useMemo<LibraryPersistenceAdapter>(
    () => ({
      async load() {
        const json = await native({ type: "getLibrary" });
        if (!json) {
          return null;
        }
        lastLibraryJSON.current = json;
        return { libraryItems: JSON.parse(json).libraryItems ?? [] };
      },
      async save(data) {
        const json = JSON.stringify(data);
        if (json === lastLibraryJSON.current) {
          return;
        }
        lastLibraryJSON.current = json;
        await native({ type: "saveLibrary", json });
      },
    }),
    [],
  );
  useHandleLibrary({ excalidrawAPI: api, adapter: libraryAdapter });

  // ---- preferences --------------------------------------------------------
  const changeTheme = useCallback((value: ThemePreference) => {
    setThemePref(value);
    native({ type: "setPreference", key: "theme", value });
  }, []);
  const changeLang = useCallback((value: string) => {
    setLangCode(value);
    native({ type: "setPreference", key: "lang", value });
  }, []);

  // ---- API used by the Swift shell ---------------------------------------
  useEffect(() => {
    if (!api) {
      return;
    }
    // Handy in Web Inspector (debug builds) and used by the native self-test.
    (window as any).__excalidrawAPI = api;
    installDesktopAPI({
      agent: createAgent(api),
      setAgentActivity,
      serialize() {
        const json = serializeAsJSON(
          api.getSceneElements(),
          api.getAppState(),
          api.getFiles(),
          "local",
        );
        return { json };
      },
      async load(content) {
        try {
          const scene = await parseScene(content);
          signatureRef.current = null;
          api.updateScene({
            elements: scene.elements,
            appState: scene.appState as AppState,
            captureUpdate: CaptureUpdateAction.NEVER,
          });
          if (scene.files) {
            api.addFiles(Object.values(scene.files));
          }
          api.history.clear();
          const visible = api.getSceneElements();
          if (visible.length) {
            api.setViewport({ target: visible, fit: "scale-down" });
          }
        } catch (error: any) {
          api.updateScene({ appState: { errorMessage: String(error?.message ?? error) } });
        }
      },
      setName(next) {
        // The editor only reads the `name` prop once; later renames go
        // through its state.
        setName(next);
        api.updateScene({ appState: { name: next } });
      },
      async setLibrary(json) {
        lastLibraryJSON.current = json;
        const libraryItems = json ? JSON.parse(json).libraryItems ?? [] : [];
        await api.updateLibrary({ libraryItems, merge: false });
      },
      async importLibrary(content) {
        try {
          await api.updateLibrary({
            libraryItems: new Blob([content], { type: MIME_TYPES.excalidrawlib }),
            merge: true,
            openLibraryMenu: true,
          });
        } catch (error: any) {
          console.error("importLibrary failed", error);
          api.updateScene({
            appState: { errorMessage: String(error?.message ?? error) },
          });
        }
      },
      setPreferences(prefs) {
        if (prefs.theme) {
          setThemePref(prefs.theme);
        }
        if (prefs.lang) {
          setLangCode(prefs.lang);
        }
      },
      perform(command: EditorCommand) {
        const active = document.activeElement;
        switch (command) {
          case "undo":
          case "redo":
            if (isTextInput(active)) {
              document.execCommand(command);
            } else {
              dispatchShortcut("z", command === "redo");
            }
            break;
          case "selectAll":
            if (isTextInput(active)) {
              document.execCommand("selectAll");
            } else {
              dispatchShortcut("a");
            }
            break;
          case "help":
            api.updateScene({ appState: { openDialog: { name: "help" } } });
            break;
          case "exportImage":
            api.updateScene({
              appState: { openDialog: { name: "imageExport" } },
            });
            break;
        }
      },
    });
    native({ type: "editorReady" });
  }, [api]);

  // ---- ⌘S / ⇧⌘S / ⌘O belong to the native document system ---------------
  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent) => {
      if (!event.metaKey || event.altKey || event.ctrlKey) {
        return;
      }
      const key = event.key.toLowerCase();
      const command =
        key === "s" ? (event.shiftKey ? "saveAs" : "save") : key === "o" ? "open" : null;
      if (command) {
        event.preventDefault();
        event.stopImmediatePropagation();
        native({ type: "command", name: command });
      }
    };
    window.addEventListener("keydown", onKeyDown, { capture: true });
    return () => window.removeEventListener("keydown", onKeyDown, { capture: true });
  }, []);

  return (
    <div className="desktop-app">
      <Excalidraw
        onExcalidrawAPI={setAPI}
        initialData={initialData}
        onChange={onChange}
        name={name}
        theme={theme}
        onThemeChange={changeTheme}
        langCode={langCode}
        autoFocus
        handleKeyboardGlobally
        detectScroll={false}
        UIOptions={{
          canvasActions: {
            loadScene: false,
            saveToActiveFile: false,
            export: false,
            saveAsImage: true,
            toggleTheme: true,
          },
        }}
        onLinkOpen={(element, event) => {
          if (element.link && isElementLink(element.link)) {
            event.preventDefault();
            api?.setViewport({
              target: element.link,
              fit: "scale-down",
              animation: true,
            });
          }
        }}
      >
        <AppMainMenu themePref={themePref} onLangChange={changeLang} />
        <AppWelcomeScreen />
      </Excalidraw>
    </div>
  );
};
