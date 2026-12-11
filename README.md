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

The fork adds a few macOS tweaks on top of the Ghostty 1.4.0 release.

### Tab bar

* A custom tab bar in the style of the iTerm2 "Dark" theme. Tabs are square,
  share the width of the window and are 22 points high. The bar only shows
  when a window has two tabs or more.
* Each tab shows its title with its keyboard shortcut on the right. The
  selected tab has white text and the other tabs have darker text, so the
  selected one stands out. There is no outline around the selected tab.
* Colored tabs. A tab color fills the whole tab, with the iTerm2 palette
  darkened close to black: red, orange, yellow, green, teal, blue and purple.
  Unselected tabs and inactive windows show a duller color.
* No close button and no new tab button. Tabs close when their shell exits
  or with the close shortcut, and new tabs come from the new tab shortcut.
* A state icon at the left of each tab, where the close button used to be.
  A click on it moves through four states: none (nothing shown, the
  default), on (a green dot), wait (an amber clock) and off (a faint
  circle). The click only changes the icon and does not switch tabs. The
  state comes back after a restart.
* Drag to reorder tabs. A right click opens a menu to close tabs, move a tab
  to a new window, rename it or pick its color. A double click renames it.

### Work in progress

* A tab where a program reports work in progress (the OSC 9;4 sequence, which
  Claude Code sends while it works) shows a dark blue line with a light blue
  glow moving from left to right along the top of the tab. It shows even when
  the tab is in the background.
* A percentage fills the line from the left. An error is red and a pause is
  yellow.

### Restored pane text

* With `custom-window-save-state-scrollback = true`, each pane gets its text
  back, with its colors, when windows are restored after a normal quit, like
  iTerm2. A new prompt starts under the old text. Running programs do not
  come back. For a pane showing a full screen program such as an editor, the
  shell text under it is kept.
* The prompt a shell was sitting at when Ghostty quit is not kept, so it does
  not show up twice. The text is drawn back at the size it was saved at, so
  prompts with right aligned parts keep their layout.
* The text is saved as files in a `screens` folder in Ghostty's Application
  Support folder, readable only by the user. A file stays until the next
  normal quit, so a crash still brings back the text of the last quit.
  Turning the option off deletes the files at the next launch.

### Other

* Updates are turned off, so the official update cannot replace this build.
  Instead, Ghostty checks the official release feed at launch and once a day.
  When a stable release is newer than the version the fork is built on (the
  version in `build.zig.zon`), it sends one macOS notification for that
  release and shows a pill in the title bar until the fork is rebuilt on it.
  Both open the release notes. "Check for Updates" runs the same check and
  says whether the fork is up to date. Nothing is ever downloaded.

### Options

Options added by this fork start with `custom-`:

* `custom-split-divider-horizontal-color` sets the color of the line between
  panes stacked on top of each other. Without it, `split-divider-color` is
  used for both kinds of dividers.
* `custom-focus-click-through` lets the click that focuses another pane
  also count as a normal click, like iTerm2, so a drag selects text right
  away. Off by default. A program in that pane that reads the mouse also
  gets the click.
* `custom-window-save-state-scrollback` turns restored pane text on. It is
  off by default and only works when `window-save-state` brings windows back.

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
