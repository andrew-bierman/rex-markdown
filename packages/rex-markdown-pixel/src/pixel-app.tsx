import React from "react";
import {
  createRoot,
  makeTheme,
  WebView,
  type EngineKeyEvent,
  type OpenWindowPolicy,
} from "@zenbu-labs/pixel";
import { buildBridgeUrl, parsePixelAppConfig, type PixelAppConfig } from "./pixel-config";

export { parsePixelAppConfig, type PixelAppConfig };

const denyExternalWindows: OpenWindowPolicy = "deny";

export function startPixelApp(config: PixelAppConfig = parsePixelAppConfig()): void {
  const root = createRoot({
    name: "rex-markdown",
    onKey: (event: EngineKeyEvent) => {
      if (
        event.kind === "press" &&
        event.mods.ctrl &&
        !event.mods.alt &&
        !event.mods.super &&
        event.key.toLowerCase() === "q"
      ) {
        root.stop(0);
        return true;
      }
      return false;
    },
    onQuit: () => {
      root.stop(0);
    },
  });

  const colors = root.info?.colors;
  const terminalTheme = colors ? makeTheme(colors) : null;
  const webviewSrc = buildBridgeUrl(config.bridgeUrl, terminalTheme, config.theme);

  root.render(
    <WebView
      src={webviewSrc}
      style={{ width: "100%", height: "100%" }}
      autoFocus
      clipboardRead
      onOpenWindow={denyExternalWindows}
      browserWindowOptions={config.transparent ? { transparent: true } : undefined}
    />,
  );
}

if (
  Boolean(process.versions?.electron) ||
  (typeof require !== "undefined" && typeof module !== "undefined" && require.main === module) ||
  import.meta.main
) {
  startPixelApp();
}
