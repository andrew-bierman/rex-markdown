import { afterAll, beforeAll, describe, expect, test } from "bun:test";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

// The compiled binary, its embedded web UI and a real headless browser: WebKit on macOS, or the Chrome
// that BUN_CHROME_PATH (or PATH) names elsewhere.
const BINARY_PATH = path.resolve(import.meta.dir, "../dist/rex-markdown-pixel");
const CHROME = process.env.BUN_CHROME_PATH
  ?? ["google-chrome", "chromium", "chromium-browser", "chrome"].map((name) => Bun.which(name)).find(Boolean);
const HAS_BROWSER = process.platform === "darwin" || Boolean(CHROME);
if (!HAS_BROWSER) console.warn("SKIP viewer browser tests: set BUN_CHROME_PATH to a Chrome binary");

const DOC = (version: number) => `# Title ${version}

[jump](#target-section) and a note[^1]. [named](#old-anchor)

- item ${version}

| a | b |
| - | - |
| 1 | cell ${version} |

\`\`\`js
const first = ${version};
const second = 2;
\`\`\`

![pic](<my pic.svg>)

${"filler\n\n".repeat(80)}
## Target Section

<a name="old-anchor"></a>named target

value is ${version}

[^1]: The note.
`;

describe.skipIf(!HAS_BROWSER)("viewer in a real browser", () => {
  let dir: string;
  let file: string;
  let server: ReturnType<typeof Bun.spawn>;
  let view: Bun.WebView;

  async function eventually(script: string): Promise<void> {
    const deadline = Date.now() + 8_000;
    while (!(await view.evaluate<boolean>(`Boolean(${script})`))) {
      if (Date.now() > deadline) {
        throw new Error(`never true: ${script}\n${await view.evaluate<string>("document.body.innerText.slice(0, 600)")}`);
      }
      await Bun.sleep(50);
    }
  }

  beforeAll(async () => {
    const base = path.join(os.homedir(), ".cache", "rex-pixel", "tmp");
    fs.mkdirSync(base, { recursive: true });
    dir = fs.mkdtempSync(path.join(base, "rxm-view-"));
    file = path.join(dir, "doc.md");
    fs.writeFileSync(file, DOC(1));
    fs.writeFileSync(
      path.join(dir, "my pic.svg"),
      '<svg xmlns="http://www.w3.org/2000/svg" width="20" height="10"><rect width="20" height="10"/></svg>',
    );
    const proc = Bun.spawn([BINARY_PATH, "serve", file, "--transparent"], { stdin: "ignore", stdout: "pipe", stderr: "inherit" });
    server = proc;
    const { value } = await proc.stdout.getReader().read();
    const { url } = JSON.parse(new TextDecoder().decode(value)) as { url: string };
    view = new Bun.WebView({
      width: 900,
      height: 600,
      backend: process.platform === "darwin" ? "webkit" : { type: "chrome", path: CHROME! },
    });
    await view.navigate(url);
    await eventually(`document.querySelector("h1")?.textContent === "Title 1"`);
  }, 30_000);

  afterAll(async () => {
    view?.close();
    server?.kill("SIGTERM");
    await server?.exited;
    if (dir) fs.rmSync(dir, { recursive: true, force: true });
  });

  test("renders a fence as a block and loads an image with a space in its name", async () => {
    await eventually(`document.querySelector("pre")?.textContent.includes("const second")`);
    await view.evaluate(`document.querySelector("img").scrollIntoView()`);
    await eventually(`document.querySelector("img").naturalWidth > 0`);
  }, 20_000);

  test("transparent mode leaves the page background clear", async () => {
    await eventually(`getComputedStyle(document.querySelector(".md-shell")).backgroundColor === "rgba(0, 0, 0, 0)"`);
  }, 20_000);

  test("table-of-contents and footnote links scroll inside the page", async () => {
    for (const [link, target] of [
      [`a[href="#target-section"]`, `#target-section`],
      [`a[data-footnote-ref]`, `[id$="fn-1"]`],
      [`a[href="#old-anchor"]`, `a[name$="old-anchor"]`],
    ]) {
      await view.evaluate(`window.scrollTo(0, 0)`);
      await view.click(link);
      await eventually(`window.scrollY > 0 && (({ top }) => top >= 0 && top < innerHeight)(document.querySelector('${target}').getBoundingClientRect())`);
    }
  }, 20_000);

  test("an edit of the same length replaces every kind of block", async () => {
    fs.writeFileSync(`${file}.new`, DOC(2));
    fs.renameSync(`${file}.new`, file);
    await eventually(`document.querySelector("h1")?.textContent === "Title 2"`);
    await eventually(`document.querySelector("pre")?.textContent.includes("first = 2")`);
    const text = await view.evaluate<string>("document.body.innerText");
    for (const expected of ["item 2", "cell 2", "value is 2"]) expect(text).toContain(expected);
    expect(text).not.toContain("value is 1");
  }, 20_000);
});
