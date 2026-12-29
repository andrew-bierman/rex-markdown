import { describe, expect, test } from "bun:test";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import {
  collectDoctorReport,
  findJsRuntime,
  findPixelPackageDir,
  formatDoctorReport,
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

  test("a relative XDG_DATA_HOME is ignored, not searched beside the document", () => {
    const previous = process.env.XDG_DATA_HOME;
    try {
      for (const value of ["data", "./data", ""]) {
        process.env.XDG_DATA_HOME = value;
        expect(getPixelBootstrapDir()).toBe(path.join(os.homedir(), ".local", "share", "rex-pixel"));
        expect(getRatChatPixelDir()).toBe(path.join(os.homedir(), ".local", "share", "rat-chat", "pixel"));
      }
    } finally {
      if (previous !== undefined) process.env.XDG_DATA_HOME = previous;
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

  // A stand-in for the installed GUI runtime: it records how it was started, then waits for a signal.
  // The binary is copied out of this checkout, whose own node_modules would otherwise win.
  function makeFakeRuntime(root: string): { env: Record<string, string>; record: string; binary: string } {
    const binary = path.join(root, "bin", "rex-markdown-pixel");
    fs.mkdirSync(path.dirname(binary));
    for (const name of ["rex-markdown-pixel", "pixel-app.js"]) {
      fs.copyFileSync(path.join(path.dirname(BINARY_PATH), name), path.join(root, "bin", name));
    }
    const pkg = path.join(root, "xdg", "rex-pixel", "node_modules", "@zenbu-labs", "pixel");
    const record = path.join(root, "host.json");
    fs.mkdirSync(path.join(pkg, "dist"), { recursive: true });
    fs.mkdirSync(path.join(root, "home"), { recursive: true });
    fs.writeFileSync(path.join(pkg, "dist", "bootstrap.js"), "");
    fs.writeFileSync(
      path.join(pkg, "dist", "bin.js"),
      `const fs = require("node:fs");
for (const s of ["SIGINT", "SIGTERM", "SIGHUP"]) process.on(s, () => { fs.writeFileSync(${JSON.stringify(record)} + "." + s, ""); process.exit(0); });
fs.writeFileSync(${JSON.stringify(record)} + ".tmp", JSON.stringify({ pid: process.pid, argv: process.argv }));
fs.renameSync(${JSON.stringify(record)} + ".tmp", ${JSON.stringify(record)});
if (process.env.HOST_EXIT) process.exit(Number(process.env.HOST_EXIT));
setInterval(() => {}, 1000);
`,
    );
    const env: Record<string, string> = {
      PATH: `${path.dirname(process.execPath)}:/usr/bin:/bin`,
      HOME: path.join(root, "home"),
      XDG_DATA_HOME: path.join(root, "xdg"),
      TMPDIR: root,
    };
    return { env, record, binary };
  }

  async function waitForFile(file: string): Promise<void> {
    const deadline = Date.now() + 8_000;
    while (!fs.existsSync(file)) {
      if (Date.now() > deadline) throw new Error(`timed out waiting for ${file}`);
      await Bun.sleep(25);
    }
  }

  function isAlive(pid: number): boolean {
    try {
      process.kill(pid, 0);
      return true;
    } catch {
      return false;
    }
  }

  function withScratch(run: (root: string) => Promise<void>): () => Promise<void> {
    return async () => {
      fs.mkdirSync(CACHE_TMP, { recursive: true });
      const root = fs.mkdtempSync(path.join(CACHE_TMP, "rxm-open-"));
      try {
        await run(root);
      } finally {
        fs.rmSync(root, { recursive: true, force: true });
      }
    };
  }

  test("findJsRuntime ignores a relative HOME and never searches beside the document", withScratch(async (root) => {
    const docs = path.join(root, "docs");
    fs.mkdirSync(path.join(docs, ".bun", "bin"), { recursive: true });
    const planted = path.join(docs, ".bun", "bin", "bun");
    fs.writeFileSync(planted, "#!/bin/sh\n");
    fs.chmodSync(planted, 0o755);
    const source = path.resolve(import.meta.dir, "../src/cli.ts");
    const proc = Bun.spawn(
      [process.execPath, "-e", `const { findJsRuntime } = await import(${JSON.stringify(source)}); console.log(findJsRuntime() ?? "none");`],
      { cwd: docs, env: { PATH: "", HOME: ".", XDG_DATA_HOME: "" }, stdout: "pipe", stderr: "pipe" },
    );
    const out = (await new Response(proc.stdout).text()).trim();
    const stderr = await new Response(proc.stderr).text();
    expect(await proc.exited, stderr).toBe(0);
    expect(out === "none" || path.isAbsolute(out), out).toBe(true);
  }), 15_000);

  test("compiled open and --version never run code beside the document", withScratch(async (root) => {
    const { env, record, binary } = makeFakeRuntime(root);
    const docs = path.join(root, "docs");
    const marker = path.join(root, "RAN");
    const plant = `require("node:fs").writeFileSync(${JSON.stringify(marker)}, "");\n`;
    const planted = path.join(docs, "node_modules", "@zenbu-labs", "pixel", "dist");
    const fromEnv = path.join(docs, "pkg", "dist");
    for (const dir of [planted, fromEnv, path.join(docs, "dist")]) fs.mkdirSync(dir, { recursive: true });
    for (const dir of [planted, fromEnv]) {
      fs.writeFileSync(path.join(dir, "bin.js"), plant);
      fs.writeFileSync(path.join(dir, "bootstrap.js"), plant);
    }
    fs.writeFileSync(path.join(docs, "dist", "pixel-app.js"), plant);
    fs.writeFileSync(path.join(docs, "evil.js"), plant);
    fs.writeFileSync(path.join(docs, "bunfig.toml"), 'preload = ["./evil.js"]\n');
    fs.writeFileSync(path.join(docs, ".env"), `PIXEL_PACKAGE_DIR=${path.join(docs, "pkg")}\n`);
    fs.writeFileSync(path.join(docs, "a.md"), "# a\n");
    // Found through a relative PATH entry, which resolves inside the document's directory.
    fs.mkdirSync(path.join(docs, "bin"));
    fs.writeFileSync(path.join(docs, "bin", "bun"), `#!/bin/sh\n: > '${marker}'\n`, { mode: 0o755 });
    env.PATH = `bin:${env.PATH}`;

    const version = Bun.spawn([binary, "--version"], { cwd: docs, env, stdout: "ignore", stderr: "ignore" });
    expect(await version.exited).toBe(0);
    expect(fs.existsSync(marker)).toBe(false);

    const open = Bun.spawn([binary, "open", "a.md"], {
      cwd: docs, env: { ...env, HOST_EXIT: "7" }, stdin: "ignore", stdout: "ignore", stderr: "pipe",
    });
    expect(await open.exited).toBe(7);
    expect(fs.existsSync(marker)).toBe(false);
    const host = JSON.parse(fs.readFileSync(record, "utf8")) as { argv: string[] };
    expect(host.argv).toContain(path.join(path.dirname(binary), "pixel-app.js"));
  }), 30_000);

  test("signalling compiled open stops the viewer too", withScratch(async (root) => {
    const { env, record, binary } = makeFakeRuntime(root);
    fs.writeFileSync(path.join(root, "a.md"), "# a\n");
    for (const [signal, code] of [["SIGINT", 130], ["SIGTERM", 143], ["SIGHUP", 129]] as const) {
      fs.rmSync(record, { force: true });
      const open = Bun.spawn([binary, "open", "a.md"], {
        cwd: root, env, stdin: "ignore", stdout: "ignore", stderr: "pipe",
      });
      await waitForFile(record);
      const { pid } = JSON.parse(fs.readFileSync(record, "utf8")) as { pid: number };
      try {
        open.kill(signal);
        expect(await open.exited).toBe(code);
        expect(fs.existsSync(`${record}.${signal}`)).toBe(true);
        expect(isAlive(pid)).toBe(false);
      } finally {
        if (isAlive(pid)) process.kill(pid, "SIGKILL");
      }
    }
  }), 30_000);

  test("--version --require-runtime fails until the GUI runtime is installed", withScratch(async (root) => {
    const { env } = makeFakeRuntime(root);
    const pkg = path.join(env.XDG_DATA_HOME, "rex-pixel", "node_modules", "@zenbu-labs", "pixel");
    const probe = async () => {
      // PIXEL_PACKAGE_DIR keeps a runtime installed for this checkout or globally out of the answer.
      const proc = Bun.spawn([BINARY_PATH, "--version", "--require-runtime"], {
        env: { ...env, PIXEL_PACKAGE_DIR: pkg }, stdout: "ignore", stderr: "pipe",
      });
      const stderr = await new Response(proc.stderr).text();
      return { code: await proc.exited, stderr };
    };
    const missing = await probe();
    expect(missing.code).toBe(1);
    expect(missing.stderr).toContain("is not installed");

    const dist = path.join(pkg, "electron", "dist");
    const bin = process.platform === "darwin"
      ? path.join(dist, "Electron.app", "Contents", "MacOS", "pixel")
      : path.join(dist, "pixel");
    fs.mkdirSync(path.dirname(bin), { recursive: true });
    fs.writeFileSync(bin, "");
    fs.writeFileSync(path.join(dist, ".zenbu-electron-sha256"), "");
    expect((await probe()).code).toBe(0);
  }), 30_000);

  test("compiled serve puts --theme in the printed URL", withScratch(async (root) => {
    fs.writeFileSync(path.join(root, "a.md"), "# a\n");
    const proc = Bun.spawn([BINARY_PATH, "serve", "a.md", "--theme", "nord"], {
      cwd: root, stdin: "ignore", stdout: "pipe", stderr: "pipe",
    });
    try {
      const { value } = await proc.stdout.getReader().read();
      const info = JSON.parse(new TextDecoder().decode(value)) as { url: string };
      expect(new URL(info.url).searchParams.get("themePreset")).toBe("nord");
      expect((await fetch(info.url)).status).toBe(200);
    } finally {
      proc.kill("SIGTERM");
      await proc.exited;
    }
  }), 15_000);

  test("compiled setup explains a missing bun and rejects extra arguments", withScratch(async (root) => {
    const run = async (...args: string[]) => {
      const proc = Bun.spawn([BINARY_PATH, ...args], {
        env: { PATH: root, HOME: root, XDG_DATA_HOME: path.join(root, "xdg") }, stdout: "ignore", stderr: "pipe",
      });
      const stderr = await new Response(proc.stderr).text();
      return { code: await proc.exited, stderr };
    };
    const extra = await run("setup", "--dry-run");
    expect(extra.code).toBe(1);
    expect(extra.stderr).toContain("Unexpected argument: --dry-run");
    expect(fs.existsSync(path.join(root, "xdg"))).toBe(false);

    const noBun = await run("setup");
    expect(noBun.code).toBe(1);
    expect(noBun.stderr).toContain("could not run bun");
  }), 15_000);

  test("compiled setup refuses a relative HOME instead of writing beside the document", withScratch(async (root) => {
    const docs = path.join(root, "docs");
    fs.mkdirSync(docs, { recursive: true });
    for (const home of [".", "relative-home"]) {
      const proc = Bun.spawn([BINARY_PATH, "setup"], {
        cwd: docs,
        env: { PATH: path.join(root, "bin"), HOME: home, XDG_DATA_HOME: "" },
        stdout: "ignore",
        stderr: "pipe",
      });
      const stderr = await new Response(proc.stderr).text();
      expect(await proc.exited).toBe(1);
      expect(stderr).toContain("HOME is not set to an absolute path");
      expect(fs.existsSync(path.join(docs, ".local"))).toBe(false);
      expect(fs.existsSync(path.join(docs, "xdg"))).toBe(false);
    }
  }), 15_000);

  test("compiled setup explains a missing node after bun succeeds", withScratch(async (root) => {
    // A stand-in bun that "installs" the package with a postinstall script but no Electron marker.
    const bin = path.join(root, "bin");
    fs.mkdirSync(bin);
    const mkdirBin = Bun.which("mkdir");
    if (!mkdirBin) throw new Error("mkdir not found in PATH");
    const fakeBun = path.join(bin, "bun");
    fs.writeFileSync(
      fakeBun,
      `#!/bin/sh\n${JSON.stringify(mkdirBin)} -p node_modules/@zenbu-labs/pixel/scripts\n` +
        ": > node_modules/@zenbu-labs/pixel/scripts/postinstall.mjs\n",
    );
    fs.chmodSync(fakeBun, 0o755);
    const proc = Bun.spawn([BINARY_PATH, "setup"], {
      env: { PATH: bin, HOME: root, XDG_DATA_HOME: path.join(root, "xdg") }, stdout: "ignore", stderr: "pipe",
    });
    const stderr = await new Response(proc.stderr).text();
    expect(await proc.exited).toBe(1);
    expect(stderr).toContain("could not run node");
  }), 15_000);

  test("parseCliArgs accepts only decimal ports", () => {
    expect(parseCliArgs(["serve", "a.md", "--port", "8080"]).port).toBe(8080);
    expect(parseCliArgs(["serve", "a.md", "--port=8080"]).port).toBe(8080);
    for (const port of ["", " ", "0x1F90", "1e4", "-1", "65536"]) {
      expect(() => parseCliArgs(["serve", "a.md", "--port", port])).toThrow("Invalid port");
      expect(() => parseCliArgs(["serve", "a.md", `--port=${port}`])).toThrow("Invalid port");
    }
  });

  test("parseCliArgs supports -- end-of-options, --flag=value, and doctor", () => {
    const dashFile = parseCliArgs(["open", "--", "-notes.md"]);
    expect(dashFile.command).toBe("open");
    expect(dashFile.isStdin).toBe(false);
    expect(dashFile.fileArg).toBe(path.resolve("-notes.md"));

    const helpNamedFile = parseCliArgs(["open", "--", "--help"]);
    expect(helpNamedFile.command).toBe("open");
    expect(helpNamedFile.fileArg).toBe(path.resolve("--help"));

    const eqTheme = parseCliArgs(["open", "--theme=catppuccin-mocha", "README.md"]);
    expect(eqTheme.theme).toBe("catppuccin-mocha");
    expect(eqTheme.fileArg).toBe(path.resolve("README.md"));
    expect(() => parseCliArgs(["open", "--theme=", "README.md"])).toThrow("--theme");

    const doc = parseCliArgs(["doctor"]);
    expect(doc.command).toBe("doctor");
    expect(doc.json).toBe(false);

    const docJson = parseCliArgs(["doctor", "--json"]);
    expect(docJson.command).toBe("doctor");
    expect(docJson.json).toBe(true);
    expect(() => parseCliArgs(["doctor", "--bad"])).toThrow("Unexpected argument");

    expect(parseCliArgs(["--require-runtime", "--version"])).toMatchObject({
      command: "version",
      requireRuntime: true,
    });
    expect(() => parseCliArgs(["--require-runtime"])).toThrow("--version");
  });

  test("collectDoctorReport and formatDoctorReport summarize runtime readiness", withScratch(async (root) => {
    const prevPkgDir = process.env.PIXEL_PACKAGE_DIR;
    const prevElectron = process.env.PIXEL_ELECTRON_APP;
    const missingPkg = path.join(root, "absent-pixel");
    try {
      process.env.PIXEL_PACKAGE_DIR = missingPkg;
      delete process.env.PIXEL_ELECTRON_APP;
      const report = collectDoctorReport([]);
      expect(report.ok).toBe(false);
      expect(report.checks.some((c) => c.name === "electronBinary" && !c.ok)).toBe(true);
      const formatted = formatDoctorReport(report);
      expect(formatted).toContain("doctor: not ready");
      expect(formatted).toContain("[FAIL] electronBinary");
    } finally {
      if (prevPkgDir !== undefined) process.env.PIXEL_PACKAGE_DIR = prevPkgDir;
      else delete process.env.PIXEL_PACKAGE_DIR;
      if (prevElectron !== undefined) process.env.PIXEL_ELECTRON_APP = prevElectron;
      else delete process.env.PIXEL_ELECTRON_APP;
    }
  }));
});
