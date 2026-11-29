# Changelog

Notable changes for *The Legend of Zelda: Twilight Princess HD* (`TPHDRecomp`).

## v0.1.0

Initial **Windows x86-64** portable preview release.

### Supported & verified

- **Boot, menus & languages**: Title / File Select (`F_SP102`), opening sequence (`F_SP108`, `F_SP104`), Wii U Collection menu (`Save Game` / `Options`), GamePad Items grid + TV pause notice, and automatic detection of all 6 USA disc languages from `content/res/Msg*` (Japanese, English, French, German, Italian, Spanish).
- **Gameplay & saves**: Ordon Village (`F_SP103`) and Ordon Woods (`F_SP104`) stage transitions, Link movement, and Quest Log saving / reloading (`ZTP00.dat`).
- **Rendering, input & UI**: Vulkan renderer (`1x`–`3x` internal resolution, dynamic resolution, scRGB HDR, anisotropic filtering, FXAA, smooth/sharp/integer scaling, GamePad separate window / PiP / Off-TV toggle), SDL3 keyboard + gamepad input with rebinding, `F10` screenshots, and the Settings overlay (`Esc` / `F1` / `Home` / hold `Select`).
- **Windows portable setup & launcher**: Self-contained `Twilight Princess HD.exe` GUI/console installer + bundled `tphd-extract.exe` and embeddable Python (`tools/python`) that translates and links `Zelda.rpx` locally into `data/` without shipping any game files, game code, or keys.

### Not yet ported

- Save states.
- `60` / `120` / `240` fps frame interpolation (runs at native 30 fps unless `TPHD_UNCAPPED=1` is set for debugging).
- Non-Windows release packages (Linux, macOS, Android) and Wind Waker HD mods, world editor, and randomizer tabs (hidden automatically at runtime).
