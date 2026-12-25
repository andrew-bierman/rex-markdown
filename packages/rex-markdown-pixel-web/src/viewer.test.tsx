import { describe, expect, test } from "bun:test";
import { renderToStaticMarkup } from "react-dom/server";
import { MarkdownViewer } from "./components/MarkdownViewer";
import { slugify } from "./lib/rehype";

const render = (content: string) =>
  renderToStaticMarkup(<MarkdownViewer content={content} token="tok" isDark={false} />);

describe("MarkdownViewer", () => {
  test("headings get unique GitHub-style ids", () => {
    const html = render("# Hello, World!\n\n## Über uns\n\n## Setup\n\n## Setup\n");
    for (const id of ["hello-world", "über-uns", "setup", "setup-1"]) expect(html).toContain(`id="${id}"`);
    expect(slugify("snake_case & `code` 1.2")).toBe("snake_case--code-12");
  });

  test("math keeps its KaTeX markup", () => {
    expect(render("$$x^2$$\n")).toContain('class="katex');
  });

  test("relative and data images load", () => {
    const html = render("![a](<my image.png>) ![b](data:image/png;base64,AAAA)\n");
    expect(html).toContain("/api/local-asset?path=my+image.png");
    expect(html).toContain('src="data:image/png;base64,AAAA"');
  });

  test("documents cannot inject script", () => {
    const html = render(
      '<script>alert(1)</script><img src=x onerror="alert(1)"><svg onload="alert(1)"></svg>\n\n'
      + '<iframe srcdoc="<script>1</script>"></iframe>\n\n[x](javascript:alert(1)) '
      + '<a href="data:text/html,x" onclick="alert(1)">y</a>\n',
    );
    expect(html).not.toMatch(/<script|<iframe|onerror|onload|onclick|javascript:|data:text/i);
  });
});
