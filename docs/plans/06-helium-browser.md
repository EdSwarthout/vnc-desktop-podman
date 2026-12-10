# Helium Browser Plan: `install_browser_helium` `$HOME` installer

> **Status:** Implemented (`container/cli-installers/install_browser_helium`). Tested with
> Helium 0.23.1.1 on amd64 (nested Ubuntu instance) and arm64 (NGC on DGX Spark).

## Context

[Helium](https://helium.computer) ([imputnet/helium-linux](https://github.com/imputnet/helium-linux))
is a Chromium-based browser. The project adds a user-space installer for it alongside the
other `$HOME` GUI installers in `container/cli-installers/`. Every `browser` stage already
copies that folder (`COPY --chmod=755 container/cli-installers/ /usr/local/bin/` in the
deb, fedora, archlinux and nvidia Containerfiles). `.containerignore` allow-lists it, and
`tests/shellcheck.sh` checks it through the `container/cli-installers/*` glob. So no
Containerfile, ignore or CI changes are needed. The installer adds 0 MB to the images and
persists across rebuilds and shared homes.

Upstream release assets (0.23.1.1):
- `helium-<ver>-{x86_64,arm64}_linux.tar.xz` with a detached `.asc` signature, plus
  AppImage and `.deb`. There is no rpm and no SHA256SUMS file. The GitHub API publishes
  `digest: sha256:...` for each asset.
- The tarball's top folder is `helium-<ver>-<arch>_linux/`. It contains `helium`,
  `helium-wrapper` (sets `LD_LIBRARY_PATH`, then execs `helium`), `chrome -> helium`,
  `chromedriver`, `helium.desktop` (`Exec=helium …`, `Icon=helium`) and
  `product_logo_256.png`.
- The tarball is used rather than the AppImage, which needs FUSE inside the container,
  and rather than the `.deb`, so one code path covers every distro.

## Design (as implemented)

Modeled on `install_podman_desktop` and `install_cursor_desktop`:

- **Paths:** `~/.local/opt/helium` (swapped in atomically via `.old`), launcher
  `~/.local/bin/helium`, `~/.local/share/applications/helium.desktop`, and
  `~/.local/share/icons/hicolor/256x256/apps/helium.png`.
- **Source:** GitHub API `releases/latest`, or `releases/tags/$HELIUM_VERSION`. The asset
  is the one matching `^helium-.*-<arch>_linux\.tar\.xz$`, with `x86_64` or `arm64`.
  `HELIUM_TARBALL` sets a direct URL and skips the digest check.
- **Integrity:** the SHA-256 digest from the API is required whenever one is published. The
  GPG signature (`<url>.asc`) is checked against the repo's `pubkey.asc` when `gpg` is
  installed. A valid signature must come from fingerprint
  `BE677C1989D35EAB2C5F26C9351601AD01D6378E`; anything else is a hard failure.
- **Launcher:** `helium-wrapper --no-sandbox --password-store=basic`, with the same
  `setpriv` ambient-caps guard as `install_podman_desktop` (the NET_RAW gotcha).
- **Desktop entry:** upstream `helium.desktop`, with `^Exec=helium` rewritten to the
  launcher (main entry plus the New Window and Incognito actions). A `grep -q` asserts the
  rewrite happened. Helium is not made the default browser.
- **Missing libraries:** `ldd` warns and suggests `vnc-pkg install <pkg>`.
- **`--uninstall`:** removes the app, launcher, desktop entry and icon. It keeps
  `~/.config/net.imput.helium`, including any Widevine module that Helium downloaded.
- **Runs from anywhere:** like every `install_*` script, it makes no assumption about where
  it is installed. It works from `/usr/local/bin`, straight from a checkout, or from a copy.

### Widevine DRM: left to Helium

Helium never installs Widevine by default. Since
[imputnet/helium#3052](https://github.com/imputnet/helium/pull/3052) (2026-12-09), the
first time a site needs DRM it shows an "Install Widevine to play protected content"
prompt (Block / Allow, plus "Block on other sites by default"). On Allow it downloads
the module from Google's component server into `~/.config/net.imput.helium/WidevineCdm/`
and records consent in **Local State** as `helium.widevine_consent`. The browser-wide
"Protected content" setting (`helium.protected_content_enabled`) removes it again. The
installer adds nothing for Widevine; it only mentions the prompt in `--help`.

### Considered: pre-enabling Widevine (not adopted)

The first implementation (commit `4a157e9` on the `helium` branch) had an opt-in
`--widevine` flag (plus `--no-install`) that made DRM work without the prompt:

1. It copied the module bundled with Google Chrome in our `browser` images,
   `/opt/google/chrome/WidevineCdm/{manifest.json,LICENSE,_platform_specific/linux_{x64,arm64}/libwidevinecdm.so}`,
   to `~/.config/net.imput.helium/WidevineCdm/<manifest version>/`. That is the
   component-updater layout.
2. It wrote the Linux hint file `WidevineCdm/latest-component-updated-widevine-cdm` as
   `{"Path": "<version dir>"}`.
3. It set `helium.widevine_consent=true` and `helium.protected_content_enabled=true` in
   Local State with `jq`. It refused to do this while Helium was running, because Helium
   rewrites Local State when it exits. `--uninstall` set consent back to `false`.

What testing showed (Helium 0.23.1.1):
- Without consent, Helium deletes `WidevineCdm/` at startup (`RemoveInstalledFiles()` in
  PR #3052), so copying the module in alone does nothing.
- With consent on amd64, `chrome://components` (read over CDP) listed
  `Widevine Content Decryption Module - Version: 4.10.3112.0` from the seeded copy on two
  launches in a row, starting from a fresh profile.
- On arm64 (DGX Spark), the seeded `linux_arm64` module and the consent survived
  repeated launches. `chrome://components` wasn't read there.

Why it was dropped:
- **Helium's own flow works in our containers.** In `7401-u26-desktops-6902`, clicking
  Allow on <https://bitmovin.com/demos/drm> downloaded the module (with
  `_metadata/verified_contents.json`). Helium's DRM process (`CdmServiceBroker`) then had
  `libwidevinecdm.so` loaded and used about 11 s of CPU, and Bitmovin reported "using
  widevine" on the DASH stream.
- **Consent is deliberate.** Helium's prompt explains the fingerprinting and terms trade-off
  and records per-site choices. Pre-consenting from a script skips that.
- **It depends on Google Chrome being installed.** Chrome is in the Ubuntu, Debian, Fedora and NGC
  `browser` stages but not on Arch, which has Chromium only. The installer should stand alone.
- **It writes Helium's internal prefs,** which aren't a stable interface and may change
  between releases.

## Verification results

- `bash tests/shellcheck.sh`: clean.
- amd64: a fresh install verified both SHA-256 and GPG. `helium --version` printed
  `Helium 0.23.1.1 (Chromium 159.0.8154.58)`, and all three `Exec=` lines were rewritten.
  Re-running upgrades in place; `--uninstall` keeps `~/.config/net.imput.helium`.
- arm64 (spark1-ngc): install, SHA-256 and GPG all passed.
- DRM: Helium's Allow prompt in `7401-u26-desktops-6902` played Bitmovin's Widevine demo
  (see above).
