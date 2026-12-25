# Preview HTML (macOS)

Previews the current document as HTML in a docked WebKit panel of
Nextpad++ — HTML and XML directly, and **anything an external converter can
turn into HTML** through user-defined filters (Markdown via pandoc, AsciiDoc
via asciidoctor, PHP, fossil wiki, …).

macOS ObjC++ rewrite of the Windows
[Preview HTML](https://fossil.2of4.net/npp_preview) plugin by Martijn
Coppoolse, maintained by [Robert Di Pardo](https://github.com/rdipardo/npp_preview)
(GPL-3; this port keeps the license).

## Features

- Docked preview panel (WKWebView) with Refresh, Freeze, Back/Forward and
  Save As… (exports the assembled HTML); panel side and open-state are
  remembered by the host.
- Auto-refresh: on tab switch, on save, and after a configurable quiet period
  of typing (`[AutoRefresh] Interval`, default 2000 ms).
- **Filters.ini** — the same contract as the Windows plugin: per-section
  `Extension=`/`Language=` matching (first match wins, `-` disables),
  `Command=` with `%1` (input file; a temp copy when the buffer is modified)
  and `%2` (output file); no `%1` → stdin, no `%2` → stdout; empty stdout
  falls back to stderr in red. Commands run through `/bin/sh`.
- Relative subresources (images, CSS) of saved documents load through a
  sandbox-safe custom URL scheme — the WKWebView equivalent of WebView2's
  virtual-host mapping.
- Default stylesheet injection with light/dark variants (the Windows
  plugin's own CSS, vendored); `[Style]` / `[JavaScript]` sections honored
  (Filename override, Disable, Extension gating).
- Per-buffer sticky scroll position (`[Scroll] Sticky`, default on).
- Settings and filters are re-read when their files change — no restart
  needed (improvement over the Windows build).

## Deliberate divergences (v1.0.0)

- WebKit only: the `[Emulation]` section (IE modes, NoEdge) is ignored and
  the "View as IE…" commands don't exist.
- Built-in Markdown/Mermaid/PlantUML/Wireloom rendering (`[Extensions]`) and
  the `[Katex]`/`[MathJax]` loaders are not ported — the Nextpad++ catalog's
  Markdown Panel covers rich Markdown; for Markdown here, enable the pandoc
  sample filter.
- No toolbar button.
- Config lives in `plugins/Config/PreviewHTML/` (`Settings.ini`,
  `Filters.ini`, `Static/` assets), created from the bundled samples on
  first use.

## Build

```sh
cmake -B build -DCMAKE_BUILD_TYPE=Release
cmake --build build -j8
cmake --install build
```

Offline tests: see `probe/PROBE.md` (filter engine, 11 checks, no app needed).
