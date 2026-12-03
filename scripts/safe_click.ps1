param(
    [Parameter(Mandatory = $true)][int]$ClientX,
    [Parameter(Mandatory = $true)][int]$ClientY,
    [string]$ProcessName = 'liti',
    [switch]$Activate
)

$ErrorActionPreference = 'Stop'

Add-Type @"
using System;
using System.Runtime.InteropServices;

public class SafeWinMsg {
    [DllImport("user32.dll")]
    public static extern IntPtr SendMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern bool PostMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);

    [DllImport("user32.dll")]
    public static extern bool SetForegroundWindow(IntPtr hWnd);

    [DllImport("user32.dll")]
    public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

    public const uint WM_MOUSEMOVE = 0x0200;
    public const uint WM_LBUTTONDOWN = 0x0201;
    public const uint WM_LBUTTONUP = 0x0202;
    public const int MK_LBUTTON = 0x0001;
}
"@

if (Get-Process -Name WXWork -ErrorAction SilentlyContinue) {
    Write-Warning 'WXWork is running. This script uses PostMessage only and will not move the global mouse. Do not switch to SetCursorPos/mouse_event/SendInput.'
}

$process = Get-Process -Name $ProcessName -ErrorAction Stop | Select-Object -First 1
$h = $process.MainWindowHandle
if ($h.ToInt64() -eq 0) {
    throw "No main window handle for process '$ProcessName'."
}

if ($Activate) {
    # 仅在明确需要时使用；可能抢走企业微信焦点。
    [SafeWinMsg]::ShowWindow($h, 9) | Out-Null
    [SafeWinMsg]::SetForegroundWindow($h) | Out-Null
    Start-Sleep -Milliseconds 250
}

$lParam = [IntPtr](($ClientY -shl 16) -bor ($ClientX -band 0xFFFF))

[SafeWinMsg]::PostMessage($h, [SafeWinMsg]::WM_MOUSEMOVE, [IntPtr]::Zero, $lParam) | Out-Null
Start-Sleep -Milliseconds 100
[SafeWinMsg]::PostMessage($h, [SafeWinMsg]::WM_LBUTTONDOWN, [IntPtr]([SafeWinMsg]::MK_LBUTTON), $lParam) | Out-Null
Start-Sleep -Milliseconds 80
[SafeWinMsg]::PostMessage($h, [SafeWinMsg]::WM_LBUTTONUP, [IntPtr]::Zero, $lParam) | Out-Null

Write-Output "Safe click posted to $ProcessName at client ($ClientX,$ClientY). No global mouse movement."
