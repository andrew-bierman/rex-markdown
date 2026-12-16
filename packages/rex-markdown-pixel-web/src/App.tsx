import React, { useEffect, useRef, useState } from "react";
import { FileText, Moon, RefreshCw, Sun } from "lucide-react";
import { MarkdownViewer } from "./components/MarkdownViewer";
import {
  extractAuthToken,
  formatFileMeta,
  resolveThemeClass,
  type ThemePreference,
} from "./lib/doc-helpers";
import { glassVariants } from "./lib/glass-variants";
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
  const [justReloaded, setJustReloaded] = useState(false);
  const reloadTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);

  const [themePref, setThemePref] = useState<ThemePreference>("system");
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

  const resolvedTheme = resolveThemeClass(themePref, systemDark);
  const isDark = resolvedTheme === "dark";

  useEffect(() => {
    const root = document.documentElement;
    root.classList.toggle("dark", isDark);
  }, [isDark]);

  useEffect(() => {
    const root = document.documentElement;
    root.classList.toggle("transparent", Boolean(doc?.transparent));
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
        setDoc((prev) => {
          if (prev && next.revision > prev.revision) {
            setJustReloaded(true);
            if (reloadTimerRef.current) clearTimeout(reloadTimerRef.current);
            reloadTimerRef.current = setTimeout(() => setJustReloaded(false), 1600);
          }
          return next;
        });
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
      if (reloadTimerRef.current) clearTimeout(reloadTimerRef.current);
    };
  }, [token, doc?.watching]);

  const toggleTheme = () => {
    setThemePref(isDark ? "light" : "dark");
  };

  return (
    <div className="min-h-screen px-4 py-4 sm:px-6 sm:py-6">
      <div className="mx-auto flex max-w-4xl flex-col gap-4">
        <header
          className={cn(
            glassVariants({ variant: "liquid", elevation: "raised" }),
            "rxm-glass-surface sticky top-3 z-30 flex items-center justify-between gap-3 rounded-2xl px-4 py-2.5",
          )}
        >
          <div className="flex min-w-0 items-center gap-2.5">
            <div className="flex h-7 w-7 shrink-0 items-center justify-center rounded-lg bg-fill text-primary">
              <FileText className="h-4 w-4" />
            </div>
            <div className="min-w-0">
              <div className="flex items-center gap-2">
                <h1 className="truncate text-sm font-semibold text-glass-label">
                  {doc?.filename ?? "rex-markdown"}
                </h1>
                {doc?.isStdin && (
                  <span className="rounded-full bg-fill px-2 py-0.5 text-[11px] font-medium text-glass-label-secondary">
                    stdin
                  </span>
                )}
              </div>
              {doc && (
                <p className="truncate text-xs text-glass-label-tertiary">
                  {formatFileMeta(doc.sizeBytes, doc.mtimeMs)}
                </p>
              )}
            </div>
          </div>

          <div className="flex shrink-0 items-center gap-2">
            {justReloaded && (
              <span className="inline-flex items-center gap-1 rounded-full bg-fill px-2.5 py-1 text-xs font-medium text-primary-ink animate-in fade-in">
                <RefreshCw className="h-3 w-3" />
                Reloaded
              </span>
            )}

            <span
              className="inline-flex items-center gap-1.5 rounded-full bg-fill-subtle px-2.5 py-1 text-xs text-glass-label-secondary"
              title={
                sseStatus === "live"
                  ? "Watching file for changes"
                  : sseStatus === "static"
                    ? "Live reload disabled"
                    : "Reconnecting to live reload"
              }
            >
              <span
                className={cn(
                  "h-2 w-2 rounded-full",
                  sseStatus === "live" && "bg-emerald-500 shadow-[0_0_8px_rgba(16,185,129,0.7)]",
                  sseStatus === "connecting" && "bg-amber-400 animate-pulse",
                  sseStatus === "reconnecting" && "bg-amber-500 animate-pulse",
                  sseStatus === "static" && "bg-zinc-400",
                )}
              />
              <span>
                {sseStatus === "live"
                  ? "Live"
                  : sseStatus === "static"
                    ? "Static"
                    : "Syncing"}
              </span>
            </span>

            <button
              type="button"
              onClick={toggleTheme}
              aria-label={isDark ? "Switch to light mode" : "Switch to dark mode"}
              className="inline-flex h-8 w-8 items-center justify-center rounded-xl bg-fill-subtle text-glass-label transition hover:bg-fill-strong"
            >
              {isDark ? <Sun className="h-4 w-4" /> : <Moon className="h-4 w-4" />}
            </button>
          </div>
        </header>

        <main
          className={cn(
            glassVariants({ variant: "material", intensity: "regular" }),
            "rxm-glass-surface rounded-3xl p-6 sm:p-8",
          )}
        >
          {error ? (
            <div className="rounded-xl border border-destructive/30 bg-destructive/10 p-4 text-sm text-destructive-ink">
              {error}
            </div>
          ) : doc === null ? (
            <div className="py-12 text-center text-sm text-glass-label-secondary">
              Loading document…
            </div>
          ) : (
            <MarkdownViewer content={doc.content} token={token} isDark={isDark} />
          )}
        </main>
      </div>
    </div>
  );
}

export default App;
