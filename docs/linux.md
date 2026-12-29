# Hover on Linux

Hover runs on Linux in an **X11 session**, on Intel, AMD and ARM computers. The package is for Ubuntu 24.04 and Debian 13, or later:
[Hover-x64.deb](https://github.com/hcompai/hover/releases/latest/download/Hover-x64.deb) for Intel and AMD,
[Hover-arm64.deb](https://github.com/hcompai/hover/releases/latest/download/Hover-arm64.deb) for ARM. In the folder it was downloaded to:

```sh
sudo apt install ./Hover-x64.deb   # or ./Hover-arm64.deb
```

Then open Hover from the applications, or run `hover`.

Hover does not update itself on Linux, and does not say when there is a new version: download the next package and install it in the same way.
Your settings and keys stay. To remove Hover, choose **Uninstall Hover** in its menu to delete what it keeps, then run `sudo apt remove hover`.

## Wayland

Not yet. Wayland does not let a program see the other windows, know where they are, or click on them, and Hover does all three. It says so when it
opens, and does nothing else. Choose a session named “Xorg” or “X11” on the login screen. Recent versions of GNOME no longer have one: use KDE Plasma,
Xfce, Cinnamon or MATE with X11.

## What differs from the Mac

| | On Linux |
|---|---|
| Shortcuts | Ctrl+Super+H to talk, Ctrl+Super+J to type, Ctrl+Shift+. or Esc twice to stop |
| Menu | Right-click the octopus, or its icon in the bar of a desktop that shows them |
| Reading the screen | PaddleOCR, on the computer |
| Reading the controls | AT-SPI, which most GTK and Qt apps answer |
| Voice on the computer | Parakeet, on the processor (660 MB, downloaded when asked) |
| Keys | In the keyring of the desktop (GNOME Keyring or KWallet) |
| Tools Hover makes | Run in a process of their own, without files or network |
| Updates | By hand: install the new package over the old one |

## Without its windows: `hover-run`

For benchmarks, one task from the command line, on the X11 display of `$DISPLAY`:

```sh
HOLO_BASE_URL=http://host:8000/v1 HOVER_AX=on hover-run --task "Open the settings" --seconds 300 --log-dir logs
```

It prints one line of JSON and exits with 0 (completed or answered), 1 (failed, or still asking) or 2 (out of time).

- `--yes` answers yes to every confirmation. Hover may then send, delete or buy: only on a machine that holds nothing real. Without it, they are refused.
- `HOVER_AX=on` reads the apps as Hover does. Without it, Holo has the screenshots only, as for a game, and private windows are **not** hidden from it.
- A browser window is hidden from Holo for its first three seconds, until Hover knows that it is not a private one (`HOVER_AX=on`).

Build it with `scripts/linux/try.sh -c release --product hover-run`. `Tests/Linux/hover-run.sh` tries it on a page of Chromium.

## Build it

Everything needed is in `scripts/linux/Dockerfile`, with a desktop without a screen to try it on.

```sh
docker build -t hover-linux scripts/linux
docker run --rm -v "$PWD":/src -v hover-build:/build -e HOVER_BUILD=/build hover-linux /src/scripts/linux/package.sh
```

The package is then in `build/linux`. Tests, in the container:

```sh
scripts/linux/try.sh --product SelfTest       # then, on a desktop: scripts/linux/desk.sh /build/out/Products/Debug-linux-*/SelfTest
scripts/linux/try.sh --product CompatCheck    # what Linux does for Hover: screen, input, reading, files, network
```

`Tests/Linux/installed.sh` installs the package on a bare system and opens Hover. CI (`.github/workflows/linux.yml`) does all of this on every pull
request, and keeps both packages for 7 days.
