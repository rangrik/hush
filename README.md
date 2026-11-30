# Hush

<img src="Assets/HushIcon.png" alt="Hush app icon" width="128">

Hush is a local macOS menu-bar utility inspired by [Monocle](https://trymonocle.app/). It keeps the active window clear and softens the desktop around it. Your windows stay in place and remain clickable beneath the effect.

## Build and use

There is no public installer yet. To build Hush locally with Xcode 16 or later, run one of these commands from the repository directory.

```sh
./script/build_and_run.sh            # Build and open Hush on this Mac
./script/build_and_run.sh --package  # Build a universal app and ZIP in dist/
```

1. Open `dist/Hush.app`. The universal package supports Apple silicon and Intel on macOS 14 or later.
2. Open Hush. Its settings appear on first launch, and its icon stays in the menu bar. Turn on **Focus** in settings or choose **Turn Focus On** from the menu-bar icon.
3. Shake the pointer to toggle focus. Hold Shift and shake to peek at the desktop for at least two seconds. You can change these gestures, select a corner for peek, and turn off drag reveal in **Gestures**.

The default build is ad-hoc signed for local development.

| Action | Default shortcut |
| --- | --- |
| Toggle focus | ⌃⌥⌘F |
| Switch between Soft and Deep | ⌃⌥⌘M |
| Keep the active app clear or remove its exception | ⌃⌥⌘E |
| Open or close settings | ⌃⌥⌘C |

**Appearance** stores separate blur, tint, grain, monochrome, and overall opacity for Soft and Deep. Set blur to zero to desaturate or dim the background while keeping its edges crisp. Choose **Custom** to pick a tint color or enter a six-digit hex value. The tint is applied after monochrome, so choose a neutral tint for a fully grayscale background.

Under **Motion**, choose **Cursor** for a reveal that spreads from the pointer, or keep **Fade** for an even transition. Use **Preview** to replay the selected effect in Settings. Under **Interface**, the System, Light, and Dark themes set both the Hush interface and the Match Appearance tint.

**Focus Rules** controls per-display focus, app-wide focus, ignored apps, app groups, and which desktop controls auto-hide. Choose **Dock**, **Menu Bar**, or **Dock & Menu Bar** under **Auto-hide while focused**. Approve the macOS request for Hush to control System Events when prompted. You can reveal hidden controls at the usual screen edge. Hush restores the prior settings when focus is off, during peek, or on quit. If Hush was force-quit while hiding controls, reopen it to recover the saved settings.

**General** includes a configurable menu-bar click action, launch at login, and restoring the last focus state. The menu-bar icon distinguishes Soft, Deep, peek, and focus paused for an ignored app. Right-click or Control-click it to open the menu at any time. Swipe horizontally with two fingers across the Settings sidebar or title bar to close the window.

Hush uses the macOS compositor and window geometry. Focus runs locally, and preferences stay on each Mac. Hush needs no account, Screen Recording, or Accessibility permission. Stage Manager thumbnail handling is best effort.

## Updates and releases

On a signed release build, choose **Check for Updates…** from the menu bar or **Settings → General**. If a newer version is available, **Install Update** downloads, verifies, and installs it. Hush then relaunches.

GitHub Actions builds the app on each update to `main` and creates a versioned release draft. See [Release setup](RELEASING.md) for signing, notarization, and the signed update feed.

## Automate locally

Run `open 'hushfocus://toggle'` from Terminal or use the Open URLs action in Shortcuts. Hush also accepts `hushfocus://on`, `hushfocus://off`, `hushfocus://peek`, `hushfocus://settings`, `hushfocus://style/soft`, and `hushfocus://style/deep`.

Use `hushfocus://set` to update the current appearance preset or focus rules. For example, this sets a monochrome background with no blur and a light violet tint.

```sh
open 'hushfocus://set?blur=0&monochrome=true&monochromeIntensity=1&tint=0.12&tintColor=7C73EE'
```

| Setting | Accepted values |
| --- | --- |
| `blur`, `tint`, `grain`, `monochromeIntensity`, `opacity` | `0` to `1`, or `0%25` to `100%25` with the percent sign URL-escaped |
| `tintColor` | `system`, `accent`, `light`, `dark`, or six hex digits |
| `monochrome`, `appWide` | `true`, `false`, `on`, `off`, `1`, or `0` |
| `displayScope` | `perDisplay` or `global` |
| `revealEffect` | `fade` or `cursor` |
| `theme` | `system`, `light`, or `dark` |
