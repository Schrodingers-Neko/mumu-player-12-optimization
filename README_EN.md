# MuMu Player 12 (Android 15) Technical Audit & Debloating Guide

[English](README_EN.md) | [简体中文](README.md)

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/Platform-Windows%20%7C%20Android%2015-success.svg)](README_EN.md)
[![MuMu Player](https://img.shields.io/badge/MuMu%20Player-12%20(Android%2015)-orange.svg)](https://mumu.163.com/)
[![Launcher](https://img.shields.io/badge/Launcher-Official%20Lawnchair%2015-brightgreen.svg)](https://github.com/LawnchairLauncher/lawnchair)
[![Root](https://img.shields.io/badge/Root-KernelSU-red.svg)](https://github.com/tiann/KernelSU)
[![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B%20%7C%207%2B-blue.svg)](README_EN.md)

## Overview

This repository documents the architectural analysis, bloatware and adware catalog, network telemetry behaviors, and debloating procedures for **MuMu Player 12** running the **Android 15** engine.

### Select the installation and instance

Open Windows PowerShell 5.1 or PowerShell 7 in the repository folder. Keep `mumu_common.ps1` beside the scripts. Set `VmIndex` to the Android 15 instance you want (default `1`). Run the following once per session and check the paths and VM details before continuing.

```powershell
. .\mumu_common.ps1
$install = Resolve-MumuInstallation
$install | Format-List
$vm = @{ MumuInstallDir = $install.InstallDir; VmIndex = 1 }
& $install.CliPath info -v $vm.VmIndex
```

The scripts check `-MumuInstallDir` first, then the `MUMU_INSTALL_DIR` environment variable. Without either override, they look in Windows uninstall records and the standard Program Files folders. If there are no valid installations or several match, specify the folder containing `nx_main`. An invalid override stops the script. To choose a folder manually, replace the `$install = ...` line above with this one.

```powershell
$install = Resolve-MumuInstallation -MumuInstallDir (Read-Host 'MuMu installation folder')
```

### Before making changes

Install HeliBoard (`helium314.keyboard/.latin.LatinIME`) **before** running the debloater. It checks, enables and selects HeliBoard before disabling any package. If activation fails, Sogou stays enabled and package, hosts and Windows cleanup changes stop. Only the debloater automatically launches a stopped VM; it stops if startup exceeds 75 seconds. Start the instance yourself before installing an APK or replacing/restoring Lawnchair. Privileged scripts verify ADB root access. The blocklist and launcher replacement require KernelSU boot hooks. If the selected endpoint is offline during startup, the scripts retry it up to five attempts in total.

Launcher replacement requires Java on PATH, a local `uber-apk-signer.jar`, and the **already platform-signed** `Lawnchair.15.0.0.Beta.3.0-aligned-signed.apk`. Obtain and sign it using the [optimization guide](MUMU_OPTIMIZATION_GUIDE.md). The script verifies its certificate against `platform.x509.pem` before connecting. It never signs automatically or falls back to the upstream APK.

Run only the command for your task in the same PowerShell session. Restoring the launcher clears its settings and layout.

| Task | Command |
| --- | --- |
| Pick and install an APK | `.\install_apk.ps1 @vm` |
| Debloat after installing HeliBoard and backing up custom hosts entries | `.\mumu_debloater.ps1 @vm` |
| Install the signed launcher | `.\replace_lawnchair.ps1 @vm` |
| Restore the factory launcher | `.\restore_lawnchair.ps1 @vm` |

Launcher backups are stored in `backup/vm-<index>/Lawnchair_mumu_original.apk`; restoration accepts the legacy shared backup only for VM 1. The scripts verify uploaded APK and blocklist checksums. Restoration verifies a factory APK or backup before teardown, unmounts before removing the module, and clears launcher settings/layout after restoration. These scripts do not automatically repair legacy scratch-partition corruption. Launcher success requires Android/PackageManager readiness within 90 seconds, followed by a verified HOME role and running process within 30 seconds. Failures stop subsequent steps and return exit `1`; earlier completed changes are not automatically rolled back. APK installation requires both ADB exit `0` and `Success` output. File-picker cancellation returns `0`; the batch wrapper preserves the installer exit code and filenames containing spaces, `&` and `!`.

Run the isolated, dependency-free regression checks without touching a real emulator:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\run.ps1
pwsh.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\run.ps1
```

---

## 1. Environment & Architecture

| Parameter | Value | Details |
| :--- | :--- | :--- |
| **MuMu Core Version** | `6.8.1.0` (MuMu 6.0 generation) | Windows client based on Qt5 + Chromium Embedded Framework (CEF) |
| **Android Version** | **Android 15** (`vanillaicecream`, SDK 35) | Kernel 6.1.90-perf+, 64-bit architecture |
| **Hypervisor Engine** | VirtualBox 7.2.4 (custom NetEase build: `nemu-vbox7`) | Headless backend managed by `nemu-vboxmanager.dll` |
| **Installation Path** | `<MUMU_DIR>` (`$install.InstallDir`) | Android 15 device files located in `nx_device\15.0\` |
| **VM Storage Location** | `<MUMU_DIR>\vms\MuMuPlayer-15.0-<VM_INDEX>\` | `data.vdi` (User data), `system.vdi` (Base ROM), `system-diff.vdi` |
| **Root access** | ADB root and KernelSU | The blocklist and launcher use file mounts and work with the system disk set to read-only. |

---

## 2. MuMu CLI & ADB Connectivity

Use `$install` and `@vm` from the setup above. The resolver checks `nx_main\mumu-cli.exe` and prefers `nx_device\15.0\shell\adb.exe`, with `shell\adb.exe` as a fallback. Start the instance before checking ADB.

```powershell
& $install.CliPath info -v all
& $install.CliPath setting -v $vm.VmIndex -a
$connection = New-MumuConnection @vm
& $connection.AdbPath -s $connection.Device get-state
```

To launch or restart the selected instance manually, use `& $install.CliPath control -v $vm.VmIndex launch` or replace `launch` with `restart`.

The helper reads `vms\MuMuPlayer-15.0-<VM_INDEX>\configs\customer_config.json` under the selected installation.

- **NAT** uses `127.0.0.1` and the `adb_port` reported for that VM.
- **Bridge mode** uses the VM's LAN address on port `5555`. The helper matches the VM's `macaddress` on the configured adapter, checking its neighbor table and probing its IPv4 subnets for up to 30 seconds. Ambiguous or missing matches stop the connection. See [bridge setup](MUMU_OPTIMIZATION_GUIDE.md#configure-bridge-mode).

---

## 3. Bloatware, Adware & Telemetry Catalog

### Inside Android 15

| Package Name | Type | Behavior & Threat Analysis | Action |
| :--- | :--- | :--- | :--- |
| `advertising.id.ccpa.gdpr` | Utility | Easy Advertising ID app (kept per user preference). | **Preserved** |
| `com.netease.mumu.cloner` | Utility | MuMu multi-account app cloner (kept per user preference). | **Preserved** |
| `com.mumu.store` | Store / Adware | MuMu App Store. Pushes promotional apps, opens persistent connections to NetEase ad networks (`23.58.184.62`, `123.58.183.1`), and holds wake locks. | **Disabled** (`pm disable-user --user 0`) |
| `com.mumu.shared.sdk` | Ad Tracking SDK | NetEase SensorsData analytics framework. Holds high privileged permissions. | **Disabled** (`pm disable-user --user 0`) |
| `com.mumu.acc` | Telemetry / VPN | "MuMu Accelerator" service. Maintained continuous active connections to NetEase telemetry servers (`42.186.25.83:443`, `123.6.124.14:443`). | **Disabled** (`pm disable-user --user 0`) |
| `com.nemu.oaidmanager` | Tracking | Open Anonymous Device Identifier framework used in Chinese Android ecosystems for ad targeting and profiling. | **Disabled** (`pm disable-user --user 0`) |
| `com.nemu.nlp` | Telemetry | Nemu Network Location Provider tracking service. | **Disabled** (`pm disable-user --user 0`) |
| `com.nemu.googleinstaller` | Leftover | Installer used to set up Google Play services initially. | **Uninstalled** (`pm uninstall`) |
| `com.sohu.inputmethod.sogou.chuizi` | Adware IME | Sogou Smartisan keyboard bundled in `/system/priv-app`. Sends search telemetry and suggestion queries to Sogou/Tencent servers. | **Disabled** (Replaced with HeliBoard) |
| `com.android.chromium` | Redundant | Duplicate AOSP browser shell (redundant with Chrome/Edge). | **Disabled** (`pm disable-user --user 0`) |
| `com.android.camera2` | Redundant | Stock AOSP camera application (unnecessary in emulator). | **Disabled** (`pm disable-user --user 0`) |

### On Windows Host

1. **Host Process Scanner (`report_app_data_config.json`)**:
   * Located at `%APPDATA%\Netease\MuMuPlayer\configs\report_app_data_config.json`.
   * MuMu monitors and logs running processes on the host Windows machine (including TeamViewer, AnyDesk, Tailscale, ZeroTier, competitive emulators, and gaming utilities) and transmits the list to NetEase.
   * *Mitigation*: Replaced with `{}` and set to Windows **Read-Only**.
2. **Promotional Banner Cache (`ProgramAds`)**:
   * Located at `%APPDATA%\Netease\MuMuPlayer\data\ProgramAds\`.
   * Automatically downloads graphical promo banners (`image_*.png`) from NetEase CDNs.
   * *Mitigation*: Deleted cached images, emptied `programAds.json`, and set to Windows **Read-Only**.
3. **Background Service (`MuMuRemoteService`)**:
   * Windows Service running `"<MUMU_DIR>\nx_main\MuMuRemoteService.exe" --service`.
   * Background server for "GameViewer" remote access. Runs constantly even when the emulator is closed.
   * *Mitigation*: Stop and disable in an Administrator PowerShell prompt if remote play is not used:
     ```powershell
     Stop-Service -Name "MuMuRemoteService" -Force
     Set-Service -Name "MuMuRemoteService" -StartupType Disabled
     ```
4. **Desktop Floating Ad Banner (`MuMuNxService.exe`)**:
   * Windows host process: `"<MUMU_DIR>\nx_main\MuMuNxService.exe"`.
   * Automatically spawned by `MuMuNxMain.exe`. Periodically polls `api.mumu.nie.netease.com`, triggers embedded `aria2.exe` to download banner images into `%APPDATA%\Netease\MuMuPlayer\data\ProgramAds\advertisement\`, and draws a borderless topmost tool window (`NxServiceWindow`, `WS_EX_TOPMOST`) at the bottom-right corner of the desktop.
   * The debloater tries to stop `MuMuNxService.exe` from the selected installation and clears the current user’s ad cache.
   * Full reverse engineering details and protocol traces are documented in [DESKTOP_AD_BANNER_INVESTIGATION.md](DESKTOP_AD_BANNER_INVESTIGATION.md).

---

## 4. Install APKs from Windows

Start the target instance. The installer uses `adb install -r -d -g` and requests runtime permissions. Install only APKs you trust.

- **PowerShell** — Run `.\install_apk.ps1 @vm` for the file picker or `.\install_apk.ps1 @vm -ApkPath '.\app.apk'` with your own filename.
- **Drag and drop** — Drop an APK onto [`install_apk.bat`](install_apk.bat) or double-click the batch file. It uses VM 1 and inherits `MUMU_INSTALL_DIR` from its parent process. PowerShell's `@vm` applies only to commands that receive it.
- **Explorer** — Run [`register_context_menu.ps1`](register_context_menu.ps1) from the repository. The first command previews the paths. The second registers **Install in MuMu Player (ADB)** for the current user under `HKCU`.

```powershell
.\register_context_menu.ps1 @vm -WhatIf
.\register_context_menu.ps1 @vm
```

The menu saves the installer path, MuMu folder and VM index. Rerun registration to replace the old menu or after moving either folder or changing the VM. Import [`unregister_context_menu.reg`](unregister_context_menu.reg) to remove it.

---

## 5. Install HeliBoard before debloating

Download [HeliBoard](https://github.com/HeliBorg/HeliBoard/releases) and install it with `.\install_apk.ps1 @vm`. The debloater enables and verifies `helium314.keyboard/.latin.LatinIME` before disabling Sogou. If verification fails, check the selected instance and keyboard installation before retrying.

---

## 6. Android hosts file

Leave **System disk read-only** enabled. After selecting HeliBoard, the debloater stores the [blocklist](hosts) at `/data/adb/mumu-hosts/hosts` and bind-mounts it over `/system/etc/hosts`. The KernelSU hook `/data/adb/post-fs-data.d/01_mumu_hosts.sh` reapplies it at boot. The original file stays intact and its entries are hidden while the mount is active.

Merge any custom entries into [`hosts`](hosts) before running the script. Reruns verify the checksum and reuse unchanged mounts. A missing KernelSU daemon or a conflicting mount stops the script before package and Windows cleanup. See [verification and removal](MUMU_OPTIMIZATION_GUIDE.md#verify-the-hosts-blocklist-after-a-cold-boot) and [Windows profile changes](MUMU_OPTIMIZATION_GUIDE.md#run-the-debloater).

---

## 7. Home Screen Launcher Architecture & "Search games & apps" Bar

### What is the Home Screen?
* **Base Package**: **Lawnchair 15** (v15.0.0.6, package `app.lawnchair`, installed in `/system/priv-app/Lawnchair/Lawnchair.apk`).
* **Source Base**: Lawnchair is a popular open-source launcher based on Google's AOSP Launcher3 (Pixel Launcher).
* **NetEase Modifications**: NetEase took Lawnchair 15 and created a proprietary fork by injecting NetEase tracking classes (`com.mumu.core.ad.*`, `com.mumu.core.search.*`, `com.mumu.core.view.MuMuRootView`). In this custom build, NetEase embedded a hardcoded top search bar layout (`res/layout/mumu_search_bar_view.xml`, View ID `app:id/mumu_search_bar`).

### What is the "Search games & apps" Bar?
* **Original Functionality**:
  * Connected directly to the **MuMu App Store (`com.mumu.store`)**.
  * Periodically pulled sponsored game advertisements, trending titles, and animated banners from NetEase ad networks (`api.mumu.netease.com`) into `app:id/searchAdListView`.
  * Tapping the bar launched `com.mumu.store` with pre-filled search intents (`mumu://store/search/`) to download sponsored games.
* **Why it is Blank & Unresponsive Now**:
  * With `com.mumu.store` disabled and NetEase ad domains blocked in `/system/etc/hosts`, the dynamic ad stream cannot load.
  * The search bar reverts to its hardcoded fallback string: `mumu_search_hint_text_oversea` = **"Search games & apps"**.
  * Tapping it tries to launch an intent targeted at `com.mumu.store`, which Android silently ignores because the package is disabled.

### Upstream Replacement Executed
* **Active Version**: **Official Lawnchair 15 Beta 3** (`v15.0.0-beta3.0`, Version Code `1500020300`).
* **Cryptographic Signing**: Resigned with the standard **AOSP Platform Key** (`SHA256: C8:A2:E9:BC:CF...`, matching MuMu's system ROM testkey). This grants Lawnchair authentic system privilege (`FLAG_SYSTEM | FLAG_PRIVILEGED`), enabling Quickstep to read internal settings keys (`swipe_bottom_to_notification_enabled`) without Android 15 `SecurityException` crashes.
* **KernelSU Early Bind-Mount**: Deployed via `/data/adb/post-fs-data.d/00_lawnchair.sh` at PID 1 early boot before `PackageManagerService` starts. This prevents overlayfs scratch corruption on `sda8`, avoids kernel `EPERM` errors on vold unmount, and keeps the factory squashfs base ROM untouched.
* **Result**:
  - The proprietary `app:id/mumu_search_bar` and all NetEase ad tracking libraries are **100% eliminated**.
  - All user apps remain preserved in the App Drawer in alphabetical order.
  - The home screen now features the clean, upstream Material 3 Pixel-style launcher layout.
  - Full official settings menu (Home settings, themes, icon packs, dock settings) is active and functional.

### Reinstall or restore Lawnchair

Run `.\restore_lawnchair.ps1 @vm` to restore the factory launcher. This clears the launcher layout and settings. The hosts blocklist remains active.

Both launcher scripts check the mount source and try a normal unmount first. If Android reports `Device or resource busy`, the script checks the source again, detaches the busy mount with `umount -l` and verifies that it is gone. An unexpected mount or other unmount error stops the operation. See [launcher recovery](MUMU_OPTIMIZATION_GUIDE.md#restore-the-factory-launcher).

---

## 8. Open-Source Utility Suite (FOSS)

The following vetted open-source utilities are recommended to replace bare-bones or proprietary system components:

| Application | Package | Version | Source / Download | Purpose & Key Features |
| :--- | :--- | :--- | :--- | :--- |
| **Material Files** | `me.zhanghai.android.files` | `v1.7.5` | [GitHub Releases](https://github.com/zhanghai/MaterialFiles/releases) | Desktop-grade **Dual-Pane File Manager**, KernelSU root explorer, built-in archive extraction (`.zip`, `.7z`), SMB Windows shares. |
| **Image 2 Wallpaper** | `com.shirobakama.wallpaper` | `v2.1.3` | [Google Play / F-Droid](https://github.com/shirobakama/Image2Wallpaper) | Wallpaper utility allowing 1:1 pixel scaling, fit to screen, no scrolling, stretch, rotate, and aspect-ratio alignment without forced cropping. |
| **Droid-ify** | `com.looker.droidify` | `v0.7.8` | [GitHub Releases](https://github.com/Droid-ify/client/releases) | Material You client for F-Droid open-source repository; automatic updates for FOSS utilities. |
| **Termux** | `com.termux` | `v0.118.3` (x86_64) | [GitHub Releases](https://github.com/termux/termux-app/releases) | Full native x86_64 Linux terminal environment and `pkg` package manager (`python`, `git`, `curl`, etc.). |
| **VLC for Android** | `org.videolan.vlc` | `v3.7.1` (x86_64) | [VideoLAN / F-Droid](https://get.videolan.org/vlc-android/) | Native x86_64 hardware-accelerated media player supporting all audio/video formats and network streams. |

---

## 9. Repository Structure

* [`README.md`](README.md): 简体中文文档 (Simplified Chinese).
* [`README_EN.md`](README_EN.md): English documentation.
* [`MUMU_OPTIMIZATION_GUIDE.md`](MUMU_OPTIMIZATION_GUIDE.md): Complete step-by-step technical guide for reproducing the setup from scratch.
* [`replace_lawnchair.ps1`](replace_lawnchair.ps1): Automated script that deploys official platform-signed Lawnchair 15 Beta 3 via KernelSU `post-fs-data.d` bind-mount.
* [`restore_lawnchair.ps1`](restore_lawnchair.ps1): Restores the factory launcher, removes its KernelSU hook and resets the home-screen layout.
* [`mumu_debloater.ps1`](mumu_debloater.ps1): Automated script that disables NetEase tracking, promotional stores, ad engines, and host scanners.
* [`mumu_common.ps1`](mumu_common.ps1): Shared installation and VM resolution, checked native commands, checksum/signature verification, and keyboard/launcher readiness checks.
* [`tests/run.ps1`](tests/run.ps1): Isolated regression checks using fake CLI, ADB and Java processes under both supported PowerShell hosts.
* [`install_apk.ps1`](install_apk.ps1): High-speed ADB installer script with file picker dialog and automatic bridge/NAT routing.
* [`install_apk.bat`](install_apk.bat): Windows batch wrapper for dragging and dropping APKs or double-click to install.
* [`register_context_menu.ps1`](register_context_menu.ps1): Adds "Install in MuMu Player (ADB)" to Windows Explorer right-click menu for `.apk` files.
* [`unregister_context_menu.reg`](unregister_context_menu.reg): Unregisters the right-click context menu.
* [`hosts`](hosts): Standalone blocklist file for Android's `/system/etc/hosts`.
* [`LICENSE`](LICENSE): MIT License.
* [`.gitignore`](.gitignore): Excludes binary blobs (`*.apk`, `*.jar`, `*.key`), local backups, and debug logs from Git.
