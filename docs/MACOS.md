# Building on macOS

---

## 🚀 Quick Overview

The macOS app lives in [`macos/`](../macos). It is a native Swift/AppKit shell that loads the same
Stremio Web v5 UI as the Windows build and talks to it with the same shell protocol, so the existing
`stremio-web-shell-fixes` UI works unchanged.

| Windows | macOS |
|---|---|
| WebView2 | WKWebView with a transparent background |
| mpv rendering into the HWND (`wid`) | libmpv OpenGL render API (`vo=libmpv`) on a layer behind the web view |
| `stremio-runtime.exe` + `server.js` | Bundled Node.js + `server.js` |
| Tray icon | Menu bar item + app menu |
| File associations / `WM_COPYDATA` | `Info.plist` URL schemes and document types |
| discord-rpc library | Built-in Discord IPC client |

---

## 🛠️ Requirements

- **Operating System**: macOS 11 Big Sur or newer (Intel or Apple Silicon)
- **Tools**: Xcode Command Line Tools (`xcode-select --install`). Full Xcode and Homebrew are not needed.

---

## 📂 Setup Guide

### 1️⃣ **Fetch dependencies**

```bash
cd macos
./fetch-deps.sh
```

This downloads into `macos/vendor/` (git-ignored):

- **libmpv** and its libraries, taken from the official [IINA](https://github.com/iina/iina) release (universal binaries)
- matching **mpv headers**
- **Node.js** LTS from nodejs.org (both architectures, checksums verified, merged with `lipo`)
- Stremio's **server.js** from `dl.strem.io`
- the libraries Nuvio plugins may use, from npm (checksums verified)

### 2️⃣ **Build**

```bash
./build.sh                  # this Mac's architecture
ARCH=universal ./build.sh   # Intel + Apple Silicon
./build.sh dmg              # also build a .dmg
```

The app is written to `macos/build/Stremio Community.app`. The build is ad-hoc signed, so the first
launch of a downloaded copy needs right-click → **Open**.

---

## ✨ MyStremio interface

The app bundles the MyStremio interface, on by default. **MyStremio Interface** in the app or menu bar
menu switches back to the hosted Stremio UI. It lives in `macos/Resources/mystremio/`:

| Folder | Contents |
|---|---|
| `webui/` | Stremio Web 6 with MyStremio's changes (source: `webui-src/`), served from `http://127.0.0.1:11490` |
| `modules/` | Interface modules, loaded in the order listed in `Sources/MyStremio.swift` |
| `plugins/` | Interface, metadata and player plugins, switched in **Settings → MyStremio** |
| `themes/` | The glass theme |
| `portable_config/` | mpv config, scripts and shaders |

- **Interface:** glass theme, board hero, hover panel with ratings, library folders, add-on manager
  (reorder, rename, switch off without uninstalling), search suggestions, interface scale.
- **Player:** skip intro, picture controls and dimmer, sleep timer, hover timestamps, seek buttons,
  Anime4K and other shader presets, audio and subtitle filters, tech panel, smooth motion.
- **API keys** (TMDB, RPDB and others) are optional: **Settings → MyStremio → API Keys**. They are stored
  in `~/Library/Application Support/Stremio Community/mystremio/`, readable only by your user.
- **Shortcuts** are listed in **Settings → Shortcuts**.

App updates replace files in `portable_config` that you never changed and leave edited ones alone.
Files from before this version count as edited: to get the new mpv settings and shortcuts, move your old
`mpv.conf` and `input.conf` away and restart.

### Smooth motion (SVP-style)

Creates in-between frames so 24-30 fps video plays at 48 or 60 fps, or at the display's rate. It is off
by default. Turn it on in **Settings → MyStremio → Smooth Motion (SVP)** or with Control+Option+Shift+F10.
It needs neither the SVP app nor Python: `interpolation/interpolation.c` gives mpv the VapourSynth script
interface it expects and builds the filter chain itself.

| Engine | Speed on an i7-6700K, doubling the frame rate |
|---|---|
| SVPflow (open-svpflow, used first) | about 5x real time at 1080p, 2.6x at 4K 10-bit |
| MVTools (fallback) | 1.6x to 5x at 1080p depending on quality, 1.1x to 1.8x at 4K |

- It runs on the CPU. The GPU mode of open-svpflow gave wrong frames in testing and is not used.
- A message names the engine in use when a video starts, or says why smooth motion is not used.
- Pictures larger than 2560x1440 are shrunk to fit that size first, because 4K at full size is too slow
  for this CPU. With smooth motion off they play at full size. To change it, set `work_width` and
  `work_height` in `portable_config/script-opts/interpolation.conf` (0 = always full size).
- If the Mac cannot keep up, quality drops first, then smooth motion stops for that video.
- Videos with an odd width or height, such as 853x480, play without smooth motion (a limit of mpv's VapourSynth filter).
- Skipping intros by detecting black frames is off while smooth motion is on.
- open-svpflow is a young reimplementation of SVPflow, not made by the SVP team.

It needs an mpv built with VapourSynth. Run this once after `fetch-deps.sh`:

```bash
PYTHON=/path/to/python3 ./build-mpv.sh
```

It needs Python 3.14 or newer, only while building. All downloads are pinned by checksum. It supports
**Intel only** for now, and the VapourSynth and MVTools binaries need macOS 13 and macOS 15 or newer.
Without this step the app builds and works, but smooth motion cannot start.

### Nuvio plugins

**Nuvio Plugins** in the navigation bar runs [Nuvio](https://github.com/NuvioMedia) stream plugins as a local
Stremio add-on, like the Windows version. It is off until you turn it on, and no plugin lists are included:

1. Open **Nuvio Plugins** and press **Turn On**.
2. Paste the address of a plugin list (`https://…/manifest.json`) and choose the plugins to use.
3. Press **Install in Stremio**.

Plugins are code from other people, so `Resources/nuvio/` keeps them apart from everything else:

- Every plugin runs in its own process inside a macOS sandbox, without access to files, other programs or the
  network. It is stopped after 25 seconds.
- `server.js` fetches web pages for the plugin. It refuses addresses on this Mac and the home network, and
  checks certificates.
- The add-on listens on `127.0.0.1:11491` only, and its address contains a secret key, so websites cannot use it.
  When you are signed in, Stremio saves that address in your account. It does not work on other devices.

The websites a plugin contacts still see your internet address. Plugins can use `fetch`, `axios`, `cheerio` and
`crypto-js`; those that need other Node modules do not run. The Windows version's workarounds for specific sites
are not included, so some plugins may find less here.

### Left out

- **RTX HDR and RTX Video Super Resolution** exist only in NVIDIA's Windows driver (Direct3D 11).
- **Shaders that need compute support**, since macOS stops at OpenGL 4.1.
- **Thumbnail previews** (thumbfast) need a separate `mpv` program. Hover timestamps still work.
- Usage analytics in the skip-intro plugin were removed. Skip times are still looked up online.

### Tests

```bash
./test.sh          # plugin API and Nuvio checks, including a plugin that tries to break out
./test.sh online   # also calls the real rating and skip services
```

### Credits

| Project | Used for | Licence |
|---|---|---|
| MyStremio by xAlphiiJr | Interface modules, plugins, patched web UI, mpv scripts | GPL-2.0 |
| [Stremio Web](https://github.com/Stremio/stremio-web) | Web UI | GPL-2.0 |
| [Streamio Glass Theme](https://github.com/Fxy6969/Streamio-Glass-Theme) by Fxy | Theme | none stated |
| [stremio-enhanced](https://github.com/REVENGE977/stremio-enhanced) | Plugin format, some plugins | MIT |
| [Stremio-Kai](https://github.com/allecsc/Stremio-Kai) | Design of the interpolation profiles, skip and profile scripts | GPL-3.0 |
| [Anime4K](https://github.com/bloc97/Anime4K) | Shaders | MIT |
| [libplacebo](https://code.videolan.org/videolan/libplacebo) | Color and scaling library, linked into libmpv | LGPL-2.1 |
| [mpv-prescalers](https://github.com/bjin/mpv-prescalers) | RAVU and NNEDI3 shaders | LGPL-3.0 |
| Other shaders (FSRCNNX, FSR, CAS, SSim and more) | Shaders | stated in each file where known |
| [cheerio](https://github.com/cheeriojs/cheerio), [crypto-js](https://github.com/brix/crypto-js) | Libraries for Nuvio plugins | MIT |
| [VapourSynth](https://github.com/vapoursynth/vapoursynth) | Filter core | LGPL-2.1 |
| [MVTools](https://github.com/dubhater/vapoursynth-mvtools) | Motion engine | GPL-2.0 |
| open-svpflow | Motion engine | Apache-2.0 |
| IntroDB, TheIntroDB, AniSkip | Skip times | online services |

Licences of the bundled libraries are inside the app, under `Contents/Resources/licenses`.

---

## 🔄 Updates (optional)

The app has a built-in updater that stays **off** unless the build sets an update source:

```bash
swift tools/sign-update.swift generate update.key   # once; prints the public key, keep update.key secret
UPDATE_FEED_URL=https://github.com/<owner>/<repo>/releases/latest/download/macos-update.json \
UPDATE_PUBLIC_KEY=<public key> ./build.sh dmg zip
```

`macos-update.json` lists one zip per architecture (made by `./build.sh zip`) with its SHA-256 and an
Ed25519 signature of `<version>:<arch>:<sha256>`:

```json
{
  "version": "5.0.23",
  "notes": "https://github.com/<owner>/<repo>/releases/tag/v5.0.23-macos",
  "assets": {
    "x86_64": { "url": "https://…/Stremio-Community-5.0.23-macos-x86_64.zip", "sha256": "…", "signature": "…" },
    "arm64":  { "url": "https://…/Stremio-Community-5.0.23-macos-arm64.zip",  "sha256": "…", "signature": "…" }
  }
}
```

The signature is made with `swift tools/sign-update.swift sign update.key "<version>:<arch>:<sha256>"`.
The app checks the feed 15 seconds after launch and then every 6 hours. When there is a newer version,
it downloads it and verifies the signature, checksum, bundle ID and code signature. It then shows the
web UI's "Stremio update available!" dialog, the same one Windows uses, and **Update** swaps the app
bundle and relaunches. Users can also run **Check for Updates…** from the app or menu bar menu, or turn
off **Check for Updates Automatically** (`AutoUpdate=0` in `stremio-settings.ini`).

---

## ⚙️ Runtime layout

- Settings, mpv config, webmods and logs: `~/Library/Application Support/Stremio Community/`
  - `portable_config/` is the mpv config dir. It is seeded from `utils/mpv/Default Portable Config.7z`
    and holds `stremio-settings.ini` with the same keys and `[Security]` allow-lists as Windows.
  - `portable_config/webmods/` holds `.css` and `.js` files injected into the UI, like on Windows.
  - `stremio.log`, `server.log` and `errors.txt` are the app, server and crash logs.
- Debugging: `STREMIO_DEBUG=1 "/Applications/Stremio Community.app/Contents/MacOS/StremioCommunity"`
  logs all shell messages and page console output, and makes the web view inspectable in Safari.

---

## 📝 Notes on platform differences

- **Local web UI proxy.** WebKit blocks an `https://` page from calling the streaming server at
  `http://127.0.0.1:11470` (mixed content); WebView2 allows it. The app serves the hosted UI
  (stremio.zarg.me, with the same fallbacks as Windows) from `http://127.0.0.1:11490`. That origin is a
  secure context that can reach the server, and the Stremio API allows any origin. Responses are
  cached on disk so the app still starts offline.
- **Shell handshake.** `initShellComm()` is retried until the Qt transport sends its init message,
  because in WKWebView `window.onload` can fire before the UI's transport is listening.
- **Fullscreen.** The DOM Fullscreen API is polyfilled to toggle the native window fullscreen, so the
  page stays above the mpv layer.
- **Local files** are passed to the UI as `file://` URLs. A Windows path like `C:\...` parses as a URL
  in Stremio core, but `/Users/...` does not.
- **Certificates.** mpv 0.42 refuses streams from servers with a bad certificate by default. The app sets
  `tls-verify=no`, as older mpv versions did, because some add-ons use such servers.
- **`vo`** is always `libmpv`; `mpv-set-prop vo` from the UI is ignored.
- **Not supported:** Chrome extensions (uBlock, Stylus, PreMiD). The Windows installer-based updater is
  replaced by the optional updater above. Thumbfast needs
  a standalone `mpv` binary for its thumbnail process.
