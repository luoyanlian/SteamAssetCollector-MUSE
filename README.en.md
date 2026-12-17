# SteamAssetCollector-MUSE

[简体中文](README.md)

The SteamAssetCollector-MUSE CMD file contains the complete source code for inspection. The static review of v11.0 found no malicious code, telemetry, or logic that uploads personal information. The tool reads artwork from the local Steam cache or retrieves it over HTTPS from official Steam services and CDNs. It requires no Steam sign-in and does not ask for, read, or send Steam account credentials or read Steam sign-in cookies. The script contacts Steam only after you choose an online action. Queries can include the AppID and language. It runs with your current Windows permissions and normally needs no administrator access. Exports and command-line downloads write to Downloads and its staging folders. The script replaces an existing export only if you choose to overwrite it. Direct links handed off to the browser are handled by that browser. This project is independent of Valve and Steam. All downloaded game media remain the property of their respective rights holders.

The tool brings Steam storefront and library artwork into one place. Use it to archive covers for a personal collection, find localized artwork, or save publicly available Points Shop assets and trailers. It is a portable Windows tool with a Chinese interface and can handle several games in the same session.

## Quick Start

1. Download the latest `SteamAssetCollector-MUSE-<version>.zip` from [Releases](../../releases). If there is no release yet, select **Code → Download ZIP** on the repository home page. Extract the ZIP and keep `LICENSE` with the CMD file.
2. On Windows 10 or 11, double-click `SteamAssetCollector-MUSE.cmd`. It uses Windows PowerShell 5.1 and .NET Framework, which are normally included with Windows. A local Steam installation is only needed to find or export its cache.
3. Paste a game's Steam store link or enter a numeric AppID such as `1091500`, then press Enter.
4. For your first download, enter `3` (**Retrieve online images**), then press Enter to accept Simplified Chinese and shared artwork. Enter `2` to export an available local cache offline. Use `4` for trailers, `5` for Points Shop assets, or `1` to open the original Steam image folder.
5. After an artwork or Points Shop export, the script displays the output path and tries to open it. You can also look for a folder ending in `_steam视觉资源` in Windows Downloads. Command-line trailers go into a language folder there. For videos handed off to the browser, check the browser's Downloads list.
6. During supported download phases, press `Y` or `N` without Enter to stop early. At the next menu, enter `1` to use the same game, `2` to look up another game, or `3` to close the script.

## Lookup and features

- Accepted inputs include numeric AppIDs, Steam store and Points Shop URLs, Steam community application URLs, and supported `steam://` application URLs. The tool looks up names in cached metadata, recognized URLs, or Steam store data. It cannot search for apps by name.
- Looking up, opening, and exporting the local cache works offline. Choosing an online action can also look up missing game names.
- For images, accept Simplified Chinese and shared assets or enter space-separated language numbers. Trailers default to recognized Simplified Chinese versions and can also be picked by number. Select manually when no Simplified Chinese video was found. Points Shop processing uses the returned item listing.

Steam discovery examines the running process, registry, and other local locations. Different cache layouts and missing metadata may prevent some names or images from being identified. Online features can still be attempted if Steam is not found.

## Assets and output

- Image retrieval uses publicly accessible Steam indexes and local cache data where available. It attempts to distinguish language, purpose, and quality, but cannot guarantee every language, asset type, or resolution.
- Points Shop results depend on Steam's public item data. For animated items the tool tries to obtain a public animation; it reports when no recognizable animation URL is available. Changes to the service or item formats can leave some assets unavailable.
- Animated PNG data can be detected and saved with the `.apng` extension. **This is identification and naming, not conversion** to GIF, video, or another format. Playback depends on the viewer.
- Output goes to the actual Windows Downloads directory under `Chinese name_English name_steam视觉资源`, using available names or the AppID if necessary. Identified languages get their own folders; shared or not uniquely attributable assets go into `公开资源`, and Points Shop items into `点数商店资源`. Folder naming and reuse depend on available names and source metadata.
- SHA-256 is used for content comparisons. Optional NTFS alternate data streams on exported files record source information. On filesystems without this feature, content comparison still works, but cross-run source identification and folder reuse can be limited. At the first filename collision choose a batch-wide overwrite policy, or skip identical content and preserve different content as an additional file.
- Images and command-line video downloads are staged in a sibling `…_正在下载` directory in Downloads. Staged files may remain after cancellation, failures, or failed commits; consult the on-screen path before handling them. Batch overwrite occurs after staging and validation, but the whole batch is not an atomic transaction. The tool reads or copies Steam originals and does not intentionally move or delete them.

## Store trailers

The tool attempts to find language variants and select the highest available quality. The list shows resolution, aspect ratio, and actual or estimated size when known. When a complete direct URL is available, Windows opens it using the default handler and the script asks whether the browser accepted the download. The browser or download manager may instead play the video or offer a save dialog; a download task is not guaranteed.

Some Steam videos expose HLS or DASH segments without a complete direct file URL. The command-line option supports a subset of recognized manifests and segmented MP4, including merging separate audio and video tracks when applicable, without FFmpeg. It is not a general HLS/DASH downloader and does not support or validate every manifest, codec, encryption scheme, or track arrangement. Quality, size, and language identification depend on the information Steam returns.

## Network, progress, and troubleshooting

- Network requests try a detectable explicit HTTP proxy from the Steam process, then the Windows system proxy and a direct connection, with status messages. Private tunnels or process-level accelerators without an exposed proxy endpoint cannot be inherited reliably; not every proxy setup is supported.
- Supported download phases display progress and can be stopped by pressing `Y`/`y` or `N`/`n` without Enter. Prompts, active network requests, and other phases can delay response. Failed files can be retried when prompted.
- Missing local images: check that Steam and the app's cache are accessible. Online retrieval does not require a local game cache.
- Missing languages or assets: they may be unavailable publicly, shared by languages, unrecognized, or unreachable. An incomplete result does not establish that no other Steam assets exist.
- No browser download: check the default handler and download-manager settings. A direct video link can open as playback instead. Retry or use the command-line choice; segmented-only videos require the latter.
- Files missing from the final directory: inspect errors and the displayed `…_正在下载` staging path. A staged count is not necessarily a committed count.

## Third parties and licensing

Thanks to Valve for Steam and Steamworks documentation, and to Microsoft for Windows PowerShell and .NET Framework. The script runs without installing FFmpeg, Python, or other third-party runtime packages. [Steamworks artwork documentation](https://partner.steamgames.com/doc/store/assets/libraryassets) · [Windows PowerShell 5.1](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_windows_powershell_5.1?view=powershell-5.1)

Copyright © 2026 luoyanlian. Project code is licensed under **GPL-3.0-only** (GNU GPL version 3 only). Game names, Steam trademarks, and retrieved media remain the property of their respective rights holders. [Full license](LICENSE)
