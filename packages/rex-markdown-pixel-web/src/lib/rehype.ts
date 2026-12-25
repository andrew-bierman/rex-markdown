import rehypeSanitize, { defaultSchema } from "rehype-sanitize";
import { defaultRehypePlugins, type StreamdownProps } from "streamdown";

interface HastNode {
  type: string;
  tagName?: string;
  value?: string;
  properties?: Record<string, unknown>;
  children?: HastNode[];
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
] as NonNullable<StreamdownProps["rehypePlugins"]>;
