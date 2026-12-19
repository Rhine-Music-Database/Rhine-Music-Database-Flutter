# RHINE MUSIC DATABASE

[简体中文](README.md) · **English**

**A music panel inspired by the Rhine Lab terminal**

An unofficial recreation of the terminal interface from the *Arknights* special video *"Rhine Lab: Access"*.

Built with **Qt 6 / QML / C++**, supporting macOS, Windows, Linux, and iOS / iPadOS.

Android repository: [Flutter repo](https://github.com/Rhine-Music-Database/Rhine-Music-Database-Flutter)

Rhine Music Database provides plugin-based multi-source search, account sign-in, playback, synchronized lyrics, local music, and associated music videos (MVs).

By default, it supports **Monster Siren Records** (official website audio source) and **Local Music**. Third-party music sources can be installed, enabled, or uninstalled via the Plugin Marketplace.

**Audio quality and playback depend on your account permissions; this project does not provide music downloads.**

[UI Previews](#ui-previews) · [Quick Start](#quick-start) · [Features](#features) · [Graphics Backends and Rendering](#graphics-backends-and-rendering) · [Building from Source](#building-from-source)

![Panel Overview](Assets/previews/panel.webp)

## UI Previews

<table>
  <tr>
    <td width="50%"><img src="Assets/previews/detail.webp" alt="Song Details" /></td>
    <td width="50%"><img src="Assets/previews/lyrics.webp" alt="Synced Lyrics" /></td>
  </tr>
  <tr>
    <td align="center"><strong>Song Details</strong></td>
    <td align="center"><strong>Lyrics View</strong></td>
  </tr>
  <tr>
    <td width="50%"><img src="Assets/previews/discover.webp" alt="Discover" /></td>
    <td width="50%"><img src="Assets/previews/list.webp" alt="Artist Page &amp; Tracklist" /></td>
  </tr>
  <tr>
    <td align="center"><strong>Discover</strong></td>
    <td align="center"><strong>Artist Page &amp; Tracklist</strong></td>
  </tr>
  <tr>
    <td width="50%"><img src="Assets/previews/select.webp" alt="Selection View" /></td>
    <td width="50%"><img src="Assets/previews/settings.webp" alt="Panel Settings" /></td>
  </tr>
  <tr>
    <td align="center"><strong>Playlist Selection</strong></td>
    <td align="center"><strong>Panel Settings</strong></td>
  </tr>
  <tr>
    <td width="50%"><img src="Assets/previews/panel_glass.webp" alt="Control Panel (Transparent Theme)" /></td>
    <td width="50%"><img src="Assets/previews/select_glass.webp" alt="Selection View (Transparent Theme)" /></td>
  </tr>
  <tr>
    <td align="center"><strong>Library (Transparent Theme)</strong></td>
    <td align="center"><strong>Playlist Selection (Transparent Theme)</strong></td>
  </tr>
  <tr>
    <td width="50%"><img src="Assets/previews/detail_glass.webp" alt="Song Details (Transparent Theme)" /></td>
    <td width="50%"><img src="Assets/previews/lyrics_glass.webp" alt="Lyrics View (Transparent Theme)" /></td>
  </tr>
  <tr>
    <td align="center"><strong>Song Details (Transparent Theme)</strong></td>
    <td align="center"><strong>Lyrics View (Transparent Theme)</strong></td>
  </tr>
</table>



## Quick Start

### Getting the App

Download the installer for your platform from [GitHub Releases](https://github.com/Rhine-Music-Database/Rhine-Music-Database/releases). Source build artifacts are located at:

| Platform     | Artifact                                                     |
| ------------ | ------------------------------------------------------------ |
| macOS        | `output/RHINE MUSIC DATABASE.app`                            |
| Windows      | `output/RhineMusicDatabase-<version-or-commit>-Windows-x64-Setup.exe` |
| Linux        | `output/RhineMusicDatabase-<version-or-commit>-Linux-x86_64.AppImage` |
| iOS / iPadOS | `output/RhineMusicDatabase-<version-or-commit>-ios-unsigned.ipa` |

> [!WARNING]
> Only run the following command after verifying that the installer came from this project's Releases.
>
> If macOS reports that the app is damaged, remove the quarantine attribute:
>
> ```sh
> xattr -r -d com.apple.quarantine '/Applications/RHINE MUSIC DATABASE.app'
> ```
>
> Then go to **System Settings → Privacy & Security** to allow opening it.

On Windows, run the `RhineMusicDatabase-<version-or-commit>-Windows-x64-Setup.exe` installer.

On Linux, grant execute permission and run the AppImage directly. The Qt runtime, QML modules, FFmpeg, and Node bridge are bundled:

```sh
chmod +x 'RhineMusicDatabase-<version-or-commit>-Linux-x86_64.AppImage'
./'RhineMusicDatabase-<version-or-commit>-Linux-x86_64.AppImage'
```

In environments without FUSE (such as containers or certain rolling-release distros), append `--appimage-extract-and-run`.

iOS / iPadOS requires installation via a self-signing tool; [iloader](https://github.com/nab138/iloader) is recommended.

Linux and Windows use the FFmpeg audio backend by default. On Windows, set `QT_MEDIA_BACKEND=windows` to temporarily use the native backend. macOS and iOS / iPadOS use the AVPlayer audio backend.



## Features

Checked items are implemented; unchecked items are not currently implemented and do not represent a commitment to develop them.

### Third-Party Music Platforms

- [x] Search and pagination for songs, albums, playlists, and artists
- [x] Paginated artist songs and released albums
- [x] Sign in via QR code or SMS verification code
- [x] Like songs and favorite playlists, albums, and artists
- [x] Create, rename, and delete your own playlists
- [x] Add songs to or remove songs from playlists
- [x] Daily recommendations, recommended playlists, charts, new albums, and categorized playlists
- [x] In-panel playback and official client entry points declared by plugins
- [x] Synchronized lyrics with line-by-line scrolling
- [x] Song comments browsing: loaded by plugins supporting the comments operation; Monster Siren Records can match available comment sources
- [x] Associated MV auto-play (muted by default), standalone window, video version selection, fullscreen, and opacity adjustment
- [x] Windows desktop wallpaper mode, monitor selection, desktop playback progress controls, and audio spectrum wave
- [ ] Cloud drive, radio

### Local Music

- [x] Import files or recursively import folders to build an index; supports MP3, FLAC, M4A, MP4, AAC, OGG, Opus, APE, WAV, AIFF, WV, WMA, and MPC
- [x] Reads title, artist, album, year, duration, sample rate, and bitrate; when tags are missing, infers search terms from `"Artist - Title"` filenames
- [x] Prefers `cover`, `folder`, or `front` images in the same directory, falling back to embedded artwork; artwork is cached in the app data directory
- [x] Prefers same-name `.lrc` lyrics, falling back to embedded lyrics; local lyrics source can be set to auto, local-only, or a specific platform
- [x] Reuses cross-platform recording matching to fill in missing lyrics or artwork without modifying audio tags or music files
- [x] Browse grouped by songs, artists, albums, and folders, with local search
- [x] In-panel playback, playback queue, and synchronized lyrics
- [x] Approximates plugin-provided audio quality tiers based on filename, codec, sample rate, and bitrate
- [x] `.rhineignore` or `.foliaignore` exclusion rules supporting `*`, `?`, `**`, trailing `/` for directories, leading `/` for root paths, and `!` negation
- [x] Rescan and cancel scan; removing an imported location only deletes index entries and never deletes files on disk
- [x] Imported tracks, artwork, and local lyrics remain playable offline

### Panel

- [x] 3D jewel case, disc, and library animations
- [x] Native fullscreen and windowed mode switching
- [x] On Windows, press `F11` in the main window to toggle fullscreen. In portrait fullscreen, **Exit Fullscreen** remains visible in the top-right corner; in landscape fullscreen, move the cursor to the top edge to reveal it.
- [x] On Windows, press `Esc` in fullscreen to exit fullscreen; holding it down will not continue navigating back to the previous page. Input fields, dialogs, viewers, and the library overview handle `Esc` first.
- [x] On multi-monitor Windows setups, clicking **Switch Display** preserves the window mode and remembers the target monitor. You can also drag the empty area at the top of fullscreen mode to restore and move the window.
- [x] Group and browse loaded results by artist or album
- [x] Direct multi-source plugin selection with isolated accounts, requests, and caches
- [x] Play, pause, track skipping, seek bar, and volume controls
- [x] Playback bar lyrics shortcut, current track lyrics view, click-to-seek on lyrics, per-track timing offset calibration, and offline lyrics cache
- [x] Playback queue, removing upcoming tracks, repeat, and shuffle modes
- [x] Search history, playback history, and local preference persistence
- [x] Light mode, dark mode, follow system, and reduced motion
- [x] Audio quality selection, preview indicators, and optional alternate sources
- [x] Windows taskbar track info, album artwork, and thumbnail playback controls
- [x] macOS system media keys
- [x] Builds and packaging for macOS Apple Silicon, Linux x86_64, and Windows x64
- [x] Auto-play for associated song MVs (desktop)

## Graphics Backends and Rendering

| Platform     | Vulkan | Direct3D 12 | OpenGL | Metal |
| ------------ | ------ | ----------- | ------ | ----- |
| Windows      | ✅ (Default) | ✅          | ✅     | -     |
| macOS        | -      | -           | -      | ✅    |
| iOS / iPadOS | -      | -           | -      | ✅    |
| Linux        | ✅ (Default) | -           | ✅     | -     |

| API         | FXAA   | SSAA   | MSAA   | TAA     | Upscaling          | Frame Generation |
| ----------- | ------ | ------ | ------ | ------- | ------------------ | ---------------- |
| Vulkan      | ✅     | 2x MAX | 8x MAX | ✅      | EASU + RCAS        | ✅               |
| Direct3D 12 | ✅     | 2x MAX | 8x MAX | ✅      | EASU + RCAS / FSR3 | ✅               |
| OpenGL      | ✅     | 2x MAX | 8x MAX | ✅      | EASU + RCAS        | -                |
| Metal       | -      | -      | -      | MetalFX | MetalFX Temporal   | MetalFX          |

## Building from Source

### Build

**Desktop build requirements:** Qt 6.12+ (including Shader Tools and Multimedia), CMake 3.24+, Ninja, Python 3, Node.js / npm, and the platform's C++ compiler. Official CI standardizes on Qt 6.12.1 and Node.js 26.11.1. Linux additionally requires Qt private development headers.

Clone with submodules (includes build dependencies such as FidelityFX SDK, DXC, and glslang):

```
git clone --recurse-submodules https://github.com/Rhine-Music-Database/Rhine-Music-Database
```

**Desktop build commands:**

```
npm ci
npm run build
npm test
npm run share
```

`QT_ROOT` specifies the Qt kit path; `RHINE_NODE_BINARY` and `RHINE_NODE_LICENSE` specify the standalone Node.js runtime bundled with the app. The default build is **core-only**; use `npm run build -- --plugins=full` for a full development package.

**Platform artifacts:**

- **Windows x64:** Inno Setup installer (`.exe`), with D3D12 / FidelityFX FSR3 support.
- **macOS:** Built and packaged with the Xcode toolchain.
- **Linux x86_64:** AppImage, compressed with DwarFS by default; native NixOS builds (`nix-build`) are also supported.
- **iOS / iPadOS:** `npm run build:ios`, generating an unsigned IPA.

The Android (Flutter) version has been split into a separate repository; this repository maintains only the Qt / C++ versions for Windows, macOS, Linux, and iOS / iPadOS.

Building for iOS / iPadOS requires the corresponding Qt kit, Xcode, and platform toolchain. FSR3 on Windows and Linux depends on the corresponding submodules. macOS and iOS use the Metal pipeline and do not require building FidelityFX SDK.


**Nix build command:**

```
git clone --recurse-submodules https://github.com/Rhine-Music-Database/Rhine-Music-Database
cd Rhine-Music-Database/
nix-build --cores 6
```

### Distribution Configuration

The default distribution channel is `community`. Following the dependency setup above, `npm run build` and `npm run build:ios` preserve each platform's default feature set. Below is a POSIX shell example; when invoking CMake directly, pass `-D` flags with the same names.

```sh
RHINE_DISTRIBUTION=community RHINE_ENABLE_UPDATER=OFF RHINE_ENABLE_SENTRY=OFF npm run build
npm test
```

[Platform configurations](cmake/platforms/) and the [community distribution](cmake/distributions/community.cmake) jointly determine available features. [Shared feature flags](cmake/Features.cmake) supports `RHINE_ENABLE_UPDATER`, `RHINE_ENABLE_SENTRY`, `RHINE_ENABLE_DSP`, `RHINE_ENABLE_SQL_CACHE`, `RHINE_ENABLE_D3D12_BACKEND`, and `RHINE_ENABLE_FIDELITYFX`. npm resets any options not explicitly passed on each run. Run `node --test scripts/test-distribution.cjs` to quickly verify configuration rules.

To maintain two desktop builds side by side, prepare resources with a default build first, then verify trimmed builds in a separate directory (macOS example below).

```sh
cmake -S . -B output/trim -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_PREFIX_PATH="$HOME/Qt/6.12.0/macos" -DRHINE_PACKAGE_APP=OFF \
    -DRHINE_ENABLE_UPDATER=OFF -DRHINE_ENABLE_SENTRY=OFF
cmake --build output/trim
ctest --test-dir output/trim --output-on-failure -R '^qt_(distribution_settings_regression|offline)$'
node scripts/check-distribution.cjs output/trim output/trim/RhineMusicDatabase.app
```

`--plugins=core` only selects preinstalled content; it still includes the plugin system and Node. Store distribution channels are not yet enabled. For complete selection rules, module dependency graphs, and acceptance criteria for new modules, see [Architecture and Distribution Configuration](docs/ARCHITECTURE.md).

### Debugging

Builds default to **Release**, with LTO automatically enabled on Linux (falling back with a warning if unavailable). CI sets `RHINE_REQUIRE_LTO=1` to enforce LTO.

You can control the build via the following environment variables:

- `RHINE_BUILD_TYPE=Debug`: Enable Debug build.
- `RHINE_VERSION=vX.Y.Z`: Specify a release version; when unset, a development version containing the Git SHA and commit info is generated automatically.
- `QT_ROOT` / `PYTHON`: Specify the Qt path and Python command.

**Common debugging commands:**

```
npm run build     # Build
npm test          # Run offline tests
npm run preview   # Live QML preview (requires the corresponding Qt tools)
```

`npm test` covers core functionality including playback state, account isolation, IME interaction, window behavior, dependency locking, and packaged resources, but **cannot replace real-account, live audio source, and cross-platform on-device testing**.

After a desktop build, you can run `ctest --test-dir output/qt-build --output-on-failure --no-tests=error -R "^qt_(provider_|plugin_)"` separately to verify source registration and removal, account isolation, marketplace resolution, installation transactions, and post-login initialization flows. For complete local import and upgrade regression details, see [Plugin System](docs/插件系统.md).

This project uses Qt RHI private APIs; after upgrading Qt, you must rebuild and verify compatibility.

### Configuring Sentry

- For local packaging, you can place the client DSN in `.sentry-dsn` at the repository root (already git-ignored), then run `npm run build` or `npm run build:ios` directly. During packaging, the `RHINE_SENTRY_DSN` environment variable takes precedence over the CMake cache and local file; explicitly setting it to empty disables DSN injection during packaging. You can also set the packaging environment with `RHINE_SENTRY_ENVIRONMENT`. At local runtime, `SENTRY_DSN` and `SENTRY_ENVIRONMENT` can override these values (the environment defaults to `production`). The client only accepts valid HTTPS DSNs and supports self-hosted endpoints; after a DSN change, telemetry must be re-enabled in Settings.
- Clients with telemetry enabled and a configured DSN record Sentry transactions for startup preparation and audio loading, with a default sample rate of 10%. For local verification, set `SENTRY_TRACES_SAMPLE_RATE=1`, or `0` to disable tracing. Transactions use fixed names, and trace headers are never forwarded to music services.
- Windows and macOS use Sentry Native. iOS / iPadOS links the official prebuilt SentryObjC dynamic framework and the system Swift runtime. Use `-DRHINE_ENABLE_SENTRY=OFF` to build without Sentry.
- GitHub Actions configures Windows, macOS, and iOS artifacts using the repository secret `RHINE_SENTRY_DSN`. Pushes to the default branch and manual builds use the `development` environment, while formal releases use the `RHINE_SENTRY_ENVIRONMENT` repository variable or default to `production`. PR artifacts do not have a DSN injected. Uploading debug symbols on formal releases additionally requires the `SENTRY_AUTH_TOKEN` secret and the `SENTRY_ORG` and `SENTRY_PROJECT` repository variables; self-hosted instances can also provide `SENTRY_URL`.

## Data and Privacy

Requests for search, track metadata, QR code login, and personal libraries are sent to the API and image domains declared by installed music source plugins. Raw authentication records are handled solely by C++ and the Node bridge:

- macOS: stored in Keychain.
- Windows: encrypted via DPAPI.
- Linux: stored at `~/.local/share/RhineMusicDatabase/rhine.music.database/account.credential` with `0600` permissions.

Release builds for Windows, macOS, iOS, and iPadOS enable diagnostics and usage statistics by default when a Sentry DSN is configured. This can be turned off in **Settings → Performance & Diagnostics**. Disabling it immediately stops new collection and persists across restarts; re-enabling takes effect on the next launch. This feature sends crash stack traces, categorized exceptions, startup timing, session state, activity signals when effective playback begins, and predefined page and action names. Login credentials, search queries, private library contents, screenshots, screen recordings, raw Qt logs, and desktop memory dumps are excluded from collection. When desktop internal debugging preferences are enabled, the UI process prioritizes Crashpad with local-only crash reports; while telemetry is enabled, that option cannot be toggled and is forced off.

Signing in is optional. The app does not read login data from browsers or official clients.

## Star History

<a href="https://www.star-history.com/?repos=mikequ223%2Frhine-music-database&type=date&legend=top-left">

 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/chart?repos=Rhine-Music-Database/Rhine-Music-Database&type=date&theme=dark&legend=top-left" />
   <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/chart?repos=Rhine-Music-Database/Rhine-Music-Database&type=date&legend=top-left" />
   <img alt="Star History Chart" src="https://api.star-history.com/chart?repos=Rhine-Music-Database/Rhine-Music-Database&type=date&legend=top-left" />
 </picture>
</a>

## References

- **[LBEILC / RhineLabUI](https://github.com/LBEILC/RhineLabUI)**: Special thanks to the original author of the UI, 3D models, and scene; copyright notices are preserved with this project.
- **[LyricsX](https://github.com/MxIris-LyricsX-Project/LyricsX)**: Reference for layered lyrics fetching, parsing, and display.
- **[LyricsKit](https://github.com/MxIris-LyricsX-Project/LyricsKit)**: Ported LRC, YRC, and KRC format parsers; `MusicBridge/lyrics-format.cjs` is separately licensed under MPL-2.0, with pinned version and license bundled.
- **[Lyrimuse](https://github.com/Yudaotor/lyrimuse)**: Reference for unified timeline, lyrics synchronization, and recording version matching.

## Disclaimer and License

AI assistance was used extensively during the development of this project, and subtle or hard-to-spot issues may still exist. If you encounter any problems, please report them via GitHub Issues.

This project retains the [MIT License](LICENSE) and the original author's copyright notices. Third-party fonts, Qt, and dependencies are governed by their respective licenses, which are included in deployment packages.

*Arknights*, Rhine Lab, and their names, logos, and original visual designs are the property of their respective rights holders. This project is an unofficial derivative work, and its MIT License does not substitute for authorization of third-party content.
