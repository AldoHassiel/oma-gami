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
| Drag the page back to the corner, or `Esc` | Closes **and locks**, unless you have a file open |
| Drag files or folders to the corner | They are encrypted and the originals deleted |
| Drag an image or a link from the browser | Downloads it straight into the drawer |
| `Ctrl+V` with the page open | Stores the image or text on the clipboard |
| Double click a file | Opens it in its app. What you save goes back into the drawer |
| Double click a folder, or _Back_ | Goes in, or up a level |
| Drag an item | Places it on the grid, or moves it into a folder. Off the fold, it drops into other apps |
| Right click a file | Open, restore to where it came from, delete |
| Right click the empty part | New folder, text document or note, paste, change the password, and choose whether the fold shows your windows or only the wallpaper |

### Files you have open

The drawer does not lock while it can see that an app has one of its files open. The page folds back all the same, and an open padlock stays in the corner with the name of the file. Close the file and the drawer locks by itself within a few seconds. Until then it is **not locked**: anyone can open the corner without the password.

Under the pointer, the padlock offers _Lock anyway_, for when you are in a hurry or it takes a file for open that is not: some apps, like LibreOffice, count until you quit them. What you had not saved in the app may be lost. If the app then cannot save, do not close it: open the file from the drawer again and copy your text over.

Locking the screen, also on suspend, works the same: with nothing open the drawer locks; with files open, what you have saved is stored and everything stays as it was. So close your files before you walk away.

It cannot see every app: those that open files inside a window that was already running, as some code editors do, and Flatpak apps may go unnoticed. The drawer then locks with the file open. What you had saved is stored; the app gets an error if you save again, and nothing decrypted is left behind.

New files saved next to an opened one go into the drawer when it locks, including the temporary ones an app leaves there.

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
- Thumbnails and recent-file entries of what goes in are removed. What each app keeps on its own is out of reach. nvim, for one, keeps a swap file on disk while you edit, and the undo history until the drawer locks. To avoid both for the drawer's files, add this to `~/.config/nvim/init.lua`:

  ```lua
  vim.cmd("autocmd BufReadPre,BufNewFile /run/user/*/.ogm/open/* setlocal noswapfile noundofile")
  ```
- A file is deleted only when the system confirms that no app is writing to it. Where it cannot tell, as on some network folders or with files of another user, the original stays where it was and you are told, so you can delete it yourself.
- Locking finishes or changes nothing. A file leaves memory only once it is safely in the drawer; if one cannot be stored, because the disk is full, say, the drawer stays unlocked with everything in place, tells you and keeps trying.
- What you save in an open file goes into the drawer within a few seconds. Text you have not saved is only in the app, and is lost if you log out or the computer turns off.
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
| `~/.cache/thumbnails`, `~/.local/share/recently-used.xbel`, `~/.local/state/nvim/{undo,backup}` | Removes the traces of files that go into the drawer or are opened from it |

## Development

```bash
python3 -m unittest discover -s tests                       # backend, with a stand-in for age
OMA_GAMI_REAL_AGE=1 python3 -m unittest discover -s tests   # with the real one
node tests/geometry.test.mjs && node tests/layout.test.mjs  # the fold and the grid
```

`Service.qml` holds the state and gestures, `Corner.qml` the windows of each screen, `StillOpen.qml` the padlock, `Drawer.qml` the fold (two clipped half-planes and a reflection, no shaders) and `bin/oma-gami` the encryption, in standard-library Python. If you link a checkout into the plugins folder, run `omarchy-restart-shell` after changing the QML.

## Credits

The idea of folding the desktop comes from **FoldStash**, an app for Windows in the Microsoft Store, which I saw in [this post by @oBasim](https://x.com/oBasim/status/2133567296522293342). oma-gami is written from scratch for Omarchy, uses none of its code or artwork and is not affiliated with it.

The name is Omarchy + _origami_.

## License

[MIT](LICENSE)
