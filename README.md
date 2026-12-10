<div align="center">

  <img src="Assets/SketchyBarStudioLogo.svg" width="144" alt="SketchyBar Studio logo" />

  <h1>SketchyBar Studio</h1>

  <p><b>Edit your SketchyBar config. Keep it yours.</b></p>

  <p>
    A native macOS editor for existing SketchyBar configurations.<br/>
    Safer edits, clearer structure, and backups before every write.
  </p>

  <p>
    <a href="https://github.com/wiggly-sheets/SketchyBar-Studio/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/wiggly-sheets/SketchyBar-Studio/ci.yml?branch=master&label=build" alt="Build status" /></a>
    <a href="https://www.gnu.org/licenses/gpl-3.0.html"><img src="https://img.shields.io/badge/License-GPL%20v3-blue.svg" alt="License: GPL-3.0" /></a>
    <a href="https://github.com/wiggly-sheets/SketchyBar-Studio/releases/latest"><img src="https://img.shields.io/github/v/release/wiggly-sheets/SketchyBar-Studio?label=latest&color=red" alt="Latest release" /></a>
  </p>

  <p>
    <a href="https://github.com/wiggly-sheets/SketchyBar-Studio/releases/latest"><b>Download</b></a>
    &nbsp;·&nbsp;
    <a href="#installation">Install guide</a>
    &nbsp;·&nbsp;
    <a href="#build-from-source">Build from source</a>
    &nbsp;·&nbsp;
    <a href="#safety">Safety</a>
  </p>

  <img width="1425" height="1045" alt="SketchyBar Studio editing a SketchyBar configuration" src="https://github.com/user-attachments/assets/8554a595-df01-480f-86d6-be08b555d6e7" />

</div>

---

SketchyBar Studio helps you explore and edit the SketchyBar setup you already have, without turning your configuration into an app-owned project. It follows your folder structure, provides native controls for common values, and keeps writes narrow and backed up.

What you can do now: render any config or profile in the library as a live bar preview with real item values, run item scripts inside the preview so the bar shows live values, switch bar themes across 27 palettes with a preview and one-click revert, browse and install 13 verified MIT-licensed plugins and setups, and edit shell and Lua configs on the same surface with shared diagnostics, highlighting, cloning, and duplication finding.

> [!NOTE]
> Your configuration remains ordinary Lua, `sketchybarrc`, and shell files. Studio does not replace the files or take ownership of them.

---

## Features

### Your configuration, made navigable

- Opens `~/.config/sketchybar` by default, or any other SketchyBar config folder.
- Supports Lua files alongside `sketchybarrc`, `.sketchybarrc`, and shell-based configurations.
- Presents a path-first sidebar: `items`, `widgets`, `bar`, `themes`, and `scripts`, including nested folders. Item folders named `left`, `center`, or `right` are recognized directly; otherwise items are grouped from their simple `position` values, including compact Lua item tables.
- Finds files and editable values with search, and can show only unsaved changes.
- Searches the whole config, not only the open file. The "Quick Open…" command (Cmd-P) finds a file by its name and an option by its key path or its value, and jumps straight to it.
- Keeps a read-only, hideable code preview close to the editor. The preview shows the pending draft, so it matches what will be written to disk.
- Shows the diff of a save before the file is written. The sheet shows the text that would be written against the text the app holds, line by line, and the file is only written after the change is accepted. A file that changed on disk in the meantime gets a notice instead of a misleading diff.
- Shows a reachability map of the config: the files the loaders reach, the files no loader loads, the loader lines that point at files that are gone, and the require cycles. The map only reads the config.
- Checks the config for the problems SketchyBar silently ignores: unknown options, values SketchyBar cannot use, duplicate item aliases, missing require targets, orphan files, unbalanced brackets, and item files that declare nothing. The diagnostics sheet names the file and the line of every finding, and clicking a finding reveals the file in Finder. The check only reads the config.
- Finds the item files of the config that are nearly the same. The duplication finder shows the pairs of files that match, how much they match, and the keys that drifted apart with both values side by side. It only reads the config.
- Shell configs now share the same diagnostic and preview surface as Lua: diagnostics finds duplicate aliases across shell files, items set but never added, items added without a position, script paths that point at a missing file, and loader lines that point at a missing file. A clone action copies a shell item file with a new alias, lands it in the source folder, and adds the matching loader line.

### Purpose-built editing

- Uses dropdowns for known SketchyBar options and toggles for ordinary booleans.
- Shows an option reference for most SketchyBar options: an info button next to the key path opens a popover with the meaning, the type, the accepted values and the default of the option. The entries follow the SketchyBar property table, and the summary names the level of the option.
- Includes an interactive draft bar preview: drag items to reorder them or move them between left, center, and right; drag a numeric-width handle to resize; and adjust available left/right padding without writing files until you save.
- The rendered Simulation pane is editable too. Click an item of the real rendered bar to select it, double-click it to open its file, drag it to another place or third of the bar, and drag the handle of a selected item to change its width. The inspector under the bar edits the item's position, label, icon, width and colours, and the bar's position, height, margin, padding and colour. Every edit is a normal draft, so the simulation updates live, undo covers it, and nothing is written until you save.
- Draws the bar preview with the real values of the config: an SF Symbol, the icon of an installed app, a media artwork or the text of the icon, the real label, and the font, the text color and the background color of the item. A symbol SketchyBar would reject is marked with a warning.
- Provides a built-in source editor for complete Lua and `sketchybarrc` files, with optional Vim-style navigation (`h/j/k/l`, words, line start/end, `i`/`a`, Escape). Source saves use the same backup protection as structured edits. The editor has syntax highlighting for Lua, `sketchybarrc`, and shell files with theme-aware colours, and a native find bar (Cmd-F, Cmd-G, Cmd-Shift-G) that searches the draft and the file on disk.
- Opens the native macOS color picker, saving colors as `0xAARRGGBB`.
- Opens the native macOS font panel, saving SketchyBar font syntax.
- Groups controls into practical sections such as item, icon, label, background, popup, and scripts.
- Reads nested SbarLua item tables with their full key path, such as `icon.font.size` or `background.border_color`, so a value of the icon is never mixed up with a value of the label.
- Keeps the properties of the bar apart from the properties of an item. A `sbar.bar({ … })` table and a `sketchybar --bar position=top` line use the bar level of the option reference, so the dropdown of `position` offers `top` and `bottom` for the bar and `left`, `right` and `center` for an item.
- Normalizes boolean-style values to `true` and `false`, while preserving SketchyBar-specific choices such as `updates = on/off/when_shown`.
- Creates new bar items from a template: the "Add Item" toolbar button opens a wizard with ready made items such as clock, battery, volume, Wi-Fi, media, space and front app. The wizard shows the file it is about to write, writes it in the folder you choose, and adds the matching `require(...)` line to the loader file. Both steps can be undone.
- Creates a whole config from a template: the "New Config…" button in the settings of the config library writes a complete, working SketchyBar config in SbarLua or in shell style, with the entrypoint, the bar, a colour theme, a table of icons and the items you pick. The sheet shows every file before anything is written, a folder that already holds a config is never written into, and the whole creation is one undo step.
- Copies an existing item: the context menu of a file in the sidebar opens "Clone Item…", which copies the file with a new name and a new alias. Only the alias of the item changes, the copy lands in the folder of the source, and the matching `require(...)` line is added to the loader file.
- Undoes and redoes value edits, source edits, discards, loader reorders and activation toggles with Cmd-Z and Cmd-Shift-Z. The Edit menu names the change that will be undone. A step whose value is gone is dropped instead of blocking every later undo.

### Activation and ordering

- Turns loader-backed items on or off by commenting or uncommenting their loader references.
- Detects common Lua and shell loader patterns in `init.lua`, `sketchybarrc`, `.sketchybarrc`, and related loader files. A `sketchybarrc` that holds Lua code is read as Lua, so its `require(...)` lines can be switched off like any other loader reference.
- Reorders items when Studio can identify concrete activation references; complex loader code is left alone.
- Avoids offering core entrypoints and theme files as activatable items.

### Plugin and setup store

- Browses a curated catalogue of permissively licensed SketchyBar plugins and setups.
- A plugin installs as one file under `plugins/` plus one loader line; the file content is shown before the write.
- A setup installs as a new profile, apart from the config the user already has.
- Every install is recorded in a manifest under Application Support, and uninstall removes exactly the recorded path and reverts exactly the recorded loader line, never a wildcard.
- The catalogue accepts only MIT, Apache-2.0, BSD-2-Clause, BSD-3-Clause, ISC, Unlicense, and CC0-1.0 entries, pinned to a tag or commit; an entry with no verified licence is refused before any request.
- Downloads use one raw file request or one codeload tarball, with a 20 MB cap, a 2000 file cap, a 30 second timeout, and archive members with `..`, absolute paths, or links are refused.
- Selecting an entry fetches its README, capped at 256 KB, cached per entry and ref, rendered as Markdown with a Rendered/Raw switch and plain-text fallback.
- A setup stages its tarball once, lists every file with its size and the total, and installs from that same staged tree; the staging directory is dropped when the selection changes or the install sheet is dismissed.
- External dependencies for catalogue entries are checked and installed: a `StoreDependency` declares a Homebrew formula, cask, command, font, or SketchyBar binary with a `required` flag. The install sheet shows each dependency and its presence state, with a per-sheet policy override and a global "Never", "Ask" (default), or "Automatic" setting. Automatic installs run only `brew install` with an argument array, never a shell string and never sudo.
- Multi-file plugin support: a plugin entry can declare additional files via the `files` array. Install writes the entry file and all extra files into `plugins/<entry id>/`, and the loader line references only the entry file. Uninstall removes the entire folder and reverts the loader line. A tampered manifest (path traversal, absolute path, or path outside the config) is refused before any deletion.

### Config library and profiles

- Keeps a library of config folders, including symlinked configs in dotfiles repositories.
- Saves and restores full config-folder snapshots as per-config profiles.
- Can make a selected config live by pointing `~/.config/sketchybar` at it, with a confirmation step and backup of an existing real folder.
- Saves all edits and optionally runs `sketchybar --reload` to apply them.

### Bar theme switching

- Applies a named colour palette to the real SketchyBar config and puts the previous theme back.
- Detects the active theme with three patterns: a pointer file in `themes/` that names a theme, a Lua variable with a computed `require("themes.<name>")`, and a literal `require("themes.<name>")`.
- Ships 27 palettes, each copied from the official palette file with its source URL and licence recorded.
- A palette preview is shown in the settings before apply. Apply writes `themes/<palette>.lua` with the same key set, key order, and layout as the active theme, preserves original alpha bytes of plain 8-digit `0x` hex colours, and names the new theme in the pointer.
- Before the pointer changes, apply stores the older pointer text per config root in `UserDefaults`; "Restore previous theme" writes that text back to the pointer file only, so the created theme file stays on disk. The stored value is cleared after a restore.

### Native macOS experience

- Built as a native SwiftUI app for macOS 14 and later.
- On macOS 26 and later, the app uses the system Liquid Glass design. Standard toolbars, the sidebar, sheets, popovers, menus, and dialogs adopt the native material automatically, and the app's custom chrome uses `glassEffect`, glass button styles, and `GlassEffectContainer`: the editor's mode bar, status bar, sidebar profile panel, preview stages, and sheet actions. macOS 14 and 15 keep the flat appearance.
- Uses familiar macOS controls, including file panels, color picker, font panel, settings, and split views.
- Includes Nord, Dracula, Monokai, Tokyo Night, and Catppuccin app-only themes.

---

## Download

<div align="center">

<a href="https://github.com/wiggly-sheets/SketchyBar-Studio/releases/latest"><img src="https://img.shields.io/badge/download-SketchyBar%20Studio-2EA043?style=flat&logo=apple&logoColor=white" alt="Download SketchyBar Studio" /></a>

</div>

---

## Installation

SketchyBar Studio preview builds are ad-hoc signed, but not Developer ID signed or notarized. You can install the DMG release for your Mac or build it yourself.

### Install with Homebrew

```bash
brew tap wiggly-sheets/homebrew-tap
brew trust wiggly-sheets/homebrew-tap
brew install --cask sketchybar-studio
```

### Install from a release

1. Download the `.dmg` for your Mac, `arm64` for Apple silicon or `x86_64` for Intel, from the [latest release](https://github.com/wiggly-sheets/SketchyBar-Studio/releases/latest).
2. Open the DMG and drag **SketchyBar Studio** to your Applications folder.
3. Open the app from Applications.

### Opening a preview build

Because preview builds are not Developer ID signed or notarized, macOS may block the first launch. Open **System Settings → Privacy & Security** after that attempt and choose **Open Anyway**, or Control-click the app and choose **Open**.

If macOS still blocks an app that you downloaded from a source you trust, remove its quarantine attribute:

```bash
xattr -dr com.apple.quarantine /Applications/SketchyBarStudio.app
```

If the app lives elsewhere, use its actual path instead.

---

## Safety

SketchyBar Studio is deliberately conservative about config changes.

| What Studio does | What that means |
| --- | --- |
| Makes copies under `backups/` before writing | You have a local backup of the original file before an edit is saved. The backup holds the exact text that is about to be overwritten. |
| Shows the diff before it writes | A save opens a review sheet with the file on disk and the text that would be written, so a change is checked before it reaches the file. |
| Keeps the quoting of a shell value | A value keeps the quotes it had in the file, so `$HOME` still expands and a single quoted value stays literal. |
| Restores profiles without losing the `backups/` folder | The backup mirror of your config root is still there after a restore. |
| Edits simple scalar assignments | Complex Lua tables and computed values are not silently rewritten. |
| Follows folders and symlinks | A config stored in a dotfiles repository remains in place. |
| Refuses a folder that points outside the config | A file is never written through a symlinked folder that leads out of the config folder. |
| Changes loader order only when references are clear | Unusual or complex loader logic is not inferred or rewritten. |
| Keeps unsaved edits in memory and asks before quitting | Quitting with unsaved edits offers Save All, Discard, or Cancel instead of dropping them. |
| Keeps drafts when a file changes on disk | A draft follows its value even when lines move, and it is reported when the value is gone. |
| Never moves a draft to another value | An edit stays on the value it was made on. When that cannot be proven, the draft is reported instead of written to another item. |
| Says what it could not save | A file that is missing from disk is named in the status message, and its draft stays in memory until the file is back. |
| Puts the original bytes back when an edit is undone | Undoing the replacement of a file restores the file exactly as it was, even when it is not plain UTF-8 text. |

You can use the GUI for routine changes and keep the code preview open whenever you want to verify the underlying configuration.

---

## Build from source

### Requirements

- macOS 14 or later to run the app
- Xcode 26 or later, with the macOS 26 SDK or later, to build it; the Liquid Glass code is compiled in and gated at runtime
- [SketchyBar](https://github.com/FelixKratz/SketchyBar) installed when testing live reload behavior

### Clone and run

```bash
git clone https://github.com/wiggly-sheets/SketchyBar-Studio.git
cd SketchyBar-Studio
make help
./script/build_and_run.sh
```

`make help` lists every build target.

To build and install without launching:

```bash
make build
make app             # dist/arm64/ and dist/x86_64/
make verify          # architecture of each bundle, version, icon and signature
make install         # ~/Applications/SketchyBarStudio.app
make run             # install and launch
```

`make test` runs the changelog check before the SwiftPM suite.

### Build a release-style app

To package a release-style app for both Apple silicon and Intel Macs:

```bash
make app             # dist/arm64/ and dist/x86_64/
make app-arm         # Apple silicon bundle only
make app-intel       # Intel bundle only
lipo -archs dist/arm64/SketchyBarStudio.app/Contents/MacOS/SketchyBarStudio
```

### Build the release artifacts

To build both disk images and the checksum file, give the version on the command line:

```bash
make release-artifacts VERSION=1.0.3
```

That writes `release/SketchyBarStudio-1.0.3-arm64.dmg` and
`release/SketchyBarStudio-1.0.3-x86_64.dmg`, plus `release/checksums.txt`, then
verifies the checksum file. It holds one line per disk image: the digest, two
spaces and the bare file name.

To prepare a release, which moves `[Unreleased]` to the version, tests, builds,
verifies, commits the changelog bump and creates the tag without pushing:

```bash
make release-notes VERSION=1.0.3  # preview the changelog section
make release VERSION=1.0.3
```

---

## Known limits

- Lua editing intentionally targets simple scalar assignments first; tables and computed values remain read-only context.
- Shell support covers common `key=value` SketchyBar property assignments.
- Unusual loader patterns may require future activation-detection support.
- The preview renderer cannot produce window-server content: `alias` items, `space` items, the front-app icon, and `media.artwork` render as placeholders with the same geometry.
- Popups are not rendered. The Simulation pane is interactive for the config the app has open: click to select, double-click to open the file, drag to move, and use the width handle. A shell item keeps its position in its `--add` line, so its position is changed through the source editor.
- The renderer's geometry is checked against stored golden images, not against the running bar; window-server-backed item types are excluded.

## Inspiration

SketchyBar Studio is built for the ecosystem around:

- [SketchyBar](https://github.com/FelixKratz/SketchyBar) — the macOS menu bar customization tool it edits and supports.
- [SbarLua](https://github.com/FelixKratz/SbarLua) — the Lua API used by many modern SketchyBar configurations.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for development and pull-request guidance.

## License

GPL-3.0. See [LICENSE](LICENSE).

SketchyBar Studio is not affiliated with or endorsed by the SketchyBar project.
