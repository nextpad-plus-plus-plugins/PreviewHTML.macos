# PvProbe — test package for PreviewHTML.macos

## Offline (already run at build time — ALL PASS, 11/11)

```sh
clang++ -std=c++17 -fobjc-arc -ObjC++ -O2 -I src -o /tmp/claude-502/pvtool \
    tools/pvtool.mm src/PvIni.mm src/PvFilter.mm -framework Foundation
/tmp/claude-502/pvtool /tmp/claude-502/pvtest
```

Covers: ordered INI parse, disabled/banner sections, case-insensitive
extension + language matching, first-match-wins, %1 (saved + modified-buffer
temp copy), stdin mode, %2 output file, stderr fallback escaping, 300KB pipe
drain, paths with spaces/quotes.

## In-app probe (orchestrator only)

1. Install PreviewHTML (`cmake --install build`) and the probe
   (`probe/PvProbe.dylib`, prebuilt universal) to `plugins/PvProbe/`.
2. `mkdir -p /tmp/claude-502/cs-probe`, launch, wait for
   `/tmp/claude-502/cs-probe/pv-probe-done` (~12 s after READY).
3. Read `/tmp/claude-502/cs-probe/pv-probe.log`.

No AX driver needed (menu invocation via NSApp.mainMenu; DOM read back via
the panel's own WKWebView evaluateJavaScript).

### Expected PASS list (7)

- `DOOPEN pv-fixture.html`
- `menu item 'Preview HTML' found and invoked`
- `a visible WKWebView exists after toggling the panel`
- `HTML document body is rendered in the preview`
- `probe filter appended to Filters.ini`
- `DOOPEN pv-fixture.pvprobe`
- `filter output is rendered for the .pvprobe document`

RESULT: `ALL PASS`.

### Cleanup after the run

- Remove `plugins/PvProbe/`.
- The probe APPENDS a `[PvProbe]` section to
  `plugins/Config/PreviewHTML/Filters.ini` — remove that section (or the
  whole `plugins/Config/PreviewHTML/` dir for a pristine state).
- Fixtures live in /tmp/claude-502/cs-probe (pv-fixture.*).
- NOTE: the plugin registers a restorable panel ("PreviewHTML", cmdIndex 0) —
  if the panel is open at quit, the next launch reopens it (probe runs after
  a crashed/dirty session must expect that).

### Visual checks worth a human eye

- Panel docks; remembered side sticks after moving; reopen-at-launch works.
- Freeze checkbox stops auto-refresh; Refresh re-enables on uncheck.
- A saved HTML file with a relative `<img>`/`.css` next to it renders those
  (npp-doc scheme); typing refreshes after ~2 s of quiet.
- Dark mode: placeholder page + default dark stylesheet swap.
- Save As… exports the assembled HTML.
