# WhitePS3Fix

A small program that patches **your own** Final Fantasy XIII ISO for the PlayStation 3. It reads your ISO, writes a new, patched one beside it and leaves yours unchanged. Windows, macOS and Linux.

| Option | Choices |
|---|---|
| Frame rate | **60 FPS**, or **30 FPS** as in the original |
| Resolution of the 3D scene | **576p** (1024x576), or **720p** (1280x720) as in the original. Menus and the HUD stay as they are |
| Anti-aliasing | Off, 2x, **4x** (as in the original) |
| Create | a whole **patched ISO**, or **only the patched EBOOT.BIN** (8 MB): the one file that changes, for a game that lies unpacked in a folder |
| FPS counter | off, or on in the corner of the picture |

Every frame rate goes with every resolution. *Fake Update* (an update for the game on disc) is shown in the window but not available yet.

## What to expect

- **60 FPS is a target, not a promise.** At 576p quiet areas run at 60; areas with many enemies are around 50 to 60, battles with heavy effects can go lower.
- **60 FPS at 720p** is there if you prefer the sharper picture, but the graphics chip has over half as many pixels again to draw: expect it to stay well below 60 in many places.
- At 60 FPS the picture can tear when a frame is late. At 30 FPS it does not.
- The patch also makes the game's own code cheaper at every setting. Small differences in brightness of a few pixels are possible.
- This is version 1. The changes were developed and played on a real PS3 (HEN), mostly at 60 FPS, 576p, 4x. The other combinations have been started in an emulator, not played through on a console. Keep a copy of your saves, and please report problems.

## What you need

- A PS3 that can play backups of your own discs (custom firmware or HEN).
- Final Fantasy XIII, the **American or the European version 1.00** (both discs hold the same game program). The program checks it and says so if it is another one, such as the Japanese one.
  - A *decrypted* ISO works as it is.
  - An *encrypted* ISO (a raw dump) also needs its disc key: 32 hex digits, or the `.dkey` file. The new ISO is decrypted.
  - A game *unpacked into a folder* (with `PS3_GAME` in it) works too: drop the folder on the window. You get a patched `EBOOT.BIN` beside that folder.
- Your PS3 keys file: the file `keys` in scetool's format with the `ldr_curves` file in the same folder. The game's program inside an ISO is always encrypted and signed; the keys are needed to unpack it and to sign the patched one. **This project contains no keys and no part of the game, and cannot help you find either.**
- For a patched ISO: free space for a second one (about 45 GB), not on a FAT32 disk.

## Use

Start it, choose the ISO (or an `EBOOT.BIN`, or drop the folder of an unpacked game) and the keys file, pick the options, press **Create Patched ISO**. Then play the new ISO as you play your other one. Your saves work with both.

For only the EBOOT.BIN: put it in place of the game's own in `PS3_GAME/USRDIR/`, and keep the old one.

macOS: the app is not signed by Apple; the first time, right-click it and choose Open.
Linux: `chmod +x WhitePS3Fix_linux`. The Browse buttons use zenity, kdialog or yad; without them type the path or drop the file on the window.

Without the window:

```
WhitePS3Fix GAME.iso NEW.iso --keys keys --fps 60 --res 576 --aa 4 [--counter] [--disc-key KEY]
WhitePS3Fix GAME.iso EBOOT.BIN --eboot --keys keys --fps 60 --res 576 --aa 4
WhitePS3Fix GAME_FOLDER EBOOT.BIN --eboot --keys keys --fps 60 --res 576 --aa 4
```

## How it works

`patches/` holds the difference between the original program and the patched one: only what is new, the rest is copied from your ISO while patching. Before anything is written the program inside your ISO is compared with the one the patch was made for (SHA-256), and the finished ISO is read back and compared.

`src/fix` does the work (ISO, program file, signature, patch), `src` is the window, `tools/mkpatch` makes the patches.

## Build

`sh build.sh` (Linux, macOS) or `build.bat` (Windows), with [Odin](https://odin-lang.org) dev-2026-12 or newer.

## License

[Unlicense](LICENSE). The font is Noto Sans JP ([OFL](assets/font-license-OFL.txt)); the window is drawn with [raylib](https://www.raylib.com) (zlib license). Not affiliated with Square Enix or Sony.
