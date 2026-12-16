import { describe, expect, test } from "bun:test";
import {
  extractAuthToken,
  formatFileMeta,
  resolveLocalAssetUrl,
  resolveThemeClass,
} from "./lib/doc-helpers";

describe("doc-helpers", () => {
  test("resolveLocalAssetUrl rewrites relative image paths with token", () => {
    expect(resolveLocalAssetUrl("images/diagram.png", "abc123")).toBe(
      "/api/local-asset?path=images%2Fdiagram.png&token=abc123",
    );
    expect(resolveLocalAssetUrl("./assets/logo.svg", "abc123")).toBe(
      "/api/local-asset?path=assets%2Flogo.svg&token=abc123",
    );
  });

  test("resolveLocalAssetUrl leaves external, data, and api URLs untouched", () => {
    expect(resolveLocalAssetUrl("https://example.com/a.png", "tok")).toBe(
      "https://example.com/a.png",
    );
    expect(resolveLocalAssetUrl("http://localhost:3000/a.png", "tok")).toBe(
      "http://localhost:3000/a.png",
    );
    expect(resolveLocalAssetUrl("data:image/png;base64,AAAA", "tok")).toBe(
      "data:image/png;base64,AAAA",
    );
    expect(resolveLocalAssetUrl("/api/local-asset?path=x.png", "tok")).toBe(
      "/api/local-asset?path=x.png",
    );
    expect(resolveLocalAssetUrl(undefined, "tok")).toBeUndefined();
  });

  test("extractAuthToken parses token from query string", () => {
    expect(extractAuthToken("?token=deadbeef&foo=bar")).toBe("deadbeef");
    expect(extractAuthToken("")).toBe("");
  });

  test("formatFileMeta formats bytes and KB", () => {
    expect(formatFileMeta(512, 0)).toBe("512 B");
    expect(formatFileMeta(2048, 0)).toBe("2.0 KB");
  });

  test("resolveThemeClass respects system preference and explicit overrides", () => {
    expect(resolveThemeClass("system", true)).toBe("dark");
    expect(resolveThemeClass("system", false)).toBe("light");
    expect(resolveThemeClass("dark", false)).toBe("dark");
    expect(resolveThemeClass("light", true)).toBe("light");
  });
});
