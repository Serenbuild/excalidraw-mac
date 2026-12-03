import { defaultLang, languages } from "@excalidraw/excalidraw";

/**
 * Maps macOS preferred languages (BCP-47 with script subtags, e.g.
 * "zh-Hans-CN", "zh-Hant-TW", "pt-BR") to an Excalidraw language code.
 */
export const resolveLangCode = (preferred: readonly string[]): string => {
  const codes = new Set(languages.map((lang) => lang.code));

  for (const raw of preferred) {
    const [lang, ...subtags] = raw.replace(/_/g, "-").split("-");
    const script = subtags.find((part) => part.length === 4);
    const region = subtags.find((part) => /^[A-Z]{2}$/i.test(part));

    if (lang === "zh") {
      const traditional =
        script === "Hant" ||
        (!script && ["TW", "HK", "MO"].includes(region?.toUpperCase() ?? ""));
      if (!traditional) {
        return "zh-CN";
      }
      if ((region === "HK" || region === "MO") && codes.has("zh-HK")) {
        return "zh-HK";
      }
      return "zh-TW";
    }

    if (region && codes.has(`${lang}-${region.toUpperCase()}`)) {
      return `${lang}-${region.toUpperCase()}`;
    }
    const match =
      [...codes].find((code) => code === lang) ||
      [...codes].find((code) => code.split("-")[0] === lang);
    if (match) {
      return match;
    }
  }

  return defaultLang.code;
};
