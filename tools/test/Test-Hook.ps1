[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Test functions run from the app''s timers, outside the script scope.')]
param()
# Test hook, dot-sourced by the app after it starts (VGS_TEST_HOOK). Made-up data only.
$global:VgsWin = $script:Window
$global:T = @{ Out = $env:VGS_TEST_OUT; Log = New-Object Collections.Generic.List[string]; Steps = New-Object Collections.Generic.Queue[scriptblock] }
function global:Write-T([string]$m) { $global:T.Log.Add($m); Add-Content -LiteralPath (Join-Path $global:T.Out 'test-log.txt') -Value $m -Encoding UTF8 }
function global:Save-Shot($w, [string]$name) {
    $w.UpdateLayout()
    $el = $w.Content
    $wd = [int][Math]::Ceiling($el.ActualWidth); $ht = [int][Math]::Ceiling($el.ActualHeight)
    $dv = New-Object Windows.Media.DrawingVisual
    $dc = $dv.RenderOpen()
    $dc.DrawRectangle($w.Background, $null, (New-Object Windows.Rect 0, 0, $wd, $ht))
    $vb = New-Object Windows.Media.VisualBrush $el
    $dc.DrawRectangle($vb, $null, (New-Object Windows.Rect 0, 0, $wd, $ht))
    $dc.Close()
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap ($wd, $ht, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($dv)
    $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Create((Join-Path $global:T.Out "$name.png")); $enc.Save($fs); $fs.Dispose()
}
function global:New-FakeCover([string]$Title, [string]$A, [string]$B) {
    $w = 300; $h = 375
    $dv = New-Object Windows.Media.DrawingVisual
    $dc = $dv.RenderOpen()
    $c1 = [Windows.Media.ColorConverter]::ConvertFromString($A); $c2 = [Windows.Media.ColorConverter]::ConvertFromString($B)
    $dc.DrawRectangle((New-Object Windows.Media.LinearGradientBrush $c1, $c2, 60), $null, (New-Object Windows.Rect 0, 0, $w, $h))
    for ($i = 0; $i -lt 6; $i++) { $dc.DrawEllipse((New-Object Windows.Media.SolidColorBrush ([Windows.Media.Color]::FromArgb(40, 255, 255, 255))), $null, (New-Object Windows.Point (40 + 45 * $i), (90 + 30 * ($i % 3))), (18 + 6 * $i), (18 + 6 * $i)) }
    $ft = New-Object Windows.Media.FormattedText ($Title.ToUpper(), [Globalization.CultureInfo]::InvariantCulture, 'LeftToRight', (New-Object Windows.Media.Typeface 'Segoe UI Black'), 34, [Windows.Media.Brushes]::White)
    $ft.MaxTextWidth = 260; $ft.TextAlignment = 'Center'
    $dc.DrawText($ft, (New-Object Windows.Point 20, 230))
    $dc.Close()
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap ($w, $h, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($dv); $rtb.Freeze()
    return $rtb
}
function global:Add-Step([scriptblock]$s) { $global:T.Steps.Enqueue($s) }
function global:Invoke-Later([int]$ms, [scriptblock]$s) {
    $tm = New-Object Windows.Threading.DispatcherTimer
    $tm.Interval = [TimeSpan]::FromMilliseconds($ms)
    $tm.Tag = $s
    $tm.Add_Tick({ $this.Stop(); try { & $this.Tag } catch { Write-T "FAIL step error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)" } })
    $tm.Start()
}
function global:Get-Dialog { foreach ($w in $global:VgsWin.OwnedWindows) { if ($w.IsVisible) { return $w } }; return $null }
function global:Test-That([bool]$ok, [string]$what) { Write-T $(if ($ok) { "PASS $what" } else { "FAIL $what" }) }
$script:Runner = New-Object Windows.Threading.DispatcherTimer
$script:Runner.Interval = [TimeSpan]::FromMilliseconds(500)
$script:Runner.Add_Tick({
        if ($script:Busy) { return }
        if (-not $global:T.Steps.Count) { $script:Runner.Stop(); Write-T 'DONE'; return }
        $s = $global:T.Steps.Dequeue()
        try { & $s } catch { Write-T "FAIL step error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)" }
    })

. $env:VGS_TEST_STEPS
$script:Runner.Start()



