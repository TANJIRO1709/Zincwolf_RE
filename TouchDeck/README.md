# TouchDeck

Hold a key and your Mac's trackpad becomes a control pad. Let go and it's a normal trackpad again.
It's free, runs only on your Mac, and needs no account or network.

```
 ┌──────────────────────────────────────────────┐
 │ ☀ │ Previous │ Play/Pause │  Next      │ 🔊 │  ← tap a button
 │   ├────────────────────────────────────┤   │
 │ ↕ │                                    │ ↕ │
 │   │        draw a shape here           │   │  ← circle, swipe, check, Z ...
 │   │                                    │   │
 └──────────────────────────────────────────────┘
   ↑ slide for brightness          slide for volume ↑
```

## Install

```sh
cd ~/Documents/Zincwolf/TouchDeck
./build.sh --install        # builds, copies to ~/Applications, starts it
```

The first time it runs, allow **TouchDeck** in System Settings → Privacy & Security
(on macOS 27 the pane may be called *Accessibility* or *Device Control and Data Access*).
TouchDeck uses that permission only to see the trigger key, keep the pointer still and press keys for you.
The menu bar icon shows ⚠︎ until permission is given and starts working on its own a moment after.

**Rebuilding:** macOS links the permission to the app's signature. Run `./make-cert.sh` once (it asks for
your password) and later rebuilds keep the permission. Without it, allow TouchDeck again after each rebuild.

`TouchDeck.app/Contents/MacOS/TouchDeck --selftest` checks the trackpad, volume, brightness and shape recognizer.

## Using it

Hold **right ⌘** (you can change this) and touch the trackpad:

| Where | What it does (default) |
|---|---|
| Left edge, slide up/down | Brightness |
| Right edge, slide up/down | Volume |
| Top row, tap | Previous · Play/Pause · Next |
| Middle, draw | circle → Mission Control, swipe ↑ → app windows, swipe ↓ → show desktop, ← / → → previous/next tab, ✓ → Spotlight, Z → undo, ∧ → screenshot tools, V → mute |

- Two fingers still scroll as usual. Pressing right ⌘ with a normal key (⌘C) works as a normal shortcut.
- Safari, Chrome, Finder and Preview have their own button rows. Add more layouts for any app.
- Works with the built-in trackpad and a Magic Trackpad.

**Teach it a shape:** menu bar icon → *Teach a shape* → *New shape…*, enter a name and an action, then hold
the trigger and draw the shape 3 times. You can also add your own examples to the built-in shapes.

## Settings

Menu bar icon → *Edit settings* opens `~/Library/Application Support/TouchDeck/config.json`.
Changes apply as soon as you save. If the file has a mistake, TouchDeck says so and keeps the old settings.

```jsonc
{
  "trigger": "rightCommand",     // rightCommand, leftOption, fn, command, rightCommand+rightOption ...
  "hud": "full",                 // full | minimal | none
  "edgeWidth": 0.15,             // width of the side sliders (share of the pad)
  "topHeight": 0.22,             // height of the button row
  "bottomHeight": 0.18,          // height of the bottom slider, if used
  "gestureThreshold": 0.78,      // 0-1: higher = shapes must be drawn more precisely
  "invertY": false,              // set true if sliders move the wrong way
  "layouts": {
    "default": { ... },
    "com.apple.Safari": { ... }  // only the parts you list replace the default
  }
}
```

A layout has `left`, `right`, `bottom` (sliders), `buttons` (up to 8), `gestures` and `centerTap`.

**Slider controls:** `volume`, `brightness`, `scroll`, `zoom`, `tabs`, `none`, or
`{ "control": "steps", "up": "<action>", "down": "<action>", "step": 0.1 }`. `sensitivity` changes speed.

**Actions:**
- Media and system: `playPause`, `next`, `previous`, `mute`, `volumeUp`, `volumeDown`, `brightnessUp`,
  `brightnessDown`, `missionControl`, `appWindows`, `showDesktop`, `spotlight`, `lockScreen`, `screenshot`,
  `screenshotFull`, `screenshotTool`, `emoji`
- Editing and windows: `undo`, `redo`, `copy`, `paste`, `cut`, `selectAll`, `find`, `save`, `newTab`,
  `closeTab`, `reopenTab`, `nextTab`, `prevTab`, `back`, `forward`, `reload`, `newWindow`, `minimize`,
  `hideApp`, `fullScreen`, `nextWindow`, `zoomIn`, `zoomOut`, `actualSize`, `escape`, `return`
- `keys:cmd+shift+t`: any shortcut (cmd, shift, opt, ctrl, fn + a key: a–z, 0–9, f1–f15, up, left, tab, space ...)
- `open:/Applications/Notes.app`, `open:https://…`, `open:~/Downloads`, `open:com.apple.Music`
- `shortcut:Name of a Shortcut` runs one of your Shortcuts
- `shell:command` runs a shell command

Built-in shapes: `circle`, `swipeLeft`, `swipeRight`, `swipeUp`, `swipeDown`, `check`, `zigzag`, `caret`, `vee`.
Find an app's bundle ID with `osascript -e 'id of app "Notes"'`.

## How it works

| Part | File |
|---|---|
| Raw finger positions from every trackpad (MultitouchSupport) | `Sources/Multitouch.swift` |
| Trigger key, keeping the pointer still, dropping clicks (event tap on its own thread) | `Sources/InputTap.swift` |
| Zones, sliders, buttons and strokes | `Sources/PadEngine.swift` |
| Shape recognizer ($1-style, aware of direction) and trained shapes | `Sources/Recognizer.swift` |
| Volume (CoreAudio), brightness (DisplayServices), keys, media keys | `Sources/Actions.swift` |
| On-screen pad | `Sources/HUD.swift` |
| Settings file and live reload | `Sources/Config.swift` |

MultitouchSupport and DisplayServices are private Apple frameworks. They have worked for years and are
used by tools like BetterTouchTool, but a macOS update could change them.
Brightness control works on the built-in display only.
