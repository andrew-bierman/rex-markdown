import rehypeSanitize, { defaultSchema } from "rehype-sanitize";
import { defaultRehypePlugins, type StreamdownProps } from "streamdown";

export interface HastNode {
  type: string;
  tagName?: string;
  value?: string;
  properties?: Record<string, unknown>;
  children?: HastNode[];
  position?: { start: { line: number }; end: { line: number } };
}

const schema = {
  ...defaultSchema,
  attributes: {
    ...defaultSchema.attributes,
    code: [["className", /^language-./, "math-inline", "math-display"] as [string, ...(string | RegExp)[]]],
  },
  protocols: { ...defaultSchema.protocols, src: ["http", "https", "data"] },
};

function textOf(node: HastNode): string {
  if (node.type === "text") return node.value ?? "";
  return (node.children ?? []).map(textOf).join("");
}

/** GitHub's heading slug: lower case, punctuation dropped, spaces to dashes. */
export function slugify(text: string): string {
  return text
    .trim()
    .toLowerCase()
    .replace(/[^\p{L}\p{M}\p{N}\p{Pc}\- ]/gu, "")
    .replace(/ /g, "-");
}

/** Give headings the ids that tables of contents link to; a repeated heading gets -1, -2, ... */
export function rehypeHeadingIds() {
  return (tree: HastNode): void => {
    const used = new Set<string>();
    const visit = (node: HastNode): void => {
      if (node.tagName && /^h[1-6]$/.test(node.tagName) && !node.properties?.id) {
        const base = slugify(textOf(node));
        let id = base;
        for (let n = 1; used.has(id); n += 1) id = `${base}-${n}`;
        used.add(id);
        if (id) node.properties = { ...node.properties, id };
      }
      node.children?.forEach(visit);
    };
    visit(tree);
  };
}

/** A <pre> holding just a <code> is a code block; any other <pre> is preformatted text. */
export function isCodeBlock(pre: HastNode | undefined): boolean {
  const children = pre?.children?.filter((child) => child.type !== "text" || child.value?.trim());
  return children?.length === 1 && children[0]!.tagName === "code";
}

/**
 * Streamdown takes <code> for a block when its source spans several lines, so inline code that wraps
 * became a block and a one-line block became inline. Set the positions by what the code really is.
 * A block shows only plain text, so markup inside a raw <pre><code> is reduced to its text.
 */
export function rehypeCodeKind() {
  return (tree: HastNode): void => {
    const visit = (node: HastNode, inBlock: boolean): void => {
      if (node.tagName === "code") {
        const line = node.position?.start.line ?? 1;
        node.position = { start: { line }, end: { line: inBlock ? line + 1 : line } };
        if (inBlock) node.children = [{ type: "text", value: textOf(node) }];
      }
      const block = node.tagName === "pre" && isCodeBlock(node);
      node.children?.forEach((child) => visit(child, block));
    };
    visit(tree, false);
  };
}

/**
 * Streamdown's own list ends in rehype-harden, which drops node positions. Streamdown needs those to
 * tell a fenced block from inline code. It also sanitizes after KaTeX, which strips the math markup.
 * Here the document is sanitized first, and only trusted plugins run after that.
 */
export const rehypePlugins = [
  defaultRehypePlugins.raw,
  [rehypeSanitize, schema],
  rehypeHeadingIds,
  defaultRehypePlugins.katex,
  rehypeCodeKind,
] as NonNullable<StreamdownProps["rehypePlugins"]>;
