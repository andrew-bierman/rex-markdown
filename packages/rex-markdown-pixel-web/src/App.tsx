import { useEffect, useMemo, useState } from "react";
import { MarkdownViewer } from "./components/MarkdownViewer";
import { extractAuthToken } from "./lib/doc-helpers";
import {
  THEME_PRESETS,
  applyTheme,
  parseThemeParams,
  resolveTheme,
  type ThemePresetId,
} from "./lib/theme";
import { cn } from "./lib/utils";

interface DocSnapshot {
  content: string;
  path: string;
  filename: string;
  mtimeMs: number;
  sizeBytes: number;
  revision: number;
  watching?: boolean;
  isStdin?: boolean;
  transparent?: boolean;
}

type SseStatus = "connecting" | "live" | "static" | "reconnecting";

export function App() {
  const [token] = useState<string>(() =>
    typeof window !== "undefined" ? extractAuthToken(window.location.search) : "",
  );
  const [doc, setDoc] = useState<DocSnapshot | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [sseStatus, setSseStatus] = useState<SseStatus>("connecting");

  const [initialThemeParams] = useState(() =>
    typeof window !== "undefined"
      ? parseThemeParams(window.location.search)
      : { terminalTheme: null, themePreset: null },
  );
  const [preset, setPreset] = useState<ThemePresetId>(
    () => initialThemeParams.themePreset ?? "auto",
  );
  const [systemDark, setSystemDark] = useState<boolean>(() =>
    typeof window !== "undefined" &&
    window.matchMedia?.("(prefers-color-scheme: dark)").matches,
  );

  useEffect(() => {
    const mq = window.matchMedia?.("(prefers-color-scheme: dark)");
    if (!mq) return;
    const onChange = (e: MediaQueryListEvent) => setSystemDark(e.matches);
    mq.addEventListener("change", onChange);
    return () => mq.removeEventListener("change", onChange);
  }, []);

  const resolvedTheme = useMemo(
    () => resolveTheme(preset, initialThemeParams.terminalTheme, systemDark),
    [preset, initialThemeParams.terminalTheme, systemDark],
  );
  const isDark = resolvedTheme.isDark;

  useEffect(() => {
    applyTheme(preset, initialThemeParams.terminalTheme, systemDark);
  }, [preset, initialThemeParams.terminalTheme, systemDark]);

  useEffect(() => {
    document.documentElement.classList.toggle("transparent", Boolean(doc?.transparent));
  }, [doc?.transparent]);

  useEffect(() => {
    if (doc?.filename) {
      document.title = `${doc.filename} — rex-markdown`;
    }
  }, [doc?.filename]);

  useEffect(() => {
    let cancelled = false;
    const headers: Record<string, string> = { "X-Rex-Panel": "1" };
    if (token) headers["X-Rex-Token"] = token;

    fetch("/api/doc", { headers })
      .then(async (res) => {
        if (!res.ok) {
          throw new Error(`Failed to load document (${res.status})`);
        }
        return (await res.json()) as DocSnapshot;
      })
      .then((snap) => {
        if (cancelled) return;
        setDoc(snap);
        setError(null);
        if (snap.watching === false) {
          setSseStatus("static");
        }
      })
      .catch((err) => {
        if (cancelled) return;
        setError(err instanceof Error ? err.message : String(err));
      });

    return () => {
      cancelled = true;
    };
  }, [token]);

  useEffect(() => {
    if (doc?.watching === false) {
      setSseStatus("static");
      return;
    }

    const qs = token ? `?token=${encodeURIComponent(token)}` : "";
    const es = new EventSource(`/api/events${qs}`);

    es.onopen = () => {
      setSseStatus((prev) => (prev === "static" ? "static" : "live"));
    };

    es.onmessage = (event) => {
      try {
        const next = JSON.parse(event.data) as DocSnapshot;
        setDoc(next);
        setSseStatus(next.watching === false ? "static" : "live");
      } catch {
        // Ignore malformed event payloads
      }
    };

    es.onerror = () => {
      setSseStatus((prev) => (prev === "static" ? "static" : "reconnecting"));
    };

    return () => {
      es.close();
    };
  }, [token, doc?.watching]);

  return (
    <div className="min-h-screen w-full min-w-0 bg-[var(--bg)] text-[var(--text)]">
      <header className="sticky top-0 z-30 flex h-7 w-full items-center justify-between gap-2 border-b border-[var(--border)] bg-[var(--bg)] px-3 text-xs">
        <div className="flex min-w-0 items-center gap-2">
          <span
            className={cn(
              "h-1.5 w-1.5 shrink-0 rounded-full",
              sseStatus === "live" && "bg-emerald-500",
              (sseStatus === "connecting" || sseStatus === "reconnecting") &&
                "bg-amber-400 animate-pulse",
              sseStatus === "static" && "bg-zinc-400",
            )}
            title={
              sseStatus === "live"
                ? "Watching file for changes"
                : sseStatus === "static"
                  ? "Live reload disabled"
                  : "Reconnecting to live reload"
            }
          />
          <span className="truncate font-mono text-[11px] font-medium text-[var(--text)]">
            {doc?.filename ?? "rex-markdown"}
          </span>
          {doc?.isStdin && (
            <span className="shrink-0 rounded-[4px] border border-[var(--border)] bg-[var(--surface)] px-1 text-[10px] text-[var(--text-muted)]">
              stdin
            </span>
          )}
        </div>

        <select
          value={preset}
          onChange={(e) => setPreset(e.target.value as ThemePresetId)}
          aria-label="Theme preset"
          className="h-5 shrink-0 cursor-pointer rounded-[4px] border border-[var(--border)] bg-[var(--surface)] px-1.5 text-[11px] text-[var(--text-muted)] outline-none hover:bg-[var(--surface-hover)] hover:text-[var(--text)]"
        >
          {(Object.keys(THEME_PRESETS) as ThemePresetId[]).map((id) => (
            <option key={id} value={id}>
              {id === "auto" && initialThemeParams.terminalTheme
                ? "Auto (Terminal)"
                : THEME_PRESETS[id].label}
            </option>
          ))}
        </select>
      </header>

      <main className="mx-auto w-full min-w-0 max-w-3xl px-4 py-4 sm:px-6">
        {error ? (
          <div className="rounded-[6px] border border-red-500/30 bg-red-500/10 p-3 text-xs text-red-500">
            {error}
          </div>
        ) : doc === null ? (
          <div className="py-8 text-center text-xs text-[var(--text-muted)]">
            Loading…
          </div>
        ) : (
          <MarkdownViewer content={doc.content} token={token} isDark={isDark} />
        )}
      </main>
    </div>
  );
}

export default App;
