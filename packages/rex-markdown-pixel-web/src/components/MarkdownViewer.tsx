import React, { useMemo } from "react";
import { Streamdown } from "streamdown";
import { resolveLocalAssetUrl, resolveLocalSrcSet } from "../lib/doc-helpers";
import { isCodeBlock, rehypePlugins, type HastNode } from "../lib/rehype";

// Sanitizing prefixes ids and names written in the document (and footnote ids) with "user-content-".
function scrollToFragment(href: string): void {
  let id = href.slice(1);
  try {
    id = decodeURIComponent(id);
  } catch {
    // Not percent-encoded; use it as written.
  }
  const target = [id, `user-content-${id}`]
    .map((name) => document.getElementById(name) ?? document.getElementsByName(name)[0])
    .find(Boolean);
  target?.scrollIntoView();
}

export interface MarkdownViewerProps {
  content: string;
  token: string;
  isDark: boolean;
}

export const MarkdownViewer: React.FC<MarkdownViewerProps> = React.memo(
  ({ content, token, isDark }) => {
    const components = useMemo(
      () => ({
        // Streamdown opens every link in a new window, which the viewer denies.
        a: ({
          node: _node,
          href,
          ...rest
        }: React.AnchorHTMLAttributes<HTMLAnchorElement> & { node?: unknown }) =>
          href?.startsWith("#") ? (
            <a
              {...rest}
              href={href}
              onClick={(event) => {
                event.preventDefault();
                scrollToFragment(href);
              }}
            />
          ) : (
            <a {...rest} href={href} target="_blank" rel="noreferrer" />
          ),
        // Streamdown drops every <pre>, expecting a code block inside.
        pre: ({
          node,
          ...rest
        }: React.HTMLAttributes<HTMLPreElement> & { node?: HastNode }) =>
          isCodeBlock(node) ? (
            <>{rest.children}</>
          ) : (
            <pre {...rest} className="overflow-x-auto font-mono text-sm" />
          ),
        source: ({
          node: _node,
          srcSet,
          ...rest
        }: React.SourceHTMLAttributes<HTMLSourceElement> & { node?: unknown }) => (
          <source {...rest} srcSet={resolveLocalSrcSet(srcSet, token)} />
        ),
        img: ({
          node: _node,
          src,
          alt,
          ...rest
        }: React.ImgHTMLAttributes<HTMLImageElement> & { node?: unknown }) => {
          const resolved = resolveLocalAssetUrl(
            typeof src === "string" ? src : undefined,
            token,
          );
          return (
            <img
              {...rest}
              src={resolved}
              alt={alt ?? ""}
              loading="lazy"
              className="rounded-[6px] border border-[var(--border)]"
            />
          );
        },
      }),
      [token],
    );

    const mermaidConfig = useMemo(
      () => ({
        config: {
          theme: (isDark ? "dark" : "default") as "dark" | "default",
        },
      }),
      [isDark],
    );

    return (
      <div className="rxm-prose w-full min-w-0">
        {/* Streamdown memoizes blocks by class and position, not text, so an edit in place would keep
            showing the old text. The key renders each version afresh. */}
        <Streamdown
          key={content}
          mode="static"
          rehypePlugins={rehypePlugins}
          shikiTheme={["github-light", "github-dark"]}
          controls={{ code: true, table: true, mermaid: true }}
          mermaid={mermaidConfig}
          components={components}
        >
          {content}
        </Streamdown>
      </div>
    );
  },
);

MarkdownViewer.displayName = "MarkdownViewer";
