import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { createAssetResolver, mimeForPath } from "./assets";

const CSP_HEADER =
  "default-src 'self'; img-src 'self' data: blob:; style-src 'self' 'unsafe-inline'; connect-src 'self'";

const ALLOWED_IMAGE_EXTS = new Set([
  ".png",
  ".jpg",
  ".jpeg",
  ".gif",
  ".webp",
  ".svg",
  ".avif",
  ".ico",
]);

// Backstop for changes inotify cannot report: it follows inodes, so a replaced directory or a
// symlink retargeted from another directory is invisible to the watchers.
const POLL_INTERVAL_MS = 500;
// Steady writes keep resetting the debounce; reload at least this often while they last.
const MAX_RELOAD_DELAY_MS = 250;
// Grace period before marking a vanished file as missing, so atomic saves do not flicker.
const DEFAULT_MISSING_GRACE_MS = 300;

export interface DocSnapshot {
  content: string;
  path: string;
  filename: string;
  mtimeMs: number;
  sizeBytes: number;
  revision: number;
  watching: boolean;
  isStdin: boolean;
  transparent: boolean;
  missing: boolean;
  missingSince?: number;
}

export interface MarkdownServerOptions {
  filePath?: string;
  stdinContent?: string;
  watch?: boolean;
  transparent?: boolean;
  port?: number;
  token?: string;
  webDistDir?: string;
  keepaliveMs?: number;
  debounceMs?: number;
  pollIntervalMs?: number;
  missingGraceMs?: number;
}

export interface MarkdownServer {
  readonly port: number;
  readonly token: string;
  readonly url: string;
  readonly origin: string;
  stop(closeActiveConnections?: boolean): void;
}

function timingSafeEqualStr(a: string, b: string): boolean {
  const bufA = Buffer.from(a, "utf8");
  const bufB = Buffer.from(b, "utf8");
  if (bufA.length !== bufB.length) return false;
  return crypto.timingSafeEqual(bufA, bufB);
}

function parseCookies(header: string | null): Record<string, string> {
  const out: Record<string, string> = {};
  if (!header) return out;
  for (const part of header.split(";")) {
    const idx = part.indexOf("=");
    if (idx <= 0) continue;
    const k = part.slice(0, idx).trim();
    const v = part.slice(idx + 1).trim();
    out[k] = v;
  }
  return out;
}

function securityHeaders(extra: Record<string, string> = {}): Record<string, string> {
  return {
    "Cache-Control": "no-store",
    "Content-Security-Policy": CSP_HEADER,
    "Referrer-Policy": "no-referrer",
    "X-Content-Type-Options": "nosniff",
    "X-Frame-Options": "DENY",
    ...extra,
  };
}

function jsonResponse(
  status: number,
  body: unknown,
  extraHeaders: Record<string, string> = {},
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: securityHeaders({
      "Content-Type": "application/json; charset=utf-8",
      ...extraHeaders,
    }),
  });
}

function isInside(dir: string, target: string): boolean {
  return target.startsWith(dir.endsWith(path.sep) ? dir : dir + path.sep);
}

export function resolveSafeLocalAsset(
  docDir: string,
  relPath: string,
): { ok: true; realPath: string; mime: string } | { ok: false; status: 400 | 403 | 404; error: string } {
  if (!relPath || relPath.includes("\0")) {
    return { ok: false, status: 400, error: "Invalid asset path." };
  }
  if (path.isAbsolute(relPath) || relPath.startsWith("/") || relPath.startsWith("\\")) {
    return { ok: false, status: 403, error: "Absolute asset paths are not allowed." };
  }
  const segments = relPath.split(/[\\/]/);
  if (segments.some((seg) => seg === "..")) {
    return { ok: false, status: 403, error: "Path traversal is not allowed." };
  }
  const ext = path.extname(relPath).toLowerCase();
  if (!ALLOWED_IMAGE_EXTS.has(ext)) {
    return { ok: false, status: 403, error: "Unsupported local asset extension." };
  }

  let realDocDir: string;
  try {
    realDocDir = fs.realpathSync(docDir);
  } catch {
    return { ok: false, status: 404, error: "Document directory not found." };
  }

  const candidate = path.resolve(docDir, relPath);
  if (!isInside(path.resolve(docDir), candidate)) {
    return { ok: false, status: 403, error: "Asset escapes document directory." };
  }

  let realAsset: string;
  try {
    realAsset = fs.realpathSync(candidate);
  } catch (err) {
    const code = (err as NodeJS.ErrnoException | null)?.code;
    if (code === "EACCES" || code === "EPERM") {
      return { ok: false, status: 403, error: "Asset is not readable." };
    }
    return { ok: false, status: 404, error: "Asset not found." };
  }

  if (!isInside(realDocDir, realAsset)) {
    return { ok: false, status: 403, error: "Symlink escapes document directory." };
  }
  if (!ALLOWED_IMAGE_EXTS.has(path.extname(realAsset).toLowerCase())) {
    return { ok: false, status: 403, error: "Unsupported local asset extension." };
  }

  try {
    if (!fs.statSync(realAsset).isFile()) {
      return { ok: false, status: 404, error: "Asset is not a file." };
    }
  } catch (err) {
    const code = (err as NodeJS.ErrnoException | null)?.code;
    if (code === "EACCES" || code === "EPERM") {
      return { ok: false, status: 403, error: "Asset is not readable." };
    }
    return { ok: false, status: 404, error: "Asset not found." };
  }

  return { ok: true, realPath: realAsset, mime: mimeForPath(realAsset) };
}

export async function startMarkdownServer(
  options: MarkdownServerOptions,
): Promise<MarkdownServer> {
  const isStdin = options.stdinContent !== undefined;
  if (!isStdin && !options.filePath) {
    throw new Error("Either filePath or stdinContent must be provided.");
  }

  const absFile = isStdin ? "<stdin>" : path.resolve(options.filePath!);
  const docDir = isStdin ? null : path.dirname(absFile);
  const watching = isStdin ? false : (options.watch ?? true);
  const transparent = options.transparent ?? false;
  const token = options.token ?? crypto.randomBytes(32).toString("hex");
  const resolveAsset = createAssetResolver(options.webDistDir);
  const keepaliveMs = options.keepaliveMs ?? 15_000;
  const debounceMs = options.debounceMs ?? 40;
  const pollIntervalMs = options.pollIntervalMs ?? POLL_INTERVAL_MS;
  const missingGraceMs = options.missingGraceMs ?? DEFAULT_MISSING_GRACE_MS;

  let revision = 1;
  let current: DocSnapshot;
  let lastRead = "";

  function fileIdentity(stat: fs.Stats): string {
    return [stat.dev, stat.ino, stat.mtimeMs, stat.size].join(":");
  }

  function readDocFromDisk(): {
    content: string;
    mtimeMs: number;
    sizeBytes: number;
  } {
    const target = fs.realpathSync(absFile);
    const stat = fs.statSync(target);
    if (!stat.isFile()) {
      throw new Error(`Not a regular file: ${absFile}`);
    }
    const content = fs.readFileSync(target, "utf8");
    lastRead = fileIdentity(stat);
    return {
      content,
      mtimeMs: stat.mtimeMs,
      sizeBytes: stat.size,
    };
  }

  if (isStdin) {
    const content = options.stdinContent!;
    current = {
      content,
      path: "<stdin>",
      filename: "stdin.md",
      mtimeMs: Date.now(),
      sizeBytes: Buffer.byteLength(content, "utf8"),
      revision,
      watching: false,
      isStdin: true,
      transparent,
      missing: false,
    };
  } else {
    const initial = readDocFromDisk();
    current = {
      ...initial,
      path: absFile,
      filename: path.basename(absFile),
      revision,
      watching,
      isStdin: false,
      transparent,
      missing: false,
    };
  }

  const listeners = new Set<() => void>();
  const activeSseCleanups = new Set<() => void>();
  function notifyListeners(): void {
    for (const fn of listeners) {
      fn();
    }
  }

  let fileWatcher: fs.FSWatcher | null = null;
  let dirWatcher: fs.FSWatcher | null = null;
  let reloadTimer: ReturnType<typeof setTimeout> | null = null;
  let reattachTimer: ReturnType<typeof setTimeout> | null = null;
  let missingTimer: ReturnType<typeof setTimeout> | null = null;
  let reloadDeadline = 0;
  let stopped = false;

  function cancelMissingTimer(): void {
    if (missingTimer) {
      clearTimeout(missingTimer);
      missingTimer = null;
    }
  }

  function scheduleMissingCheck(): void {
    if (stopped || isStdin || !watching || current.missing || missingTimer) return;
    missingTimer = setTimeout(() => {
      missingTimer = null;
      if (stopped || current.missing) return;
      try {
        const target = fs.realpathSync(absFile);
        if (fs.statSync(target).isFile()) {
          refreshDoc();
          return;
        }
      } catch {
        // Still missing or dangling symlink.
      }
      revision += 1;
      lastRead = "";
      current = {
        ...current,
        revision,
        missing: true,
        missingSince: Date.now(),
      };
      notifyListeners();
    }, missingGraceMs);
    missingTimer.unref?.();
  }

  function refreshDoc(): void {
    if (isStdin) return;
    try {
      const next = readDocFromDisk();
      cancelMissingTimer();
      if (
        current.missing ||
        next.content !== current.content ||
        next.mtimeMs !== current.mtimeMs ||
        next.sizeBytes !== current.sizeBytes
      ) {
        revision += 1;
        current = {
          ...next,
          path: absFile,
          filename: path.basename(absFile),
          revision,
          watching,
          isStdin: false,
          transparent,
          missing: false,
        };
        notifyListeners();
      }
    } catch {
      // File may be mid-atomic-replace or genuinely removed/renamed; transition after grace period.
      scheduleMissingCheck();
    }
  }

  function scheduleRefresh(): void {
    if (stopped) return;
    const now = Date.now();
    if (reloadTimer) clearTimeout(reloadTimer);
    else reloadDeadline = now + Math.max(debounceMs, MAX_RELOAD_DELAY_MS);
    reloadTimer = setTimeout(() => {
      reloadTimer = null;
      refreshDoc();
    }, Math.max(0, Math.min(debounceMs, reloadDeadline - now)));
  }

  function attachFileWatcher(): void {
    if (stopped) return;
    if (fileWatcher) {
      fileWatcher.close();
      fileWatcher = null;
    }
    try {
      const realTarget = fs.realpathSync(absFile);
      fileWatcher = fs.watch(realTarget, (eventType) => {
        scheduleRefresh();
        if (eventType === "rename") {
          if (reattachTimer) clearTimeout(reattachTimer);
          reattachTimer = setTimeout(() => {
            reattachTimer = null;
            attachFileWatcher();
          }, debounceMs);
          reattachTimer.unref?.();
        }
      });
      fileWatcher.on("error", () => {});
    } catch {
      // Ignore transient missing target during atomic replacement
    }
  }

  function attachDirWatcher(): void {
    if (stopped || !docDir) return;
    if (dirWatcher) {
      dirWatcher.close();
      dirWatcher = null;
    }
    let realTargetDir = docDir;
    let targetBase = path.basename(absFile);
    try {
      const realTarget = fs.realpathSync(absFile);
      realTargetDir = path.dirname(realTarget);
      targetBase = path.basename(realTarget);
    } catch {
      // Fallback to absFile dir/base
    }
    const origBase = path.basename(absFile);
    try {
      dirWatcher = fs.watch(realTargetDir, (_eventType, filename) => {
        const name = filename ? filename.toString() : "";
        if (!name || name === targetBase || name === origBase) {
          scheduleRefresh();
          attachFileWatcher();
        }
      });
      dirWatcher.on("error", () => {});
    } catch {
      // Directory watcher is best-effort alongside fileWatcher
    }
  }

  // Compares with what was last read. fs.watchFile compares with its own first look, which comes after
  // that read, so it would miss a change made in between.
  let pollTimer: ReturnType<typeof setInterval> | null = null;
  function poll(): void {
    fs.stat(absFile, (err, stat) => {
      if (stopped) return;
      if (err || !stat.isFile()) {
        scheduleMissingCheck();
        return;
      }
      if (!current.missing && fileIdentity(stat) === lastRead) {
        cancelMissingTimer();
        return;
      }
      cancelMissingTimer();
      scheduleRefresh();
      attachFileWatcher();
      if (current.missing) {
        attachDirWatcher();
      }
    });
  }

  if (watching && !isStdin) {
    pollTimer = setInterval(poll, pollIntervalMs);
    attachFileWatcher();
    attachDirWatcher();
  }

  function isApiAuthorized(
    req: Request,
    url: URL,
    allowQueryToken: boolean,
  ): { ok: true } | { ok: false; status: 401 | 403; error: string } {
    const headerToken = req.headers.get("x-rex-token");
    const panelHeader = req.headers.get("x-rex-panel");
    const queryToken = allowQueryToken ? url.searchParams.get("token") : null;

    if (allowQueryToken && queryToken !== null) {
      if (!timingSafeEqualStr(queryToken, token)) {
        return { ok: false, status: 401, error: "Invalid token." };
      }
      return { ok: true };
    }

    if (!headerToken || !timingSafeEqualStr(headerToken, token)) {
      return { ok: false, status: 401, error: "Missing or invalid X-Rex-Token." };
    }
    if (panelHeader !== "1") {
      return { ok: false, status: 403, error: "Missing X-Rex-Panel header." };
    }
    return { ok: true };
  }

  // The poll timer and watchers above are already running; a listener that cannot start (port in use)
  // must not leave them behind to keep the process alive.
  function releaseWatchers(): void {
    stopped = true;
    if (pollTimer) {
      clearInterval(pollTimer);
      pollTimer = null;
    }
    if (reloadTimer) {
      clearTimeout(reloadTimer);
      reloadTimer = null;
    }
    if (reattachTimer) {
      clearTimeout(reattachTimer);
      reattachTimer = null;
    }
    cancelMissingTimer();
    if (fileWatcher) {
      fileWatcher.close();
      fileWatcher = null;
    }
    if (dirWatcher) {
      dirWatcher.close();
      dirWatcher = null;
    }
    for (const cleanup of [...activeSseCleanups]) {
      cleanup();
    }
    listeners.clear();
  }

  let server: ReturnType<typeof Bun.serve>;
  try {
    server = Bun.serve({
    hostname: "127.0.0.1",
    port: options.port ?? 0,
    idleTimeout: 255,
    // Bun's development error page carries server source and none of the security headers.
    development: false,
    error() {
      return jsonResponse(500, { error: "Internal server error." });
    },
    async fetch(req) {
      const url = new URL(req.url);
      const pathname = url.pathname;

      if (pathname === "/api/doc" && req.method === "GET") {
        const auth = isApiAuthorized(req, url, false);
        if (!auth.ok) return jsonResponse(auth.status, { error: auth.error });
        return jsonResponse(200, current);
      }

      if (pathname === "/api/events" && req.method === "GET") {
        const auth = isApiAuthorized(req, url, true);
        if (!auth.ok) return jsonResponse(auth.status, { error: auth.error });

        let closed = false;
        let keepaliveTimer: ReturnType<typeof setInterval> | null = null;
        let onNotify: (() => void) | null = null;

        const cleanup = () => {
          if (closed) return;
          closed = true;
          activeSseCleanups.delete(cleanup);
          if (keepaliveTimer) {
            clearInterval(keepaliveTimer);
            keepaliveTimer = null;
          }
          if (onNotify) {
            listeners.delete(onNotify);
            onNotify = null;
          }
        };

        activeSseCleanups.add(cleanup);
        req.signal.addEventListener("abort", cleanup);

        const encoder = new TextEncoder();
        const stream = new ReadableStream<Uint8Array>({
          start(controller) {
            let lastRev = -1;

            const push = () => {
              if (closed) return;
              if (current.revision === lastRev) return;
              lastRev = current.revision;
              try {
                controller.enqueue(
                  encoder.encode(`data: ${JSON.stringify(current)}\n\n`),
                );
              } catch {
                cleanup();
              }
            };

            onNotify = push;
            listeners.add(onNotify);
            push();

            keepaliveTimer = setInterval(() => {
              if (closed) return;
              try {
                controller.enqueue(encoder.encode(": keepalive\n\n"));
              } catch {
                cleanup();
              }
            }, keepaliveMs);
            keepaliveTimer.unref?.();
          },
          cancel() {
            cleanup();
          },
        });

        return new Response(stream, {
          status: 200,
          headers: securityHeaders({
            "Content-Type": "text/event-stream; charset=utf-8",
            "X-Accel-Buffering": "no",
          }),
        });
      }

      if (pathname === "/api/local-asset" && req.method === "GET") {
        const auth = isApiAuthorized(req, url, true);
        if (!auth.ok) return jsonResponse(auth.status, { error: auth.error });

        if (!docDir) {
          return jsonResponse(404, { error: "Local assets are unavailable for stdin." });
        }

        const relPath = url.searchParams.get("path") ?? "";
        const resolved = resolveSafeLocalAsset(docDir, relPath);
        if (!resolved.ok) {
          return jsonResponse(resolved.status, { error: resolved.error });
        }

        let bytes: Buffer;
        try {
          bytes = fs.readFileSync(resolved.realPath);
        } catch {
          return jsonResponse(403, { error: "Asset is not readable." });
        }
        return new Response(new Uint8Array(bytes) as BodyInit, {
          status: 200,
          headers: securityHeaders({ "Content-Type": resolved.mime }),
        });
      }

      if (pathname.startsWith("/api/")) {
        return jsonResponse(404, { error: "Not found." });
      }

      if (req.method !== "GET" && req.method !== "HEAD") {
        return new Response("Method Not Allowed", {
          status: 405,
          headers: securityHeaders(),
        });
      }

      if (pathname === "/") {
        const queryToken = url.searchParams.get("token");
        const headerToken = req.headers.get("x-rex-token");
        const cookies = parseCookies(req.headers.get("cookie"));
        const cookieToken = cookies.rex_md_panel ?? null;
        const provided = queryToken ?? headerToken ?? cookieToken;
        if (!provided || !timingSafeEqualStr(provided, token)) {
          return new Response("Unauthorized", {
            status: 401,
            headers: securityHeaders(),
          });
        }
        const asset = resolveAsset("/");
        if (!asset) {
          return new Response("Not Found", {
            status: 404,
            headers: securityHeaders(),
          });
        }
        const headers = securityHeaders({
          "Content-Type": asset.mime,
          "Set-Cookie": `rex_md_panel=${token}; Path=/; HttpOnly; SameSite=Strict`,
        });
        return new Response(
          req.method === "HEAD" ? null : (asset.body as BodyInit),
          { status: 200, headers },
        );
      }

      const asset = resolveAsset(pathname);
      if (!asset) {
        return new Response("Not Found", {
          status: 404,
          headers: securityHeaders(),
        });
      }
      return new Response(
        req.method === "HEAD" ? null : (asset.body as BodyInit),
        {
          status: 200,
          headers: securityHeaders({ "Content-Type": asset.mime }),
        },
      );
    },
    });
  } catch (err) {
    releaseWatchers();
    throw err;
  }

  const port = server.port ?? 0;
  const origin = `http://127.0.0.1:${port}`;
  const url = `${origin}/?token=${token}`;

  return {
    port,
    token,
    url,
    origin,
    stop(closeActiveConnections = true) {
      releaseWatchers();
      server.stop(closeActiveConnections);
    },
  };
}
