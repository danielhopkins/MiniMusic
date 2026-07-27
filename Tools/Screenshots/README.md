# Screenshots

Captures the MiniMusic popover for the website and release notes.

```bash
./capture.sh                                  # → ./out/{player,search,queue,history}.png
./capture.sh ~/Desktop "bill evans waltz"     # custom output dir and search query
```

Each file is a window-only capture: transparent background, no drop shadow, at the
display's native scale (640×N on a Retina panel). Nothing is composited, so the
images can sit on any page background.

## Permissions

The terminal running this needs two grants in System Settings › Privacy & Security:

- **Screen Recording** — for `screencapture`
- **Accessibility** — for the synthetic clicks and keystrokes

Without them the script fails quietly, usually reporting that the popover would not open.

## How it works

- `windows.swift` finds the popover through `CGWindowListCopyWindowInfo` and prints its
  window ID and bounds. The ID changes every time the popover opens, so it is re-read
  before each capture and all click targets are derived from the live bounds rather
  than hardcoded screen coordinates.
- `uictl.swift` posts pointer moves and clicks via `CGEvent`.
- `capture.sh` opens the popover by clicking the status item with System Events, then
  drives the four views.

Two behaviours worth knowing, both of which cost time to rediscover:

- The popover closes when it loses key-window status, which happens between separate
  shell invocations. Every step re-opens it if needed — but that also means one long
  script beats a series of individual commands.
- Search results are a pushed `NavigationDestination`, so typing a query is not enough;
  **Return** is what navigates to the results view.

## Choosing shots

Playback state is whatever the app is currently playing — set up the track you want
before running. A classical track shows off the work/movement/composer split; the
search query is the one knob the script exposes. Classical search queries can return
noticeably poor matches, so check the result before shipping it.

The website copies live at `~/src/websites/boulderhopkins-com/static/images/` as
`minimusic-screenshot.png` (player), `minimusic-search.png` and `minimusic-queue.png`.
