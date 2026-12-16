import { describe, expect, test } from "bun:test";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import {
  findJsRuntime,
  findPixelPackageDir,
  getPixelBootstrapDir,
  getRatChatPixelDir,
  parseCliArgs,
  resolvePixelBinPath,
} from "../src/cli";
import { buildBridgeUrl, parsePixelAppConfig } from "../src/pixel-config";

const BINARY_PATH = path.resolve(import.meta.dir, "../dist/rex-markdown-pixel");
const CACHE_TMP = path.join(os.homedir(), ".cache", "rex-pixel", "tmp");

describe("rex-markdown-pixel CLI", () => {
  test("parseCliArgs parses open, serve, stdin '-', flags, and setup", () => {
    const openParsed = parseCliArgs(["open", "README.md", "--transparent", "--no-watch"]);
    expect(openParsed.command).toBe("open");
    expect(openParsed.isStdin).toBe(false);
    expect(openParsed.transparent).toBe(true);
    expect(openParsed.watch).toBe(false);
    expect(openParsed.fileArg).toBe(path.resolve("README.md"));

    const stdinParsed = parseCliArgs(["open", "-", "--transparent"]);
    expect(stdinParsed.command).toBe("open");
    expect(stdinParsed.isStdin).toBe(true);
    expect(stdinParsed.fileArg).toBe("-");
    expect(stdinParsed.watch).toBe(false);
    expect(stdinParsed.transparent).toBe(true);

    const serveParsed = parseCliArgs(["serve", "-", "--port", "4123", "--theme", "tokyo-night"]);
    expect(serveParsed.command).toBe("serve");
    expect(serveParsed.isStdin).toBe(true);
    expect(serveParsed.port).toBe(4123);
    expect(serveParsed.watch).toBe(false);
    expect(serveParsed.theme).toBe("tokyo-night");

    const openThemeParsed = parseCliArgs(["open", "README.md", "--theme", "nord"]);
    expect(openThemeParsed.theme).toBe("nord");
    expect(() => parseCliArgs(["open", "README.md", "--theme"])).toThrow("--theme");

    expect(parseCliArgs(["setup"]).command).toBe("setup");
    expect(parseCliArgs(["--help"]).command).toBe("help");
    expect(parseCliArgs(["--version"]).command).toBe("version");
  });

  test("parsePixelAppConfig and buildBridgeUrl encode terminalTheme and themePreset", () => {
    const cfg = parsePixelAppConfig(
      ["--url", "http://127.0.0.1:4123/?token=abc", "--transparent", "--theme", "tokyo-night"],
      {},
    );
    expect(cfg.bridgeUrl).toBe("http://127.0.0.1:4123/?token=abc");
    expect(cfg.transparent).toBe(true);
    expect(cfg.theme).toBe("tokyo-night");

    const envCfg = parsePixelAppConfig([], {
      REX_MD_URL: "http://127.0.0.1:4123/?token=abc",
      REX_MD_THEME: "catppuccin-mocha",
    });
    expect(envCfg.theme).toBe("catppuccin-mocha");

    const urlStr = buildBridgeUrl(
      "http://127.0.0.1:4123/?token=abc",
      {
        bg: [26, 27, 38, 255],
        fg: [192, 202, 245, 255],
        muted: [120, 124, 153, 255],
        disabled: [86, 95, 137, 255],
        accent: [122, 162, 247, 255],
        field: [36, 40, 59, 255],
        fieldBorder: [59, 66, 97, 255],
        hover: [41, 46, 66, 255],
        hoverStrong: [59, 66, 97, 255],
        hairline: [59, 66, 97, 255],
        selection: [51, 70, 124, 255],
        red: [247, 118, 142, 255],
        green: [158, 206, 106, 255],
        yellow: [224, 175, 104, 255],
        magenta: [187, 154, 247, 255],
        cyan: [125, 207, 255, 255],
      },
      "tokyo-night",
    );
    const parsed = new URL(urlStr);
    expect(parsed.searchParams.get("token")).toBe("abc");
    expect(parsed.searchParams.get("themePreset")).toBe("tokyo-night");
    const b64 = parsed.searchParams.get("terminalTheme");
    expect(b64).toBeTruthy();
    const decoded = JSON.parse(Buffer.from(b64!, "base64url").toString("utf8"));
    expect(decoded.bg).toBe("#1a1b26");
    expect(decoded.text).toBe("#c0caf5");
    expect(decoded.isDark).toBe(true);

    const noColorsUrl = new URL(buildBridgeUrl("http://127.0.0.1:4123/?token=abc", undefined, undefined));
    expect(noColorsUrl.searchParams.get("terminalTheme")).toBeNull();
    expect(noColorsUrl.searchParams.get("themePreset")).toBeNull();
  });

  test("findPixelPackageDir respects PIXEL_PACKAGE_DIR and XDG_DATA_HOME order", () => {
    const prevPkgDir = process.env.PIXEL_PACKAGE_DIR;
    const prevXdg = process.env.XDG_DATA_HOME;
    fs.mkdirSync(CACHE_TMP, { recursive: true });
    const tmpXdg = fs.mkdtempSync(path.join(CACHE_TMP, "rxm-xdg-"));
    try {
      process.env.PIXEL_PACKAGE_DIR = "/custom/pixel-pkg";
      expect(findPixelPackageDir([])).toBe("/custom/pixel-pkg");
      delete process.env.PIXEL_PACKAGE_DIR;

      process.env.XDG_DATA_HOME = tmpXdg;
      expect(getPixelBootstrapDir()).toBe(path.join(tmpXdg, "rex-pixel"));
      expect(getRatChatPixelDir()).toBe(path.join(tmpXdg, "rat-chat", "pixel"));

      const sharedPkg = path.join(tmpXdg, "rex-pixel", "node_modules", "@zenbu-labs", "pixel");
      const ratPkg = path.join(tmpXdg, "rat-chat", "pixel", "node_modules", "@zenbu-labs", "pixel");
      fs.mkdirSync(path.join(sharedPkg, "dist"), { recursive: true });
      fs.mkdirSync(path.join(ratPkg, "dist"), { recursive: true });
      fs.writeFileSync(path.join(sharedPkg, "dist", "bootstrap.js"), "");
      fs.writeFileSync(path.join(ratPkg, "dist", "bootstrap.js"), "");

      expect(findPixelPackageDir([])).toBe(sharedPkg);

      fs.rmSync(path.join(tmpXdg, "rex-pixel"), { recursive: true, force: true });
      expect(findPixelPackageDir([])).toBe(ratPkg);
    } finally {
      fs.rmSync(tmpXdg, { recursive: true, force: true });
      if (prevPkgDir !== undefined) process.env.PIXEL_PACKAGE_DIR = prevPkgDir;
      else delete process.env.PIXEL_PACKAGE_DIR;
      if (prevXdg !== undefined) process.env.XDG_DATA_HOME = prevXdg;
      else delete process.env.XDG_DATA_HOME;
    }
  });

  test("resolvePixelBinPath returns dist/bin.js when present and null otherwise", () => {
    fs.mkdirSync(CACHE_TMP, { recursive: true });
    const tmpPkg = fs.mkdtempSync(path.join(CACHE_TMP, "rxm-pixel-bin-"));
    try {
      expect(resolvePixelBinPath(tmpPkg)).toBeNull();

      const distDir = path.join(tmpPkg, "dist");
      fs.mkdirSync(distDir, { recursive: true });
      const binPath = path.join(distDir, "bin.js");
      fs.writeFileSync(binPath, "#!/usr/bin/env node\n");

      expect(resolvePixelBinPath(tmpPkg)).toBe(binPath);
    } finally {
      fs.rmSync(tmpPkg, { recursive: true, force: true });
    }
  });

  test("findJsRuntime resolves executable bun or node from PATH", () => {
    const prevPath = process.env.PATH;
    fs.mkdirSync(CACHE_TMP, { recursive: true });
    const tmpBin = fs.mkdtempSync(path.join(CACHE_TMP, "rxm-runtime-"));
    try {
      const nonExec = path.join(tmpBin, "bun");
      fs.writeFileSync(nonExec, "#!/bin/sh\n");
      fs.chmodSync(nonExec, 0o644);

      const nodeBin = path.join(tmpBin, "node");
      fs.writeFileSync(nodeBin, "#!/bin/sh\n");
      fs.chmodSync(nodeBin, 0o755);

      process.env.PATH = tmpBin;
      expect(findJsRuntime()).toBe(nodeBin);

      fs.chmodSync(nonExec, 0o755);
      expect(findJsRuntime()).toBe(nonExec);
    } finally {
      fs.rmSync(tmpBin, { recursive: true, force: true });
      if (prevPath !== undefined) process.env.PATH = prevPath;
      else delete process.env.PATH;
    }
  });

  test("compiled dist/rex-markdown-pixel --help, --version, and serve work", async () => {
    expect(fs.existsSync(BINARY_PATH)).toBe(true);

    const helpProc = Bun.spawn([BINARY_PATH, "--help"], { stdout: "pipe", stderr: "pipe" });
    const helpOut = await new Response(helpProc.stdout).text();
    expect(await helpProc.exited).toBe(0);
    expect(helpOut).toContain("rex-markdown-pixel open");
    expect(helpOut).toContain("rex-markdown-pixel serve");

    const verProc = Bun.spawn([BINARY_PATH, "--version"], { stdout: "pipe", stderr: "pipe" });
    const verOut = await new Response(verProc.stdout).text();
    expect(await verProc.exited).toBe(0);
    expect(verOut.trim()).toContain("rex-markdown-pixel");

    const proc = Bun.spawn([BINARY_PATH, "serve", "-"], {
      stdin: new Response("# Stdin Compiled\n"),
      stdout: "pipe",
      stderr: "pipe",
    });

    try {
      const reader = proc.stdout.getReader();
      const decoder = new TextDecoder();
      let line = "";
      while (!line.includes("\n")) {
        const { done, value } = await reader.read();
        if (done) break;
        line += decoder.decode(value, { stream: true });
      }
      reader.releaseLock();

      const info = JSON.parse(line.trim()) as { url: string; token: string; port: number };
      expect(info.port).toBeGreaterThan(0);
      expect(info.token.length).toBe(64);

      const docRes = await fetch(`http://127.0.0.1:${info.port}/api/doc`, {
        headers: {
          "X-Rex-Token": info.token,
          "X-Rex-Panel": "1",
        },
      });
      expect(docRes.status).toBe(200);
      const doc = (await docRes.json()) as { content: string; isStdin: boolean };
      expect(doc.content).toBe("# Stdin Compiled\n");
      expect(doc.isStdin).toBe(true);
    } finally {
      proc.kill("SIGTERM");
      await proc.exited;
    }
  });
});
