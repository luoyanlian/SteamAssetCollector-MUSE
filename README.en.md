# SteamAssetCollector

[简体中文](README.md)

SteamAssetCollector is a portable Windows command-line tool that locates cached Steam visual assets and attempts to retrieve publicly accessible game artwork, Points Shop assets, and store trailers from Steam. Its interactive interface is in Chinese. The script identifies itself as version 11.0.

The project does not include game media and is not affiliated with Valve or Steam. Availability, formats, and rights to the retrieved material depend on the rights holders and Steam services.

## Requirements and startup

- Windows with Windows PowerShell 5.1 and .NET Framework. Administrator privileges are normally unnecessary; Python, FFmpeg, and third-party runtime packages are not required.
- Download [SteamAssetCollector.cmd](SteamAssetCollector.cmd) from this repository and double-click it. Keep the complete CMD file intact: it contains the embedded PowerShell program.
- Windows PowerShell 5.1 is normally included in Windows 10 and newer. Availability on other installations must be checked separately; the project has not been validated on every Windows version or configuration.
- Offline lookup needs an accessible Steam installation and relevant cached data. Online operations do not require the target game to be installed. Network policy, proxies, region restrictions, or Steam service changes may affect results.

## Basic workflow

1. Enter a numeric AppID, a Steam store or community application URL, or a supported `steam://` application URL. **Searching by game name is not supported.**
2. The tool attempts to identify locally available names and images and displays the AppID and available information.
3. Choose to open the original Steam cache location, export local images, retrieve online images, retrieve trailers, or retrieve Points Shop assets. Choosing an online action starts network access and may also look up missing names; local lookup and export work offline.
4. For images, accept the default Simplified Chinese and shared assets or enter space-separated language numbers. Trailers default to recognized Simplified Chinese versions, or can be selected by number; select manually when no Simplified Chinese version is identified. Points Shop processing uses the returned item listing.
5. After the task, continue with the same app, enter another AppID or URL, or close the script.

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

Thanks to [Valve Steam / Steamworks](https://partner.steamgames.com/doc/store/assets/libraryassets) for the associated service and documentation, and to [Microsoft Windows PowerShell](https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_windows_powershell_5.1?view=powershell-5.1) and .NET for the runtime. Steam, game names, and media belong to their respective rights holders. FFmpeg and game media are not bundled.

The project's own license has not yet been selected; this repository currently grants no open-source license. Third-party code provenance and licensing still require review before public release. Use of the project and retrieved material is subject to the relevant rights and terms.
