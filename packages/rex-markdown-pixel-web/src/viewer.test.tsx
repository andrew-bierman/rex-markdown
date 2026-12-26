import { describe, expect, test } from "bun:test";
import { renderToStaticMarkup } from "react-dom/server";
import { MarkdownViewer } from "./components/MarkdownViewer";
import { rehypeCodeKind, slugify } from "./lib/rehype";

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

  test("inline code stays inline when a paragraph wraps inside it", () => {
    const html = render("run `make\ninstall` now\n");
    expect(html).toContain('data-streamdown="inline-code"');
    expect(html).toMatch(/make\sinstall<\/code> now<\/p>/);
  });

  test("code blocks stay blocks when their source is one line", () => {
    for (const source of ["    a   b\n", "<pre><code>a   b</code></pre>\n"]) {
      const html = render(`before\n\n${source}\nafter\n`);
      expect(html).not.toContain("inline-code");
      expect(html).toContain("animate-spin"); // the lazy block's placeholder in a static render
    }
  });

  test("raw preformatted text keeps its element, and code with markup keeps its text", () => {
    expect(render("<pre>a   b\n  c</pre>\n")).toMatch(/<pre[^>]*>a {3}b\n {2}c<\/pre>/);
    expect(render("<pre>run <code>x</code></pre>\n")).toMatch(/<pre[^>]*>run <code[^>]*inline-code[^>]*>x<\/code><\/pre>/);
    const tree = { type: "root", children: [{ type: "element", tagName: "pre", children: [
      { type: "element", tagName: "code", children: [
        { type: "text", value: "a " }, { type: "element", tagName: "b", children: [{ type: "text", value: "c" }] },
      ] },
    ] }] };
    rehypeCodeKind()(tree);
    expect(tree.children[0]!.children[0]!.children).toEqual([{ type: "text", value: "a c" }]);
  });

  test("a <picture> source loads its local images", () => {
    const html = render(
      '<picture>\n<source media="(prefers-color-scheme: dark)" srcset="./dark.png 1x, img/dark@2x.png 2x">\n'
      + '<img src="logo.png">\n</picture>\n',
    ).replaceAll("&amp;", "&");
    expect(html).toContain(
      'srcSet="/api/local-asset?path=dark.png&token=tok 1x, /api/local-asset?path=img%2Fdark%402x.png&token=tok 2x"',
    );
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
