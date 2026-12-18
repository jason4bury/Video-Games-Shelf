<#
    Test start (not in the release). Starts Video Games Shelf with an empty test data folder and runs the
    test steps in tools\test: it picks made-up consoles, adds made-up games with made-up covers, tries the
    tabs, search, sort, Show filters, the Add game form, the wish list, Got it, Lend and Got it back,
    CSV export and import (and a foreign CSV), and the web page on this PC only (page, JSON, covers, odd
    paths, POST, host names, prices, port check) and Save as web page. It saves a picture of the window
    and of each dialog, and writes PASS/FAIL lines to test-log.txt in the output folder.
        .\tools\Test-Start.ps1                 (light look)
        .\tools\Test-Start.ps1 -Look Dark
    Close the window when the log says DONE. Never uses your own shelf.
#>
param([ValidateSet('Light', 'Dark')][string]$Look = 'Light')
$root = Join-Path ([IO.Path]::GetTempPath()) ('vgs-test-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
$data = Join-Path $root 'data'; $out = Join-Path $root 'out'
New-Item -ItemType Directory $data, $out -Force | Out-Null
$env:VGS_DATA_DIR = $data
$env:VGS_TEST_OUT = $out
$env:VGS_TEST_HOOK = Join-Path $PSScriptRoot 'test\Test-Hook.ps1'
$env:VGS_TEST_STEPS = Join-Path $PSScriptRoot 'test\Test-Steps.ps1'
$env:VGS_THIS_PC_ONLY = '1'
$env:VGS_LOOK = $Look
$env:VGS_SHOW_ADDRESS = '192.168.1.20|GAMES-PC'
$app = Join-Path (Split-Path $PSScriptRoot) 'src\Video-Games-Shelf.ps1'
Start-Process powershell.exe -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', "`"$app`""
Write-Output "Test output: $out (test-log.txt and pictures)"
