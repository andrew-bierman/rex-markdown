import { afterEach, describe, expect, test } from "bun:test";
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
});
