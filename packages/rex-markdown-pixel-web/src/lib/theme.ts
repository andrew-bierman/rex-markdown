export interface TerminalTheme {
  bg: string;
  surface: string;
  surfaceHover: string;
  border: string;
  text: string;
  textMuted: string;
  accent: string;
  success: string;
  danger: string;
  warn: string;
  isDark: boolean;
}

export type ThemePresetId =
  | "auto"
  | "dark"
  | "light"
  | "tokyo-night"
  | "catppuccin-mocha"
  | "gruvbox-dark"
  | "nord"
  | "rose-pine"
  | "solarized-dark"
  | "github-light";

export interface ThemePreset {
  label: string;
  theme: TerminalTheme | null;
}

export const THEME_PRESETS: Record<ThemePresetId, ThemePreset> = {
  auto: {
    label: "Auto",
    theme: null,
  },
  dark: {
    label: "Dark",
    theme: {
      bg: "#0c0c0e",
      surface: "#141417",
      surfaceHover: "#1c1c21",
      border: "#27272a",
      text: "#e4e4e7",
      textMuted: "#a1a1aa",
      accent: "#60a5fa",
      success: "#34d399",
      danger: "#f87171",
      warn: "#fbbf24",
      isDark: true,
    },
  },
  light: {
    label: "Light",
    theme: {
      bg: "#ffffff",
      surface: "#f7f7f8",
      surfaceHover: "#ededf0",
      border: "#e4e4e7",
      text: "#18181b",
      textMuted: "#71717a",
      accent: "#2563eb",
      success: "#16a34a",
      danger: "#dc2626",
      warn: "#d97706",
      isDark: false,
    },
  },
  "tokyo-night": {
    label: "Tokyo Night",
    theme: {
      bg: "#1a1b26",
      surface: "#24283b",
      surfaceHover: "#292e42",
      border: "#3b4261",
      text: "#c0caf5",
      textMuted: "#787c99",
      accent: "#7aa2f7",
      success: "#9ece6a",
      danger: "#f7768e",
      warn: "#e0af68",
      isDark: true,
    },
  },
  "catppuccin-mocha": {
    label: "Catppuccin Mocha",
    theme: {
      bg: "#1e1e2e",
      surface: "#313244",
      surfaceHover: "#45475a",
      border: "#45475a",
      text: "#cdd6f4",
      textMuted: "#a6adc8",
      accent: "#89b4fa",
      success: "#a6e3a1",
      danger: "#f38ba8",
      warn: "#f9e2af",
      isDark: true,
    },
  },
  "gruvbox-dark": {
    label: "Gruvbox Dark",
    theme: {
      bg: "#282828",
      surface: "#3c3836",
      surfaceHover: "#504945",
      border: "#504945",
      text: "#ebdbb2",
      textMuted: "#a89984",
      accent: "#83a598",
      success: "#b8bb26",
      danger: "#fb4934",
      warn: "#fabd2f",
      isDark: true,
    },
  },
  nord: {
    label: "Nord",
    theme: {
      bg: "#2e3440",
      surface: "#3b4252",
      surfaceHover: "#434c5e",
      border: "#4c566a",
      text: "#eceff4",
      textMuted: "#d8dee9",
      accent: "#88c0d0",
      success: "#a3be8c",
      danger: "#bf616a",
      warn: "#ebcb8b",
      isDark: true,
    },
  },
  "rose-pine": {
    label: "Rosé Pine",
    theme: {
      bg: "#191724",
      surface: "#1f1d2e",
      surfaceHover: "#26233a",
      border: "#403d52",
      text: "#e0def4",
      textMuted: "#908caa",
      accent: "#c4a7e7",
      success: "#9ccfd8",
      danger: "#eb6f92",
      warn: "#f6c177",
      isDark: true,
    },
  },
  "solarized-dark": {
    label: "Solarized Dark",
    theme: {
      bg: "#002b36",
      surface: "#073642",
      surfaceHover: "#0e4350",
      border: "#26535f",
      text: "#eee8d5",
      textMuted: "#839496",
      accent: "#268bd2",
      success: "#859900",
      danger: "#dc322f",
      warn: "#b58900",
      isDark: true,
    },
  },
  "github-light": {
    label: "GitHub Light",
    theme: {
      bg: "#ffffff",
      surface: "#f6f8fa",
      surfaceHover: "#eaeef2",
      border: "#d0d7de",
      text: "#1f2328",
      textMuted: "#656d76",
      accent: "#0969da",
      success: "#1a7f37",
      danger: "#cf222e",
      warn: "#9a6700",
      isDark: false,
    },
  },
};

function decodeBase64UrlJson(raw: string): unknown {
  const padded = raw.replace(/-/g, "+").replace(/_/g, "/");
  const mod = padded.length % 4;
  const normalized = mod === 0 ? padded : padded + "=".repeat(4 - mod);
  const binary = atob(normalized);
  const bytes = Uint8Array.from(binary, (ch) => ch.charCodeAt(0));
  const json = new TextDecoder().decode(bytes);
  return JSON.parse(json);
}

function isTerminalTheme(value: unknown): value is TerminalTheme {
  if (typeof value !== "object" || value === null) return false;
  const v = value as Record<string, unknown>;
  const stringKeys = [
    "bg",
    "surface",
    "surfaceHover",
    "border",
    "text",
    "textMuted",
    "accent",
    "success",
    "danger",
    "warn",
  ];
  return (
    stringKeys.every((key) => typeof v[key] === "string" && (v[key] as string).length > 0) &&
    typeof v.isDark === "boolean"
  );
}

export function isThemePresetId(value: string): value is ThemePresetId {
  return Object.prototype.hasOwnProperty.call(THEME_PRESETS, value);
}

export function parseThemeParams(search: string): {
  terminalTheme: TerminalTheme | null;
  themePreset: ThemePresetId | null;
} {
  const params = new URLSearchParams(search.startsWith("?") ? search.slice(1) : search);
  let terminalTheme: TerminalTheme | null = null;
  const rawTheme = params.get("terminalTheme");
  if (rawTheme) {
    try {
      const parsed = decodeBase64UrlJson(rawTheme);
      if (isTerminalTheme(parsed)) {
        terminalTheme = parsed;
      }
    } catch {
      terminalTheme = null;
    }
  }

  const rawPreset = params.get("themePreset");
  const themePreset = rawPreset && isThemePresetId(rawPreset) ? rawPreset : null;

  return { terminalTheme, themePreset };
}

export function resolveTheme(
  preset: ThemePresetId,
  terminalTheme: TerminalTheme | null,
  systemDark: boolean,
): TerminalTheme {
  if (preset !== "auto") {
    const entry = THEME_PRESETS[preset];
    if (entry?.theme) {
      return entry.theme;
    }
  }
  if (terminalTheme) {
    return terminalTheme;
  }
  return systemDark ? THEME_PRESETS.dark.theme! : THEME_PRESETS.light.theme!;
}

export function applyTheme(
  preset: ThemePresetId,
  terminalTheme: TerminalTheme | null,
  systemDark: boolean,
): TerminalTheme {
  const resolved = resolveTheme(preset, terminalTheme, systemDark);
  if (typeof document !== "undefined" && document.documentElement) {
    const root = document.documentElement;
    root.style.setProperty("--bg", resolved.bg);
    root.style.setProperty("--surface", resolved.surface);
    root.style.setProperty("--surface-hover", resolved.surfaceHover);
    root.style.setProperty("--border", resolved.border);
    root.style.setProperty("--text", resolved.text);
    root.style.setProperty("--text-muted", resolved.textMuted);
    root.style.setProperty("--accent", resolved.accent);
    root.style.setProperty("--success", resolved.success);
    root.style.setProperty("--danger", resolved.danger);
    root.style.setProperty("--warn", resolved.warn);
    root.classList.toggle("dark", resolved.isDark);
  }
  return resolved;
}
