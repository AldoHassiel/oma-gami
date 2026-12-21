# oma-gami

An encrypted drawer hidden behind the top-right corner of your [Omarchy](https://omarchy.org) desktop. Fold the corner of the screen like a sheet of paper and your private files are underneath; fold it back and they are locked away.

_[Leer en español](README.es.md)_

![Dropping a passport scan on the corner, folding the page down, unlocking the drawer, filing the scan in a folder and folding the page back](preview.gif)

- **Dropping files in needs no password.** Seeing them, opening them and taking them out does.
- **Real encryption**, with [age](https://age-encryption.org): contents, names, dates and folders. It opens with a password of its own or with your sudo one, as you choose.
- **Nothing in your home folder**, so it does not show up in file managers. Open files are decrypted in memory only.
- The back of the page is your own screen, windows and all, mirrored and darkened like real paper.
- Follows your theme. In English and Spanish.

> **The drawer works only with the bar at the bottom.** With the bar at the top or on a side, that corner is the bar's. Setup offers to move it for you; `omarchy bar position bottom` does the same.

## Install

```bash
omarchy plugin add https://github.com/AldoHassiel/oma-gami.git --enable
```

That is all. A terminal opens by itself the first time and:

1. installs `age` if it is missing (asks for sudo),
2. creates the store in `/var/lib/ogm` (asks for sudo),
3. asks which password opens the drawer: one of its own (safer) or the same as sudo,
4. puts the `oma-gami` command in `~/.local/bin`,
5. offers to move the bar to the bottom if it is elsewhere,
6. offers `SUPER + ALT + PRINT` to take a screenshot straight into the drawer, if that key is free.

The last two change your configuration, so they only happen if you say yes. If you closed that terminal, run it again:

```bash
~/.config/omarchy/plugins/aldo.oma-gami/bin/oma-gami setup
```

**The password cannot be recovered.** If you forget it, what is in the drawer is lost. If you chose the sudo one, the drawer keeps it when you later change your login password; _Change password…_ in the drawer's menu matches them again.

Everything else it uses (Python, `grim`, `slurp`, `wl-clipboard`) comes with Omarchy.

## What it is good for

- Scans of your passport, IDs and contracts.
- Recovery codes and password database backups.
- Bank statements and medical results on a laptop that others see or borrow.
- A present you are planning, on a shared computer.

| | |
| --- | --- |
| ![The corner lifting for a dragged file](docs/drop.webp) | ![The page stopped halfway, asking for the password](docs/password.webp) |
| Drag a file to the very corner and the page lifts to take it | Locked, the page stops halfway and asks |
| ![Files and folders under the fold](docs/open.webp) | ![The menu of the drawer](docs/menu.webp) |
| Files and folders on a grid | Right click to create, paste and set it up |

## Use

**To open it, put the pointer right in the top-right corner, double-click, keep the second click held and drag down.** On a touchpad, double-tap without lifting your finger the second time, and slide. With a mouse, a single click held is enough too.

| Do this | And |
| --- | --- |
| Double-click the corner, hold and drag | The page folds, following the pointer. Pull a little for the newest files, all the way down for everything |
| Drag the page back to the corner, or `Esc` | Closes **and locks** |
| Hold the page still for half a second (its edge lights up), then drag it back | Closes, with **10 minutes** without a password |
| Drag files or folders to the corner | They are encrypted and the originals deleted |
| Drag an image or a link from the browser | Downloads it straight into the drawer |
| `Ctrl+V` with the page open | Stores the image or text on the clipboard |
| Double click a file | Opens it in its app. What you save goes back into the drawer |
| Double click a folder, or _Back_ | Goes in, or up a level |
| Drag an item | Places it on the grid, or moves it into a folder. Off the fold, it drops into other apps |
| Right click a file | Open, restore to where it came from, delete |
| Right click the empty part | New folder, text document or note, paste, change the password, and choose whether the fold shows your windows or only the wallpaper |

Locking the screen or logging out always locks the drawer. Save your open files first: once the drawer is locked, its copies in memory are gone, and what an app saves later may be lost. New files saved next to an opened one go into the drawer when it locks, including the temporary ones an app leaves there.

### From the terminal

```bash
oma-gami put file.pdf             # encrypt it and delete the original (--keep to keep it)
echo hello | oma-gami put - --name note.txt
oma-gami put-url https://…        # download straight into the drawer
oma-gami paste                    # what is on the clipboard
oma-gami capture                  # a region of the screen
oma-gami unlock                   # then: list, open ID, restore ID, delete ID, mkdir NAME, move ID… --to ID
oma-gami lock
oma-gami passwd                   # change the password
```

`oma-gami --help` lists the rest.

## What it protects, and what it does not

- Files are encrypted to a public key; the private key is encrypted with your password (scrypt). The store holds only random names, and sizes are padded. Anyone with access to the disk can tell there is something encrypted, not what.
- While the drawer is unlocked, the key and the files you open are in `$XDG_RUNTIME_DIR`, in memory. Locking wipes them. Programs running as you can read them until then, and if the computer runs short of memory or hibernates, the system may write them to swap; full-disk encryption covers that.
- **Snapshots.** A file that was already on your disk may remain in older btrfs snapshots after it is moved into the drawer. Pasting, dragging from the browser and direct screenshots never touch the disk, so use those for what matters most. Snapshots that include `/var/lib` may also keep the old key after you change the password, and the old password still opens it.
- SSDs and btrfs give no guarantee of secure deletion, so none is promised.
- Thumbnails and recent-file entries of what goes in are removed. What each app keeps on its own is out of reach.
- Locking deletes a file from memory only once it is safely in the drawer. If the disk is full, what cannot be saved stays encrypted in memory and goes in on the next unlock; if memory is full too, it stays there decrypted and the drawer tells you it did not lock fully. A restart before you unlock again loses it.
- It has had no independent audit. Keep a backup of anything you cannot lose.

## Uninstall

```bash
oma-gami uninstall
```

Removes the command, the screenshot key and its line in `hyprland.lua` if you added them, its settings and the plugin. It asks separately before deleting what is in the drawer, and keeps it unless you say yes, so take your files out first (right click, _Restore_) if you want them back. `age` and the position of your bar stay as they are.

## Files it touches

| Path | When |
| --- | --- |
| `/var/lib/ogm` | Setup. The encrypted store. `OMA_GAMI_STORE` puts it elsewhere |
| `~/.local/bin/oma-gami` | Setup. A link to the command |
| `~/.local/state/oma-gami/settings.json` | Its own settings |
| `~/.config/omarchy/shell.json` | Only if you let setup move the bar, through `omarchy bar position` |
| `~/.config/hypr/oma-gami.lua` and one `require` line in `hyprland.lua` | Only if you accept the screenshot key |
| `~/.cache/thumbnails`, `~/.local/share/recently-used.xbel` | Removes the traces of files that go into the drawer |

## Development

```bash
python3 -m unittest discover -s tests                       # backend, with a stand-in for age
OMA_GAMI_REAL_AGE=1 python3 -m unittest discover -s tests   # with the real one
node tests/geometry.test.mjs && node tests/layout.test.mjs  # the fold and the grid
```

`Service.qml` holds the state and gestures, `Corner.qml` the windows of each screen, `Drawer.qml` the fold (two clipped half-planes and a reflection, no shaders) and `bin/oma-gami` the encryption, in standard-library Python. If you link a checkout into the plugins folder, run `omarchy-restart-shell` after changing the QML.

## Credits

The idea of folding the desktop comes from **FoldStash**, an app for Windows in the Microsoft Store, which I saw in [this post by @oBasim](https://x.com/oBasim/status/2133567296522293342). oma-gami is written from scratch for Omarchy, uses none of its code or artwork and is not affiliated with it.

The name is Omarchy + _origami_.

## License

[MIT](LICENSE)
