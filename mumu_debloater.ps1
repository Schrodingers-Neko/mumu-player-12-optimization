# Disable MuMu adware only after verifying a working replacement keyboard.
param(
    [ValidateRange(0,2147483647)][int]$VmIndex = 1,
    [ValidateNotNullOrEmpty()][string]$MumuInstallDir
)
$ErrorActionPreference = 'Stop'

function Install-MumuHosts {
    param($Connection)
    $target = '/system/etc/hosts'
    $dir = '/data/adb/mumu-hosts'
    $source = "$dir/hosts"
    $hook = '/data/adb/post-fs-data.d/01_mumu_hosts.sh'
    $id = [guid]::NewGuid().ToString('N')
    $stage = "$dir/hosts-$id"
    $newHook = "$dir/hook-$id"
    $mounted = Test-MumuManagedMount $Connection $target $source
    if (-not (Test-MumuFile $Connection '/data/adb/ksud')) { throw 'The hosts blocklist requires KernelSU boot hooks.' }
    $tmp = [IO.Path]::GetTempFileName()
    try {
        $text = (Get-Content -LiteralPath (Join-Path $PSScriptRoot 'hosts') -Raw -Encoding UTF8) -replace "`r`n", "`n"
        [IO.File]::WriteAllText($tmp, $text, (New-Object Text.UTF8Encoding($false)))
        $expected = (Get-FileHash -LiteralPath $tmp -Algorithm SHA256).Hash
        Invoke-MumuShell $Connection "mkdir -p '$dir' /data/adb/post-fs-data.d && chmod 700 '$dir'" | Out-Null
        $bootScript = @'
#!/system/bin/sh
set -e
[ -s /data/adb/mumu-hosts/hosts ]
if grep -q ' /system/etc/hosts ' /proc/mounts; then exit 0; fi
mount -o bind /data/adb/mumu-hosts/hosts /system/etc/hosts
'@
        Invoke-MumuShell $Connection "cat > '$newHook' <<'MUMU_EOF'`n$bootScript`nMUMU_EOF" | Out-Null
        Invoke-MumuShell $Connection "chmod 755 '$newHook' && sh -n '$newHook'" | Out-Null

        $publishHook = "mv -f '$newHook' '$hook' && test -x '$hook'"
        if ($mounted -and ((Invoke-MumuShell $Connection "sha256sum '$target'").StdOut -split '\s+')[0] -eq $expected) {
            # Refresh the boot hook without stacking another mount.
            Invoke-MumuShell $Connection $publishHook | Out-Null
            return
        }
        Send-MumuVerifiedFile $Connection $tmp $stage
        Invoke-MumuShell $Connection "chmod 644 '$stage' && chcon u:object_r:system_file:s0 '$stage'" | Out-Null
        if ($mounted) { Dismount-MumuFile $Connection $target $source }
        try {
            # Check the new bind before replacing the last working boot source.
            Invoke-MumuShell $Connection "mount -o bind '$stage' '$target'" | Out-Null
            if (-not (Test-MumuManagedMount $Connection $target $stage)) { throw 'Hosts mount missing.' }
            if (((Invoke-MumuShell $Connection "sha256sum '$target'").StdOut -split '\s+')[0] -ne $expected) {
                throw 'Mounted hosts checksum mismatch.'
            }
            Invoke-MumuShell $Connection $publishHook | Out-Null
            Invoke-MumuShell $Connection "mv -f '$stage' '$source'" | Out-Null
        } catch {
            if (Test-MumuManagedMount $Connection $target $stage) { Dismount-MumuFile $Connection $target $stage }
            if ($mounted) { Invoke-MumuShell $Connection "mount -o bind '$source' '$target'" | Out-Null }
            throw
        }
        if (-not (Test-MumuManagedMount $Connection $target $source)) { throw 'Hosts mount verification failed.' }
    } finally {
        Remove-Item -LiteralPath $tmp -Force
        Invoke-MumuShell $Connection "rm -f '$stage' '$newHook'" -AllowFailure | Out-Null
    }
}

try {
    . (Join-Path $PSScriptRoot 'mumu_common.ps1')
    $connection = New-MumuConnection -MumuInstallDir $MumuInstallDir -VmIndex $VmIndex -Launch -Root
    Enable-MumuHeliBoard $connection
    Install-MumuHosts $connection
    $googleInstaller = 'com.nemu.googleinstaller'
    if (Test-MumuPackage $connection $googleInstaller) {
        # Uninstall for user 0, keeping the system APK recoverable.
        $uninstall = Invoke-MumuShell $connection "pm uninstall -k --user 0 $googleInstaller"
        if ($uninstall.StdOut -ne 'Success' -or (Test-MumuPackage $connection $googleInstaller)) { throw "Could not uninstall $googleInstaller." }
    }
    $packagesToDisable = @(
        'com.mumu.store', 'com.mumu.shared.sdk', 'com.mumu.acc',
        'com.nemu.oaidmanager', 'com.nemu.nlp', 'com.sohu.inputmethod.sogou.chuizi',
        'com.android.chromium', 'com.android.camera2'
    )
    foreach ($package in $packagesToDisable) {
        if (-not (Test-MumuPackage $connection $package) -or (Test-MumuPackage $connection $package -Disabled)) { continue }
        Invoke-MumuShell $connection "am force-stop $package" | Out-Null
        Invoke-MumuShell $connection "pm disable-user --user 0 $package" | Out-Null
        if (-not (Test-MumuPackage $connection $package -Disabled)) { throw "Could not verify that $package is disabled." }
    }
    $adsDir = Join-Path $env:APPDATA 'Netease\MuMuPlayer\data\ProgramAds'
    $advertisementDir = Join-Path $adsDir 'advertisement'
    if (Test-Path -LiteralPath $advertisementDir -PathType Container) {
        $resolvedAds = [IO.Path]::GetFullPath($advertisementDir).TrimEnd('\') + '\'
        Get-ChildItem -LiteralPath $advertisementDir -Force | ForEach-Object {
            $resolvedChild = [IO.Path]::GetFullPath($_.FullName)
            if (-not $resolvedChild.StartsWith($resolvedAds, [StringComparison]::OrdinalIgnoreCase) -or ($_.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "Unsafe ad cache entry: $resolvedChild" }
            Remove-Item -LiteralPath $resolvedChild -Recurse -Force
        }
    }
    $reportConfig = Join-Path $env:APPDATA 'Netease\MuMuPlayer\configs\report_app_data_config.json'
    foreach ($path in @((Join-Path $adsDir 'programAds.json'), $reportConfig)) {
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            Set-ItemProperty -LiteralPath $path -Name IsReadOnly -Value $false
            [IO.File]::WriteAllText($path, '{}', (New-Object Text.UTF8Encoding($false)))
            Set-ItemProperty -LiteralPath $path -Name IsReadOnly -Value $true
        }
    }
    $servicePath = Join-Path $connection.InstallDir 'nx_main\MuMuNxService.exe'
    Get-Process -Name 'MuMuNxService' -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $servicePath } | ForEach-Object {
        try { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue } catch {}
    }
    Write-Host 'Debloating completed; keyboard, package state and blocklist verified.' -ForegroundColor Green
    exit 0
} catch {
    [Console]::Error.WriteLine("Debloating failed: $($_.Exception.Message)")
    exit 1
}
