# Licensing

The components in this repository are not under one licence. Read this before
redistributing the built pak.

| What | Licence | Where |
| --- | --- | --- |
| The DSperate binary (`bin/dsperate`) | **GPL-3.0-or-later** | `DSPERATE-LICENSE.txt`; in the package also `LICENSE-DSPERATE.txt` |
| Third-party code inside DSperate (FreeBIOS, miniz, rcheevos, ENet, libslirp, teakra, FAAD2) | See the upstream component notices | `LICENSE-THIRD-PARTY.txt` in the package; complete notices in the corresponding-source archive |
| FAAD2 (the DSi's AAC decoder) | GPL-2.0-or-later. Code from FAAD2 is copyright (c) Nero AG, www.nero.com | `LICENSE-THIRD-PARTY.txt`; `src/core/dsp/faad2/` in corresponding source |
| Generated DSi system fonts | Noto Sans: OFL 1.1; WenQuanYi Micro Hei: GPL-3+ with font exception | `LICENSE-THIRD-PARTY.txt`; `src/core/io/dsi_font/` in corresponding source |
| This repository's build system, manifest, wrapper, scripts | MIT | `REPO-LICENSE.txt` |
| Pak branding artwork | User-supplied ChatGPT artwork; separate provenance | `pak/art/SOURCE.md` |

DSperate is a clean-room emulator; its own `LICENSE` and `src/core/bios/LICENSE.freebios`
are reproduced by the source this repository builds. The binary links the
device's own shared libraries (SDL2, the C and C++ runtimes) and bundles none of
them. `make dist-source` produces the corresponding source for the exact binary
this pak distributes.

No bundled games, BIOS or firmware dumps are part of this repository or the pak.

## The GPL obligation, concretely

The DSperate binary is GPLv3. Distributing it, which is what installing this pak
does, obliges you to offer the **corresponding source** for that exact binary.

This repository discharges that by construction rather than by promise:

- `standalone/upstream.lock.json` pins the exact upstream DSperate commit and
  the exact build flags.
- `standalone/build-dsperate.sh` rebuilds that source with a digest-pinned
  toolchain image and refuses to package an artifact whose sha256 does not
  match its lock.
- `make dist-source` produces an archive to publish **alongside** the pak: the
  patched DSperate tree, notice-program source, build scripts, toolchain
  configuration, wrapper, metadata and licence notices (and the locked PGO
  profile when the lock uses one).

If you fork this repository and change a pin, republish the source for your pin:
the obligation follows the binary you distributed, not the one upstream
currently builds.

Leaf's separate constraints on which emulators may ship in a release image are a
different question and do not discharge this one.
