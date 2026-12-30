#!/usr/bin/env bun
import { type ChildProcess, execFileSync, spawn, spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { buildBridgeUrl } from "./pixel-config";
import { startMarkdownServer } from "./server";

const VERSION = "0.1.0";
const HOST_EXIT_GRACE_MS = 3_000;

const HELP_TEXT = `rex-markdown-pixel v${VERSION}

Usage:
  rex-markdown-pixel open [--] <file|-> [--transparent] [--no-watch] [--theme <name>]
  rex-markdown-pixel serve [--] <file|-> [--port <n>] [--no-watch] [--transparent] [--theme <name>]
  rex-markdown-pixel setup
  rex-markdown-pixel doctor [--json]
  rex-markdown-pixel --help | --version [--require-runtime]

Commands:
  open    Serve <file> (or stdin with "-") and open the PixelGUI Liquid Glass viewer
  serve   Start the loopback HTTP/SSE server and print { url, token, port } JSON
  setup   Install @zenbu-labs/pixel Electron runtime into ~/.local/share/rex-pixel
  doctor  Inspect PixelGUI runtime paths and report whether "open" can launch

Options:
  --transparent      Enable transparent PixelGUI WebView window
  --no-watch         Disable live file watching / SSE reload
  --port <n>         Port for "serve" mode (default: 0 / ephemeral)
  --theme <name>     Theme preset (auto, dark, light, tokyo-night, catppuccin-mocha,
                     gruvbox-dark, nord, rose-pine, solarized-dark, github-light)
  --json             Print JSON output (for "doctor")
  -h, --help         Show this help message
  -v, --version      Show version
  --require-runtime  With --version, also fail unless "open" could start its viewer
`;

export interface ParsedArgs {
  command: "open" | "serve" | "setup" | "doctor" | "help" | "version";
  fileArg?: string;
  isStdin: boolean;
  transparent: boolean;
  watch: boolean;
  port: number;
  theme?: string;
  requireRuntime?: boolean;
  json?: boolean;
}

function parsePortValue(value: string): number {
  const parsed = Number(value);
  if (!/^\d+$/.test(value) || parsed > 65535) {
    throw new Error(`Invalid port: ${value}`);
  }
  return parsed;
}

export function parseCliArgs(argv: string[]): ParsedArgs {
  if (argv.length === 0) {
    return {
      command: "help",
      isStdin: false,
      transparent: false,
      watch: true,
      port: 0,
    };
  }

  const first = argv[0];
  if (first === "--help" || first === "-h") {
    return {
      command: "help",
      isStdin: false,
      transparent: false,
      watch: true,
      port: 0,
    };
  }
  if (first === "--version" || first === "-v" || first === "--require-runtime") {
    let sawVersion = first === "--version" || first === "-v";
    let requireRuntime = first === "--require-runtime";
    for (let i = 1; i < argv.length; i += 1) {
      const arg = argv[i];
      if (arg === "--help" || arg === "-h") {
        return {
          command: "help",
          isStdin: false,
          transparent: false,
          watch: true,
          port: 0,
        };
      }
      if (arg === "--version" || arg === "-v") {
        sawVersion = true;
      } else if (arg === "--require-runtime") {
        requireRuntime = true;
      } else {
        throw new Error(`Unknown option: ${arg}`);
      }
    }
    if (!sawVersion) {
      throw new Error("--require-runtime must be combined with --version.");
    }
    return {
      command: "version",
      isStdin: false,
      transparent: false,
      watch: true,
      port: 0,
      requireRuntime,
    };
  }

  const cmd = first;
  if (cmd === "setup") {
    if (argv.length === 2 && (argv[1] === "--help" || argv[1] === "-h")) {
      return { command: "help", isStdin: false, transparent: false, watch: true, port: 0 };
    }
    if (argv.length > 1) throw new Error(`Unexpected argument: ${argv[1]}`);
    return {
      command: "setup",
      isStdin: false,
      transparent: false,
      watch: true,
      port: 0,
    };
  }
  if (cmd === "doctor") {
    let json = false;
    for (let i = 1; i < argv.length; i += 1) {
      const arg = argv[i];
      if (arg === "--help" || arg === "-h") {
        return { command: "help", isStdin: false, transparent: false, watch: true, port: 0 };
      }
      if (arg === "--json") {
        json = true;
      } else {
        throw new Error(`Unexpected argument: ${arg}`);
      }
    }
    return {
      command: "doctor",
      isStdin: false,
      transparent: false,
      watch: true,
      port: 0,
      json,
    };
  }
  if (cmd !== "open" && cmd !== "serve") {
    throw new Error(`Unknown command "${cmd}". Run "rex-markdown-pixel --help" for usage.`);
  }

  let fileArg: string | undefined;
  let isStdin = false;
  let transparent = false;
  let watch = true;
  let port = 0;
  let theme: string | undefined;
  let endOfOptions = false;

  for (let i = 1; i < argv.length; i += 1) {
    const arg = argv[i];
    if (!endOfOptions && arg === "--") {
      endOfOptions = true;
      continue;
    }
    if (!endOfOptions) {
      if (arg === "--help" || arg === "-h") {
        return { command: "help", isStdin: false, transparent: false, watch: true, port: 0 };
      }
      if (arg === "--version" || arg === "-v") {
        return {
          command: "version",
          isStdin: false,
          transparent: false,
          watch: true,
          port: 0,
          requireRuntime: argv.slice(i + 1).includes("--require-runtime"),
        };
      }
      if (arg === "--transparent") {
        transparent = true;
        continue;
      }
      if (arg === "--no-watch") {
        watch = false;
        continue;
      }
      if (arg === "--port") {
        if (i + 1 >= argv.length) throw new Error("--port requires a port number.");
        port = parsePortValue(argv[++i]);
        continue;
      }
      if (arg.startsWith("--port=")) {
        port = parsePortValue(arg.slice("--port=".length));
        continue;
      }
      if (arg === "--theme") {
        if (i + 1 >= argv.length) throw new Error("--theme requires a theme name.");
        const val = argv[++i];
        if (!val || val.startsWith("-")) {
          throw new Error("--theme requires a theme name.");
        }
        theme = val;
        continue;
      }
      if (arg.startsWith("--theme=")) {
        const val = arg.slice("--theme=".length);
        if (!val || val.startsWith("-")) {
          throw new Error("--theme requires a theme name.");
        }
        theme = val;
        continue;
      }
      if (arg === "-") {
        if (fileArg !== undefined || isStdin) {
          throw new Error(`Unexpected argument: ${arg}`);
        }
        isStdin = true;
        fileArg = "-";
        continue;
      }
      if (arg.startsWith("-")) {
        throw new Error(`Unknown option: ${arg}`);
      }
    }

    if (fileArg === undefined) {
      fileArg = path.resolve(arg);
    } else {
      throw new Error(`Unexpected argument: ${arg}`);
    }
  }

  if (fileArg === undefined) {
    throw new Error(`Missing <file> for "${cmd}".`);
  }
  if (isStdin) {
    watch = false;
  }

  return { command: cmd, fileArg, isStdin, transparent, watch, port, theme };
}

function findDirUpwards(startDir: string, predicate: (dir: string) => boolean): string | null {
  let dir = path.resolve(startDir);
  while (true) {
    if (predicate(dir)) return dir;
    const parent = path.dirname(dir);
    if (parent === dir) return null;
    dir = parent;
  }
}

// A relative or empty HOME (for example HOME=".") would name directories beside the document.
function homeDir(): string {
  const home = os.homedir();
  return path.isAbsolute(home) ? home : "";
}

// The XDG spec says to ignore a relative value. Here it would also name a directory beside the document,
// whose node_modules would then run as the viewer.
function xdgDir(variable: string, ...fallback: string[]): string {
  const value = process.env[variable];
  if (value && path.isAbsolute(value)) return value;
  const home = homeDir();
  if (!home) {
    throw new Error(`${variable} is not set to an absolute path and HOME is not set to an absolute path.`);
  }
  return path.join(home, ...fallback);
}

export function getPixelBootstrapDir(): string {
  const dataHome = xdgDir("XDG_DATA_HOME", ".local", "share");
  return path.join(dataHome, "rex-pixel");
}

export function getRatChatPixelDir(): string {
  const dataHome = xdgDir("XDG_DATA_HOME", ".local", "share");
  return path.join(dataHome, "rat-chat", "pixel");
}

function hasPixelPackage(pkgDir: string): boolean {
  return fs.existsSync(path.join(pkgDir, "dist", "bootstrap.js"));
}

// The working directory is the document's, so it must never be searched: a node_modules beside a
// README would otherwise run as the viewer.
export function findPixelPackageDir(
  searchRoots: string[] = [path.dirname(process.execPath), import.meta.dir],
): string {
  if (process.env.PIXEL_PACKAGE_DIR) {
    return path.resolve(process.env.PIXEL_PACKAGE_DIR);
  }
  for (const start of searchRoots) {
    const found = findDirUpwards(start, (dir) =>
      hasPixelPackage(path.join(dir, "node_modules", "@zenbu-labs", "pixel")),
    );
    if (found) {
      return path.join(found, "node_modules", "@zenbu-labs", "pixel");
    }
  }

  const home = homeDir();
  const extraCandidates = [
    path.join(getPixelBootstrapDir(), "node_modules", "@zenbu-labs", "pixel"),
    path.join(getRatChatPixelDir(), "node_modules", "@zenbu-labs", "pixel"),
    ...(home ? [path.join(home, ".bun", "install", "global", "node_modules", "@zenbu-labs", "pixel")] : []),
    "/opt/homebrew/lib/node_modules/@zenbu-labs/pixel",
    "/usr/local/lib/node_modules/@zenbu-labs/pixel",
  ];
  for (const candidate of extraCandidates) {
    if (hasPixelPackage(candidate)) {
      return candidate;
    }
  }

  throw new Error(
    "Could not locate @zenbu-labs/pixel runtime. Run `rex-markdown-pixel setup` or set PIXEL_PACKAGE_DIR / PIXEL_ELECTRON_APP.",
  );
}

function runSetup(): number {
  const dir = getPixelBootstrapDir();
  fs.mkdirSync(dir, { recursive: true });
  const manifestPath = path.join(dir, "package.json");
  if (!fs.existsSync(manifestPath)) {
    fs.writeFileSync(
      manifestPath,
      JSON.stringify(
        {
          name: "rex-pixel-runtime",
          private: true,
          trustedDependencies: ["@zenbu-labs/pixel"],
        },
        null,
        2,
      ) + "\n",
      "utf8",
    );
  }
  process.stdout.write(`Installing @zenbu-labs/pixel runtime into ${dir}...\n`);
  const res = spawnSync("bun", ["add", "@zenbu-labs/pixel"], {
    cwd: dir,
    stdio: "inherit",
  });
  if (res.error) {
    throw new Error(`setup could not run bun: ${res.error.message}`);
  }
  if (res.status !== 0) {
    return res.status ?? 1;
  }
  const postinstall = path.join(dir, "node_modules", "@zenbu-labs", "pixel", "scripts", "postinstall.mjs");
  const marker = path.join(dir, "node_modules", "@zenbu-labs", "pixel", "electron", "dist", ".zenbu-electron-sha256");
  if (fs.existsSync(postinstall) && !fs.existsSync(marker)) {
    const postRes = spawnSync("node", [postinstall], { cwd: dir, stdio: "inherit" });
    if (postRes.error) {
      throw new Error(`setup could not run node: ${postRes.error.message}`);
    }
    if (postRes.status !== 0) {
      return postRes.status ?? 1;
    }
  }
  process.stdout.write("PixelGUI runtime is ready.\n");
  return 0;
}

function resolveAppExecutable(appPath: string): string {
  if (!appPath.endsWith(".app")) {
    if (!fs.existsSync(appPath)) {
      throw new Error(`PIXEL_ELECTRON_APP does not exist: ${appPath}`);
    }
    return appPath;
  }
  const plist = path.join(appPath, "Contents", "Info.plist");
  let executableName: string;
  try {
    executableName = execFileSync(
      "plutil",
      ["-extract", "CFBundleExecutable", "raw", "-o", "-", plist],
      { encoding: "utf8" },
    ).trim();
  } catch {
    throw new Error(`Invalid .app bundle (missing CFBundleExecutable in ${plist}).`);
  }
  const bin = path.join(appPath, "Contents", "MacOS", executableName);
  if (!fs.existsSync(bin)) {
    throw new Error(`Electron executable not found inside bundle: ${bin}`);
  }
  return bin;
}

export function resolveElectronBinary(pixelPkgDir: string): string {
  const override = process.env.PIXEL_ELECTRON_APP;
  if (override) {
    return resolveAppExecutable(override);
  }
  const distDir = path.join(pixelPkgDir, "electron", "dist");
  const marker = path.join(distDir, ".zenbu-electron-sha256");
  const bin =
    process.platform === "darwin"
      ? path.join(distDir, "Electron.app", "Contents", "MacOS", "pixel")
      : path.join(distDir, "pixel");

  if (!fs.existsSync(marker) || !fs.existsSync(bin)) {
    throw new Error(
      `PixelGUI Electron binary is not installed at ${distDir}.\n` +
        `Run \`node ${path.join(pixelPkgDir, "scripts", "postinstall.mjs")}\` or set PIXEL_ELECTRON_APP=/path/to/Electron.app.`,
    );
  }
  return bin;
}

function resolvePixelAppEntry(): string {
  const candidates = [
    path.join(path.dirname(process.execPath), "pixel-app.js"),
    path.resolve(import.meta.dir, "../dist/pixel-app.js"),
  ];
  for (const candidate of candidates) {
    if (fs.existsSync(candidate)) return candidate;
  }
  throw new Error(
    "Could not find dist/pixel-app.js. Run `bun run build` in packages/rex-markdown-pixel first.",
  );
}

export function findJsRuntime(): string | null {
  const pathEnv = process.env.PATH ?? "";
  // The working directory is the document's, so a relative entry could run a file beside it.
  const pathDirs = pathEnv.split(path.delimiter).filter((dir) => path.isAbsolute(dir));
  const candidates: string[] = [];
  for (const dir of pathDirs) {
    candidates.push(path.join(dir, "bun"), path.join(dir, "node"));
  }
  const home = homeDir();
  candidates.push(
    ...(home
      ? [
          path.join(home, ".bun", "bin", "bun"),
          path.join(home, ".local", "bin", "bun"),
          path.join(home, ".local", "bin", "node"),
        ]
      : []),
    "/opt/homebrew/bin/bun",
    "/opt/homebrew/bin/node",
    "/usr/local/bin/bun",
    "/usr/local/bin/node",
    "/usr/bin/node",
    ...(home
      ? [
          path.join(home, ".local", "share", "mise", "shims", "bun"),
          path.join(home, ".local", "share", "mise", "shims", "node"),
        ]
      : []),
  );
  for (const candidate of candidates) {
    try {
      fs.accessSync(candidate, fs.constants.X_OK);
      if (fs.statSync(candidate).isFile()) {
        return candidate;
      }
    } catch {
      // ignore missing or non-executable candidates
    }
  }
  return null;
}

export function resolvePixelBinPath(pixelPkgDir: string): string | null {
  const binPath = path.join(pixelPkgDir, "dist", "bin.js");
  return fs.existsSync(binPath) ? binPath : null;
}

// Bun loads bunfig.toml preloads and .env from the working directory, which is the document's.
export function jsRuntimeArgs(jsRuntime: string): string[] {
  return path.basename(jsRuntime) === "bun" ? ["--config=/dev/null", "--env-file=/dev/null"] : [];
}

// Throws the reason "open" could not start its viewer.
function requirePixelRuntime(): void {
  const pixelPkgDir = findPixelPackageDir();
  resolvePixelAppEntry();
  resolveElectronBinary(pixelPkgDir);
}

export interface DoctorCheck {
  name: string;
  ok: boolean;
  path?: string;
  detail: string;
  required: boolean;
}

export interface DoctorReport {
  version: string;
  ok: boolean;
  checks: DoctorCheck[];
}

export function collectDoctorReport(searchRoots?: string[]): DoctorReport {
  const checks: DoctorCheck[] = [];

  let pixelPkgDir: string | null = null;
  try {
    pixelPkgDir = findPixelPackageDir(searchRoots);
    checks.push({
      name: "pixelPackage",
      ok: true,
      path: pixelPkgDir,
      detail: "Found @zenbu-labs/pixel package",
      required: true,
    });
  } catch (err) {
    checks.push({
      name: "pixelPackage",
      ok: false,
      detail: err instanceof Error ? err.message : String(err),
      required: true,
    });
  }

  try {
    const entry = resolvePixelAppEntry();
    checks.push({
      name: "pixelAppEntry",
      ok: true,
      path: entry,
      detail: "Found pixel-app.js entry",
      required: true,
    });
  } catch (err) {
    checks.push({
      name: "pixelAppEntry",
      ok: false,
      detail: err instanceof Error ? err.message : String(err),
      required: true,
    });
  }

  if (pixelPkgDir) {
    try {
      const electronBin = resolveElectronBinary(pixelPkgDir);
      checks.push({
        name: "electronBinary",
        ok: true,
        path: electronBin,
        detail: "PixelGUI Electron runtime is installed",
        required: true,
      });
    } catch (err) {
      checks.push({
        name: "electronBinary",
        ok: false,
        detail: err instanceof Error ? err.message : String(err),
        required: true,
      });
    }
  } else {
    checks.push({
      name: "electronBinary",
      ok: false,
      detail: "Skipped because @zenbu-labs/pixel package was not found",
      required: true,
    });
  }

  const jsRuntime = findJsRuntime();
  checks.push({
    name: "jsRuntime",
    ok: jsRuntime !== null,
    ...(jsRuntime ? { path: jsRuntime } : {}),
    detail: jsRuntime
      ? "Found JavaScript runtime for Pixel CLI launcher"
      : "No bun/node executable found; will fall back to direct Electron launch",
    required: false,
  });

  if (pixelPkgDir) {
    const pixelBin = resolvePixelBinPath(pixelPkgDir);
    checks.push({
      name: "pixelBin",
      ok: pixelBin !== null,
      ...(pixelBin ? { path: pixelBin } : {}),
      detail: pixelBin
        ? "Found @zenbu-labs/pixel dist/bin.js launcher"
        : "dist/bin.js absent; will launch Electron bootstrap directly",
      required: false,
    });
  }

  try {
    const bootstrapDir = getPixelBootstrapDir();
    checks.push({
      name: "bootstrapDir",
      ok: true,
      path: bootstrapDir,
      detail: "Resolved Pixel runtime data directory",
      required: false,
    });
  } catch (err) {
    checks.push({
      name: "bootstrapDir",
      ok: false,
      detail: err instanceof Error ? err.message : String(err),
      required: false,
    });
  }

  const ok = checks.every((check) => !check.required || check.ok);
  return { version: VERSION, ok, checks };
}

export function formatDoctorReport(report: DoctorReport): string {
  const lines = [
    `rex-markdown-pixel ${report.version} doctor: ${report.ok ? "ready" : "not ready"}`,
  ];
  for (const check of report.checks) {
    const badge = check.ok ? "OK  " : check.required ? "FAIL" : "WARN";
    const loc = check.path ? ` (${check.path})` : "";
    lines.push(`  [${badge}] ${check.name}: ${check.detail}${loc}`);
  }
  return lines.join("\n") + "\n";
}

let hostProcess: ChildProcess | null = null;

async function runPixelHost(bridgeUrl: string, transparent: boolean, theme?: string): Promise<number> {
  const pixelPkgDir = findPixelPackageDir();
  const entry = resolvePixelAppEntry();

  const env: Record<string, string | undefined> = {
    ...process.env,
    REX_MD_URL: bridgeUrl,
    REX_MD_TRANSPARENT: transparent ? "1" : "0",
    ...(theme ? { REX_MD_THEME: theme } : {}),
  };
  delete env.ELECTRON_RUN_AS_NODE;

  let ttyFd: number | undefined;
  if (!process.stdin.isTTY) {
    try {
      ttyFd = fs.openSync("/dev/tty", "r+");
    } catch {
      // ignore if no controlling tty is available
    }
  }

  try {
    const pixelBin = resolvePixelBinPath(pixelPkgDir);
    const jsRuntime = findJsRuntime();
    const themeArgs = theme ? ["--theme", theme] : [];
    if (pixelBin && jsRuntime) {
      const args = [
        ...jsRuntimeArgs(jsRuntime),
        pixelBin,
        entry,
        "--",
        "--url",
        bridgeUrl,
        ...(transparent ? ["--transparent"] : []),
        ...themeArgs,
      ];
      const child = spawn(jsRuntime, args, {
        stdio: [ttyFd ?? "inherit", "inherit", "inherit"],
        env,
      });
      hostProcess = child;
      return await new Promise<number>((resolve, reject) => {
        child.on("error", (err) => reject(err));
        child.on("close", (code, signal) => {
          resolve(code ?? (signal ? 128 : 0));
        });
      });
    }

    const electronBin = resolveElectronBinary(pixelPkgDir);
    const bootstrap = path.join(pixelPkgDir, "dist", "bootstrap.js");

    if (process.stdin.isTTY && !env.PIXEL_TTY) {
      try {
        const ttyOut = execFileSync("tty", {
          stdio: ["inherit", "pipe", "ignore"],
          encoding: "utf8",
        }).trim();
        if (ttyOut.startsWith("/dev/")) {
          env.PIXEL_TTY = ttyOut;
        }
      } catch {
        // ignore if tty command fails
      }
    }

    const stateHome = xdgDir("XDG_STATE_HOME", ".local", "state");
    const logDir = path.join(stateHome, "pixel", "logs");
    fs.mkdirSync(logDir, { recursive: true });
    const logPath = path.join(logDir, "rex-markdown-pixel.stderr.log");
    const stderrFd = fs.openSync(logPath, "a");

    const args = [
      bootstrap,
      entry,
      "--url",
      bridgeUrl,
      ...(transparent ? ["--transparent"] : []),
      ...themeArgs,
    ];
    let child: ChildProcess;
    try {
      child = spawn(electronBin, args, {
        stdio: [ttyFd ?? "inherit", "inherit", stderrFd],
        env,
      });
    } catch (err) {
      fs.closeSync(stderrFd);
      throw err;
    }
    hostProcess = child;

    return await new Promise<number>((resolve, reject) => {
      let closed = false;
      const closeFd = () => {
        if (!closed) {
          closed = true;
          try {
            fs.closeSync(stderrFd);
          } catch {
            // ignore
          }
        }
      };
      child.on("error", (err) => {
        closeFd();
        reject(err);
      });
      child.on("close", (code, signal) => {
        closeFd();
        resolve(code ?? (signal ? 128 : 0));
      });
    });
  } finally {
    if (ttyFd !== undefined) {
      try {
        fs.closeSync(ttyFd);
      } catch {
        // ignore
      }
    }
  }
}

async function main(): Promise<number> {
  const parsed = parseCliArgs(process.argv.slice(2));
  if (parsed.command === "help") {
    process.stdout.write(HELP_TEXT);
    return 0;
  }
  if (parsed.command === "version") {
    if (parsed.requireRuntime) requirePixelRuntime();
    process.stdout.write(`rex-markdown-pixel ${VERSION}\n`);
    return 0;
  }
  if (parsed.command === "setup") {
    return runSetup();
  }
  if (parsed.command === "doctor") {
    const report = collectDoctorReport();
    if (parsed.json) {
      process.stdout.write(JSON.stringify(report, null, 2) + "\n");
    } else {
      process.stdout.write(formatDoctorReport(report));
    }
    return report.ok ? 0 : 1;
  }

  let stdinContent: string | undefined;
  if (parsed.isStdin) {
    stdinContent = await new Response(Bun.stdin.stream()).text();
  } else {
    let stat: fs.Stats;
    try {
      stat = fs.statSync(parsed.fileArg!);
    } catch {
      throw new Error(`File not found: ${parsed.fileArg}`);
    }
    if (!stat.isFile()) {
      throw new Error(`Not a regular file: ${parsed.fileArg}`);
    }
  }

  const server = await startMarkdownServer({
    filePath: parsed.isStdin ? undefined : parsed.fileArg,
    stdinContent,
    watch: parsed.watch,
    transparent: parsed.transparent,
    port: parsed.port,
  });

  const shutdown = () => {
    server.stop(true);
  };
  // A signal to this process alone must not leave the viewer running without its server.
  let signalExitCode: number | null = null;
  const onSignal = (signal: NodeJS.Signals) => {
    const exitCode = 128 + os.constants.signals[signal];
    const child = hostProcess;
    if (!child || child.exitCode !== null || child.signalCode !== null) {
      shutdown();
      process.exit(exitCode);
    }
    signalExitCode ??= exitCode;
    child.kill(signal);
    setTimeout(() => child.kill("SIGKILL"), HOST_EXIT_GRACE_MS).unref();
  };
  for (const signal of ["SIGINT", "SIGTERM", "SIGHUP"] as const) {
    process.on(signal, onSignal);
  }

  if (parsed.command === "serve") {
    process.stdout.write(
      JSON.stringify({ url: buildBridgeUrl(server.url, null, parsed.theme), token: server.token, port: server.port }) + "\n",
    );
    await new Promise<void>(() => {});
    return 0;
  }

  try {
    const code = await runPixelHost(server.url, parsed.transparent, parsed.theme);
    return signalExitCode ?? code;
  } finally {
    shutdown();
  }
}

if (import.meta.main) {
  main()
    .then((code) => {
      process.exit(code);
    })
    .catch((err) => {
      const msg = err instanceof Error ? err.message : String(err);
      process.stderr.write(`rex-markdown-pixel: ${msg}\n`);
      process.exit(1);
    });
}
