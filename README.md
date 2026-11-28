<p align="center"><img src="icon/icon.svg" width="160" alt="CleanSlate icon"></p>

# CleanSlate

A tiny native macOS app that locks your input so you can clean your Mac without triggering anything.

- **Clean Keyboard** – every key (including modifiers, media and brightness keys) is ignored. Click **Unlock** with your mouse or trackpad when you're done. Shows how many keystrokes were blocked.
- **Clean Screen** – every display goes solid black, and the trackpad, mouse, gestures, force clicks and keyboard are all blocked.
  - Hold **Esc for 3 seconds** to unlock (a ring fills while you hold).
  - **Space** toggles black ↔ white, since smudges show differently on each.
  - Auto-unlocks after 30 s / 1 min / 2 min / 5 min as a safety net.

## Build

Requires macOS 14+ and the Xcode command line tools.

```bash
./build.sh && open build/CleanSlate.app
```

## Permissions

Blocking input uses a `CGEventTap`, so macOS requires **Accessibility** access:
System Settings → Privacy & Security → Accessibility → enable CleanSlate.
The app is ad-hoc signed, so after each rebuild you may need to toggle that permission off and on again.

## Limitations

- The power / Touch ID button and Ctrl+Option+Cmd+Esc (Force Quit) can't be blocked by any app.
- Macs don't have touch screens, so "Clean Screen" blocks the trackpad and mouse instead.

## Icon

The icon is drawn in code — regenerate it with `swift icon/make_icon.swift`.
