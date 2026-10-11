# ClipboardKit

A lightweight clipboard history + screenshot + image-annotation tool for macOS.
Runs as a menu bar app.

## Features

### Clipboard history
- Captures text, images, and files
- SQLite-backed history with debounced async saves and a thumbnail cache
- Large-text sidecar files to keep the DB small
- Search across history
- Pin items (persisted, exempt from trim)
- Delete all visible records in a time group from its header after confirmation;
  search/type/category filters are respected and pinned records are preserved
- Drag in / drag out of the popover (files, images, text)
- Auto-fetched link previews (title + image + favicon) for URL items
- Configurable max history size, large-file threshold, and storage location
- Optional "restore previous clipboard" after pasting
- Per-row actions: paste, copy, Quick Look, OCR, annotate, Reveal in Seeker, delete

### Screenshots
- Capture region (default **⌘⇧S**)
- Long (scrolling) screenshot via auto-stitching (default **⌘⇧L**)
- Full-screen capture (opt-in shortcut)
- Window capture (opt-in shortcut)
- Native-pixel PNGs (no Retina downscaling)
- Thumbnail HUD with one-click "open annotator" entry point

### Image annotator
- Tools: arrow, rectangle, oval, text, pen, highlighter, callout, redact,
  blur, torn-blur, crop
- Custom color picker
- Border-blur and torn-edge frame actions
- OCR via Vision (in-annotator and from the history context menu)
- Auto-saves back to the source file on close; **⌘C** copies the annotated
  image to the clipboard
- Undo / redo

### Other
- Quick Look image preview (system `QLPreviewPanel`)
- Configurable global hotkeys with an in-app recorder
- Optional launch at login
- Administrator-authorized automatic idle sleep with multiple weekly periods

### Automatic sleep

Open the main popover's **Auto Sleep** tab, enable scheduled idle sleep, add periods, and
select their weekdays. Click **Apply schedule…** and approve the macOS
administrator prompt. New configurations start with no periods; click **Add
period** to create one. Previously saved or installed periods are preserved.
During each period the independent system LaunchDaemon
checks keyboard/mouse activity every 60 seconds and requests sleep after
5 continuous idle minutes. It continues working when ClipboardKit is closed.

Weekdays identify the **start day**: Monday 23:30–07:30 ends Tuesday morning.
Same-day periods are supported. Overlapping periods, empty weekday selections,
and identical start/end times are rejected. Changes are applied only by the
Apply button. Disabling and applying removes the service and its future wake
events; saved period choices remain available.

The service maintains individual, owner-tagged `wakeorpoweron` events for the
coming week and replenishes them daily (and after restart). It does not replace
`pmset repeat` schedules or cancel other applications' events. End-time wake
events also apply when the Mac was manually put to sleep. Automatic wake/power-on
is subject to hardware and macOS limitations, including power connection and
closed-lid behavior. Times use the system's local timezone; macOS normalizes
nonexistent daylight-saving times. Existing events are rebuilt when the service
detects a UTC-offset change while awake.

Use **Refresh status** to inspect launchd registration/state and **Open service
log** for diagnostics. The log is
`/var/log/com.clipboard.ClipboardKit.night-sleep.log`. Installation or wake-event
failures are reported explicitly; a failed update can leave the service disabled,
so refresh status and reapply after resolving the error. `pmset -g sched` lists
scheduled power events.

If the original `~/git/Iptv/install-night-sleep.sh` was installed, ClipboardKit
refuses to enable a competing service. Stop and remove the old service first:

```bash
sudo launchctl bootout system/local.night-sleep
sudo rm /Library/LaunchDaemons/local.night-sleep.plist
```

The old script also installed a global repeating wake schedule. Inspect
`pmset -g sched`; **only if the repeating schedule is still the old script's
daily 07:30 wake and no other application depends on it**, remove it with
`sudo pmset repeat cancel`. ClipboardKit never cancels this global schedule
automatically.

## Default hotkeys

| Action                     | Default |
| -------------------------- | ------- |
| Toggle clipboard history   | ⌘⇧V    |
| Capture screen region      | ⌘⇧S    |
| Long (scrolling) screenshot| ⌘⇧L    |
| Capture full screen        | — (opt-in) |
| Capture window             | — (opt-in) |

Full-screen and window capture have no default binding to avoid clashing with
macOS's built-in `⌘⇧3` / `⌘⇧4` shortcuts; set your own in Settings.

## Requirements

- macOS 26.0+
- Xcode 17+
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

## Build

Compiler warnings are treated as errors in both Debug and Release builds,
including Swift Package builds.

```bash
xcodegen generate
xcodebuild -project ClipboardKit.xcodeproj \
           -scheme ClipboardKit \
           -configuration Release \
           -derivedDataPath .build/xcode \
           -destination 'platform=macOS' \
           build
```

The built app will be at
`.build/xcode/Build/Products/Release/ClipboardKit.app`.

## Unit tests

```bash
swift test
swift test --enable-code-coverage
```

VS Code also provides a `test` task. The Swift Package test target exercises
the production code without launching the menu bar app.

Coverage includes history import/deduplication/trimming, pinning and deletion,
time-group boundaries (including daylight saving time), category/type/search
filters and screenshot OCR search, SQLite persistence and legacy migration,
snippet CRUD/storage/templates, paste transforms, settings and hotkey bindings,
URL detection, screenshot coordinate conversion, recording dimensions/GIF
sampling, and pixel-exact scrolling screenshot stitching.

Tests use temporary directories, isolated UserDefaults suites, and a private
pasteboard. They do not change the system clipboard, request screen-recording
or Accessibility permission, register global hotkeys, or fetch network metadata.
Actual screen capture, UI interactions, and simulated paste into other apps
still require manual/integration testing.

## Install

```bash
cp -R .build/xcode/Build/Products/Release/ClipboardKit.app /Applications/
open /Applications/ClipboardKit.app
```

## Usage

1. Launch **ClipboardKit** — it runs as a menu bar app
2. Press **⌘⇧V** to open the clipboard history panel
3. Click any item to paste it, or hover for inline actions
4. Use the gear icon to open Settings (hotkeys, history size, storage path,
   launch at login, restore-clipboard behavior)
