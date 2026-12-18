# MenuBar

MenuBar is a native macOS app for organizing menu bar icons. It is tested on macOS 27.

## Features

Right-click an empty spot in the menu bar or use a global shortcut to open the control panel. Drag items to reorder them or move them between three sections.

| Section | Where items appear |
| --- | --- |
| Visible | In the menu bar |
| Hidden | In a popover when you click an empty spot in the menu bar |
| Always Hidden | Only in the control panel |

Click an item in the popover to open its original menu. You can also enable **Launch at Login** in the panel footer.

## Installation

Open `MenuBar.dmg`, drag `MenuBar.app` to **Applications**, then launch it from there.

## Permissions

- **Accessibility (required)** lets MenuBar read, rearrange, and activate menu bar items.
- **Screen Recording (optional)** enables cached snapshots of actual menu bar items. Previews preserve the proportions of wide items such as network meters. Without permission, MenuBar uses app icons instead.

## Build and package

Use the Xcode Command Line Tools with the macOS 27 SDK and a valid `MenuBar Local Dev` signing identity in Keychain.

```sh
./scripts/package.sh
```

The script builds and verifies `dist/MenuBar.app` and `dist/MenuBar.dmg`.

Native hiding is inspired by [Dimble](https://github.com/fif7y/dimble) and [CapyBar](https://github.com/stepn1k/CapyBar).
