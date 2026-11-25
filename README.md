# Prove It

A macOS inbox where AI agents send you proof of their work. When fixing a bug, an agent first sends proof that the bug exists and waits for your approval, then sends proof of the fix. For new features it sends proof that the feature works. When there are several reasonable options, it sends them as suggestions and you pick one or reject them all. You go through the inbox one review at a time and comment on each item. The agent gets your answer back as JSON.

## Install

You need the Xcode Command Line Tools (`xcode-select --install`) and Nix.

```sh
nix develop   # or `direnv allow`
just install
```

This installs:

- `~/Applications/Prove It.app`. If the app is running, `just install` restarts it on the new build.
- `~/.local/bin/prove-it`.
- The agent skill, at `~/config/agents/skills/prove-it/SKILL.md`, where pi loads skills from.

Set `PROVE_IT_APP_DIR`, `PROVE_IT_BIN_DIR` or `PROVE_IT_SKILL_DIR` to install somewhere else.

## Using it

```sh
id=$(prove-it send before.png --title "Bug: Log in button does nothing" --message "Nothing happens on click")
prove-it wait "$id" --timeout 540   # prints the response JSON, exit code 3 on timeout
prove-it suggest a.png b.png --title "Empty inbox screen"   # you pick one
prove-it list                       # pending reviews
```

`prove-it skill` prints the full agent instructions, including the bug workflow and the response format. The source is [`skills/prove-it/SKILL.md`](skills/prove-it/SKILL.md), which the build compiles into the binary.

The app works from the keyboard with single keys, vim style. Press `?` in the app for the list.

| Key | Action |
|---|---|
| `j` / `k` | Next / previous review |
| `h` / `l` | Previous / next item in the review |
| `1` to `9` | Jump to an item |
| `a` | Approve, or choose the suggestion on screen |
| `r` | Request changes |
| `x` | Reject, or reject all suggestions |
| `i` / `o` | Comment on the item / write the overall comment. `esc` stops typing |
| `m` | Show or hide the full message. It starts as one line |
| `z` | Fold or unfold Reviewed. It starts folded |
| `space`, `,` and `.` | Play or pause a video, step one frame back or forward |
| `s` | Show an SVG's source or rendering |
| drag | Draw on an image, an SVG or a video frame. Dragging on a playing video pauses it |
| `delete` | Remove the last line drawn on the image or frame |
| `d` / `u` | Scroll text and code down / up |

The comment fields stay disabled until you press `i` or `o` or click one, so letters always act as shortcuts. The ⌘ shortcuts from the menus still work too.

## How it works

The CLI and the app share a folder, `~/Library/Application Support/prove-it` (override it with `$PROVE_IT_HOME`):

```
inbox/<id>/request.json    written by `prove-it send`
inbox/<id>/assets/         copies of the files under review
inbox/<id>/annotations/    PNGs of what you drew, written by the app before the response
inbox/<id>/response.json   written by the app when you finish a review
staging/<id>/              requests being assembled before they move into inbox/
```

The app doesn't need to be running when an agent sends something. `prove-it wait` polls for `response.json`.

## Development

```sh
just test     # unit tests for ProveItCore
just run      # run the app without bundling it
just cli ...  # run the CLI from source
just demo     # send sample reviews to the inbox
just ui-test  # drive the app with the keyboard from Tests/UI/keyboard.script
just bundle   # build .build/Prove It.app
```

`just ui-test` runs the app off screen as a background process that can't become active, so it never takes focus. It checks the results and writes snapshots to `.build/ui-test`.

The Swift compiler comes from the system toolchain, not Nix. Nixpkgs' Swift is older and can't build SwiftUI apps against the current SDK. The flake provides `just`, `swiftformat`, `jq` and `ffmpeg`.

## Roadmap

1. Inbox, viewers, comments, approve and request changes. (done)
2. Freehand drawing on images, SVGs and video frames. The response lists a flattened PNG per drawing, with the frame number and time for videos. (done)
3. Line-range comments on text and code, with syntax highlighting.
4. Notifications.
