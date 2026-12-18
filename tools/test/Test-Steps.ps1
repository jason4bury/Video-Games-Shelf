[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidGlobalVars', '', Justification = 'Test functions run from the app''s timers, outside the script scope.')]
param()
# Steps: empty start, consoles, made-up games with covers, wish list, dialogs, CSV round trip, web page, theme shots.
Add-Step { Save-Shot $script:Window 'a-welcome'; Test-That ($script:Games.Count -eq 0 -and $script:Consoles.Count -eq 0) 'new install starts with an empty shelf and no consoles' }
Add-Step {
    Invoke-Later 700 { $d = Get-Dialog; Save-Shot $d 'b-picker'; $d.Close() }
    [void](Show-ConsolePicker)
}
Add-Step {
    foreach ($n in 'PS5', 'Switch', 'Mega Drive', 'PC') { [void](Add-Console $n) }
    $made = @(
        @('Starfall Racers', 'PS5', 'Disc', 'Playing', '2026-11-02', '49.99', 'Corner Games', 'Boxed like new', '22', 4, 'Launch edition', '', '#1F3B73', '#E0457B'),
        @('Castle of Clocks', 'PS5', 'Digital', 'Finished', '2026-03-14', '24.99', 'Online store', '', '41.5', 5, '', '', '#3B2A1A', '#C99A06'),
        @('Puddle Jumpers', 'Switch', 'Cartridge', 'Not started', '2026-12-01', '34.99', 'High street shop', 'Sealed', '', 0, '', '', '#1B7F5A', '#9BE15D'),
        @('Neon Harbour', 'Switch', 'Download code', '100% / Platinum', '2025-08-20', '15.00', 'Birthday present', '', '60', 5, 'Deluxe', 'Sam', '#2B1055', '#7597DE'),
        @('Moss and Mortar', 'Mega Drive', 'Cartridge', 'Gave up', '1993-12-24', '39.99', 'Toy shop', 'Loose', '5', 2, '', '', '#2E4A2E', '#A3B86C'),
        @('Tiny Tank Tactics', 'Mega Drive', 'Cartridge', 'Finished', '1994-06-11', '29.99', 'Car boot sale', 'Boxed', '12', 3, '', '', '', ''),
        @('The Last Lighthouse', 'PC', 'Digital', 'Playing', '2026-09-30', '19.99', 'Online store', '', '8', 4, '', '', '#0F2027', '#2C5364'),
        @('Orbit Golf 2', 'PC', 'Digital', 'Not started', '', '', '', '', '', 0, '', '', '', ''),
        @('Orbit Golf 10', 'PC', 'Digital', 'Finished', '2024-01-05', '4.99', 'Online store', '', '3', 3, '', '', '', '')
    )
    $i = 0
    foreach ($m in $made) {
        $c = Find-ConsoleByName $m[1]
        $g = ConvertTo-Record ([pscustomobject]@{ Title = $m[0]; Console = $c.Id; Format = $m[2]; Status = $m[3]; Bought = $m[4]; Price = $m[5]; Where = $m[6]; Condition = $m[7]; Hours = $m[8]; Rating = $m[9]; Edition = $m[10]; LentTo = $m[11]; LentOn = $(if ($m[11]) { '2026-12-10' } else { '' }); Notes = $(if ($i -eq 0) { 'Made-up game for testing.' } else { '' }); Added = (Get-Date).AddMinutes(-$i).ToString('s') }) $script:GameFields
        if ($m[12]) { $g.Cover = Save-CoverPicture (New-FakeCover $m[0] $m[12] $m[13]) $g.Id }
        $script:Games.Add($g); $i++
    }
    $script:Wish.Add((ConvertTo-Record ([pscustomobject]@{ Title = 'Cloud Kingdom Kart'; Console = (Find-ConsoleByName 'Switch').Id; MaxPrice = '30.00'; Notes = 'Wait for a sale'; Added = (Get-Date).ToString('s') }) $script:WishFields))
    $script:Wish.Add((ConvertTo-Record ([pscustomobject]@{ Title = 'Robot Bakery'; Console = ''; MaxPrice = ''; Notes = ''; Added = (Get-Date).ToString('s') }) $script:WishFields))
    Save-Shelf
    $script:SelectedId = $script:Games[0].Id
    Update-Everything
    Test-That ((Get-Content $script:ShelfPath -Raw | ConvertFrom-Json).Games.Count -eq 9) 'shelf.json saved with 9 games'
    Test-That ($script:UI.TxtCounts.Text -like '9 games on 4 consoles*Wish list: 2*Spent *') "status bar counts: $($script:UI.TxtCounts.Text)"
}
Add-Step { Save-Shot $script:Window 'c-main' }
Add-Step {
    # Tabs: pick the Switch tab, then the wish list.
    $rb = $script:UI.TabHost.Children | Where-Object { $_.Tag -eq (Find-ConsoleByName 'Switch').Id }
    $rb.IsChecked = $true
    Test-That ($script:UI.LstShelf.Items.Count -eq 2) "Switch tab shows 2 games (got $($script:UI.LstShelf.Items.Count))"
}
Add-Step { Save-Shot $script:Window 'd-switch' }
Add-Step {
    $rb = $script:UI.TabHost.Children | Where-Object { $_.Tag -eq 'Wish' }; $rb.IsChecked = $true
    Test-That ($script:UI.LstShelf.Items.Count -eq 2 -and $script:UI.AddText.Text -eq 'Add to wish list') 'wish list tab shows 2 and the Add button says Add to wish list'
    $script:SelectedId = $script:Wish[0].Id; Update-Shelf; Show-Details
}
Add-Step { Save-Shot $script:Window 'e-wish' }
Add-Step {
    $rb = $script:UI.TabHost.Children | Where-Object { $_.Tag -eq 'All' }; $rb.IsChecked = $true
    $script:UI.TxtSearch.Text = 'orbit'
    Test-That ($script:UI.LstShelf.Items.Count -eq 2) 'search "orbit" finds 2'
    $titles = @($script:UI.LstShelf.Items | ForEach-Object { $_.Title })
    Test-That ($titles[0] -eq 'Orbit Golf 2' -and $titles[1] -eq 'Orbit Golf 10') "numbers sort in number order: $($titles -join ', ')"
    $script:UI.TxtSearch.Clear()
    $script:UI.CmbStatus.SelectedItem = 'Lent out'
    Test-That ($script:UI.LstShelf.Items.Count -eq 1) 'Show: Lent out finds 1'
    $script:UI.CmbStatus.SelectedItem = 'All statuses'
    $script:UI.CmbSort.SelectedIndex = 3   # rating
    Test-That ($script:UI.LstShelf.Items[0].Rating -eq 5) 'sort by rating puts 5 stars first'
    $script:UI.CmbSort.SelectedIndex = 2   # date bought
    Test-That ($script:UI.LstShelf.Items[0].Title -eq 'Puddle Jumpers' -and $script:UI.LstShelf.Items[$script:UI.LstShelf.Items.Count - 1].Title -eq 'Orbit Golf 2') 'sort by date bought: newest first, no date last'
    $script:UI.CmbSort.SelectedIndex = 0
}
# Dialogs: each one rendered and closed by its own one-shot timer.
Add-Step { Invoke-Later 800 { $d = Get-Dialog; Save-Shot $d 'f-edit'; $d.Close() }; Show-GameEdit -Game $script:Games[0] }
Add-Step { Invoke-Later 800 { $d = Get-Dialog; Save-Shot $d 'g-add'; $d.Close() }; Show-GameEdit -ConsoleId '' }
Add-Step { Invoke-Later 800 { $d = Get-Dialog; Save-Shot $d 'h-wish'; $d.Close() }; Show-WishEdit $script:Wish[0] }
Add-Step { Invoke-Later 800 { $d = Get-Dialog; Save-Shot $d 'i-settings'; $d.Close() }; Show-Settings }
Add-Step { Invoke-Later 800 { $d = Get-Dialog; Save-Shot $d 'j-consoles'; $d.Close() }; Show-Consoles }
Add-Step { Invoke-Later 800 { $d = Get-Dialog; Save-Shot $d 'k-lend'; $d.Close() }; Show-Lend $script:Games[1] }
Add-Step { Invoke-Later 900 { $d = Get-Dialog; Save-Shot $d 'l-help'; $d.Close() }; Show-Help }
Add-Step { Invoke-Later 800 { $d = Get-Dialog; Save-Shot $d 'm-about'; $d.Close() }; Show-About -Owner $script:Window }
Add-Step {
    Invoke-Later 800 { $d = Get-Dialog; Save-Shot $d 'n-delete'; $d.Close() }
    $script:SelectedId = $script:Games[8].Id
    Remove-ShelfItem
    Test-That ($script:Games.Count -eq 9) 'closing the delete question with X deletes nothing'
}
Add-Step {
    # Edit form saving: fill it in through the form and press Save.
    Invoke-Later 800 {
        $d = Get-Dialog
        $d.FindName('GmTitle').Text = 'Quiet Quarry'
        $d.FindName('GmBought').Text = '5/12/2026'
        $d.FindName('GmPrice').Text = '£12.50'
        $d.FindName('GmHours').Text = '3.5'
        $d.FindName('GmStars').Children[3].RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent)))
        $d.FindName('GmSave').RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent)))
    }
    Show-GameEdit -ConsoleId (Find-ConsoleByName 'PC').Id
    $g = $script:Games | Where-Object { $_.Title -eq 'Quiet Quarry' }
    Test-That ($g -and $g.Bought -eq '2026-12-05' -and $g.Price -eq '12.50' -and $g.Hours -eq '3.5' -and $g.Rating -eq 4 -and (Get-ConsoleName $g.Console) -eq 'PC') "Add game form saves: $($g | ConvertTo-Json -Compress)"
}
Add-Step {
    # Bad price: the form says so and stays open.
    Invoke-Later 800 {
        $d = Get-Dialog
        $d.FindName('GmTitle').Text = 'Bad Price Test'
        $d.FindName('GmPrice').Text = 'lots'
        $d.FindName('GmSave').RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent)))
        $script:BadMsg = $d.FindName('GmMessage').Text
        Save-Shot $d 'o-badprice'
        $d.Close()
    }
    Show-GameEdit
    Test-That ($script:BadMsg -like '*price*' -and -not ($script:Games | Where-Object { $_.Title -eq 'Bad Price Test' })) "bad price refused: $script:BadMsg"
}
Add-Step {
    # Got it: the wish moves to the shelf.
    $w0 = $script:Wish[0]
    Invoke-Later 800 { $d = Get-Dialog; Save-Shot $d 'p-gotit'; $d.FindName('GmSave').RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent))) }
    Show-GameEdit -FromWish $w0
    Test-That ($script:Wish.Count -eq 1 -and ($script:Games | Where-Object { $_.Title -eq 'Cloud Kingdom Kart' -and (Get-ConsoleName $_.Console) -eq 'Switch' })) 'Got it moves the wish onto the shelf'
}
Add-Step {
    # Lend and give back.
    $g = $script:Games[1]
    Invoke-Later 800 { $d = Get-Dialog; $d.FindName('LnName').Text = 'Alex'; $d.FindName('LnOk').RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent))) }
    Show-Lend $g
    Test-That ($g.LentTo -eq 'Alex' -and $g.LentOn -eq (Get-Date).ToString('yyyy-MM-dd')) 'Lend notes who and today'
    $script:SelectedId = $g.Id; Set-Returned
    Test-That (-not $g.LentTo -and -not $g.LentOn) 'Got it back clears it'
}
Add-Step {
    # CSV round trip.
    $csv = Join-Path $global:T.Out 'export.csv'
    Export-GamesCsv $csv $script:Games.ToArray()
    $rows = @(Read-CsvRows $csv)
    Test-That ($rows.Count -eq $script:Games.Count) "export wrote $($rows.Count) rows"
    $headers = [string[]]@($rows[0].PSObject.Properties | ForEach-Object { $_.Name })
    $map = @{}; $taken = @()
    foreach ($fd in $script:GameColumns) { $c = Find-CsvColumn $headers $fd $taken; if ($c) { $map[$fd.Key] = $c; $taken += $c } }
    Test-That ($map.Count -eq 14) "all 14 columns matched by name ($($map.Count))"
    $plan = Get-ImportPlan $rows $map 'Shelf' $true
    Test-That ($plan.Add.Count -eq 0 -and $plan.Skipped -eq $rows.Count) "re-import skips duplicates (add $($plan.Add.Count), skipped $($plan.Skipped))"
    $plan2 = Get-ImportPlan $rows $map 'Shelf' $false
    $orig = $script:Games | Where-Object { $_.Title -eq 'Neon Harbour' }
    $back = $plan2.Add | Where-Object { $_.Title -eq 'Neon Harbour' }
    $same = $back.Format -eq $orig.Format -and $back.Status -eq $orig.Status -and $back.Bought -eq $orig.Bought -and $back.Price -eq $orig.Price -and $back.Rating -eq $orig.Rating -and $back.Hours -eq $orig.Hours -and $back.LentTo -eq $orig.LentTo -and $back.Edition -eq $orig.Edition
    Test-That $same "round trip keeps every field: $($back | ConvertTo-Json -Compress)"
    # A foreign CSV: other column names, a semicolon file, odd spellings, a new console.
    $foreign = Join-Path $global:T.Out 'foreign.csv'
    "Game Name;Platform;Media;Progress;Purchase Date;Cost;Shop;My Rating`r`nHarbour Lights;PlayStation 5;physical;completed;03/02/2025;£20;Shop A;8/10`r`nSky Bridge;Nintendo GameCube;disc;backlog;2025-07-01;7,50;;***`r`n;PS5;;;;;;" | Set-Content -LiteralPath $foreign -Encoding UTF8
    $rows = @(Read-CsvRows $foreign)
    $headers = [string[]]@($rows[0].PSObject.Properties | ForEach-Object { $_.Name })
    $map = @{}; $taken = @()
    foreach ($fd in $script:GameColumns) { $c = Find-CsvColumn $headers $fd $taken; if ($c) { $map[$fd.Key] = $c; $taken += $c } }
    $plan = Get-ImportPlan $rows $map 'Shelf' $true
    $hl = $plan.Add | Where-Object { $_.Title -eq 'Harbour Lights' }; $sb = $plan.Add | Where-Object { $_.Title -eq 'Sky Bridge' }
    Test-That ($plan.Add.Count -eq 2 -and $plan.NoTitle -eq 1) "foreign CSV: 2 to add, 1 with no title ($($plan.Add.Count)/$($plan.NoTitle))"
    Test-That ($hl.ConsoleName -eq 'PS5' -and $hl.Status -eq 'Finished' -and $hl.Bought -eq '2025-02-03' -and $hl.Price -eq '20.00' -and $hl.Rating -eq 4 -and $hl.Format -eq 'Disc') "foreign row 1 understood: $($hl | ConvertTo-Json -Compress)"
    Test-That ($sb.ConsoleName -eq 'GameCube' -and $sb.Status -eq 'Not started' -and $sb.Price -eq '7.50' -and $sb.Rating -eq 3 -and ($plan.NewConsoles -contains 'GameCube')) "foreign row 2 understood, GameCube new: $($sb | ConvertTo-Json -Compress)"
    Invoke-Import $plan 'Shelf'
    Test-That ((Find-ConsoleByName 'GameCube') -and ($script:Games | Where-Object { $_.Title -eq 'Sky Bridge' })) 'import adds the games and the new console'
    Update-Everything
}
Add-Step {
    # Import window rendering (file picked by the test, not the open box).
    $script:TestCsv = Join-Path $global:T.Out 'foreign.csv'
}
Add-Step {
    # Web page: start (this PC only), fetch the page, the JSON, a cover; refuse writes and odd paths.
    $err = Start-WebPage
    Test-That (-not $err -and $script:Web.Running) "web page starts ($err)"
    Update-WebButton
    $port = $script:Web.Port
    $wc = New-Object Net.WebClient
    $page = $wc.DownloadString("http://localhost:$port/")
    Test-That ($page -like '*<title>Video Games Shelf</title>*' -and $page -like '*window.SHELF_DATA = null;*') 'page served'
    $json = $wc.DownloadString("http://localhost:$port/shelf.json") | ConvertFrom-Json
    Test-That ($json.games.Count -eq $script:Games.Count -and $json.wish.Count -eq $script:Wish.Count) "JSON has $($json.games.Count) games and $($json.wish.Count) wishes"
    Test-That (-not (@($json.games | Where-Object { $_.price }).Count) -and -not $json.total) 'no prices on the page by default'
    $cov = ($json.games | Where-Object { $_.cover } | Select-Object -First 1).cover
    $bytes = $wc.DownloadData("http://localhost:$port/$cov")
    Test-That ($bytes.Length -gt 1000 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xD8) "cover served ($($bytes.Length) bytes)"
    $codes = foreach ($u in '/cover/..%5C..%5Csettings.json', '/cover/../shelf.json', '/cover/..\settings.json', '/settings.json', '/nothing', '/../../Windows/win.ini') {
        $tc = New-Object Net.Sockets.TcpClient '127.0.0.1', $port
        $ns = $tc.GetStream(); $b = [Text.Encoding]::ASCII.GetBytes("GET $u HTTP/1.1`r`nHost: localhost:$port`r`nConnection: close`r`n`r`n"); $ns.Write($b, 0, $b.Length)
        $line = (New-Object IO.StreamReader $ns).ReadLine(); $tc.Close()
        "$u=$(($line -split ' ')[1])"
    }
    Test-That (-not ($codes -match '=200')) "odd paths refused: $($codes -join ' ')"
    try { [void]$wc.UploadString("http://localhost:$port/shelf.json", 'x'); $post = 200 } catch { $post = [int]$_.Exception.InnerException.Response.StatusCode }
    Test-That ($post -eq 405) "POST refused ($post)"
    $req = [Net.HttpWebRequest]::Create("http://localhost:$port/"); $req.Host = 'evil.example.com'
    try { [void]$req.GetResponse(); $hostCode = 200 } catch { $hostCode = [int]$_.Exception.InnerException.Response.StatusCode; if (-not $hostCode) { $hostCode = [int]$_.Exception.Response.StatusCode } }
    Test-That ($hostCode -eq 403) "other host names refused ($hostCode)"
    $req = [Net.HttpWebRequest]::Create("http://localhost:$port/"); $req.Host = "$($env:COMPUTERNAME):$port"
    try { $r = $req.GetResponse(); $nameCode = [int]$r.StatusCode; $r.Close() } catch { $nameCode = -1 }
    Test-That ($nameCode -eq 200) "this PC's name is allowed ($nameCode)"
    $script:Settings.WebPrices = $true; Update-WebData
    $json = $wc.DownloadString("http://localhost:$port/shelf.json") | ConvertFrom-Json
    Test-That (@($json.games | Where-Object { $_.price }).Count -gt 0 -and $json.total) "prices shown when ticked (total $($json.total))"
    $script:Settings.WebPrices = $false; Update-WebData
    Test-That ([VideoGamesShelf.ShelfServer]::PortProblem($port) -ne '') 'port check sees the port in use'
}
Add-Step { Invoke-Later 900 { $d = Get-Dialog; Save-Shot $d 'q-webwindow'; $d.Close() }; Show-WebWindow }
Add-Step {
    $html = Join-Path $global:T.Out 'shelf-page.html'
    Save-WebPageFile $html
    $t = Get-Content $html -Raw
    Test-That ($t -like '*data:image/jpeg;base64,*' -and $t -notlike '*window.SHELF_DATA = null;*' -and (Get-Item $html).Length -gt 20000) "Save as web page: one file with covers inside ($([int]((Get-Item $html).Length/1KB)) KB)"
    Save-Shot $script:Window 'r-main-web-on'
    Write-T "PORT $($script:Web.Port)"
}


