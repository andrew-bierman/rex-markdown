import { afterEach, describe, expect, spyOn, test } from "bun:test";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { resolveSafeLocalAsset, startMarkdownServer, type MarkdownServer } from "../src/server";

const CACHE_TMP = path.join(os.homedir(), ".cache", "rex-pixel", "tmp");

let activeServer: MarkdownServer | null = null;
const tempDirs: string[] = [];

function makeTempDir(prefix: string): string {
  fs.mkdirSync(CACHE_TMP, { recursive: true });
  const dir = fs.mkdtempSync(path.join(CACHE_TMP, prefix));
  tempDirs.push(dir);
  return dir;
}

afterEach(() => {
  if (activeServer) {
    activeServer.stop(true);
    activeServer = null;
  }
  while (tempDirs.length > 0) {
    const dir = tempDirs.pop()!;
    fs.rmSync(dir, { recursive: true, force: true });
  }
});

describe("markdown server", () => {
  test("releases its poll timer and watchers when the listener cannot start", async () => {
    const dir = makeTempDir("rxm-srv-");
    const file = path.join(dir, "README.md");
    fs.writeFileSync(file, "# Busy port\n", "utf8");
    const blocker = Bun.serve({ hostname: "127.0.0.1", port: 0, fetch: () => new Response("busy") });
    const started: unknown[] = [];
    const cleared = new Set<unknown>();
    const realSet = globalThis.setInterval;
    const realClear = globalThis.clearInterval;
    const setSpy = spyOn(globalThis, "setInterval").mockImplementation(((...args: Parameters<typeof setInterval>) => {
      const timer = realSet(...args);
      started.push(timer);
      return timer;
    }) as typeof setInterval);
    const clearSpy = spyOn(globalThis, "clearInterval").mockImplementation(((timer?: Parameters<typeof clearInterval>[0]) => {
      cleared.add(timer);
      return realClear(timer);
    }) as typeof clearInterval);
    try {
      await expect(startMarkdownServer({ filePath: file, port: blocker.port })).rejects.toThrow();
      expect(started.length).toBeGreaterThan(0);
      for (const timer of started) {
        expect(cleared.has(timer)).toBe(true);
        realClear(timer as Parameters<typeof clearInterval>[0]);
      }
    } finally {
      setSpy.mockRestore();
      clearSpy.mockRestore();
      blocker.stop(true);
    }
  });

  test("serves /api/doc with auth and security headers", async () => {
    const dir = makeTempDir("rxm-srv-");
    const file = path.join(dir, "README.md");
    fs.writeFileSync(file, "# Hello Pixel\n", "utf8");

    activeServer = await startMarkdownServer({ filePath: file, transparent: true });

    const unauth = await fetch(`${activeServer.origin}/api/doc`);
    expect(unauth.status).toBe(401);

    const noPanel = await fetch(`${activeServer.origin}/api/doc`, {
      headers: { "X-Rex-Token": activeServer.token },
    });
    expect(noPanel.status).toBe(403);

    const res = await fetch(`${activeServer.origin}/api/doc`, {
      headers: {
        "X-Rex-Token": activeServer.token,
        "X-Rex-Panel": "1",
      },
    });
    expect(res.status).toBe(200);
    expect(res.headers.get("x-frame-options")).toBe("DENY");
    expect(res.headers.get("x-content-type-options")).toBe("nosniff");

    const snap = (await res.json()) as {
      content: string;
      filename: string;
      revision: number;
      watching: boolean;
      transparent: boolean;
      isStdin: boolean;
    };
    expect(snap.content).toBe("# Hello Pixel\n");
    expect(snap.filename).toBe("README.md");
    expect(snap.revision).toBe(1);
    expect(snap.watching).toBe(true);
    expect(snap.transparent).toBe(true);
    expect(snap.isStdin).toBe(false);
  });

  test("serves /api/events SSE and pushes updates on atomic save", async () => {
    const dir = makeTempDir("rxm-sse-");
    const file = path.join(dir, "NOTES.md");
    fs.writeFileSync(file, "# v1\n", "utf8");

    activeServer = await startMarkdownServer({ filePath: file, debounceMs: 20 });

    const ac = new AbortController();
    const res = await fetch(
      `${activeServer.origin}/api/events?token=${activeServer.token}`,
      { signal: ac.signal },
    );
    expect(res.status).toBe(200);

    const reader = res.body!.getReader();
    const decoder = new TextDecoder();
    let buffer = "";

    async function readNextEvent(): Promise<{ content: string; revision: number }> {
      while (true) {
        const sep = buffer.indexOf("\n\n");
        if (sep >= 0) {
          const chunk = buffer.slice(0, sep);
          buffer = buffer.slice(sep + 2);
          if (chunk.startsWith("data: ")) {
            return JSON.parse(chunk.slice(6)) as { content: string; revision: number };
          }
          continue;
        }
        const { done, value } = await reader.read();
        if (done) throw new Error("SSE stream closed early");
        buffer += decoder.decode(value, { stream: true });
      }
    }

    const first = await readNextEvent();
    expect(first.content).toBe("# v1\n");
    expect(first.revision).toBe(1);

    // Atomic save (write temp file + rename over target)
    const tmpSave = path.join(dir, ".NOTES.md.tmp");
    fs.writeFileSync(tmpSave, "# v2 atomic\n", "utf8");
    fs.renameSync(tmpSave, file);

    const second = await readNextEvent();
    expect(second.content).toBe("# v2 atomic\n");
    expect(second.revision).toBeGreaterThan(1);

    ac.abort();
  });

  test("serves safe relative local images and blocks traversal, NUL, and non-images", async () => {
    const dir = makeTempDir("rxm-img-");
    const outsideDir = makeTempDir("rxm-outside-");
    const imgDir = path.join(dir, "assets");
    fs.mkdirSync(imgDir, { recursive: true });

    const file = path.join(dir, "DOC.md");
    fs.writeFileSync(file, "![img](assets/pic.png)\n", "utf8");
    const pngBytes = new Uint8Array([0x89, 0x50, 0x4e, 0x47]);
    fs.writeFileSync(path.join(imgDir, "pic.png"), pngBytes);
    fs.writeFileSync(path.join(dir, "secret.txt"), "nope", "utf8");
    fs.writeFileSync(path.join(outsideDir, "escape.png"), pngBytes);
    fs.symlinkSync(path.join(outsideDir, "escape.png"), path.join(imgDir, "link.png"));

    activeServer = await startMarkdownServer({ filePath: file, watch: false });

    const okRes = await fetch(
      `${activeServer.origin}/api/local-asset?path=${encodeURIComponent("assets/pic.png")}&token=${activeServer.token}`,
    );
    expect(okRes.status).toBe(200);
    expect(okRes.headers.get("content-type")).toBe("image/png");
    expect(new Uint8Array(await okRes.arrayBuffer())).toEqual(pngBytes);

    const travRes = await fetch(
      `${activeServer.origin}/api/local-asset?path=${encodeURIComponent("../escape.png")}&token=${activeServer.token}`,
    );
    expect(travRes.status).toBe(403);

    const absRes = await fetch(
      `${activeServer.origin}/api/local-asset?path=${encodeURIComponent("/etc/passwd")}&token=${activeServer.token}`,
    );
    expect(absRes.status).toBe(403);

    const txtRes = await fetch(
      `${activeServer.origin}/api/local-asset?path=${encodeURIComponent("secret.txt")}&token=${activeServer.token}`,
    );
    expect(txtRes.status).toBe(403);

    const symRes = await fetch(
      `${activeServer.origin}/api/local-asset?path=${encodeURIComponent("assets/link.png")}&token=${activeServer.token}`,
    );
    expect(symRes.status).toBe(403);

    expect(resolveSafeLocalAsset(dir, "bad\0.png").ok).toBe(false);
  });

  test("stdin mode disables watching and local assets", async () => {
    activeServer = await startMarkdownServer({ stdinContent: "# From stdin\n" });

    const docRes = await fetch(`${activeServer.origin}/api/doc`, {
      headers: {
        "X-Rex-Token": activeServer.token,
        "X-Rex-Panel": "1",
      },
    });
    expect(docRes.status).toBe(200);
    const snap = (await docRes.json()) as { content: string; isStdin: boolean; watching: boolean };
    expect(snap.content).toBe("# From stdin\n");
    expect(snap.isStdin).toBe(true);
    expect(snap.watching).toBe(false);

    const assetRes = await fetch(
      `${activeServer.origin}/api/local-asset?path=pic.png&token=${activeServer.token}`,
    );
    expect(assetRes.status).toBe(404);
  });

  async function docContent(): Promise<string> {
    const res = await fetch(`${activeServer!.origin}/api/doc`, {
      headers: { "X-Rex-Token": activeServer!.token, "X-Rex-Panel": "1" },
    });
    return ((await res.json()) as { content: string }).content;
  }

  async function waitForContent(expected: string): Promise<void> {
    const deadline = Date.now() + 4_000;
    let seen = await docContent();
    while (seen !== expected && Date.now() < deadline) {
      await Bun.sleep(50);
      seen = await docContent();
    }
    expect(seen).toBe(expected);
  }

  test("keeps reloading after the document's directory is replaced", async () => {
    const root = makeTempDir("rxm-dir-");
    const file = path.join(root, "docs", "a.md");
    fs.mkdirSync(path.dirname(file));
    fs.writeFileSync(file, "one");
    activeServer = await startMarkdownServer({ filePath: file, debounceMs: 20 });

    fs.mkdirSync(path.join(root, "next"));
    fs.writeFileSync(path.join(root, "next", "a.md"), "two");
    fs.renameSync(path.join(root, "docs"), path.join(root, "old"));
    fs.renameSync(path.join(root, "next"), path.join(root, "docs"));
    await waitForContent("two");

    fs.writeFileSync(file, "three");
    await waitForContent("three");
  }, 15_000);

  test("follows a symlink retargeted into another directory", async () => {
    const root = makeTempDir("rxm-link-");
    for (const dir of ["link", "a", "b"]) fs.mkdirSync(path.join(root, dir));
    fs.writeFileSync(path.join(root, "a", "t.md"), "target a");
    fs.writeFileSync(path.join(root, "b", "t.md"), "target b!");
    const link = path.join(root, "link", "L.md");
    fs.symlinkSync("../a/t.md", link);
    activeServer = await startMarkdownServer({ filePath: link, debounceMs: 20 });

    fs.symlinkSync("../b/t.md", `${link}.new`);
    fs.renameSync(`${link}.new`, link);
    await waitForContent("target b!");

    fs.writeFileSync(path.join(root, "b", "t.md"), "target b, edited");
    await waitForContent("target b, edited");
  }, 15_000);

  test("notices a change made between the first read and the first poll", async () => {
    const root = makeTempDir("rxm-early-");
    for (const dir of ["link", "a", "b"]) fs.mkdirSync(path.join(root, dir));
    fs.writeFileSync(path.join(root, "a", "t.md"), "target a");
    fs.writeFileSync(path.join(root, "b", "t.md"), "target b!");
    const link = path.join(root, "link", "L.md");
    fs.symlinkSync("../a/t.md", link);
    fs.symlinkSync("../b/t.md", `${link}.new`);

    const read = fs.readFileSync;
    const spy = spyOn(fs, "readFileSync").mockImplementationOnce(((...args: Parameters<typeof read>) => {
      const content = read(...args);
      fs.renameSync(`${link}.new`, link);
      return content;
    }) as typeof read);
    try {
      activeServer = await startMarkdownServer({ filePath: link, debounceMs: 20 });
    } finally {
      spy.mockRestore();
    }
    await waitForContent("target b!");
  }, 15_000);

  test("reloads while a document is being written to continuously", async () => {
    const file = path.join(makeTempDir("rxm-steady-"), "log.md");
    fs.writeFileSync(file, "start\n");
    activeServer = await startMarkdownServer({ filePath: file, debounceMs: 200 });
    const writer = setInterval(() => fs.appendFileSync(file, "line\n"), 20);
    try {
      await Bun.sleep(2_000);
      expect(await docContent()).toContain("line");
    } finally {
      clearInterval(writer);
    }
  }, 15_000);

  test("stop() during a save lets the process exit", async () => {
    const dir = makeTempDir("rxm-stop-");
    const script = path.join(dir, "stop.ts");
    fs.writeFileSync(
      script,
      `import fs from "node:fs";
import { startMarkdownServer } from ${JSON.stringify(path.resolve(import.meta.dir, "../src/server.ts"))};
const file = ${JSON.stringify(path.join(dir, "a.md"))};
fs.writeFileSync(file, "1");
const server = await startMarkdownServer({ filePath: file });
fs.rmSync(file);
fs.writeFileSync(file, "2");
setTimeout(() => server.stop(), 5);
`,
    );
    const proc = Bun.spawn([process.execPath, script], { stdout: "ignore", stderr: "pipe" });
    const result = await Promise.race([proc.exited, Bun.sleep(8_000).then(() => "still running")]);
    proc.kill("SIGKILL");
    expect(result).toBe(0);
  }, 15_000);

  test("asset errors keep the security headers and never show server source", async () => {
    const dir = makeTempDir("rxm-asset-err-");
    const file = path.join(dir, "a.md");
    const image = path.join(dir, "locked.png");
    fs.writeFileSync(file, "# a\n");
    fs.writeFileSync(image, "png");
    fs.chmodSync(image, 0o000);
    fs.writeFileSync(path.join(dir, "secret.txt"), "SECRET");
    fs.symlinkSync("secret.txt", path.join(dir, "disguised.png"));
    activeServer = await startMarkdownServer({ filePath: file });

    const disguised = resolveSafeLocalAsset(dir, "disguised.png");
    expect(disguised.ok).toBe(false);

    if (process.getuid?.() !== 0) {
      const res = await fetch(
        `${activeServer.origin}/api/local-asset?token=${activeServer.token}&path=locked.png`,
      );
      expect(res.status).toBe(403);
      expect(res.headers.get("x-frame-options")).toBe("DENY");
      expect(Object.keys(await res.json())).toEqual(["error"]);
    }

    // A malformed Host makes the request URL unparsable, before any handler code can answer.
    const { promise, resolve } = Promise.withResolvers<string>();
    let reply = "";
    await Bun.connect({
      hostname: "127.0.0.1",
      port: activeServer.port,
      socket: {
        open: (socket) => void socket.write("GET / HTTP/1.1\r\nHost: [bad\r\nConnection: close\r\n\r\n"),
        data: (_socket, chunk) => void (reply += chunk.toString()),
        close: () => resolve(reply),
      },
    });
    const raw = await promise;
    expect(raw).toMatch(/^HTTP\/1\.1 [45]\d\d/);
    expect(raw).not.toContain("<html");
    expect(raw).not.toContain("isApiAuthorized");
  });

  test("resolves images for a document in the root directory", () => {
    const image = path.join(makeTempDir("rxm-rootdoc-"), "pic.png");
    fs.writeFileSync(image, "png");
    expect(resolveSafeLocalAsset("/", path.relative("/", fs.realpathSync(image))).ok).toBe(true);
  });

  test("rejects directories as non-regular files at startup", async () => {
    const dir = makeTempDir("rxm-dir-err-");
    await expect(startMarkdownServer({ filePath: dir })).rejects.toThrow("Not a regular file");
  });

  test("marks deleted files as missing after grace period and recovers via SSE when recreated", async () => {
    const dir = makeTempDir("rxm-missing-");
    const file = path.join(dir, "PLAN.md");
    fs.writeFileSync(file, "# Initial plan\n", "utf8");

    activeServer = await startMarkdownServer({
      filePath: file,
      debounceMs: 15,
      pollIntervalMs: 30,
      missingGraceMs: 60,
    });

    const ac = new AbortController();
    const res = await fetch(
      `${activeServer.origin}/api/events?token=${activeServer.token}`,
      { signal: ac.signal },
    );
    expect(res.status).toBe(200);

    const reader = res.body!.getReader();
    const decoder = new TextDecoder();
    let buffer = "";

    async function readNextEvent(): Promise<{
      content: string;
      revision: number;
      missing: boolean;
      missingSince?: number;
    }> {
      while (true) {
        const sep = buffer.indexOf("\n\n");
        if (sep >= 0) {
          const chunk = buffer.slice(0, sep);
          buffer = buffer.slice(sep + 2);
          if (chunk.startsWith("data: ")) {
            return JSON.parse(chunk.slice(6)) as {
              content: string;
              revision: number;
              missing: boolean;
              missingSince?: number;
            };
          }
          continue;
        }
        const { done, value } = await reader.read();
        if (done) throw new Error("SSE stream closed early");
        buffer += decoder.decode(value, { stream: true });
      }
    }

    const first = await readNextEvent();
    expect(first.content).toBe("# Initial plan\n");
    expect(first.missing).toBe(false);

    // Delete the file and confirm missing transition preserves last readable content.
    fs.unlinkSync(file);
    const vanished = await readNextEvent();
    expect(vanished.missing).toBe(true);
    expect(typeof vanished.missingSince).toBe("number");
    expect(vanished.content).toBe("# Initial plan\n");
    expect(vanished.revision).toBeGreaterThan(first.revision);

    // Recreate with identical content: server must still clear missing and push recovery.
    fs.writeFileSync(file, "# Initial plan\n", "utf8");
    const restored = await readNextEvent();
    expect(restored.missing).toBe(false);
    expect(restored.missingSince).toBeUndefined();
    expect(restored.content).toBe("# Initial plan\n");
    expect(restored.revision).toBeGreaterThan(vanished.revision);

    ac.abort();
  }, 15_000);

  test("atomic save does not flicker missing state", async () => {
    const dir = makeTempDir("rxm-atomic-nomiss-");
    const file = path.join(dir, "DOC.md");
    fs.writeFileSync(file, "# v1\n", "utf8");

    activeServer = await startMarkdownServer({
      filePath: file,
      debounceMs: 15,
      pollIntervalMs: 30,
      missingGraceMs: 250,
    });

    const ac = new AbortController();
    const res = await fetch(
      `${activeServer.origin}/api/events?token=${activeServer.token}`,
      { signal: ac.signal },
    );
    const reader = res.body!.getReader();
    const decoder = new TextDecoder();
    let buffer = "";

    async function readNext(): Promise<{ content: string; missing: boolean }> {
      while (true) {
        const sep = buffer.indexOf("\n\n");
        if (sep >= 0) {
          const chunk = buffer.slice(0, sep);
          buffer = buffer.slice(sep + 2);
          if (chunk.startsWith("data: ")) {
            return JSON.parse(chunk.slice(6)) as { content: string; missing: boolean };
          }
          continue;
        }
        const { done, value } = await reader.read();
        if (done) throw new Error("SSE stream closed early");
        buffer += decoder.decode(value, { stream: true });
      }
    }

    const initial = await readNext();
    expect(initial.missing).toBe(false);

    const tmp = path.join(dir, ".DOC.md.tmp");
    fs.writeFileSync(tmp, "# v2\n", "utf8");
    fs.renameSync(tmp, file);

    const updated = await readNext();
    expect(updated.content).toBe("# v2\n");
    expect(updated.missing).toBe(false);

    ac.abort();
  }, 15_000);

  test("stop() clears active SSE keepalive intervals", async () => {
    const dir = makeTempDir("rxm-sse-stop-");
    const file = path.join(dir, "DOC.md");
    fs.writeFileSync(file, "# hi\n", "utf8");

    const started: unknown[] = [];
    const cleared = new Set<unknown>();
    const realSet = globalThis.setInterval;
    const realClear = globalThis.clearInterval;
    const setSpy = spyOn(globalThis, "setInterval").mockImplementation(((...args: Parameters<typeof setInterval>) => {
      const timer = realSet(...args);
      started.push(timer);
      return timer;
    }) as typeof setInterval);
    const clearSpy = spyOn(globalThis, "clearInterval").mockImplementation(((timer?: Parameters<typeof clearInterval>[0]) => {
      cleared.add(timer);
      return realClear(timer);
    }) as typeof clearInterval);

    try {
      activeServer = await startMarkdownServer({ filePath: file, watch: false, keepaliveMs: 10_000 });
      const res = await fetch(`${activeServer.origin}/api/events?token=${activeServer.token}`);
      expect(res.status).toBe(200);
      // Read the initial SSE frame so the ReadableStream start() has registered its keepalive timer.
      const reader = res.body!.getReader();
      await reader.read();

      expect(started.length).toBeGreaterThan(0);
      activeServer.stop(true);
      activeServer = null;

      for (const timer of started) {
        expect(cleared.has(timer)).toBe(true);
        realClear(timer as Parameters<typeof clearInterval>[0]);
      }
    } finally {
      setSpy.mockRestore();
      clearSpy.mockRestore();
    }
  });
});
