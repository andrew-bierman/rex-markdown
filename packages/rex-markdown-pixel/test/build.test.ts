import { afterEach, describe, expect, test } from "bun:test";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { collectWebAssets } from "../scripts/build";

const CACHE_TMP = path.join(os.homedir(), ".cache", "rex-pixel", "tmp");
const tempDirs: string[] = [];

function makeDist(files: Record<string, string | Uint8Array>): string {
  fs.mkdirSync(CACHE_TMP, { recursive: true });
  const root = fs.mkdtempSync(path.join(CACHE_TMP, "rxm-build-"));
  tempDirs.push(root);
  const dist = path.join(root, "dist");
  for (const [name, content] of Object.entries(files)) {
    const file = path.join(dist, name);
    fs.mkdirSync(path.dirname(file), { recursive: true });
    fs.writeFileSync(file, content);
  }
  return dist;
}

afterEach(() => {
  while (tempDirs.length > 0) {
    fs.rmSync(tempDirs.pop()!, { recursive: true, force: true });
  }
});

describe("collectWebAssets", () => {
  test("embeds every file by its URL path, text as utf8 and the rest as base64", () => {
    const png = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0xff, 0x00]);
    const dist = makeDist({
      "index.html": "<!doctype html><p>é</p>",
      "assets/app.js": "console.log(1)",
      "assets/logo.png": png,
    });

    const assets = collectWebAssets(dist);
    expect(Object.keys(assets).sort()).toEqual(["/assets/app.js", "/assets/logo.png", "/index.html"]);
    expect(assets["/index.html"]).toEqual({
      mime: "text/html; charset=utf-8",
      content: "<!doctype html><p>é</p>",
      encoding: "utf8",
    });
    expect(assets["/assets/app.js"]!.encoding).toBe("utf8");
    expect(assets["/assets/logo.png"]).toEqual({
      mime: "image/png",
      content: Buffer.from(png).toString("base64"),
      encoding: "base64",
    });
  });

  test("a missing web build is an error that names the fix", () => {
    const dist = makeDist({});
    expect(fs.existsSync(dist)).toBe(false);
    expect(() => collectWebAssets(dist)).toThrow("Run `bun run build` in packages/rex-markdown-pixel-web first");
    expect(() => collectWebAssets(dist)).toThrow("--allow-empty-assets");
  });

  test("a web build without an index.html file is an error too", () => {
    expect(() => collectWebAssets(makeDist({ "assets/app.js": "console.log(1)" }))).toThrow("index.html is missing");
    expect(() => collectWebAssets(makeDist({ "index.html/app.js": "" }))).toThrow("index.html is missing");
  });

  test("allowEmpty gives an empty map only when there is no web UI", () => {
    expect(collectWebAssets(makeDist({}), true)).toEqual({});
    // A partial build must not count as embedded: the server would then answer / with 404.
    expect(collectWebAssets(makeDist({ "assets/app.js": "console.log(1)" }), true)).toEqual({});
    expect(Object.keys(collectWebAssets(makeDist({ "index.html": "<p>ui</p>" }), true))).toEqual(["/index.html"]);
  });
});
