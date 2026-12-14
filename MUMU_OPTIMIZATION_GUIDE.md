# MuMu Player 12 setup and optimization for Android 15

To disable bundled apps and block ad domains, [select your instance](#select-your-instance), [install HeliBoard](#install-heliboard), then [run the debloater](#run-the-debloater). You can keep the stock launcher and use NAT throughout.

| Other tasks | When to use them |
| --- | --- |
| [Replace Lawnchair](#replace-lawnchair) | Remove the inactive “Search games & apps” bar. |
| [Restore the factory launcher](#restore-the-factory-launcher) | Undo the launcher replacement or recover from a failed install. |
| [Configure bridge mode](#configure-bridge-mode) | Give the emulator its own IP address on your LAN. |
| [Share pictures with Android](#share-pictures-with-android) | Make images copied from Windows appear in the Android media picker. |
| [Run the regression tests](#run-the-regression-tests) | Check the scripts without connecting to an emulator. |

## Select your instance

This guide covers MuMu Player 12 on Windows with a 64-bit Android 15 guest (SDK 35). The reference setup used the MuMu 6.0 client, core 6.8.1.0 and KernelSU. Debloating and launcher changes require root access through ADB. Both the hosts blocklist and the replacement launcher use KernelSU boot hooks.

1. Start the target instance in MuMu and check its index in the multi-instance manager.
2. Open Windows PowerShell 5.1 or PowerShell 7 in the repository folder. Keep [`mumu_common.ps1`](mumu_common.ps1) beside the other scripts.
3. Set `VmIndex` below to the index you checked. Keep this PowerShell session open so the examples can reuse `@vm`.

```powershell
. .\mumu_common.ps1
$install = Resolve-MumuInstallation
$install | Format-List
$vm = @{ MumuInstallDir = $install.InstallDir; VmIndex = 1 }
& $install.CliPath info -v $vm.VmIndex
```

Check the printed installation folder, CLI and ADB paths. Confirm that `index` matches your instance and `android_version` is `15.0`. The scripts default to instance `1`.

### How the scripts find MuMu

1. An explicit `-MumuInstallDir` takes priority. Choose the installation folder that contains `nx_main`.
2. Otherwise, the scripts use `MUMU_INSTALL_DIR` if set. This also works for `install_apk.bat` when launched from a process that inherits the variable.
3. With neither override, the scripts check Windows uninstall records and the `Netease\MuMu Player 12` folder under Windows Program Files. They require `nx_main\mumu-cli.exe` and either `nx_device\15.0\shell\adb.exe` or `shell\adb.exe`.

If detection finds zero or multiple installations, replace the `$install = ...` line above with the following, then rerun the setup block. Enter your actual path without surrounding quotes. An invalid override stops the script.

```powershell
$install = Resolve-MumuInstallation -MumuInstallDir (Read-Host 'MuMu installation folder')
```

To reuse the selected folder for a batch install in the same session, set `$env:MUMU_INSTALL_DIR = $install.InstallDir` and run [`install_apk.bat`](install_apk.bat). The batch file targets VM 1. For another instance, use `.\install_apk.ps1 @vm` or register the Explorer menu below.

In NAT mode the scripts query the instance's assigned ADB port. Only the debloater can start a stopped instance. It waits up to 75 seconds for Android startup. If ADB still reports the device offline, the scripts retry the selected endpoint up to five attempts in total.

### Optional Explorer menu

Run [`register_context_menu.ps1`](register_context_menu.ps1) from the checkout you plan to keep. Preview the paths first, then run the second command to add **Install in MuMu Player (ADB)** to the current user's APK menu.

```powershell
.\register_context_menu.ps1 @vm -WhatIf
.\register_context_menu.ps1 @vm
```

The menu saves the absolute installer path, MuMu folder and VM index under `HKCU`. Rerun registration if you move either folder or change instances. This also replaces an older registration. Import [`unregister_context_menu.reg`](unregister_context_menu.reg) to remove the menu.

## Install HeliBoard

The debloater disables the bundled Sogou keyboard. Download the [HeliBoard APK](https://github.com/HeliBorg/HeliBoard/releases), run the installer and select the APK in the file picker.

```powershell
.\install_apk.ps1 @vm
```

Look for `SUCCESS: APK installed successfully into MuMu Player.` Cancelling the picker also returns exit code `0`, so check the message. The installer uses `adb install -r -d -g`, which requests runtime permissions. Only install APKs you trust.

The debloater enables `helium314.keyboard/.latin.LatinIME` and checks that Android selected it as the default. If this check fails, the script stops before disabling Sogou, changing other packages, mounting the hosts file or cleaning up Windows.

## Run the debloater

> [!WARNING]
> Back up the instance first. The blocklist hides your existing Android hosts entries while mounted. The script also changes MuMu files in your Windows profile. Those Windows changes can affect other instances. If a step fails, earlier changes remain in place.

Review what [`mumu_debloater.ps1`](mumu_debloater.ps1) changes before running it.

| Scope | Changes |
| --- | --- |
| Android user 0 | Removes `com.nemu.googleinstaller` for this user with `-k` to keep its data. Disables the packages listed below if present. |
| Android system | Mounts the repository’s [hosts file](hosts) over `/system/etc/hosts` and verifies its checksum before changing packages. The system disk can stay read-only. |
| Windows ad cache | Clears the contents of `data\ProgramAds\advertisement` and tries to stop `MuMuNxService` from the selected installation. |
| Windows configuration | Replaces `data\ProgramAds\programAds.json` and `configs\report_app_data_config.json` with `{}` and marks them read-only if they exist. |

Windows paths above are relative to `%APPDATA%\Netease\MuMuPlayer`. Save copies of the two JSON files if you want to restore them later. See the [desktop banner investigation](DESKTOP_AD_BANNER_INVESTIGATION.md) for details.

<details>
<summary>Packages disabled for Android user 0</summary>

| Component | Package |
| --- | --- |
| MuMu Store | `com.mumu.store` |
| MuMu shared SDK | `com.mumu.shared.sdk` |
| MuMu Accelerator | `com.mumu.acc` |
| Device identifier service | `com.nemu.oaidmanager` |
| Network location provider | `com.nemu.nlp` |
| Sogou keyboard | `com.sohu.inputmethod.sogou.chuizi` |
| Chromium | `com.android.chromium` |
| Camera | `com.android.camera2` |

The script skips missing or already disabled packages and leaves `com.netease.mumu.cloner` alone.

</details>

```powershell
.\mumu_debloater.ps1 @vm
```

On success, open a text field in Android and check that HeliBoard appears. The script verifies the keyboard, package state and blocklist. Stopping the Windows banner process is best effort. If the script exits with code `1`, check its error message before retrying.

### Verify the hosts blocklist after a cold boot

You can leave **System disk read-only** enabled. The debloater stores the blocklist in `/data/adb/mumu-hosts/hosts` and installs a separate KernelSU hook at `/data/adb/post-fs-data.d/01_mumu_hosts.sh`. The hook mounts that file over `/system/etc/hosts` at startup. The underlying system file stays intact. Older direct edits to a writable system overlay may still exist underneath.

Shut down the instance completely and start it again. In the same PowerShell session, run these checks **before rerunning the debloater**.

```powershell
$connection = New-MumuConnection @vm -Root
Test-MumuManagedMount $connection '/system/etc/hosts' '/data/adb/mumu-hosts/hosts'
(Invoke-MumuShell $connection 'sha256sum /system/etc/hosts /data/adb/mumu-hosts/hosts').StdOut
```

Expect `True` and two identical hashes. If the mount is missing, check that KernelSU runs `post-fs-data.d` scripts on this image. A missing KernelSU daemon or a conflicting mount stops the debloater before it disables packages or cleans up Windows.

- **Update** — Edit [`hosts`](hosts) to include any custom entries you need, then rerun the debloater. It verifies the upload and active file with SHA-256 and reuses an unchanged mount. If another tool already mounts a hosts file, resolve the conflict first.
- **Disable** — To expose the underlying hosts file again, move `01_mumu_hosts.sh` out of `post-fs-data.d` and fully restart the VM. This leaves the keyboard, package state and launcher alone. Running the debloater again reinstalls the hook.

## Replace Lawnchair

MuMu's launcher keeps its “Search games & apps” bar after you disable the store. If the inactive bar bothers you, you can replace the launcher with Lawnchair 15 Beta 3. Save your work first. Both launcher scripts restart the Android runtime.

> [!CAUTION]
> This procedure is specific to the MuMu image that uses the [public AOSP platform test key](https://source.android.com/docs/core/ota/sign_builds). Anyone can sign an APK with that key. Use a trusted upstream APK and keep this setup confined to a test instance. The signature check confirms a match with the repository certificate. It cannot establish where the APK came from.

### Prepare the files

Start with [the instance settings](#select-your-instance). Make sure `java.exe` is on `PATH` and adjust the OpenSSL path below if needed. Save these files in the repository folder.

| Source | Local filename |
| --- | --- |
| [Lawnchair 15 Beta 3](https://github.com/LawnchairLauncher/lawnchair/releases/tag/v15.0.0-beta3.0) | `Lawnchair.15.0.0.Beta.3.0.apk` |
| [uber-apk-signer 1.3.0](https://github.com/patrickfav/uber-apk-signer/releases/tag/v1.3.0) | `uber-apk-signer.jar` |
| [AOSP platform test key](https://raw.githubusercontent.com/aosp-mirror/platform_build/master/target/product/security/platform.pk8) | `platform.pk8` |

Use the [certificate in this repository](platform.x509.pem). Its SHA-256 fingerprint is `C8:A2:E9:BC:CF:59:7C:2F:B6:DC:66:BE:E2:93:FC:13:F2:FC:47:EC:77:BC:6B:2B:0D:52:C1:1F:51:19:2A:B8`.

### Sign the APK

Run these commands in the repository folder. They create `platform.key` and `platform.p12`. If you already have files with those names, move them aside first.

```powershell
$openssl = Join-Path $env:ProgramFiles 'Git\usr\bin\openssl.exe'
& $openssl pkcs8 -inform DER -nocrypt -in platform.pk8 -out platform.key
if ($LASTEXITCODE -ne 0) { throw 'Key conversion failed.' }

& $openssl pkcs12 -export -in platform.x509.pem -inkey platform.key -out platform.p12 -name platform -password pass:android
if ($LASTEXITCODE -ne 0) { throw 'Keystore creation failed.' }

$signerArgs = @(
    '-jar', '.\uber-apk-signer.jar', '-a', '.\Lawnchair.15.0.0.Beta.3.0.apk',
    '--ks', 'platform.p12', '--ksAlias', 'platform',
    '--ksPass', 'android', '--ksKeyPass', 'android', '--allowResign', '-o', '.'
)
java.exe @signerArgs
if ($LASTEXITCODE -ne 0) { throw 'APK signing failed.' }
```

Check that the signer created **`Lawnchair.15.0.0.Beta.3.0-aligned-signed.apk`**. Keep the original APK unchanged. Git ignores the APKs, JAR, private key and keystore.

### Deploy and verify

With the instance running, use the signed output and JAR from the previous step. These are the default filenames for [`replace_lawnchair.ps1`](replace_lawnchair.ps1). For other locations, pass `-SignedApkPath` and `-SignerJarPath`.

```powershell
.\replace_lawnchair.ps1 @vm
```

1. The script verifies the APK signature before connecting to MuMu. It never signs the APK itself.
2. On first install, it saves the original APK to `backup\vm-<index>\Lawnchair_mumu_original.apk` and checks its size and SHA-256. **Keep this backup with the matching instance.**
3. It verifies the upload and mounts the module APK over `/system/priv-app/Lawnchair/Lawnchair.apk`. After checking the live mount and checksum, it writes the KernelSU boot hook at `/data/adb/post-fs-data.d/00_lawnchair.sh`. The module uses `skip_mount` to avoid a second mount.
4. It restarts Android, waits up to 90 seconds for the package manager, then allows up to 30 seconds for `app.lawnchair` to hold the HOME role and run.

Press Home and confirm the MuMu search bar is gone. If you see “Phone is starting…” or a timeout, use the checks below before retrying.

| Symptom | What to check |
| --- | --- |
| Signature verification fails | Check Java, the signer JAR and the `-aligned-signed.apk` filename. The upstream signature can cause Quickstep settings errors on this image. |
| A replacement is mounted but the original backup is missing | Restore the factory launcher before creating another backup. |
| Android stays on the fallback home screen | Check that KernelSU loads the boot hook. Avoid uninstalling `app.lawnchair` or editing the system overlay directly. Uninstalling can remove the HOME role, and a damaged overlay can leave the APK inaccessible. |

## Restore the factory launcher

> [!WARNING]
> Restoring **clears Lawnchair settings and the home-screen layout**. It leaves the debloater's package, hosts and Windows changes in place.

Start the instance, [select the same index](#select-your-instance) and run [`restore_lawnchair.ps1`](restore_lawnchair.ps1).

```powershell
.\restore_lawnchair.ps1 @vm
```

The script checks for the underlying factory APK or a nonempty backup before removing the mount. It accepts the older `backup\Lawnchair_mumu_original.apk` only for VM 1. If it needs to copy a backup, it verifies the restored bytes before removing the boot hook and module. It then clears launcher data, restarts Android and verifies the HOME role and running process.

When replacing an existing installation or restoring the factory launcher, the script checks that the mount points to the expected module APK. It tries a normal unmount first. If Android still holds the APK open and reports `Device or resource busy`, the script rechecks the source, uses `umount -l` and confirms that the mount is gone. A `Detaching busy mount` message is expected in this case. Android releases the old file as its processes restart.

A foreign mount, stacked mounts, a different unmount error or a failed detach stops restoration before the script removes the hook or module. Check the error before retrying. After a successful restore, fully restart MuMu and press Home to confirm the factory launcher opens. The hosts hook remains active.

If neither source is available, the script leaves the module and hook in place. It cannot repair a damaged scratch partition. Recover the original backup for that instance before retrying.

## Configure bridge mode

Keep NAT unless you need a separate LAN address. Bridge mode gives the VM its own address and uses ADB on port `5555`. Use a trusted network. Throughput and latency depend on your adapter, network and workload.

1. In MuMu settings, open **Network Settings** and select **Bridge Mode**.
2. Choose the active physical Ethernet or Wi-Fi adapter, select **DHCP**, save and restart the instance.
3. In the same PowerShell session, check which device the scripts resolve.

```powershell
. .\mumu_common.ps1
$connection = New-MumuConnection @vm
$connection.Device
```

Expect the VM's LAN IP followed by `:5555`. The helper matches the VM's MAC address on the selected adapter and probes its subnet if necessary. If discovery fails or finds multiple matches, check the adapter, DHCP lease and stale neighbor entries. The scripts stop instead of falling back to NAT.

## Share pictures with Android

Copy an image to MuMu's shared Pictures folder. On the reference installation, `%USERPROFILE%\Documents\MuMu共享文件夹\Pictures\` maps to `/sdcard/Pictures/` in Android. Check MuMu's shared folder settings if your path differs.

If a file appears in Android's file manager but is missing from the gallery, request a media scan. After [selecting your instance](#select-your-instance), replace `wallpaper.png` with the actual filename. This works in both NAT and bridge mode.

```powershell
. .\mumu_common.ps1
$connection = New-MumuConnection @vm
$file = [uri]::EscapeDataString('wallpaper.png')
& $connection.AdbPath -s $connection.Device shell "am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d 'file:///sdcard/Pictures/$file'"
```

Reopen the gallery or wallpaper picker. You can use [Material Files](https://github.com/zhanghai/MaterialFiles/releases) (`me.zhanghai.android.files`) to check the shared folder and Image 2 Wallpaper (`com.shirobakama.wallpaper`) to adjust scaling and placement. Install optional APKs with `.\install_apk.ps1 @vm`.

## Run the regression tests

The [test suite](tests/run.ps1) compiles stand-ins for MuMu CLI, ADB and Java with the Windows .NET Framework compiler. It runs without a live emulator and checks install paths, the Explorer menu preview, VM selection, network discovery, keyboard activation, blocklist updates and rollback, package changes, busy launcher mounts, launcher recovery and APK installation.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\run.ps1
pwsh.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\run.ps1
```
