# Provenance

How the shipped DSperate binary is produced, and what it is linked against.
Everything here is measured from the build, not from memory.

## Source

| | |
| --- | --- |
| Upstream | `https://github.com/beebono/DSperate.git` |
| Tag | `v4.6.0` |
| Commit | `6e87946d10732cd6d56b6399bdf4d53029086b42` |
| Licence | GPL-3.0-or-later (`LICENSE`) |
| Vulkan headers | `https://github.com/KhronosGroup/Vulkan-Headers.git` `v1.4.321` (`2cd90f9d20df57eac214c148f3aed885372ddcfe`), build-time only, Apache-2.0 OR MIT |
| Patches | `patches/0001-pak-cache-and-archive-policy.patch`, `patches/0002-firmware-override-durability.patch`, `patches/0003-lid-resume-no-fabricated-close.patch`, `patches/0004-deterministic-version.patch`, `patches/0005-dsperate-ra-account-adapter.patch` and `patches/0006-hotkey-layout-stays-per-game.patch` (sha256-locked; see below) |

## Patches

The six patches are locked by sha256 in `upstream.lock.json`; the build
applies them in order and refuses a patch whose hash differs.

Reviewed against [upstream v4.6.0](https://github.com/beebono/DSperate/releases/tag/v4.6.0)
on 2026-12-19, by rebasing the five patches from v3.5.0 onto v4.6.0 as commits
(238 upstream commits, v4.0.0 to v4.6.0). 0003 and 0004 applied unchanged; 0001
and 0005 needed a hand resolution, most of 0002 was dropped, and 0006 is new:

| Patch | Decision |
| --- | --- |
| 0001 archive/cache policy | Keep and rebase. v4.2.0 can unpack a zipped game straight into memory (`cart.cache = off`), which does not replace any of it: that is off by default, it falls back to the same on-disk cache when less than 256 MB would be left free, and then upstream still prefers a `.dsperate` directory beside the ROM. The single-entry rule, the unsafe-path check and `--inspect-cart` are still absent upstream. |
| 0002 firmware override | Shrunk and renamed (it was `0002-save-durability`). v4.0.0 added upstream's own `write_file_atomic` (`src/core/safe_file.h`): a checked write, `fsync`, checked close and rename, and then an `fsync` of the directory, which the patch's helper never had. Battery saves, slot-2 GBA saves, save states and the settings files all use it, and a failed write is also reported on screen, so the patch's helper and its three call sites are gone. `NDS::save_firmware_override` does not use it and still renames without checking the final flush and close; that hunk stays. |
| 0003 lid/resume | Keep. Applies unchanged: `src/frontend/sdl/lid.cpp` did not move. |
| 0004 deterministic `--version` | Keep. Applies unchanged; `cmake/version.cmake` did not move. |
| 0005 Leaf account adapter | Keep and rebase. Two conflicts, both with new upstream lines beside the patch's: the start of `run()` and the list of keys the command line may set. Since v4.4.1 upstream can call `run()` again in the same process (POWER CYCLE, SWAP TO DS / DSi and a game picked from its list). The adapter captures and imports the account once per process, so a second pass neither reads the environment again nor repeats a login: a session that reused its stored token signs in again, and one that had just imported a new account plays on signed out until the next launch. Those rows need `loader.console`, which the pak leaves off. The adapter also takes upstream's new Lite profile (`ui.profile = lite`), which pins achievements off, as the player's own "off". |
| 0006 hotkey layout | New. v4.6.0 made the layout hotkeys write where the menu's **SAVE TO** row says, which is the shared config unless the player changes it. DSperate TATE's per-game file always sets the layout and wins over the shared one, so TATE would forget a layout picked with the hotkey and plain DSperate would start in it. A key the game's own file already sets now stays in that file; everything else follows upstream. The wrapper seeds TATE's file with the main screen for the same reason. |

`standalone/patches/0001-pak-cache-and-archive-policy.patch` adds the pak's
archive policy.

It adds three opt-in command-line flags and the two settings behind them:

- `--cache-root-only` (`[cart] cache_root_only`): a configured `paths.cache` is
  the only place a deflated archive may be unpacked, never a `.dsperate`
  directory beside a writable ROM. The pak pins the cache to
  `$USERDATA_PATH/dsperate/cache/<key>/`.
- `--single-rom` (`[cart] single_nds`): refuse an archive that holds more than
  one eligible image entry instead of picking one by game database and
  revision. The pak wants one unambiguous game per archive.
- `--inspect-cart FILE`: print `kind`, `extract`, `bytes` and `entry` for a
  cartridge and exit without booting anything, or exit non-zero with the reason
  on stderr. The wrapper sizes and bounds its cache with this and refuses an
  unreadable archive before a window opens.

The same patch rejects an image entry whose name is absolute or carries a `..`
component. Upstream already refuses encryption, zip64 and unknown compression;
this closes the remaining path-shaped case, and the extraction target was never
derived from the entry name in any case.

`standalone/patches/0004-deterministic-version.patch` makes `--version` report
the lock's release tag and commit. Upstream's generator takes the tag from
`git describe` and the commit from `git rev-parse`, so a corresponding-source
archive without git says `unknown` and a patched checkout says `<hash>-dirty`.
The patch prefers `DSPERATE_LOCK_VERSION` and `DSPERATE_LOCK_COMMIT`, which
`build-in-container.sh` exports from the lock, and leaves ordinary git
development unchanged.

`standalone/patches/0005-dsperate-ra-account-adapter.patch` makes DSperate use
the RetroAchievements account saved in Leaf. It adds three files under
`src/cheevos/` and small hooks in the achievement client and the SDL frontend:

- `ra_account_contract.cpp` and `ra_account.h`: the contract classifier, the
  revision marker (`.umrk-ra-account`) and the transition table, the same logic
  as the Flycast consumer and the leaf-contracts reference.
  `make test-ra-account` replays the pinned leaf-contracts fixtures through
  this classifier.
- `ra_account_bridge.cpp`: captures `UMRK_RA_ACCOUNT_*` (and a leaked
  `JAWAKA_CHEEVOS_*` pair) into private memory and unsets them as the first
  thing the frontend does. It picks the transition, writes the marker as
  pending before a login, and hands the password to the native rcheevos login
  once. A verified token goes through the adapter's own checked writer: a
  0600 temporary in the same directory, then write, `fsync`, close and rename,
  each checked. Only after that does the marker become accepted. Any failure
  leaves the previous files in place and keeps the revision pending.
- An explicit `cheevos.enabled = false` (global or per-game INI) or
  `--no-cheevos` is decided before the handoff is consumed and wins over the
  managed account. The handoff is still captured and scrubbed, but nothing
  signs in and neither the marker nor the token is touched.
- Bridge failures are queued as notices that the achievement client drains
  into its own pop-up queue, the path upstream's sign-in failure uses. The
  frontend shows them even with `cheevos.toasts` off.
- Unmanaged launches keep upstream behavior: a menu sign-in lasts for the
  session and is not written anywhere. Upstream reads
  `<Config::dir()>/cheevos.token` but never writes one, and the Leaf wrapper
  gives every game its own `XDG_CONFIG_HOME`, so persisting there would
  scatter tokens across per-game directories.
- The account page says `MANAGED BY LEAF`, offers no manual sign-in for a
  managed account, and keeps its sign-out session-only.

The wrapper passes the managed directory as `--managed-account-dir`
(`$USERDATA_PATH/dsperate/retroachievements`). It copies and unsets the
snapshot before any helper runs and restores it only for the emulator's
`exec`. It passes a leaked RetroArch pair on by presence only, never by value.

`standalone/patches/0006-hotkey-layout-stays-per-game.patch` changes where one
setting is stored, and only for a key the game's own file already has.

The cache-root and single-ROM policies default off. Unsafe archive entry
names are rejected regardless of those flags.

`standalone/patches/0003-lid-resume-no-fabricated-close.patch` stops the
host-resume lid pulse from fabricating a close on a device with no lid switch
(the MLP1). Upstream pulses the emulated lid whenever the clocks show a suspend
it did not see, which on these devices is every resume. A game that blanks its
screens on lid-close and restores them only on an open it saw coming (Contra 4)
then stays black; emulation, audio and input all keep running. The pulse now
fires only for a lid already believed closed, so with no switch nothing happens
and the screens survive a resume. Since v3.0.4 upstream also resyncs the DS
clock from the host clock when the lid opens. With no close there is no open
either, so on the MLP1 the DS clock still runs behind by the length of a
suspend, as it did in 3.0.3.

`standalone/patches/0002-firmware-override-durability.patch` checks the final
flush and close of the firmware-settings override (`firmware.ovr`) before it
replaces the previous one. A buffered write on a full or read-only card can
report success and still never reach the disk, and upstream would then rename
the short file over the good one. Battery saves, GBA cartridge saves and save
states had the same gap until v4.0.0; upstream's `write_file_atomic` closes it.

Save loading follows upstream. For a known chip, upstream loads the portion
that fits and saves the original mismatched file as `.bak`; for an unknown chip,
a supported save size selects the chip. Since v4.0.0 loading a save state no
longer rewrites the battery save by itself: the game's next save does, and the
file it replaces is kept as `.prestate.bak`. A save that cannot be read stops
the launch instead of starting blank.

v4.1.0 can also use a DraStic `.dsv` or RetroArch `.srm`, found in the saves
folder or beside the ROM. The wrapper names the battery save with `--save`, and
upstream then skips that search, so the pak never offers or writes another
emulator's file. Checked on the MLP1 with made-up DraStic saves beside the ROM,
in `Saves/NDS` and in DraStic's backup folder: none was loaded. The wrapper
copies an old `.dsv` or `.sram` itself, once, when the game has no save yet
(`import_old_save` in `pak/scripts/run.sh`), without the footer. With `--saves`
instead, DSperate used the one beside the ROM, wrote the game's next save into
it and kept its footer, and asked when there was a `.sav` as well; it never looks
in the other two folders.

Upstream v4.6.0 writes state format 4 and reads only format 4
(`src/core/state/state.h`: `FORMAT_VERSION` 4, `OLDEST_READABLE_VERSION` 4),
as every 3.x release did. The chunks grew in ways older states still read:
v3.1.0 saves the 3D geometry engine's busy timing (an older
state loads as idle) and the bytes an analog patch replaced (an optional chunk).
States written by DSperate 2.x are format 3, and 3.x refuses them with a message
instead of loading them. Battery saves are unaffected: the save-chip handling,
the `.bak` logic and the firmware override format are unchanged, and so are the
state file names, so old states stay on the card untouched.

## Toolchain and flags

Built inside the digest-pinned `xylem-toolchain` image
(`sha256:060271ce8aa5d90043ed1b753da5c76e459d2fbd28628a4bfa96e0ae7eff40e7`),
whose GCC 15.2.0, glibc 2.42 and libraries come from the same Buildroot as
xylem, Leaf's own OS. The cross prefix is `aarch64-buildroot-linux-gnu` and the
target sysroot `/opt/xylem-toolchain/aarch64-buildroot-linux-gnu/sysroot`. A
binary built here does not run on the MLP1's stock LoongOS: it needs
`CXXABI_1.3.15` from libstdc++, and stock's comes from GCC 12.3 and stops at
1.3.13. DSperate 3.5.0 and older were built with `mlp1-toolchain` and do run
there.

CMake configuration (see `standalone/build-in-container.sh`):

| Setting | Value | Why |
| --- | --- | --- |
| `CMAKE_SYSTEM_PROCESSOR` | `aarch64` | selects the AArch64 JIT and NEON kernels |
| `CMAKE_BUILD_TYPE` | `RelWithDebInfo` | upstream's default until v3.4.1, which made `Release` the default; kept so that this bump changes the source and not the optimisation level. Debug info is stripped from the artifact |
| `DSPERATE_TESTS` | `OFF` | no test binaries ship |
| `DSPERATE_HEADLESS` | `OFF` | the measurement harness does not ship |
| `DSPERATE_CHEEVOS` | `ON` | upstream default; libcurl is `dlopen`ed at runtime, not linked |
| `DSPERATE_NET` | `ON` | upstream default; vendored ENet and libslirp are linked statically; network sessions default off |
| `DSPERATE_WAYLAND` | `ON` | build the Wayland dmabuf tier; the build fails rather than substituting the stub |
| `DSPERATE_VULKAN` | `ON` | build the Vulkan presenter and the optional GPU 3D raster (see below) |
| `DSPERATE_VULKAN_INCLUDE` | `/vulkan-include` | the pinned Khronos headers, named outright so a toolchain bump can't change them; the build fails if the presenter is not enabled |
| `DSPERATE_CHEEVOS_VERSION` | `4.6.0` | passed explicitly; a shallow checkout has no tags for upstream's `git describe` fallback |
| `DSPERATE_PGO` | `use` | consume the pak's own trained aarch64 profile (see below) |
| `DSPERATE_PGO_DIR` | `/standalone/pgo/aarch64` | the locked profile; `build-dsperate.sh` verifies its sha256 before the build |
| `DSPERATE_PGO_STRICT` | `ON` | keeps GCC's missing-profile and coverage-mismatch warnings; the build counts them and fails (see below) |

`SOURCE_DATE_EPOCH` is the pinned commit's committer timestamp
(`1797192975`). `DSPERATE_LOCK_VERSION=v4.6.0` and
`DSPERATE_LOCK_COMMIT=6e87946` are exported from the lock so `--version` is
deterministic.

### Presenters

v3 scales and composes the picture off the CPU into the scanout buffer
(`video.gpu_present`, on by default) with Vulkan: a render pass on the scanout
buffer (vertex and fragment shaders, shipped precompiled in the source tree),
since v3.0.5. v3.5.0 removed the second presenter, the Rockchip RGA through
V4L2 mem2mem, which declined on the MLP1 anyway (the stock kernel exposes the
RGA only as the vendor `/dev/rga`, not as a V4L2 node). `video.gpu_present` is
now on or off, and `rga` or `vulkan` in an older config read as on.

- The Vulkan presenter is what runs on the MLP1. Upstream compiles it, and the
  optional GPU 3D raster, only when it finds `vulkan/vulkan.h`, and otherwise
  builds stubs that decline. The
  build fetches the Khronos headers pinned in the lock (`vulkan_headers`, the
  same release PPSSPP 1.20.4 vendors) by commit, mounts them at
  `/vulkan-include`, and fails if the presenter is not enabled. Nothing links
  `libvulkan`: the binary loads the device's loader with `dlopen`, and with it
  the stock Mali driver. The log says
  `video: GPU present on Mali-G52 ... (dma-buf import, dmabuf scanout)`.
  Since v3.4.0 bilinear scaling, the seam blends, the chunky cells and colour
  correction (`video.colour`) all work on it.
- GPU 3D (`video.gpu3d`) stays off, upstream's default; the CPU raster remains
  the exact reference. A player can turn it on per game, and since v3.5.0 draw
  the 3D at up to 2x or 4x (`video.gpu3d_scale`). v3.2.0 added an OpenGL ES
  3.1 raster for devices without Vulkan; it is built (`DSPERATE_GLES`,
  upstream's default, `dlopen`ing `libEGL` and `libGLESv2` with no headers), and
  on the MLP1 the Vulkan raster opens first.
- The DSperate TATE core sets `DS_ROTATE=270`. The Vulkan presenter turns the
  picture in the same pass, and so does the CPU scanline path it falls back to.

The presenter decides one game in the qualification set. Measured with 3.0.3's
compute-pass presenter on the MLP1 at the normal 60 fps cap through real Leaf
launches (frames 900 to 2400 of a boot with no input, two passes): Golden Sun:
Dark Dawn holds 100% speed with
5 of 3,000 frames over the 16.7 ms budget, against 91.8% speed and 958 frames
over with the presenter off. New Super Mario Bros., Spirit Tracks and Mario
Kart DS hold full speed either way. Leaf's g29p1 Mali driver, which PPSSPP
uses, measured the same as the stock driver for the presenter, so the pak
does not load it.

The wrapper names no video sink. With `SDL_VIDEODRIVER=wayland`, DSperate
skips the direct-panel tiers and tries the Wayland dmabuf sink. Since v3.5.0
the next step is the SDL renderer, now drawing on its own present thread, and
the window surface only for a turned picture. Up to 3.0.5 it was the window
surface; the renderer came after it and could not take over a window a failed
dmabuf attempt had used, so a launch that reached it exited. Checked on the MLP1 on
2026-11-20 with upstream's `DS_DMABUF_FAIL_AFTER` test switch, through real
Leaf launches of Super Mario 64 DS: with no dmabuf at all DSperate fell back to
the OpenGL ES 2 renderer on the present thread and ran its 900 frames with 3
of 600 over budget; failing after two buffers, it kept the two and stayed on
the Vulkan present; TATE with no dmabuf fell back to the window surface with
the picture turned.

The wrapper names a dmabuf heap, with `DS_DMA_HEAP=system-uncached`, only where
`/dev/dma_heap/system-uncached` exists. That heap is a vendor kernel's. xylem's
mainline kernel has `system` and CMA, and a heap named in `DS_DMA_HEAP` is the
only one DSperate tries, so naming one that is missing fails every allocation
and drops the picture to the SDL renderer. With none named, DSperate ranks the
heaps itself: it asks the display controller whether it can scan out plain
system pages, and takes the `system` heap first where it can. On a vendor kernel
the name still matters: DSperate would prefer a CMA pool that page cache usually
fills (on the MLP1's stock kernel, 16 MB for four or five panel-sized buffers).

Checked on an MLP1 on xylem 0.2.1.1 on 2026-12-19, through real Leaf launches:
the log says `dmabuf: 960x720, 5 buffers (13.2 MiB) from /dev/dma_heap/system`
and `GPU present on Mali-G52 ... (dma-buf import, dmabuf scanout)`, with `rot 0`
for DSperate and `rot 270` for TATE. With 3.5.0's launcher, which names
`system-uncached` regardless, the same binary logs `no usable dmabuf source` and
draws through the OpenGL ES 2 renderer: in one pass of Golden Sun: Dark Dawn
71 of 1,500 frames then went over budget once the present is counted, against 0
and 1 in two passes with the heap left to DSperate.

v4.6.0 counts the frames the compositor never showed. In Spirit Tracks that is
92 to 109 of 1,500, replaced by the next frame before a refresh. 3.5.0 does not
count them, but it commits frames just as unevenly: from both versions' Wayland
logs, 133 to 140 of 1,500 commits are followed by another within one refresh
for 3.5.0 and 142 to 143 for 4.6.0.

### Sound

v4.6.0 writes to ALSA itself when SDL's audio driver is ALSA, which it is on
xylem (its SDL has no PulseAudio driver). xylem's default ALSA device is
PulseAudio's plugin, and through it that path plays silence: ten seconds
recorded from the output's monitor during New Super Mario Bros. held no sound at
all, PulseAudio reported 0 ms buffered throughout, and DSperate saw an empty
queue on every frame. The wrapper sets upstream's `DS_AUDIO_SDL=1`, which keeps
SDL's own device: the same recording then has normal sound with no gaps, and 75
to 110 ms stay buffered, as with 3.5.0.

## Profile-guided optimisation

The build consumes a PGO profile trained with **this same toolchain** (Buildroot
GCC 15.2.0) and these same flags, against the patched v4.6.0 source. Upstream
ships profiles for other GCC versions only (15.1.0, for OSperate's image, is
the nearest); CMake's fingerprint check refuses those, and a `.gcda` is
bound to the compiler that wrote it, so they cannot be used here. A profile is
also bound to its source: every upstream bump needs a new one.

`make pgo-train` (`standalone/pgo-train.sh`) produces it:

- `build-dsperate.sh` prepares the pinned commit with the locked patches, the
  same tree the release builds;
- inside the pinned image, `pgo-train-in-container.sh` turns the lock's own
  CMake flags into an instrumented headless build (`-DDSPERATE_PGO=generate`,
  `-DDSPERATE_HEADLESS=ON`), so its `pgo-fingerprint` is the release build's
  (`2d5b3612aed850a92b53fb7b5d6b66a07e42e61c` for this revision). The image is
  aarch64, so the binary runs natively on an arm64 Docker host, through the
  SDK's own loader and libraries: the image's distribution has an older glibc;
- it runs ten scenes with the real BIOS and firmware. Nine are upstream's: five
  recorded replays (`mlbis sm64 etody dbori meteos`), three boots from frame 0
  (`gsdd st nsmb`) and `ghontour`, Guitar Hero: On Tour mid-song from
  upstream's save state, with the Guitar Grip in slot 2. The tenth is the pak's
  own boot, `mkds` (Mario Kart DS, 2400 frames, see below). Since v4.0.0
  upstream runs five of its scenes a second time through the GPU 3D route
  (`gpu-gsdd gpu-st gpu-nsmb gpu-sm64 gpu-dbori`), with a raster that draws
  nothing; the pak does the same, so a player who turns GPU 3D on doesn't run
  code the compiler took for cold. The MANIFEST records only the scenes that
  ran. All fifteen runs did for this profile (MANIFEST date 2026-12-19T20:17Z),
  with the same ROMs and BIOS as the 3.5.0 profile. `ghontour` needs the exact
  image upstream recorded the state with, since a state refuses another ROM
  image: the USA dump RetroAchievements lists as `Guitar Hero - On Tour
  (Control)` (SHA-1 `7b5abe0b...`). Upstream's two DSi scenes need DSi dumps and
  are not trained;
- the `.gcda` files, the `MANIFEST`, and a sha256 over the whole directory are
  written to `standalone/pgo/aarch64` and the lock. The build refuses a profile
  whose directory hash does not match the lock, and CMake refuses one whose
  compiler or flags (the MANIFEST fingerprint) do not match the build.

The ROMs and BIOS stay outside the repository; `DS_ROMS` and `DS_BIOS` name
them.

Verification is part of every build. The release build itself runs with
`-DDSPERATE_PGO_STRICT=ON`, and `build-in-container.sh` counts the warnings the
same way upstream's `tools/pgo_refresh.sh` does: it fails if any object outside
the never-trained groups (the SDL frontend and the code only it uses: the
windowless video library, the menu translations, slot 2's GBA-cart
compatibility table behind the game picker and the console's output stage behind
`audio.hw_filter`; the DSi owner-settings sync; rcheevos and the achievement code,
the standalone tools, miniz, the reference kernels) has no profile, if any
function's control flow no longer matches its profile, or if no strict warning
appears at all. The output stage and the settings sync are new in v4.0.2 and
v4.0.3, and upstream's own list names them too. The current build reports 69
objects without a profile, all in those groups, and 0 mismatches.
The strict flags are warning switches only; the binary is byte-identical to the non-strict
build. `make test-pgo` checks, without a build or a device, that the profile
directory, its MANIFEST and the build flags match the lock. Two clean
`FORCE=1` builds with the locked profile agree byte for byte.

### Why the pak adds a Mario Kart DS scene

Measured on the MLP1 on 2026-10-27 through real Leaf launches, at the 60 fps
cap over frames 900 to 2400 of Mario Kart DS's boot with no input, the build
trained on upstream's eight scenes alone went over the 16.7 ms frame budget in
bursts: 4 of 11 runs had 244 to 367 of 1,500 frames over, 8.6% in all. Built
with the same flags and no profile, v3.0.3 and v3.0.5 both stayed at 0.8% to
0.9% over in 28 runs, so the profile caused it, not a source change; the
presenter did not either (turning it off was worse). Dropping the profile is no
fix: without it New Super Mario Bros., Golden Sun: Dark Dawn and Spirit Tracks
spend 10% to 13% more time emulating each frame.

With `mkds` trained, alternating with the eight-scene build on the same device
(eight runs each for Mario Kart DS, three for the others): Mario Kart DS 1.0%
over (worst run 46 frames) against 3.6%, New Super Mario Bros. and Golden Sun:
Dark Dawn unchanged at 0.0% and 0.2%, Spirit Tracks 3.4% against 5.9%. Spirit
Tracks varies from run to run on the same build (1.2% to 6.0% across these
sessions). The scene trains on the same attract-mode race that was measured; a
race played with input has not been measured.

The scene stays for 4.6.0, whose numbers are in the README. For 3.5.0, measured on 2026-11-20 the same way, alternating
with the published 3.0.5 (five runs each): 3.5.0 held Mario Kart DS at 0.3%
over (worst run 7 frames), against 3.0.5's 3.9%, one of whose runs again went
over in a burst (249 frames).

## Archives

`make dist-pakrat` and `make dist-source` write the pak ZIP and the
corresponding-source tarball with `scripts/make-archive.py`, run inside the
same pinned image so the Python and zlib doing the compression are fixed.
Entries are sorted, every timestamp is `SOURCE_DATE_EPOCH`, owner and group are
0 with no names, modes are 0755 or 0644, the ZIP has no extra fields and the
gzip header has no name or timestamp. `make test-archives` builds both twice
with every input's mtime and the umask changed in between and requires the
same sha256. `make test-version` extracts the source archive, rebuilds from it
with no git, and requires the locked binary and `DSperate v4.6.0 (6e87946)`.

## Linkage

`readelf -d` on the stripped artifact reports exactly:

```text
libSDL2-2.0.so.0
libstdc++.so.6
libm.so.6
libgcc_s.so.1
libc.so.6
```

Every one is provided by xylem; the pak bundles no shared libraries. The
artefact is AArch64, stripped, carries no RPATH/RUNPATH and its highest symbol
versions are `GLIBC_2.38`, `GLIBCXX_3.4.30` and `CXXABI_1.3.15` (xylem has glibc
2.42 and GCC 15.2.0's libstdc++).

## Artifacts

| | `bin/dsperate` | `bin/dsperate-notice` |
| --- | --- | --- |
| Source | upstream at the pinned commit, plus the locked patches | `standalone/notice/notice.c` (this repository) |
| Licence | GPL-3.0-or-later | MIT |
| sha256 | `7828a06fe132d8d14eea8a5a1f7def2c886d93573fc04d9407b76fef1694269b` | `8ddab6d8f5ffdd3a509bb8a11fb4cd332f676f3e6044eff8d70d09f2762a7f76` |
| Size | 6,746,888 bytes | 14,224 bytes |
| Reproduced | two clean `FORCE=1` PGO builds agreed byte for byte | `FORCE=1` builds agreed byte for byte |

The notice program is the fullscreen message the wrapper shows when a launch
cannot proceed. It links only SDL2 and SDL_ttf, both provided by xylem, and
resolves the launcher's own font at runtime; the pak bundles neither a library
nor a font. It is verified with the same AArch64/stripped/glibc/allowlist checks
as the emulator (see `build/standalone/verify-notice.txt`).

## The Wayland dmabuf tier is built

xylem's SDL2 2.32.10 is built with its Wayland video driver, and the toolchain
sysroot carries the same build, so `SDL_syswm.h` shows `SDL_SysWMinfo`'s Wayland
fields and DSperate's dmabuf tier compiles with no define of the pak's own. (The
`mlp1-toolchain` sysroot's SDL was KMSDRM-only, and builds up to 3.5.0 passed
`-DSDL_VIDEO_DRIVER_WAYLAND=1` to expose them.) The dmabuf tier loads
`libwayland-client.so.0` with `dlopen` at runtime, so `libwayland` is not a
link-time dependency.

Evidence in the pinned artifact: `strings` shows `zwp_linux_dmabuf_v1`,
`zwp_linux_dmabuf_feedback_v1`, `/dev/dma_heap` and `libwayland-client.so.0`,
and the `NEEDED` set is unchanged from the window-surface-only build. The build
also fails if CMake's Wayland probe or the compilation of `display_wl.cpp`
does not confirm the real tier, so a silently stubbed build cannot ship.

The dmabuf allocation, Weston import, orientation and performance are qualified
on the device separately; the SDL window-surface route remains the fallback.

## Earlier releases (historical)

DSperate 3.0.3 (upstream v3.0.3, `f5fa35e`, binary `62a5f6c7...`, 4,677,384
bytes, the same five patches) was published on 2026-10-13 after MLP1
qualification on 2026-10-10 (see the README). DSperate 3.0.5 (upstream v3.0.5,
`ddf2910`, binary `11124142...`, 4,693,784 bytes, the same five patches, profile
`c3e810f3...` on nine scenes) was checked on an MLP1 on 2026-10-27 (the Mario
Kart DS measurement above, Pak Rat install and update, TATE on the screen and
on a TV) and published the same day.

DSperate 2.1.1 (upstream v2.1.1, `baec965`, the same five patches) was
published on 2026-09-26 after MLP1 qualification from 2026-09-24 to
2026-09-26. Not re-run for 3.0.3, because the code behind them is unchanged
and the host tests replay them: the DraStic fallback while uninstalled, the
account fault rows and the `.7z` refusal. The v2.0.0 release checks below are
retained as history.

Two clean `FORCE=1` builds agreed on both artifact hashes. The SDK, flags and
runtime library allowlist are unchanged. The larger emulator contains the new
DSi core, generated system fonts and vendored networking code. The package
carries FreeBIOS, miniz, rcheevos, ENet, libslirp and both font notices in
`LICENSE-THIRD-PARTY.txt`, copied from the exact pinned source; the complete
corresponding source retains all file-level notices.

Checks passed on 2026-09-17:

- 82 wrapper checks and 14 MLP1 profile checks.
- Seven real-executable archive CLI checks (raw, stored, deflated, ambiguous,
  opt-in selection, unsafe path and malformed ZIP).
- Eight upstream AArch64 tests in the pinned container: `scheduler`,
  `cart_save`, `fastmem`, `spu`, `config`, `input`, `firmware` and `zip`.
- AArch64, stripping, GLIBC ceiling, library allowlist and real Wayland backend.

Run the archive check against a Linux executable with
`python3 tests/test-archive-cli.py /path/to/dsperate`. In the pinned AArch64
container, prefix the executable with the SDK's `lib/ld-linux-aarch64.so.1`
and `--library-path` naming its `lib` and `usr/lib` directories.

The patched v2.0.0 build passed MLP1 launch, controls, save faults, sleep and
sustained pacing checks on 2026-09-17. The locked PGO build was subsequently
installed on the same device; both core pickers, selection persistence after a
device reboot, the visible `.7z` refusal and stick-driven stylus input were
verified there. Local Pak Rat install/reinstall/uninstall passed and preserved
all 35 tested settings, save and state files byte for byte.
DSiWare, NAND/SD persistence and networking are not
qualified Leaf features in that update. The pak version was `2.0.0`.
