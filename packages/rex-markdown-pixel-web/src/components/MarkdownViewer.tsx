import React, { useMemo } from "react";
import { Streamdown } from "streamdown";
import { resolveLocalAssetUrl } from "../lib/doc-helpers";

export interface MarkdownViewerProps {
  content: string;
  token: string;
  isDark: boolean;
}

export const MarkdownViewer: React.FC<MarkdownViewerProps> = React.memo(
  ({ content, token, isDark }) => {
    const components = useMemo(
      () => ({
        img: ({
          src,
          alt,
          ...rest
        }: React.ImgHTMLAttributes<HTMLImageElement>) => {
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
        <Streamdown
          mode="static"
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
