import { describe, expect, test } from "bun:test";
import {
  THEME_PRESETS,
  applyTheme,
  parseThemeParams,
  resolveTheme,
  type TerminalTheme,
} from "./lib/theme";

const SAMPLE_TERMINAL_THEME: TerminalTheme = {
  bg: "#111218",
  surface: "#1a1c24",
  surfaceHover: "#232632",
  border: "#2d3140",
  text: "#e6e8f0",
  textMuted: "#8d92a6",
  accent: "#7aa2f7",
  success: "#9ece6a",
  danger: "#f7768e",
  warn: "#e0af68",
  isDark: true,
};

function encodeBase64Url(value: unknown): string {
  return Buffer.from(JSON.stringify(value), "utf8").toString("base64url");
}

describe("theme", () => {
  test("THEME_PRESETS includes auto and all built-in presets", () => {
    expect(Object.keys(THEME_PRESETS)).toEqual([
      "auto",
      "dark",
      "light",
      "tokyo-night",
      "catppuccin-mocha",
      "gruvbox-dark",
      "nord",
      "rose-pine",
      "solarized-dark",
      "github-light",
    ]);
    expect(THEME_PRESETS.auto.theme).toBeNull();
    expect(THEME_PRESETS["github-light"].theme?.isDark).toBe(false);
    expect(THEME_PRESETS["tokyo-night"].theme?.isDark).toBe(true);
  });

  test("parseThemeParams extracts terminalTheme and themePreset", () => {
    const b64 = encodeBase64Url(SAMPLE_TERMINAL_THEME);
    const parsed = parseThemeParams(
      `?token=abc&terminalTheme=${b64}&themePreset=tokyo-night`,
    );
    expect(parsed.terminalTheme).toEqual(SAMPLE_TERMINAL_THEME);
    expect(parsed.themePreset).toBe("tokyo-night");
  });

  test("parseThemeParams ignores malformed terminalTheme and unknown presets", () => {
    const parsed = parseThemeParams("?terminalTheme=not-valid-base64!!!&themePreset=unknown-theme");
    expect(parsed.terminalTheme).toBeNull();
    expect(parsed.themePreset).toBeNull();

    const incomplete = encodeBase64Url({ bg: "#000000" });
    const parsedIncomplete = parseThemeParams(`?terminalTheme=${incomplete}`);
    expect(parsedIncomplete.terminalTheme).toBeNull();
  });

  test("resolveTheme honors preset > terminalTheme > systemDark", () => {
    expect(resolveTheme("auto", SAMPLE_TERMINAL_THEME, false)).toEqual(SAMPLE_TERMINAL_THEME);
    expect(resolveTheme("auto", null, true)).toEqual(THEME_PRESETS.dark.theme!);
    expect(resolveTheme("auto", null, false)).toEqual(THEME_PRESETS.light.theme!);
    expect(resolveTheme("github-light", SAMPLE_TERMINAL_THEME, true)).toEqual(
      THEME_PRESETS["github-light"].theme!,
    );
  });

  test("applyTheme sets CSS custom properties and toggles .dark class on documentElement", () => {
    const prevDocument = (globalThis as { document?: unknown }).document;
    const styleProps = new Map<string, string>();
    const classes = new Set<string>();

    (globalThis as { document?: unknown }).document = {
      documentElement: {
        style: {
          setProperty: (key: string, value: string) => {
            styleProps.set(key, value);
          },
        },
        classList: {
          toggle: (name: string, force?: boolean) => {
            if (force) classes.add(name);
            else classes.delete(name);
            return Boolean(force);
          },
        },
      },
    };

    try {
      const darkApplied = applyTheme("tokyo-night", null, false);
      expect(darkApplied.isDark).toBe(true);
      expect(classes.has("dark")).toBe(true);
      expect(styleProps.get("--bg")).toBe(THEME_PRESETS["tokyo-night"].theme!.bg);
      expect(styleProps.get("--surface-hover")).toBe(
        THEME_PRESETS["tokyo-night"].theme!.surfaceHover,
      );
      expect(styleProps.get("--success")).toBe(THEME_PRESETS["tokyo-night"].theme!.success);
      expect(styleProps.get("--danger")).toBe(THEME_PRESETS["tokyo-night"].theme!.danger);
      expect(styleProps.get("--warn")).toBe(THEME_PRESETS["tokyo-night"].theme!.warn);

      const lightApplied = applyTheme("github-light", SAMPLE_TERMINAL_THEME, true);
      expect(lightApplied.isDark).toBe(false);
      expect(classes.has("dark")).toBe(false);
      expect(styleProps.get("--bg")).toBe("#ffffff");
      expect(styleProps.get("--accent")).toBe("#0969da");
    } finally {
      (globalThis as { document?: unknown }).document = prevDocument;
    }
  });
});
