$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

$flutterCommand = Get-Command flutter -ErrorAction SilentlyContinue
if (-not $flutterCommand) {
    if (Test-Path 'C:\dev\flutter\bin\flutter.bat') {
        $env:Path = 'C:\dev\flutter\bin;' + $env:Path
    } else {
        throw 'Flutter was not found. Add the Flutter SDK bin directory to PATH.'
    }
}

if (-not $env:JAVA_HOME -and (Test-Path 'C:\Program Files\Eclipse Adoptium\jdk-17.0.21.10002-hotspot')) {
    $env:JAVA_HOME = 'C:\Program Files\Eclipse Adoptium\jdk-17.0.21.10002-hotspot'
}
if (-not $env:ANDROID_HOME -and (Test-Path 'C:\Android\sdk')) {
    $env:ANDROID_HOME = 'C:\Android\sdk'
    $env:ANDROID_SDK_ROOT = 'C:\Android\sdk'
}
if (-not $env:PUB_HOSTED_URL) {
    $env:PUB_HOSTED_URL = 'https://pub.flutter-io.cn'
}
if (-not $env:FLUTTER_STORAGE_BASE_URL) {
    $env:FLUTTER_STORAGE_BASE_URL = 'https://storage.flutter-io.cn'
}

# The JNI-based Android dependencies require this exact NDK. Install it before
# Gradle configuration to avoid Flutter's legacy sdkmanager auto-install path.
$ndkVersion = '28.2.13676358'
if ($env:ANDROID_HOME) {
    $ndkPath = Join-Path $env:ANDROID_HOME "ndk\$ndkVersion"
    if (-not (Test-Path $ndkPath)) {
        $androidCli = Join-Path $env:ANDROID_HOME 'cmdline-tools\latest\bin\android.exe'
        if (Test-Path $androidCli) {
            Write-Host "==> Installing Android NDK $ndkVersion"
            & $androidCli --sdk=$env:ANDROID_HOME sdk install "ndk/$ndkVersion"
        } else {
            Write-Warning "Android NDK $ndkVersion is not installed and Android CLI was not found."
        }
    }
}

Write-Host '==> Flutter doctor'
flutter doctor

Write-Host '==> Dependencies'
flutter pub get

Write-Host '==> Analyze'
flutter analyze

Write-Host '==> Tests'
flutter test

Write-Host '==> Windows release'
flutter build windows --release

Write-Host '==> Android release'
flutter build apk --release

$dist = Join-Path $root 'dist'
New-Item -ItemType Directory -Path $dist -Force | Out-Null

$windowsRelease = Join-Path $root 'build\windows\x64\runner\Release'
$windowsZip = Join-Path $dist 'LiTi-Windows-x64.zip'
if (Test-Path $windowsZip) { Remove-Item $windowsZip -Force }
Compress-Archive -Path (Join-Path $windowsRelease '*') -DestinationPath $windowsZip
Write-Host "Windows portable: $windowsZip"

$apk = Join-Path $root 'build\app\outputs\flutter-apk\app-release.apk'
$apkTarget = Join-Path $dist 'LiTi-Android.apk'
Copy-Item $apk $apkTarget -Force
Write-Host "Android APK: $apkTarget"

Get-ChildItem $dist | Select-Object Name, Length, LastWriteTime | Format-Table -AutoSize
