<!-- LOGO -->
<h1>
<p align="center">
  <img src="https://github.com/user-attachments/assets/fe853809-ba8b-400b-83ab-a9a0da25be8a" alt="Logo" width="128">
  <br>Ghostty
</h1>
</p>

This is a personal fork of [Ghostty](https://github.com/ghostty-org/ghostty),
the fast and native terminal emulator. For everything about Ghostty itself
(features, documentation, downloads), see the real project at
[ghostty.org](https://ghostty.org) and
[github.com/ghostty-org/ghostty](https://github.com/ghostty-org/ghostty).

The fork adds a few macOS tweaks on top of the Ghostty 1.4.0 release:

* A custom tab bar in the style of the iTerm2 "Dark" theme. Tabs are square,
  share the width of the window and are 22 points high.
* Colored tabs. A tab color fills the whole tab, with a dark version of the
  iTerm2 palette. Unselected tabs and inactive windows show a duller color.
* Tabs that report work in progress show a blue glow moving along the top
  of the tab.
* No close button and no new tab button in the tab bar. Tabs close when their
  shell exits, and new tabs come from the keyboard shortcut.
* Drag to reorder tabs, and a right click menu to rename, color or close them.
* Updates are turned off, so the official update cannot replace this build.

## Building

The macOS app is built with Zig and Xcode:

```sh
zig build -Demit-macos-app=false -Doptimize=ReleaseFast
cd macos
xcodebuild -project Ghostty.xcodeproj -scheme Ghostty -configuration ReleaseLocal \
  CLANG_ENABLE_CODE_COVERAGE=NO CLANG_COVERAGE_MAPPING=NO SYMROOT=$PWD/build build
```

The app is then in `macos/build/ReleaseLocal/Ghostty.app`. Turning off code
coverage matters: otherwise the app writes a `default.profraw` file into the
current directory every time it runs. Both settings are needed: with only the
first one the app is still built with coverage.
