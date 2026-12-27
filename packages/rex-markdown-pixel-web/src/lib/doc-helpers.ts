export type ThemeMode = "light" | "dark";
export type ThemePreference = "system" | ThemeMode;

const EXTERNAL_OR_SPECIAL_SCHEME = /^(https?:|data:|blob:|mailto:|#)/i;

/**
 * Rewrites relative markdown image paths to `/api/local-asset?path=...&token=...`
 * while leaving external URLs, data URIs, and already-rewritten API paths untouched.
 */
export function resolveLocalAssetUrl(
  src: string | undefined,
  token: string,
): string | undefined {
  if (!src) return src;
  const trimmed = src.trim();
  if (!trimmed) return src;
  if (EXTERNAL_OR_SPECIAL_SCHEME.test(trimmed) || trimmed.startsWith("/api/")) {
    return trimmed;
  }
  // Markdown URLs are percent-encoded and may carry ?raw=true or a fragment; the server wants a path.
  let normalized = trimmed.replace(/[?#].*$/, "");
  try {
    normalized = decodeURIComponent(normalized);
  } catch {
    // A literal % in the name; use it as written.
  }
  if (normalized.startsWith("./")) normalized = normalized.slice(2);
  const params = new URLSearchParams({ path: normalized });
  if (token) {
    params.set("token", token);
  }
  return `/api/local-asset?${params.toString()}`;
}

/** Applies resolveLocalAssetUrl to every URL in a srcset, whose URLs may themselves contain commas. */
export function resolveLocalSrcSet(srcSet: string | undefined, token: string): string | undefined {
  return srcSet?.replace(
    /([^\s,]\S*[^\s,]|[^\s,])(\s[^,]*)?(?=,|$)/g,
    (_match, url: string, descriptor = "") => `${resolveLocalAssetUrl(url, token)}${descriptor}`,
  );
}

export function extractAuthToken(search: string): string {
  const params = new URLSearchParams(search.startsWith("?") ? search.slice(1) : search);
  return params.get("token") ?? "";
}

export function formatFileMeta(sizeBytes: number, mtimeMs: number): string {
  const size =
    sizeBytes < 1024
      ? `${sizeBytes} B`
      : sizeBytes < 1024 * 1024
        ? `${(sizeBytes / 1024).toFixed(1)} KB`
        : `${(sizeBytes / (1024 * 1024)).toFixed(1)} MB`;
  if (!mtimeMs) return size;
  const time = new Date(mtimeMs).toLocaleTimeString([], {
    hour: "2-digit",
    minute: "2-digit",
  });
  return `${size} · ${time}`;
}

export function resolveThemeClass(
  preference: ThemePreference,
  prefersDark: boolean,
): ThemeMode {
  if (preference === "system") {
    return prefersDark ? "dark" : "light";
  }
  return preference;
}
