#!/bin/bash
# Capture marketing screenshots of the MiniMusic popover.
#
#   ./capture.sh [output-dir] [search query]
#
# Writes player.png, search.png, queue.png and history.png — each a window-only
# capture with a transparent background and no drop shadow, so they drop straight
# onto a web page.
#
# Requires the invoking terminal to hold Screen Recording *and* Accessibility
# permission (System Settings › Privacy & Security). See README.md.
set -euo pipefail
cd "$(dirname "$0")"

OUT="${1:-$PWD/out}"
QUERY="${2:-miles davis kind of blue}"
mkdir -p "$OUT"

for tool in windows uictl; do
  [ -x "./$tool" ] && [ "./$tool" -nt "./$tool.swift" ] || swiftc -O "$tool.swift" -o "$tool"
done

# --- popover plumbing -------------------------------------------------------
# The popover closes whenever it stops being the key window, which happens
# between shell invocations — so every step re-opens it if it has gone away, and
# each capture re-reads the window ID (it changes on every open).

win() { ./windows; }

ensure_open() {
  if [ -z "$(win)" ]; then
    osascript -e 'tell application "System Events" to tell process "MiniMusic" to click menu bar item 1 of menu bar 2' >/dev/null 2>&1
    sleep 2
  fi
  [ -n "$(win)" ] || { echo "MiniMusic popover would not open — is the app running?" >&2; exit 1; }
}

# Geometry of the live popover, in global screen points.
read_geom() { read -r WIN_ID WIN_X WIN_Y WIN_W WIN_H <<<"$(win)"; }

grab() { read_geom; screencapture -x -o -l "$WIN_ID" "$OUT/$1"; echo "wrote $OUT/$1"; }

key() { osascript -e "tell application \"System Events\" to key code $1" >/dev/null 2>&1; }
type_text() { osascript -e "tell application \"System Events\" to keystroke \"$1\"" >/dev/null 2>&1; }

# --- player -----------------------------------------------------------------
# Transport controls only render while the pointer is over the artwork, so park
# it mid-artwork first. The search placeholder rotates on a timer; the pause
# before capturing lets a full prompt land rather than a half-faded one.
ensure_open; read_geom
./uictl move $((WIN_X + WIN_W / 2)) $((WIN_Y + WIN_H / 4))
sleep 2
grab player.png

# --- search -----------------------------------------------------------------
# Results are a pushed navigation destination, not an inline dropdown: typing
# alone leaves you on the player, so Return is what navigates. The right-arrow
# afterwards drops the select-all highlight the push leaves in the field.
ensure_open; read_geom
./uictl click $((WIN_X + 16)) $((WIN_Y + 16))     # back chevron → player root
sleep 1
./uictl click $((WIN_X + WIN_W / 3)) $((WIN_Y + 16))  # focus the search field
sleep 1
type_text "$QUERY"
sleep 1
key 36                                             # Return
key 124                                            # Right arrow
sleep 6                                            # intent parse + library/catalog search
read_geom
./uictl move $((WIN_X + WIN_W / 2)) $((WIN_Y + WIN_H + 80))  # pointer off the rows
sleep 1
grab search.png

# --- queue ------------------------------------------------------------------
# The player ends in two nav rows, ~28pt each: Queue then Recent Searches. Both
# are addressed from the bottom edge, so the offsets below move if a row is
# added, removed, or resized.
ensure_open; read_geom
./uictl click $((WIN_X + 16)) $((WIN_Y + 16))     # back to the player
sleep 1
read_geom
./uictl click $((WIN_X + 40)) $((WIN_Y + WIN_H - 50))  # Queue row
sleep 2
grab queue.png

# --- recent searches --------------------------------------------------------
ensure_open; read_geom
./uictl click $((WIN_X + 16)) $((WIN_Y + 16))     # back to the player
sleep 1
read_geom
./uictl click $((WIN_X + 40)) $((WIN_Y + WIN_H - 22))  # Recent Searches row
sleep 2
read_geom
./uictl move $((WIN_X + WIN_W / 2)) $((WIN_Y + WIN_H + 80))  # pointer off the rows
sleep 1
grab history.png
