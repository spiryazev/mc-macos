**English** | [Русский](README.ru.md) | [Кыргызча](README.ky.md)

# Midnight Commander for macOS without Homebrew

A build of [Midnight Commander](https://midnight-commander.org) (mc) for macOS from the official
sources. The resulting mc is a single file that depends only on macOS system libraries:
no Homebrew, no MacPorts, no admin rights. Runs on any Mac with macOS 13 or later, both
Apple Silicon and Intel.

**Download:** [latest release](https://github.com/spiryazev/mc-macos/releases/latest) ·
[mc 4.8.33 (v4.8.33-3)](https://github.com/spiryazev/mc-macos/releases/tag/v4.8.33-3)

## Installing a prebuilt release

1. Download an archive from the [latest release](https://github.com/spiryazev/mc-macos/releases/latest).
   Pick any of the three:

   | Archive | Which Mac |
   |---|---|
   | `mc-<version>-macos-universal.tar.gz` | any: Apple Silicon and Intel |
   | `mc-<version>-macos-arm64.tar.gz` | Apple Silicon only (M1 and later), smaller |
   | `mc-<version>-macos-x86_64.tar.gz` | Intel only, smaller |

   `uname -m` tells you which processor you have: `arm64` is Apple Silicon, `x86_64` is Intel.
   If unsure, take universal. The example below uses universal; for another archive, replace
   `universal` in the name.
2. In Terminal (`curl` fetches the same archive without a browser):

   ```bash
   curl -LO https://github.com/spiryazev/mc-macos/releases/latest/download/mc-4.8.33-macos-universal.tar.gz
   tar xzf mc-4.8.33-macos-universal.tar.gz
   cd mc-4.8.33-macos-universal
   ./install.sh
   ```

3. Open a new Terminal window and type `mc`.

The installer puts mc into `~/.local/opt/mc` (another folder: `./install.sh /path`), creates
`mc`, `mcedit`, `mcview`, `mcdiff` links in `~/.local/bin`, and adds that directory to `PATH`
plus an `mc` alias to `~/.bash_profile` (and to `~/.zshrc`, if it exists). With the alias, when
you quit mc the shell stays in the directory that was open in mc. To leave your profiles
untouched: `MC_NO_PROFILE=1 ./install.sh`. To uninstall: `./uninstall.sh`.

The installer also creates `~/.local/share/mc/bashrc`. Only mc's built-in shell (Ctrl+O) reads
it, so that you get the usual macOS prompt there instead of `bash-3.2$`. Your own `~/.bashrc`
is not modified; if it exists, it is sourced from this file.

## Building it yourself

All you need is **Xcode Command Line Tools** (`xcode-select --install`): compiler, make,
Python 3. The script downloads everything else.

```bash
git clone https://github.com/spiryazev/mc-macos.git
cd mc-macos
./build.sh --universal
```

In 5–10 minutes `dist/` will contain the same three archives as
[Releases](https://github.com/spiryazev/mc-macos/releases): universal, arm64 and x86_64.
Other modes:

| Command | Result |
|---|---|
| `./build.sh` | a package for this Mac's architecture only (twice as fast) |
| `./build.sh --arch x86_64` | an Intel package built on Apple Silicon (or vice versa) |
| `./build.sh --universal` | a package for any Mac (arm64 and x86_64 in one binary) plus separate per-architecture packages |
| `./build.sh --prefix ~/opt/mc` | install mc straight into a folder, no archive |
| `./build.sh --prefix ~/opt/mc --no-patch` | the same, from unmodified mc sources |
| `./build.sh --clean` | remove `build/` with downloads and intermediate files |

The minimum macOS version is set by `MACOSX_DEPLOYMENT_TARGET` (default `13.0`).

### What build.sh does

1. Downloads sources from the official locations and verifies each archive against the SHA256
   in [versions.sh](versions.sh). On mismatch the build stops.
2. Installs meson and ninja into a temporary Python environment inside `build/`. Nothing is
   installed system-wide.
3. Builds statically: **slang** (terminal screen), **glib** (with pcre2 and libffi, pulled in by
   meson), **libintl** from gettext (interface translations), **libssh2** with **OpenSSL**
   (SFTP) and **pkgconf** (build time only).
4. Builds **mc**, checks that the binary links only to system libraries and is signed, and
   packages it together with the installer and licenses.

The other architecture is cross-compiled, so Rosetta is not needed. Per-step logs are in
`build/<architecture>/logs/`.

### Do mc sources need any changes?

Not to build mc: `./build.sh --prefix … --no-patch` builds it without a single change.
The hard part is the dependencies (glib, slang), which macOS lacks without Homebrew.

Two small patches are applied for the archive.

[patches/mc-4.8.33-relocatable.patch](patches/mc-4.8.33-relocatable.patch). Stock mc remembers
its install folder at build time and looks for its files (settings, translations, archive
scripts) only there. With the patch it computes that folder at startup from the location of
its binary (`bin/..`), so the archive can be installed anywhere on any Mac. The patch changes
the six places where mc gets these paths and adds a `mc_reloc_path()` function. Built without
the `MC_RELOC_PREFIX` macro, mc behaves exactly like the original.

[patches/mc-4.8.33-sftp-default-keys.patch](patches/mc-4.8.33-sftp-default-keys.patch) makes SFTP
try the standard keys `~/.ssh/id_ed25519`, `id_ecdsa`, `id_rsa` when neither ssh-agent nor
`IdentityFile` provided a key, as OpenSSH does (see [SFTP](#sftp)).

### Updating versions

Change the version, URL and `SHA256` in [versions.sh](versions.sh). Compute the checksum with
`shasum -a 256 <archive>`. For a new mc version, check that the patches still apply
(`patch -p1 --dry-run`) and rename them for the new version.

## What's included

About 50 interface translations, the built-in shell (Ctrl+O), editor, viewer, file
comparison, browsing archives (tar, cpio and others via extfs), FTP, **SFTP**, access to other
machines via `sh://`.

Not included: X11. The mouse works in xterm mode, which is enough for Terminal.app and iTerm2.

### SFTP

In mc, type `cd sftp://user@host` (or `sftp://user@host:port/path`) on the command line, or
use the **Left/Right → SFTP link...** menu and enter `user@host`. mc reads `~/.ssh/config`
(`Host`, `HostName`, `User`, `Port`, `IdentityFile`) and `~/.ssh/known_hosts` and logs in like
`ssh` does, trying in order:

1. keys from ssh-agent;
2. the key from `IdentityFile` in `~/.ssh/config`;
3. the standard keys `~/.ssh/id_ed25519`, `~/.ssh/id_ecdsa`, `~/.ssh/id_rsa` (added by this
   build's patch; stock mc 4.8.33 skips them and asks for a password). A key the server doesn't
   know is skipped silently; for an encrypted key mc asks for its passphrase;
4. the account password.

On first connect mc offers to add the host key to `known_hosts`.

## Tips

- If Terminal.app's F-keys are taken by the system, press them with Fn, or enable "Use F1, F2,
  etc. keys as standard function keys" in the keyboard settings. Another option: Esc, then a
  digit (Esc 0 = F10).
- If your browser put the downloaded archive in quarantine, `install.sh` removes the flag itself.

## Licenses

The scripts in this repository (`build.sh`, `packaging/`, the patch) are licensed under
GPL-3.0-or-later, like mc itself (see [LICENSE](LICENSE)). The binary statically includes
libraries under their own licenses: slang (GPL-2.0+), glib and libintl (LGPL-2.1+),
pcre2 (BSD), libffi (MIT), libssh2 (BSD-3-Clause), OpenSSL (Apache-2.0). Their texts are in the archive under
`share/doc/mc-macos/licenses/`. This repository with `build.sh` lets you rebuild mc with
modified library versions, as the LGPL requires.

This project is not affiliated with the Midnight Commander authors. Report bugs in this build
here, in [Issues](https://github.com/spiryazev/mc-macos/issues), and bugs in mc itself
[to its tracker](https://github.com/MidnightCommander/mc/issues).
