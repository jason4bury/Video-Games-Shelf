<#
.SYNOPSIS
    Video Games Shelf - keep track of the video games you own, the ones you want and who has borrowed them.

.DESCRIPTION
    A shelf of game covers, with a tab for each of your consoles. Every game keeps its format, how far
    you've got, when and where you bought it, what you paid, its condition, hours played, a star rating,
    edition and notes. A wish list, lending, CSV export and import, and a read-only web page of the shelf
    that phones, tablets and TVs on your home network can open (or save it as one web page file).

    Project layout (house style):
        <project>\Source\               the git repo (this script is in Source\src\)
        <project>\Source\assets\        icon (.ico) and logo (.png)
        <project>\Builds\               "Video Games Shelf v<version>\" release folders, their zips and
                                        "Video Games Shelf.lnk", made by Build.cmd (no exe)
    Settings, the shelf, covers and backups: %APPDATA%\Video Games Shelf

.NOTES
    Author:    Jason Rhodes
    Copyright: (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
    Version:   see $script:AppVersion below and CHANGELOG.md
    Runs in Windows PowerShell 5.1 on an STA thread (WPF needs it).
#>

#Requires -Version 5.1

$ErrorActionPreference = 'Stop'

# The version lives here and in CHANGELOG.md; Build.cmd stops if they disagree.
# Two-digit minor: 1.00, 1.01 ... 1.10. The release folder is "Video Games Shelf v<version>".
$script:AppName     = 'Video Games Shelf'
$script:AppVersion  = '1.03'
$script:Description = 'PowerShell/WPF tool for cataloguing the video games you own across your consoles, with covers, a wish list and a read-only web page of your shelf'
$script:Copyright   = 'Copyright (c) 2026 Jason Rhodes'
$script:RepoUrl     = 'https://github.com/jason4bury/Video-Games-Shelf'
$script:IsPrivate   = $false   # private tools keep their data in <project>\Data, inside the vault
$script:AppId       = 'jason4bury.Video-Games-Shelf'   # taskbar ID; the shortcut made by New-VideoGamesShelfShortcut.ps1 uses the same one

# The app's one colour, fixed at build time (no colour setting in the app). Change it here only;
# the light and dark shades are worked out from it. tools\Make-Icon.ps1 -Colour draws the icon to match.
$script:AccentColour = '#C99A06'   # Coin gold (chosen at build time; no colour setting in the app)
$script:GoldInk      = '#221A00'   # the dark text that sits on the gold (6.7:1), like the stamp on a coin
$script:GoldText     = '#7A5C00'   # a deeper gold for text and lines on the light look (6.2:1 on white)

# ---------------------------------------------------------------------------
#  Where is everything? No exe: this script runs from Source\src\ (while
#  developing) or from a release folder, Builds\Video Games Shelf v<version>\ (or
#  wherever the release zip was unpacked), with assets\ beside it.
# ---------------------------------------------------------------------------
# WPF needs an STA thread. Started any other way, restart in Windows PowerShell with -STA.
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    return
}

# One taskbar button with the tool's own icon (not PowerShell's), and pinning it pins the tool.
try {
    Add-Type -Namespace 'HomeTool' -Name 'Shell' -MemberDefinition '[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string appId);'
    [void][HomeTool.Shell]::SetCurrentProcessExplicitAppUserModelID($script:AppId)
} catch { Write-Verbose "No taskbar ID: $($_.Exception.Message)" }

$script:ProgramDir = Split-Path -Parent $PSCommandPath
function Find-Beside([string]$Name) {
    <# A folder beside the script (release folder) or one up from it (Source\src while developing). #>
    $hit = @((Join-Path $script:ProgramDir $Name), (Join-Path (Split-Path -Parent $script:ProgramDir) $Name)) |
        Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if ($hit) { return $hit }
    return (Join-Path $script:ProgramDir $Name)
}
$script:AssetsDir = Find-Beside 'assets'

function Get-DataDir {
    <# Public tools: %APPDATA%\<App Name>. Never inside Source\ (keeps personal data out of git) or a
       release folder (each version has its own). VGS_DATA_DIR overrides it (for tests). #>
    if ($env:VGS_DATA_DIR) { return $env:VGS_DATA_DIR }
    if (-not $script:IsPrivate) { return (Join-Path $env:APPDATA $script:AppName) }
    $up = Split-Path -Parent $script:ProgramDir
    if (@('Source', 'Builds') -contains (Split-Path -Leaf $up)) { return (Join-Path (Split-Path -Parent $up) 'Data') }
    return (Join-Path $script:ProgramDir 'Data')
}
$script:DataDir      = Get-DataDir
$script:SettingsPath = Join-Path $script:DataDir 'settings.json'
$script:ShelfPath    = Join-Path $script:DataDir 'shelf.json'
$script:CoversDir    = Join-Path $script:DataDir 'Covers'
$script:BackupsDir   = Join-Path $script:DataDir 'Backups'
$script:LogPath      = Join-Path $script:DataDir "$($script:AppName).log"
foreach ($d in $script:DataDir, $script:CoversDir, $script:BackupsDir) {
    if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml


# ---------------------------------------------------------------------------
#  Home Tools folder picker (shared helper, v1.00)
#
#  Windows' own Explorer-style "Select Folder" box (IFileOpenDialog with
#  FOS_PICKFOLDERS) in place of the old "Browse For Folder" tree.
#
#  HomeTools.FolderDialog has the same members as
#  System.Windows.Forms.FolderBrowserDialog, so a tool swaps
#      New-Object System.Windows.Forms.FolderBrowserDialog
#  for
#      New-Object HomeTools.FolderDialog
#  and keeps the rest of its code (Description, SelectedPath, ShowDialog,
#  Dispose, the "-eq 'OK'" checks).
#
#  - Description becomes the box's title; SelectedPath is where it opens
#    (or the nearest folder above it that still exists).
#  - ShowDialog() / ShowDialog($owner): $owner can be a WinForms form, a WPF
#    window, a window handle or nothing (then the active window owns it).
#  - Returns [System.Windows.Forms.DialogResult] OK / Cancel when WinForms is
#    loaded, or the text 'OK' / 'Cancel' when it isn't (compares the same).
#  - No generic collections, so it compiles in Windows PowerShell 5.1 and
#    PowerShell 7 alike.
#
#  Canonical copy: E:\Created\_shared\Folder-Picker\Folder-Picker.ps1.
#  Tools are single-file builds, so each tool carries its own copy of this block.
# ---------------------------------------------------------------------------
if (-not ('HomeTools.FolderDialog' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
namespace HomeTools {
    [ComImport, Guid("DC1C5A9C-E88A-4dde-A5A1-60F82A20AEF7")] internal class FileOpenDialogCom { }
    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IShellItem {
        void BindToHandler(IntPtr pbc, ref Guid bhid, ref Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, [MarshalAs(UnmanagedType.LPWStr)] out string ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }
    [ComImport, Guid("42f85136-db7e-439c-85f1-e4075d135fc8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IFileOpenDialog {
        [PreserveSig] int Show(IntPtr parent);
        void SetFileTypes(uint cFileTypes, IntPtr rgFilterSpec);
        void SetFileTypeIndex(uint iFileType);
        void GetFileTypeIndex(out uint piFileType);
        void Advise(IntPtr pfde, out uint pdwCookie);
        void Unadvise(uint dwCookie);
        void SetOptions(uint fos);
        void GetOptions(out uint pfos);
        void SetDefaultFolder(IShellItem psi);
        void SetFolder(IShellItem psi);
        void GetFolder(out IShellItem ppsi);
        void GetCurrentSelection(out IShellItem ppsi);
        void SetFileName([MarshalAs(UnmanagedType.LPWStr)] string pszName);
        void GetFileName([MarshalAs(UnmanagedType.LPWStr)] out string pszName);
        void SetTitle([MarshalAs(UnmanagedType.LPWStr)] string pszTitle);
        void SetOkButtonLabel([MarshalAs(UnmanagedType.LPWStr)] string pszText);
        void SetFileNameLabel([MarshalAs(UnmanagedType.LPWStr)] string pszLabel);
        void GetResult(out IShellItem ppsi);
    }
    public class FolderDialog : IDisposable {
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        private static extern void SHCreateItemFromParsingName(string pszPath, IntPtr pbc, ref Guid riid, out IShellItem ppv);
        [DllImport("user32.dll")] private static extern IntPtr GetActiveWindow();

        public string Description = "";
        public string SelectedPath = "";
        public string InitialDirectory = "";
        public string OkButtonLabel = "";
        public bool ShowNewFolderButton = true;      // kept for FolderBrowserDialog code; the new box always has New folder
        public bool UseDescriptionForTitle = true;
        public bool AutoUpgradeEnabled = true;      // kept for FolderBrowserDialog code; always the new box
        public object RootFolder;                    // kept for FolderBrowserDialog code; not used
        public object Tag;

        public object ShowDialog() { return ShowDialog(null); }

        public object ShowDialog(object owner) {
            IFileOpenDialog dlg = (IFileOpenDialog)new FileOpenDialogCom();
            try {
                uint options;
                dlg.GetOptions(out options);
                dlg.SetOptions(options | 0x20 | 0x40 | 0x800);   // pick folders, file system only, must exist
                if (!string.IsNullOrEmpty(Description)) { dlg.SetTitle(Description.Replace("\r", " ").Replace("\n", " ")); }
                if (!string.IsNullOrEmpty(OkButtonLabel)) { dlg.SetOkButtonLabel(OkButtonLabel); }
                string start = NearestFolder(string.IsNullOrEmpty(SelectedPath) ? InitialDirectory : SelectedPath);
                if (start != null) {
                    try { Guid g = typeof(IShellItem).GUID; IShellItem item; SHCreateItemFromParsingName(start, IntPtr.Zero, ref g, out item); dlg.SetFolder(item); }
                    catch (Exception) { }
                }
                if (dlg.Show(OwnerHandle(owner)) != 0) { return Result("Cancel"); }
                IShellItem result;
                dlg.GetResult(out result);
                string path;
                result.GetDisplayName(0x80058000, out path);   // SIGDN_FILESYSPATH
                SelectedPath = path;
                return Result("OK");
            } finally { Marshal.ReleaseComObject(dlg); }
        }

        public void Reset() { Description = ""; SelectedPath = ""; InitialDirectory = ""; OkButtonLabel = ""; }
        public void Dispose() { }

        private static string NearestFolder(string path) {
            try {
                string p = string.IsNullOrEmpty(path) ? null : path.Trim().Trim('"');
                while (!string.IsNullOrEmpty(p)) {
                    if (Directory.Exists(p)) { return p; }
                    p = Path.GetDirectoryName(p);
                }
            } catch (Exception) { }
            return null;
        }

        private static IntPtr OwnerHandle(object owner) {
            try {
                if (owner is IntPtr) { return (IntPtr)owner; }
                if (owner != null) {
                    PropertyInfo h = owner.GetType().GetProperty("Handle");
                    if (h != null && h.PropertyType == typeof(IntPtr)) { return (IntPtr)h.GetValue(owner, null); }
                    Type helper = FindType("System.Windows.Interop.WindowInteropHelper");   // WPF window
                    if (helper != null) {
                        object w = Activator.CreateInstance(helper, new object[] { owner });
                        return (IntPtr)helper.GetProperty("Handle").GetValue(w, null);
                    }
                }
            } catch (Exception) { }
            return GetActiveWindow();
        }

        private static object Result(string name) {
            Type t = FindType("System.Windows.Forms.DialogResult");
            if (t != null) { return Enum.Parse(t, name); }
            return name;
        }

        private static Type FindType(string fullName) {
            foreach (Assembly a in AppDomain.CurrentDomain.GetAssemblies()) {
                Type t = a.GetType(fullName, false);
                if (t != null) { return t; }
            }
            return null;
        }
    }
}
'@
}


# Shelf tiles that tell the window when their cover arrives (covers load a few at a time after the shelf shows).
if (-not ('VideoGamesShelf.Tile' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
namespace VideoGamesShelf {
    public class Choice {
        public string Id { get; set; }
        public string Name { get; set; }
        public Choice(string id, string name) { Id = id; Name = name; }
        public override string ToString() { return Name; }
    }
    public class Tile : INotifyPropertyChanged {
        public event PropertyChangedEventHandler PropertyChanged;
        private void Changed(string name) { PropertyChangedEventHandler h = PropertyChanged; if (h != null) h(this, new PropertyChangedEventArgs(name)); }
        public string Id { get; set; }
        public string Kind { get; set; }          // Game or Wish
        public object Item { get; set; }
        public string Title { get; set; }
        public string Sub { get; set; }
        public string Line2 { get; set; }
        public string Badge { get; set; }
        public string BadgeVisibility { get { return string.IsNullOrEmpty(Badge) ? "Collapsed" : "Visible"; } }
        public string CoverPath { get; set; }
        public string SortTitle { get; set; }
        public string SortConsole { get; set; }
        public string SortBought { get; set; }
        public string SortAdded { get; set; }
        public int Rating { get; set; }
        public int StatusOrder { get; set; }
        private object cover;
        public object Cover { get { return cover; } set { cover = value; Changed("Cover"); Changed("CoverVisibility"); Changed("PlaceholderVisibility"); } }
        public string CoverVisibility { get { return cover == null ? "Collapsed" : "Visible"; } }
        public string PlaceholderVisibility { get { return cover == null ? "Visible" : "Collapsed"; } }
    }
}
'@
}

# ---------------------------------------------------------------------------
#  Small helpers
# ---------------------------------------------------------------------------
$script:Inv = [Globalization.CultureInfo]::InvariantCulture
$script:UK  = [Globalization.CultureInfo]::GetCultureInfo('en-GB')
$script:Dot = [string][char]0x00B7

function Write-AppLog {
    param([string]$Message)
    try { Add-Content -LiteralPath $script:LogPath -Value ('{0}  {1}' -f (Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $Message) -Encoding UTF8 }
    catch { Write-Verbose "Couldn't write the log: $($_.Exception.Message)" }
}

function Get-AssetImage {
    <# A frozen image for a WPF Image or window Icon, or $null if the asset is missing. #>
    param([string]$Name)
    $path = Join-Path $script:AssetsDir $Name
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    if ($Name -like '*.ico') { return [Windows.Media.Imaging.BitmapFrame]::Create((New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))), 'None', 'OnLoad') }   # every size of the .ico, so the taskbar and title bar get a sharp, full-size icon
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit()
    $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($path))
    $img.CacheOption = 'OnLoad'
    $img.EndInit(); $img.Freeze()
    return $img
}

function Get-AppSetting {
    <# Settings from settings.json in the data folder, with the defaults for anything unset. #>
    $s = [ordered]@{
        Look         = 'System'   # Light, Dark or System (the same as Windows)
        Tab          = 'All'      # All, Wish or a console's Id
        Sort         = 'Title'    # Title, Console, Bought, Rating, Status or Added
        StatusFilter = 'All'      # All, Lent or one of the statuses
        FormatFilter = 'All'      # All or one of the formats
        WebPort      = 8190       # the web page's port
        WebAtStart   = $false     # turn the web page on when the app starts
        WebPrices    = $false     # show prices (and the total spent) on the web page
        LastFolder   = ''         # where the last picture or CSV file came from
        Window       = ''         # where the window was last: left,top,width,height,maximised
    }
    if (Test-Path -LiteralPath $script:SettingsPath) {
        try {
            $j = Get-Content -LiteralPath $script:SettingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
            foreach ($p in $j.PSObject.Properties) {
                if (-not $s.Contains($p.Name)) { continue }
                switch ($p.Name) {
                    'WebPort' { $n = 0; if ([int]::TryParse([string]$p.Value, [ref]$n)) { $s.WebPort = $n } }
                    { $_ -in 'WebAtStart', 'WebPrices' } { $s[$p.Name] = ([string]$p.Value -eq 'True') }
                    default { $s[$p.Name] = [string]$p.Value }
                }
            }
        } catch { Write-AppLog "settings.json couldn't be read: $($_.Exception.Message)" }
    }
    if ($s.Look -notin 'Light', 'Dark', 'System') { $s.Look = 'System' }
    if ($s.Sort -notin 'Title', 'Console', 'Bought', 'Rating', 'Status', 'Added') { $s.Sort = 'Title' }
    if ($s.WebPort -lt 1024 -or $s.WebPort -gt 65535) { $s.WebPort = 8190 }
    return $s
}

function Save-AppSetting {
    try {
        ConvertTo-Json -InputObject ([pscustomobject]$script:Settings) -Depth 3 | Set-Content -LiteralPath $script:SettingsPath -Encoding UTF8
    } catch { Write-AppLog "settings.json couldn't be saved: $($_.Exception.Message)" }
}

# ---------------------------------------------------------------------------
#  Look: Light, Dark or System (follow Windows, the default), used from the next start.
#  The colour is $script:AccentColour at the top; there is no colour setting.
# ---------------------------------------------------------------------------
$script:Settings = Get-AppSetting
$script:StartLook = $script:Settings.Look
function Test-DarkLook {
    switch ($script:Settings.Look) {
        'Dark' { return $true }
        'Light' { return $false }
        default {
            try { return ([int](Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -Name AppsUseLightTheme -ErrorAction Stop).AppsUseLightTheme -eq 0) }
            catch { return $false }  # no theme setting in the registry: use the light look
        }
    }
}
$script:Dark = Test-DarkLook
if ($env:VGS_LOOK -eq 'Dark') { $script:Dark = $true } elseif ($env:VGS_LOOK -eq 'Light') { $script:Dark = $false }   # only for tests and screenshots
function Get-Mix([string]$A, [string]$B, [double]$Part) {
    <# Colour A mixed with colour B: Part 0 is all B, 1 is all A. #>
    $ca = [Windows.Media.ColorConverter]::ConvertFromString($A); $cb = [Windows.Media.ColorConverter]::ConvertFromString($B)
    $m = { param($x, $y) [byte][Math]::Round($x * $Part + $y * (1 - $Part)) }
    return '#{0:X2}{1:X2}{2:X2}' -f (& $m $ca.R $cb.R), (& $m $ca.G $cb.G), (& $m $ca.B $cb.B)
}
$script:Palette = if ($script:Dark) {
    @{ Page = '#131210'; Card = '#1C1A16'; Line = '#36322A'; ScrollThumb = '#36322A'; Ink = '#EDE9DF'; Soft = '#A8A190'; Field = '#100F0D'; Shade = '#0D0C0A'
       Good = '#7CCB8F'; Warn = '#E8B04A'; Bad = '#F07D7D'
       Accent = (Get-Mix $script:AccentColour '#FFFFFF' 0.72); Select = (Get-Mix $script:AccentColour '#131210' 0.34)
       Hover = (Get-Mix $script:AccentColour '#131210' 0.16); Band = (Get-Mix $script:AccentColour '#131210' 0.12) }
} else {
    @{ Page = '#F6F4EE'; Card = '#FFFFFF'; Line = '#E0DBCC'; ScrollThumb = '#948A6C'; Ink = '#1E1B14'; Soft = '#5F5A4C'; Field = '#FFFFFF'; Shade = '#ECE7D8'
       Good = '#2E7D4F'; Warn = '#8A5A00'; Bad = '#B3261E'
       Accent = $script:GoldText; Select = (Get-Mix $script:AccentColour '#FFFFFF' 0.26)
       Hover = (Get-Mix $script:AccentColour '#FFFFFF' 0.11); Band = (Get-Mix $script:AccentColour '#FFFFFF' 0.14) }
}
$script:Palette['Fill'] = $script:AccentColour     # buttons, ticks, tabs and the placeholder covers: coin gold in both looks
$script:Palette['AccentInk'] = $script:GoldInk     # the dark text on the gold
$script:BrushConv = New-Object Windows.Media.BrushConverter
function Get-Brush([string]$Key) { return $script:BrushConv.ConvertFromString($script:Palette[$Key]) }

function Set-TitleBar([Windows.Window]$Window) {
    <# A dark title bar in the dark look (Windows 10 20H1 and later; older Windows ignores it). #>
    if (-not $script:Dark) { return }
    try {
        if (-not ('VgsDwm' -as [type])) { Add-Type -Namespace '' -Name 'VgsDwm' -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(System.IntPtr h, int a, ref int v, int s);' }
        $h = (New-Object Windows.Interop.WindowInteropHelper $Window).EnsureHandle()
        $on = 1; [void][VgsDwm]::DwmSetWindowAttribute($h, 20, [ref]$on, 4)
    } catch { Write-Verbose 'no dark title bar' }
}

function Expand-Xaml([string]$Xaml) {
    <# Puts the look's colours into a window's XAML ({Page}, {Ink} ...) and the shared styles in place of STYLES. #>
    $Xaml = $Xaml.Replace('STYLES', $script:Styles)
    foreach ($k in $script:Palette.Keys) { $Xaml = $Xaml.Replace("{$k}", $script:Palette[$k]) }
    return $Xaml
}

function New-XamlWindow {
    param([Parameter(Mandatory)][string]$Xaml, [Windows.Window]$Owner)
    $w = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader ([xml](Expand-Xaml $Xaml))))
    if ($Owner) { $w.Owner = $Owner; $w.Icon = $Owner.Icon }
    elseif ($script:AppIcon) { $w.Icon = $script:AppIcon }
    $w.Add_SourceInitialized({ Set-TitleBar $this })
    return $w
}
$script:AppIcon = Get-AssetImage 'Video-Games-Shelf.ico'

function Connect-ClearButton($Button, $Box) {
    <# A Clear button beside a type-in box: empties it, and is greyed out while the box is empty. #>
    $Button.Tag = $Box; $Box.Tag = $Button
    $Button.IsEnabled = [bool]$Box.Text
    $Button.Add_Click({ $this.Tag.Clear(); [void]$this.Tag.Focus() })
    $Box.Add_TextChanged({ $this.Tag.IsEnabled = [bool]$this.Text })
}


# Shared styles: rounded buttons (normal, accent and round), slim scroll bars (as the Home Launcher's),
# text boxes, tick boxes, round choice buttons, drop-down lists, list rows, menus, sliders and progress bars.
$script:Styles = @'
    <Style TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Padding" Value="14,6"/><Setter Property="Margin" Value="0,0,8,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Accent" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="{Fill}"/><Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="BorderBrush" Value="{Fill}"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderThickness="0" CornerRadius="6" Padding="{TemplateBinding Padding}" RenderTransformOrigin="0.5,0.5">
          <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Opacity" Value="0.7"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.96" ScaleY="0.96"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.45"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Small" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Padding" Value="9,4"/><Setter Property="Margin" Value="0,0,6,0"/><Setter Property="FontSize" Value="13"/>
    </Style>
    <Style x:Key="Round" TargetType="Button">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Width" Value="40"/><Setter Property="Height" Value="40"/>
      <Setter Property="FontFamily" Value="Segoe MDL2 Assets"/><Setter Property="FontSize" Value="15"/><Setter Property="Margin" Value="3,0"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="Transparent" CornerRadius="20" RenderTransformOrigin="0.5,0.5"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Select}"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.92" ScaleY="0.92"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BigRound" TargetType="Button" BasedOn="{StaticResource Round}">
      <Setter Property="Width" Value="52"/><Setter Property="Height" Value="52"/><Setter Property="FontSize" Value="20"/><Setter Property="Foreground" Value="{AccentInk}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button">
        <Border x:Name="B" Background="{Fill}" CornerRadius="26" RenderTransformOrigin="0.5,0.5"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Opacity" Value="0.88"/></Trigger>
          <Trigger Property="IsPressed" Value="True">
            <Setter TargetName="B" Property="Opacity" Value="0.7"/>
            <Setter TargetName="B" Property="RenderTransform"><Setter.Value><ScaleTransform ScaleX="0.94" ScaleY="0.94"/></Setter.Value></Setter>
          </Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.4"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Border x:Name="T" CornerRadius="4" Background="{ScrollThumb}"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="T" Property="Background" Value="{Soft}"/></Trigger>
          <Trigger Property="IsDragging" Value="True"><Setter TargetName="T" Property="Background" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="BuPage" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Background="Transparent"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Background" Value="Transparent"/>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Vertical">
          <Setter Property="Width" Value="12"/><Setter Property="MinWidth" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True" Width="6" HorizontalAlignment="Center" Margin="0,3">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageUpCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageDownCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Width" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Height" Value="12"/><Setter Property="MinHeight" Value="12"/>
          <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" Height="6" VerticalAlignment="Center" Margin="3,0">
                <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageLeftCommand"/></Track.DecreaseRepeatButton>
                <Track.Thumb><Thumb Style="{StaticResource BuThumb}"/></Track.Thumb>
                <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="ScrollBar.PageRightCommand"/></Track.IncreaseRepeatButton>
              </Track>
            </Grid>
            <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PART_Track" Property="Height" Value="9"/></Trigger></ControlTemplate.Triggers>
          </ControlTemplate></Setter.Value></Setter>
        </Trigger>
      </Style.Triggers>
    </Style>
    <Style x:Key="SlFill" TargetType="RepeatButton">
      <Setter Property="Focusable" Value="False"/><Setter Property="IsTabStop" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RepeatButton"><Border Height="4" CornerRadius="2" Background="{Accent}"/></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="SlThumb" TargetType="Thumb">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Thumb">
        <Ellipse x:Name="E" Width="14" Height="14" Fill="{Accent}" Stroke="{Card}" StrokeThickness="2"/>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="E" Property="Width" Value="16"/><Setter TargetName="E" Property="Height" Value="16"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="Slider">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="IsMoveToPointEnabled" Value="True"/><Setter Property="Focusable" Value="False"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Slider">
        <Grid Height="20" Background="Transparent">
          <Border Height="4" CornerRadius="2" Background="{Line}" VerticalAlignment="Center"/>
          <Track x:Name="PART_Track">
            <Track.DecreaseRepeatButton><RepeatButton Style="{StaticResource SlFill}" Command="Slider.DecreaseLarge"/></Track.DecreaseRepeatButton>
            <Track.Thumb><Thumb Style="{StaticResource SlThumb}"/></Track.Thumb>
            <Track.IncreaseRepeatButton><RepeatButton Style="{StaticResource BuPage}" Command="Slider.IncreaseLarge"/></Track.IncreaseRepeatButton>
          </Track>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ProgressBar">
      <Setter Property="Height" Value="4"/><Setter Property="Minimum" Value="0"/><Setter Property="Maximum" Value="100"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ProgressBar">
        <Grid>
          <Border x:Name="PART_Track" CornerRadius="2" Background="{Line}"/>
          <Border x:Name="PART_Indicator" CornerRadius="2" Background="{Accent}" HorizontalAlignment="Left"/>
        </Grid>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="TextBox">
      <Setter Property="Background" Value="{Field}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="CaretBrush" Value="{Ink}"/><Setter Property="Padding" Value="8,0"/><Setter Property="VerticalContentAlignment" Value="Center"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="TextBox">
        <Border x:Name="B" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="6">
          <ScrollViewer x:Name="PART_ContentHost" Margin="{TemplateBinding Padding}" VerticalAlignment="{TemplateBinding VerticalContentAlignment}"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsEnabled" Value="False"><Setter TargetName="B" Property="Opacity" Value="0.5"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ComboToggle" TargetType="ToggleButton">
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ToggleButton">
        <Border x:Name="B" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6">
          <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" FontSize="10" Foreground="{Soft}" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,10,0"/>
        </Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Height" Value="32"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBox">
        <Grid>
          <ToggleButton Style="{StaticResource ComboToggle}" Focusable="False" ClickMode="Press"
                        IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}"/>
          <ContentPresenter Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}" ContentStringFormat="{TemplateBinding SelectionBoxItemStringFormat}" Margin="10,0,28,0" VerticalAlignment="Center" IsHitTestVisible="False"/>
          <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
            <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4" Margin="0,4,0,0"
                    MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
              <ScrollViewer MaxHeight="420" VerticalScrollBarVisibility="Auto"><ItemsPresenter/></ScrollViewer>
            </Border>
          </Popup>
        </Grid>
        <ControlTemplate.Triggers><Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.5"/></Trigger></ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ComboBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,7" CornerRadius="4"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ListBoxItem">
      <Setter Property="Padding" Value="0"/><Setter Property="HorizontalContentAlignment" Value="Stretch"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" Padding="10,6" CornerRadius="6" Margin="0,0,0,2"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="RadioButton">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Margin" Value="0,8,0,0"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Ring" Width="18" Height="18" CornerRadius="9" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <Ellipse x:Name="Dot" Width="8" Height="8" Fill="{AccentInk}" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Ring" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Ring" Property="Background" Value="{Fill}"/><Setter TargetName="Ring" Property="BorderBrush" Value="{Fill}"/>
            <Setter TargetName="Dot" Property="Visibility" Value="Visible"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="CheckBox">
        <StackPanel Orientation="Horizontal" Background="Transparent">
          <Border x:Name="Box" Width="18" Height="18" CornerRadius="4" Background="{Field}" BorderBrush="{Line}" BorderThickness="1" VerticalAlignment="Center">
            <TextBlock x:Name="Tick" Text="&#xE73E;" FontFamily="Segoe MDL2 Assets" FontSize="11" Foreground="{AccentInk}" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Collapsed"/>
          </Border>
          <ContentPresenter Margin="10,0,0,0" VerticalAlignment="Center"/>
        </StackPanel>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Box" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="Box" Property="Background" Value="{Fill}"/><Setter TargetName="Box" Property="BorderBrush" Value="{Fill}"/>
            <Setter TargetName="Tick" Property="Visibility" Value="Visible"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="ContextMenu">
      <Setter Property="Background" Value="{Card}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ContextMenu">
        <Border Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="4"><StackPanel IsItemsHost="True"/></Border>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style TargetType="MenuItem">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="MenuItem">
        <Border x:Name="Bd" Background="Transparent" CornerRadius="4" Padding="12,6"><ContentPresenter ContentSource="Header"/></Border>
        <ControlTemplate.Triggers><Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Bd" Property="Background" Value="{Hover}"/></Trigger></ControlTemplate.Triggers>
      </ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="Card" TargetType="Border">
      <Setter Property="Background" Value="{Card}"/><Setter Property="BorderBrush" Value="{Line}"/><Setter Property="BorderThickness" Value="1"/><Setter Property="CornerRadius" Value="8"/>
    </Style>
    <Style x:Key="Section" TargetType="TextBlock">
      <Setter Property="FontSize" Value="13"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Foreground" Value="{Accent}"/><Setter Property="Margin" Value="0,18,0,6"/>
    </Style>
    <Style TargetType="ToolTip">
      <Setter Property="Background" Value="{Card}"/><Setter Property="Foreground" Value="{Ink}"/><Setter Property="BorderBrush" Value="{Line}"/>
    </Style>
'@

#region MESSAGES
# ---------------------------------------------------------------------------
#  Messages and questions in the app's own look (not Windows' grey MessageBox)
# ---------------------------------------------------------------------------
$script:MessageXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="520" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="MsgText" TextWrapping="Wrap" LineHeight="21"/>
    <CheckBox x:Name="MsgCheck" Margin="0,16,0,0" Visibility="Collapsed"/>
    <WrapPanel x:Name="MsgButtons" HorizontalAlignment="Right" Margin="0,18,0,0"/>
  </StackPanel>
</Window>
'@

function Show-AppChoice {
    <# A question with any number of buttons; returns the number of the button clicked (0 is the first), or -1 for Esc or the X.
       The first button is the main one (gold). The last is Esc unless -NoCancel. #>
    param([Parameter(Mandatory)][string]$Text, [Parameter(Mandatory)][string[]]$Buttons, [string]$Title = $script:AppName, [string]$CheckText,
          [Windows.Window]$Owner = $script:Window, [switch]$NoCancel)
    $w = New-XamlWindow $script:MessageXaml $Owner
    if (-not $Owner) { $w.WindowStartupLocation = 'CenterScreen' }
    $w.Title = $Title
    $w.FindName('MsgText').Text = $Text
    $panel = $w.FindName('MsgButtons')
    $script:MsgPick = -1; $script:MsgChecked = $false
    $chk = $w.FindName('MsgCheck')
    if ($CheckText) { $chk.Content = $CheckText; $chk.Visibility = 'Visible' }
    for ($i = 0; $i -lt $Buttons.Count; $i++) {
        $b = New-Object Windows.Controls.Button
        $b.Content = $Buttons[$i]; $b.MinWidth = 90; $b.Tag = $i; $b.Margin = '8,0,0,0'
        if ($i -eq 0) { $b.Style = $w.FindResource('Accent'); $b.IsDefault = $true }
        if ($Buttons.Count -eq 1 -or ($i -eq $Buttons.Count - 1 -and -not $NoCancel)) { $b.IsCancel = $true }
        $b.Add_Click({ $script:MsgPick = [int]$this.Tag; $script:MsgChecked = [bool]$chk.IsChecked; [Windows.Window]::GetWindow($this).Close() })
        [void]$panel.Children.Add($b)
    }
    [void]$w.ShowDialog()
    if ($Buttons.Count -gt 1 -and $script:MsgPick -eq $Buttons.Count - 1 -and -not $NoCancel) { return -1 }
    return $script:MsgPick
}

function Show-AppMessage {
    <# A message (one OK button), or a question with -NoText: $true for the first button. #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$YesText = 'OK', [string]$NoText, [string]$CheckText,
          [Windows.Window]$Owner = $script:Window)
    if ($NoText) { return ((Show-AppChoice -Text $Text -Buttons @($YesText, $NoText) -Title $Title -CheckText $CheckText -Owner $Owner) -eq 0) }
    [void](Show-AppChoice -Text $Text -Buttons @($YesText) -Title $Title -CheckText $CheckText -Owner $Owner)
    return $true
}

$script:InputXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="Height" Width="500" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,18,22,16">
    <TextBlock x:Name="InText" TextWrapping="Wrap" Margin="0,0,0,10"/>
    <DockPanel>
      <Button x:Name="InClear" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0" ToolTip="Empty the box"/>
      <TextBox x:Name="InBox" Height="34"/>
    </DockPanel>
    <TextBlock x:Name="InProblem" Foreground="{Bad}" TextWrapping="Wrap" Margin="0,8,0,0" Visibility="Collapsed"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0">
      <Button x:Name="InOk" Style="{StaticResource Accent}" MinWidth="90" IsDefault="True"/>
      <Button x:Name="InCancel" Content="Cancel" MinWidth="90" Margin="0" IsCancel="True"/>
    </StackPanel>
  </StackPanel>
</Window>
'@

function Show-AppInput {
    <# Asks for one line of text; returns it trimmed, or $null for Cancel. -Check is a script block that returns a problem (or nothing). #>
    param([Parameter(Mandatory)][string]$Text, [string]$Title = $script:AppName, [string]$Value = '', [string]$OkText = 'OK', [scriptblock]$Check,
          [Windows.Window]$Owner = $script:Window)
    $w = New-XamlWindow $script:InputXaml $Owner
    $w.Title = $Title
    $w.FindName('InText').Text = $Text
    $box = $w.FindName('InBox'); $box.Text = $Value
    $problem = $w.FindName('InProblem')
    Connect-ClearButton $w.FindName('InClear') $box
    $ok = $w.FindName('InOk'); $ok.Content = $OkText
    $script:InputAnswer = $null
    $ok.Add_Click({
            $t = $box.Text.Trim()
            if (-not $t) { $problem.Text = 'Type something first (or Cancel).'; $problem.Visibility = 'Visible'; return }
            if ($Check) { $why = & $Check $t; if ($why) { $problem.Text = $why; $problem.Visibility = 'Visible'; return } }
            $script:InputAnswer = $t; $w.Close()
        })
    $w.Add_ContentRendered({ [void]$box.Focus(); $box.SelectAll() })
    [void]$w.ShowDialog()
    return $script:InputAnswer
}
#endregion MESSAGES

#region ABOUT-BOX
# ---------------------------------------------------------------------------
#  About box (house style): logo, name, version, the one-line description,
#  the copyright and MIT licence, the repo link and where settings live.
# ---------------------------------------------------------------------------
$script:AboutXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        SizeToContent="WidthAndHeight" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="13" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22" MaxWidth="500">
    <StackPanel Orientation="Horizontal">
      <Image x:Name="AboutLogo" Width="64" Height="64" Margin="0,0,16,0" RenderOptions.BitmapScalingMode="HighQuality"/>
      <StackPanel VerticalAlignment="Center">
        <TextBlock x:Name="AboutName" FontSize="20" FontWeight="SemiBold" TextWrapping="Wrap"/>
        <TextBlock x:Name="AboutVersion" Foreground="{Soft}"/>
      </StackPanel>
    </StackPanel>
    <TextBlock x:Name="AboutDescription" TextWrapping="Wrap" Margin="0,14,0,0"/>
    <TextBlock x:Name="AboutData" TextWrapping="Wrap" Margin="0,10,0,0" Foreground="{Soft}"/>
    <TextBlock Margin="0,10,0,0"><Hyperlink x:Name="AboutRepo" Foreground="{Accent}"><Run x:Name="AboutRepoText"/></Hyperlink></TextBlock>
    <TextBlock x:Name="AboutCopyright" Margin="0,4,0,0" Foreground="{Soft}"/>
    <Button x:Name="AboutClose" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,16,0,0" IsDefault="True" IsCancel="True"/>
  </StackPanel>
</Window>
'@

function Show-About {
    param([Windows.Window]$Owner)
    $w = New-XamlWindow $script:AboutXaml $Owner
    $w.Title = "About $script:AppName"
    $w.FindName('AboutLogo').Source       = Get-AssetImage 'Video-Games-Shelf.png'
    $w.FindName('AboutName').Text         = $script:AppName
    $w.FindName('AboutVersion').Text      = "Version $script:AppVersion"
    $w.FindName('AboutDescription').Text  = "$script:Description."
    $w.FindName('AboutData').Text         = "Your shelf, covers, backups and settings: $script:DataDir"
    $w.FindName('AboutRepoText').Text     = $script:RepoUrl
    $w.FindName('AboutRepo').NavigateUri  = [Uri]$script:RepoUrl
    $w.FindName('AboutRepo').Add_RequestNavigate({ param($s, $e) Start-Process $e.Uri.AbsoluteUri; $e.Handled = $true })
    $w.FindName('AboutCopyright').Text    = "$script:Copyright  $script:Dot  MIT licence"
    $w.FindName('AboutClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}
#endregion ABOUT-BOX

# ---------------------------------------------------------------------------
#  Help
# ---------------------------------------------------------------------------
$script:HelpText = @'
=== Getting started
## What it does
Video Games Shelf keeps a list of the video games you own, shown as a shelf of covers with a tab for each of your consoles. For every game you can keep its format, how far you've got, when and where you bought it, what you paid, its condition, the hours you've played, a star rating, the edition and notes. There's a wish list for games you want, a note of who has borrowed a game, CSV export and import, and a web page of your shelf that phones, tablets and TVs at home can open. Nothing is sent anywhere.
## Your consoles
The first time, click Pick your consoles and tick the ones you own (PS5, Switch, Mega Drive and so on), or type the name of one that isn't on the list and click Add, then click Add ticked consoles.
- Consoles (at the bottom) adds more later, renames them, moves them along the tab row (Move left and Move right) and removes them: Add from list ticks more from the starter list, and Add your own lets you type the name of one.
- A console with games on it can't be removed until its games are moved to another console or deleted, so nothing is lost by accident.
## Adding a game
Click Add game (or press Ctrl+N). Type the title, pick the console, the format (Disc, Digital, Cartridge or Download code) and how far you've got (Not started, Playing, Finished, 100% / Platinum or Gave up).
- Everything else is up to you: the date you bought it, the price you paid, where you bought it, its condition (Sealed, Boxed like new, Boxed or Loose), hours played, a rating from one to five stars, the edition (such as Collector's edition) and notes. Every box has a Clear button beside it.
- Dates can be typed as 18/12/2026, 18 Dec 2026 or 2026-12-18; Today fills in today's date.
- Save and add another keeps the window open for the next game, with the same console and format.
## Covers
A game's cover is a picture you choose: Browse for a picture file, drag one onto the cover box from File Explorer or a web browser, or copy a picture and click Paste. You can also drag a picture straight onto the cover in the details on the right. The picture is copied (made smaller if it's big) into the app's own Covers folder, so the original file can be moved or deleted. Remove takes the cover away. Games with no cover get a gold one with their title on it.

=== The shelf
## The shelf
- All shows every game; each console's tab shows that console's games, and the number in brackets is how many.
- Type in the search box to find a game by its title, edition, where you bought it, who has it or its notes; Clear (or Esc) empties it.
- Sort puts the games in order of title, console, date bought (newest first), rating (best first), how far you've got, or when you added them.
- Show picks one status (or games that are lent out) and the format box picks one format.
- Click a game to see its details on the right; double-click it (or press Enter) to edit it.
## Details
The details show everything you've kept about a game. Edit changes it, Delete takes it off the shelf (after asking), and Lend notes who has borrowed it. Right-click a game on the shelf for the same choices. The Delete key deletes the game you've picked, after asking.
## Lending
Lend asks who has borrowed the game and when (today unless you change it). The game's cover then says who has it, and the details say since when. Got it back clears it. Show: Lent out lists every game that's out.
## Wish list
The Wish list tab is for games you want, with the console, the most you'd pay and notes. Add to wish list adds one. When you get it, pick it and click Got it: the Add game window opens with its title, console and notes filled in, and when you save it, it moves from the wish list onto the shelf. Right-clicking a wish list game and picking Got it: move to the shelf does the same.
## Status bar
The line at the bottom says how many games you have and on how many consoles, how many are on your wish list and how much you've spent on them all (the prices you've typed in).

=== Web page
## The web page
Web page (at the top) turns on a page of your shelf that any phone, tablet, computer or smart TV on your home network can open in its web browser, at the address it shows (such as http://192.168.1.20:8190). Copy copies the address and Open opens it on this PC.
- The page has the same console tabs, a search box and the covers; tap a game to see its details.
- It can only be read: nothing can be changed from it. It only answers devices on your home network, and it keeps itself up to date while the app is open.
- Prices and the total spent aren't shown unless you tick Show prices on the web page in Settings.
- The page uses the device's own light or dark look.
- It's on only while the app is open; tick Turn on the web page when the app starts (in Settings or the Web page window) to have it on every time.
## If other devices can't open the page
First check the device is on the same Wi-Fi or network as this PC, and that you typed the whole address, including the :8190 at the end. Then it's usually the firewall.
- The first time the page is turned on, Windows may ask whether to let PowerShell use the network: tick Private networks and click Allow.
- If Windows' own firewall is in charge, the Web page window can add a rule for the port (Windows asks for permission once).
- If another security program runs the firewall instead (ESET, Norton, Bitdefender, Kaspersky and others), the Windows rule does nothing: add a rule in that program that allows incoming TCP on the web page's port, ideally only from your local network. In ESET: press F5 for Advanced setup, then Network access protection > Firewall > Rules > Edit > Add. The Web page window says which firewall this PC uses.
- When Windows' own firewall is in charge, it also keeps other devices out while the network is set to Public: set your home network to Private in Settings > Network & internet. A Public network often works anyway (it depends on the firewall), so the Web page window only gives this as a hint, and once a phone, tablet or TV has opened the page it says so.
Visits from this PC itself (Open, or a browser here) are shown as this PC.
## Save as web page
Save as web page writes your whole shelf, with its covers, into one .html file. Open it in any web browser, copy it to a phone or USB stick, or email it: it works without the app and without the internet. It's a snapshot: save it again after you change things. Prices are left out unless Show prices on the web page is ticked.

=== More
## Export and import
Export saves a CSV file that Excel, LibreOffice or Google Sheets can open: the whole shelf, or just the tab you're on. On the Wish list tab it saves the wish list.
Import reads a CSV file of games: it matches the file's columns to the app's own (Title, Console, Format and so on) by their names, and you can change any match before importing.
- Pick whether the games go on the shelf or the wish list.
- Games already there (the same title on the same console) are skipped unless you untick the box, and consoles that aren't on your list yet are added.
- A good way to see the layout it expects is to export a few games first. While the shelf is empty, Import from CSV in the middle of it does the same.
- Statuses, formats, conditions, prices (with or without the pound sign), dates and ratings (1 to 5, or stars) are understood in the usual spellings.
## Keyboard
- Ctrl+N: add a game (on the Wish list tab, add to the wish list).
- Ctrl+F: the search box. Esc in the search box: clear it.
- Enter or double-click: edit the game you've picked.
- Delete: delete it (after asking).
- F1: this Help.
## Settings
- The look (Light, Dark or the same as Windows, used from the next start).
- The web page's port (8190 to start with; any free number from 1024 to 65535), whether the web page turns on when the app starts, and whether it shows prices.
- Copy my shelf to a folder copies your shelf to a folder you pick (a USB stick or a network drive, say), and Bring in a copy brings a copy back in.
- It also opens the folder where your data is kept.
Settings stays open after Save; Close shuts it.
## Your data and backups
Everything is kept on this PC in %APPDATA%\Video Games Shelf: shelf.json (your games, consoles and wish list), the Covers folder and settings.json. Each time the app starts, it keeps a backup copy of your shelf in the Backups folder, and the five newest are kept. To go back to one, close the app, copy the backup over shelf.json and start the app again (or use Bring in a copy in Settings for a copy you made to a folder). About shows the full path.
'@

function Show-Help {
    <# Help, one page per topic (buttons along the top). -Topic opens a page, such as More. #>
    param([string]$Topic = 'Getting started', $Owner = $script:Window)
    $x = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1100" Height="880" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14.5" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="24,18,24,16">
    <WrapPanel x:Name="HelpTabs" DockPanel.Dock="Top" Margin="0,0,0,14"/>
    <Button x:Name="HelpClose" DockPanel.Dock="Bottom" Content="Close" HorizontalAlignment="Right" MinWidth="80" Margin="0,14,0,0" IsCancel="True" IsDefault="True"/>
    <Border BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="0,10,0,0">
      <ScrollViewer x:Name="HelpScroll" VerticalScrollBarVisibility="Auto"><StackPanel x:Name="HelpHost" Margin="0,0,14,0" MaxWidth="880" HorizontalAlignment="Left"/></ScrollViewer>
    </Border>
  </DockPanel>
</Window>
'@
    $w = New-XamlWindow $x $Owner
    $w.Title = "$script:AppName Help"
    $pages = [ordered]@{}
    $name = ''
    foreach ($line in ($script:HelpText -split "`r?`n")) {
        if ($line -match '^=== (.+)$') { $name = $Matches[1]; $pages[$name] = New-Object System.Collections.Generic.List[string]; continue }
        if ($name) { $pages[$name].Add($line) }
    }
    $state = @{ Window = $w; Pages = $pages; Host = $w.FindName('HelpHost'); Scroll = $w.FindName('HelpScroll'); Tabs = $w.FindName('HelpTabs'); Buttons = @{} }
    $state.Show = {
        param($st, [string]$Page)
        $hostPanel = $st.Host
        $hostPanel.Children.Clear()
        foreach ($k in $st.Buttons.Keys) {
            $b = $st.Buttons[$k]
            if ($k -eq $Page) { $b.Style = $st.Window.FindResource('Accent') } else { $b.ClearValue([Windows.FrameworkElement]::StyleProperty) }
        }
        $title = New-Object Windows.Controls.TextBlock
        $title.Text = $Page; $title.FontSize = 22; $title.FontWeight = 'SemiBold'; $title.Margin = '0,0,0,4'
        [void]$hostPanel.Children.Add($title)
        foreach ($line in $st.Pages[$Page]) {
            if (-not $line.Trim()) { continue }
            $tb = New-Object Windows.Controls.TextBlock
            $tb.TextWrapping = 'Wrap'; $tb.LineHeight = 22
            if ($line -match '^## (.+)$') {
                $tb.Text = $Matches[1]; $tb.FontWeight = 'SemiBold'; $tb.FontSize = 16; $tb.Foreground = Get-Brush 'Accent'; $tb.Margin = '0,16,0,6'
                [void]$hostPanel.Children.Add($tb); continue
            }
            $mark = ''
            if ($line -match '^(\d+)\. (.+)$') { $mark = "$($Matches[1])."; $line = $Matches[2] }
            elseif ($line -match '^- (.+)$') { $mark = [string][char]0x2022; $line = $Matches[1] }
            if ($mark) {
                $row = New-Object Windows.Controls.DockPanel
                $row.Margin = '6,2,0,4'
                $m = New-Object Windows.Controls.TextBlock
                $m.Text = $mark; $m.Width = 26; $m.Foreground = Get-Brush 'Accent'; $m.FontWeight = 'SemiBold'; $m.LineHeight = 22
                [Windows.Controls.DockPanel]::SetDock($m, 'Left')
                $tb.Text = $line
                [void]$row.Children.Add($m); [void]$row.Children.Add($tb)
                [void]$hostPanel.Children.Add($row); continue
            }
            $tb.Text = $line; $tb.Margin = '0,0,0,6'
            [void]$hostPanel.Children.Add($tb)
        }
        $st.Scroll.ScrollToTop()
    }
    foreach ($p in $pages.Keys) {
        $b = New-Object Windows.Controls.Button
        $b.Content = $p; $b.Margin = '0,0,8,8'; $b.MinWidth = 90; $b.Tag = @{ St = $state; Page = $p }
        $b.Add_Click({ & $this.Tag.St.Show $this.Tag.St $this.Tag.Page })
        $state.Buttons[$p] = $b
        [void]$state.Tabs.Children.Add($b)
    }
    if (-not $pages.Contains($Topic)) { $Topic = @($pages.Keys)[0] }
    & $state.Show $state $Topic
    $w.FindName('HelpClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    [void]$w.ShowDialog()
}

#region SHELF-DATA
# ---------------------------------------------------------------------------
#  The shelf: consoles, games and the wish list, kept in shelf.json.
# ---------------------------------------------------------------------------
$script:Statuses   = @('Not started', 'Playing', 'Finished', '100% / Platinum', 'Gave up')
$script:Formats    = @('Disc', 'Digital', 'Cartridge', 'Download code')
$script:Conditions = @('Sealed', 'Boxed like new', 'Boxed', 'Loose')
$script:StarterConsoles = @('PS5', 'PS4', 'PS3', 'PS2', 'PS1', 'PSP', 'PS Vita', 'Switch 2', 'Switch', 'Wii U', 'Wii', 'GameCube', 'N64', 'SNES', 'NES',
    'Game Boy family', 'DS/3DS', 'Xbox Series', 'Xbox One', 'Xbox 360', 'Xbox', 'Mega Drive', 'Master System', 'Dreamcast', 'Saturn', 'PC', 'Retro/Other')
# Other names a console goes by (for CSV import): the name on the left is matched to the one on the right.
$script:ConsoleAliases = @{
    'playstation 5' = 'PS5'; 'playstation5' = 'PS5'; 'playstation 4' = 'PS4'; 'playstation4' = 'PS4'; 'playstation 3' = 'PS3'; 'playstation 2' = 'PS2'
    'playstation' = 'PS1'; 'playstation 1' = 'PS1'; 'psx' = 'PS1'; 'ps one' = 'PS1'; 'psone' = 'PS1'; 'playstation portable' = 'PSP'; 'vita' = 'PS Vita'; 'psvita' = 'PS Vita'
    'nintendo switch 2' = 'Switch 2'; 'nintendo switch' = 'Switch'; 'ns' = 'Switch'; 'nintendo wii u' = 'Wii U'; 'wiiu' = 'Wii U'; 'nintendo wii' = 'Wii'
    'nintendo gamecube' = 'GameCube'; 'gamecube' = 'GameCube'; 'gc' = 'GameCube'; 'ngc' = 'GameCube'; 'nintendo 64' = 'N64'; 'super nintendo' = 'SNES'; 'super nes' = 'SNES'
    'nintendo entertainment system' = 'NES'; 'game boy' = 'Game Boy family'; 'gameboy' = 'Game Boy family'; 'game boy color' = 'Game Boy family'; 'gbc' = 'Game Boy family'
    'game boy advance' = 'Game Boy family'; 'gba' = 'Game Boy family'; 'gb' = 'Game Boy family'; 'nintendo ds' = 'DS/3DS'; 'ds' = 'DS/3DS'; '3ds' = 'DS/3DS'; 'nintendo 3ds' = 'DS/3DS'
    'xbox series x' = 'Xbox Series'; 'xbox series s' = 'Xbox Series'; 'xbox series x|s' = 'Xbox Series'; 'xsx' = 'Xbox Series'; 'xbox one x' = 'Xbox One'; 'xbone' = 'Xbox One'
    'x360' = 'Xbox 360'; 'original xbox' = 'Xbox'; 'sega mega drive' = 'Mega Drive'; 'genesis' = 'Mega Drive'; 'sega genesis' = 'Mega Drive'; 'megadrive' = 'Mega Drive'
    'sega master system' = 'Master System'; 'sega dreamcast' = 'Dreamcast'; 'sega saturn' = 'Saturn'; 'windows' = 'PC'; 'steam' = 'PC'; 'retro' = 'Retro/Other'; 'other' = 'Retro/Other'
}
$script:GameFields = @('Id', 'Title', 'Console', 'Format', 'Status', 'Bought', 'Price', 'Where', 'Condition', 'Hours', 'Rating', 'Edition', 'Notes', 'Cover', 'LentTo', 'LentOn', 'Added')
$script:WishFields = @('Id', 'Title', 'Console', 'MaxPrice', 'Notes', 'Added')

function New-ItemId { return [guid]::NewGuid().ToString('N').Substring(0, 12) }

function ConvertTo-Record($Source, [string[]]$Fields) {
    <# A tidy record with every field (missing ones empty), from what was read from shelf.json. #>
    $r = [ordered]@{}
    foreach ($k in $Fields) {
        $v = if ($Source -and $Source.PSObject.Properties[$k]) { $Source.$k } else { '' }
        $r[$k] = if ($k -eq 'Rating') { $n = 0; [void][int]::TryParse([string]$v, [ref]$n); [Math]::Max(0, [Math]::Min(5, $n)) } elseif ($null -eq $v) { '' } else { [string]$v }
    }
    if (-not $r.Id) { $r.Id = New-ItemId }
    return [pscustomobject]$r
}

function Import-Shelf {
    <# Reads shelf.json into $script:Consoles, $script:Games and $script:Wish (new installs start empty). #>
    $script:Consoles = New-Object Collections.Generic.List[object]
    $script:Games = New-Object Collections.Generic.List[object]
    $script:Wish = New-Object Collections.Generic.List[object]
    if (Test-Path -LiteralPath $script:ShelfPath) {
        $j = Get-Content -LiteralPath $script:ShelfPath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($c in @($j.Consoles)) { if ($c -and $c.Name) { $script:Consoles.Add([pscustomobject]@{ Id = $(if ($c.Id) { [string]$c.Id } else { New-ItemId }); Name = [string]$c.Name }) } }
        foreach ($g in @($j.Games)) { if ($g) { $script:Games.Add((ConvertTo-Record $g $script:GameFields)) } }
        foreach ($g in @($j.Wish)) { if ($g) { $script:Wish.Add((ConvertTo-Record $g $script:WishFields)) } }
    }
    Update-ConsoleIndex
}

function Update-ConsoleIndex {
    $script:ConsoleById = @{}
    for ($i = 0; $i -lt $script:Consoles.Count; $i++) { $script:ConsoleById[$script:Consoles[$i].Id] = $script:Consoles[$i] }
}

function Get-ConsoleName([string]$Id) {
    $c = $script:ConsoleById[$Id]
    if ($c) { return $c.Name }
    return 'No console'
}

function Save-Shelf {
    <# Writes shelf.json safely (a new file first, then swapped in), and refreshes the web page's copy. #>
    $o = [ordered]@{
        App      = $script:AppName
        Version  = 1
        Saved    = (Get-Date).ToString('s')
        Consoles = [object[]]$script:Consoles.ToArray()
        Games    = [object[]]$script:Games.ToArray()
        Wish     = [object[]]$script:Wish.ToArray()
    }
    $json = ConvertTo-Json -InputObject ([pscustomobject]$o) -Depth 5
    $tmp = "$($script:ShelfPath).new"
    [IO.File]::WriteAllText($tmp, $json, (New-Object Text.UTF8Encoding($false)))
    if (Test-Path -LiteralPath $script:ShelfPath) { [IO.File]::Replace($tmp, $script:ShelfPath, [NullString]::Value) }
    else { [IO.File]::Move($tmp, $script:ShelfPath) }
    Update-WebData
}

function Backup-Shelf {
    <# On start: a dated copy of shelf.json in Backups (when it has changed since the newest one); the five newest are kept. #>
    if (-not (Test-Path -LiteralPath $script:ShelfPath)) { return }
    try {
        # A damaged file isn't backed up, so it can't push a good backup out.
        try { [void](Get-Content -LiteralPath $script:ShelfPath -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return }  # damaged: not backed up (see above)
        $old = @(Get-ChildItem -LiteralPath $script:BackupsDir -Filter 'shelf-*.json' -File | Sort-Object Name -Descending)
        $same = $false
        if ($old.Count) {
            $a = (Get-FileHash -LiteralPath $script:ShelfPath -Algorithm SHA256).Hash
            $b = (Get-FileHash -LiteralPath $old[0].FullName -Algorithm SHA256).Hash
            $same = $a -eq $b
        }
        if (-not $same) {
            Copy-Item -LiteralPath $script:ShelfPath -Destination (Join-Path $script:BackupsDir ('shelf-{0}.json' -f (Get-Date).ToString('yyyyMMdd-HHmmss')))
            $old = @(Get-ChildItem -LiteralPath $script:BackupsDir -Filter 'shelf-*.json' -File | Sort-Object Name -Descending)
        }
        foreach ($f in ($old | Select-Object -Skip 5)) { Remove-Item -LiteralPath $f.FullName -Force }
    } catch { Write-AppLog "Backup failed: $($_.Exception.Message)" }
}

function Get-GameCount([string]$ConsoleId) { return @($script:Games.ToArray() | Where-Object { $_.Console -eq $ConsoleId }).Count }

function Add-Console([string]$Name) {
    <# Adds a console by name (if it isn't there already) and returns it. #>
    $Name = $Name.Trim()
    foreach ($c in $script:Consoles) { if ($c.Name -ieq $Name) { return $c } }
    $c = [pscustomobject]@{ Id = New-ItemId; Name = $Name }
    $script:Consoles.Add($c)
    Update-ConsoleIndex
    return $c
}

function Find-ConsoleByName([string]$Name) {
    <# A console on the list by its name or one of its other names, or $null. #>
    $n = $Name.Trim()
    if (-not $n) { return $null }
    foreach ($c in $script:Consoles) { if ($c.Name -ieq $n) { return $c } }
    $alias = $script:ConsoleAliases[$n.ToLowerInvariant()]
    if ($alias) { foreach ($c in $script:Consoles) { if ($c.Name -ieq $alias) { return $c } } }
    $squash = ($n -replace '[^A-Za-z0-9]', '').ToLowerInvariant()
    foreach ($c in $script:Consoles) { if (($c.Name -replace '[^A-Za-z0-9]', '').ToLowerInvariant() -eq $squash) { return $c } }
    return $null
}

# ---- Reading and showing values --------------------------------------------------------
function ConvertTo-IsoDate([string]$Text) {
    <# A typed date (18/12/2026, 18 Dec 2026, 2026-12-18 ...) as yyyy-MM-dd; '' when empty; $null when it isn't a date. #>
    $t = $Text.Trim()
    if (-not $t) { return '' }
    $t = $t -replace '\s+00:00(:00)?$', ''
    $formats = [string[]]@('d/M/yyyy', 'd/M/yy', 'd-M-yyyy', 'd.M.yyyy', 'yyyy-M-d', 'yyyy/M/d', 'd MMM yyyy', 'd MMMM yyyy', 'd MMM yy', 'MMM yyyy', 'MMMM yyyy', 'yyyy-MM-ddTHH:mm:ss', 'yyyy')
    $d = [datetime]::MinValue
    if ([datetime]::TryParseExact($t, $formats, $script:UK, [Globalization.DateTimeStyles]::AllowWhiteSpaces, [ref]$d)) { return $d.ToString('yyyy-MM-dd') }
    if ([datetime]::TryParse($t, $script:UK, [Globalization.DateTimeStyles]::AllowWhiteSpaces, [ref]$d)) { return $d.ToString('yyyy-MM-dd') }
    return $null
}

function Format-Date([string]$Iso) {
    if (-not $Iso) { return '' }
    $d = [datetime]::MinValue
    if ([datetime]::TryParseExact($Iso, 'yyyy-MM-dd', $script:Inv, 'None', [ref]$d)) { return $d.ToString('d MMM yyyy', $script:UK) }
    return $Iso
}

function ConvertTo-Money([string]$Text) {
    <# A price typed as £29.99, 29.99, 30 or GBP 30 as '29.99'; '' when empty; $null when it isn't a price. #>
    if (-not $Text.Trim()) { return '' }
    if ($Text -notmatch '\d' -or $Text -match '-\s*\d') { return $null }
    $t = ($Text -replace '[^0-9.,]', '')   # drops the pound sign (however the file spelt it), GBP and spaces
    $t = $t -replace ',(?=\d{3}(\D|$))', ''
    $t = $t -replace ',', '.'
    $n = [decimal]0
    if ([decimal]::TryParse($t, [Globalization.NumberStyles]::Number, $script:Inv, [ref]$n) -and $n -ge 0) { return $n.ToString('0.00', $script:Inv) }
    return $null
}

function Format-Money([string]$Value) {
    if (-not $Value) { return '' }
    $n = [decimal]0
    if ([decimal]::TryParse($Value, [Globalization.NumberStyles]::Number, $script:Inv, [ref]$n)) { return [char]0x00A3 + $n.ToString('#,0.00', $script:Inv) }
    return $Value
}

function ConvertTo-Hours([string]$Text) {
    <# Hours played as a number ('12', '12.5'); '' when empty; $null when it isn't one. #>
    $t = ($Text -replace '(?i)\s*(hours|hrs|hr|h)\s*$', '').Trim() -replace ',', '.'
    if (-not $t) { return '' }
    $n = [double]0
    if ([double]::TryParse($t, [Globalization.NumberStyles]::Float, $script:Inv, [ref]$n) -and $n -ge 0 -and $n -lt 100000) { return ([Math]::Round($n, 1)).ToString($script:Inv) }
    return $null
}

function Format-Hours([string]$Value) {
    if (-not $Value) { return '' }
    if ($Value -eq '1') { return '1 hour' }
    return "$Value hours"
}

function Get-Stars([int]$Rating) {
    if ($Rating -le 0) { return '' }
    return ([string][char]0x2605 * $Rating) + ([string][char]0x2606 * (5 - $Rating))
}

function Find-Choice([string]$Text, [string[]]$Choices, [hashtable]$Extra) {
    <# One of the fixed choices (a status, format or condition) from loosely typed text, or ''. #>
    $t = $Text.Trim().ToLowerInvariant()
    if (-not $t) { return '' }
    foreach ($c in $Choices) { if ($c.ToLowerInvariant() -eq $t) { return $c } }
    if ($Extra) { foreach ($k in $Extra.Keys) { if ($t -match $k) { return $Extra[$k] } } }
    foreach ($c in $Choices) { if ($t.Contains($c.ToLowerInvariant()) -or $c.ToLowerInvariant().Contains($t)) { return $c } }
    return ''
}
$script:StatusWords = [ordered]@{ 'platinum|100|complet|all trophies|all achievements' = '100% / Platinum'; 'gave up|abandon|dropped|quit' = 'Gave up'; 'finish|beat|done|complete' = 'Finished'; 'playing|in progress|started|current' = 'Playing'; 'not started|unplayed|backlog|new|to play' = 'Not started' }
$script:FormatWords = [ordered]@{ 'code|voucher' = 'Download code'; 'digital|download|psn|eshop|steam|online' = 'Digital'; 'cart|cartridge' = 'Cartridge'; 'disc|disk|dvd|blu|cd|umd|physical' = 'Disc' }
$script:ConditionWords = [ordered]@{ 'sealed|new in box|unopened' = 'Sealed'; 'like new|mint|excellent' = 'Boxed like new'; 'boxed|cib|complete in box|good|used' = 'Boxed'; 'loose|cart only|disc only' = 'Loose' }

function ConvertTo-Rating([string]$Text) {
    $t = $Text.Trim()
    if (-not $t) { return 0 }
    $stars = ($t.ToCharArray() | Where-Object { $_ -eq [char]0x2605 -or $_ -eq '*' }).Count
    if ($stars) { return [Math]::Min(5, $stars) }
    $m = [regex]::Match($t, '\d+([.,]\d+)?')
    if (-not $m.Success) { return 0 }
    $n = [double]::Parse($m.Value.Replace(',', '.'), $script:Inv)
    if ($t -match '/\s*10\b' -or ($n -gt 5 -and $n -le 10)) { $n = $n / 2 }
    elseif ($t -match '/\s*100\b' -or $n -gt 10) { $n = $n / 20 }
    return [int][Math]::Max(0, [Math]::Min(5, [Math]::Round($n)))
}
#endregion SHELF-DATA

#region COVERS
# ---------------------------------------------------------------------------
#  Covers: the user's own pictures, copied (and made smaller) into Covers\.
# ---------------------------------------------------------------------------
$script:PictureFilter = 'Pictures (*.jpg; *.jpeg; *.png; *.bmp; *.gif; *.webp; *.tif; *.tiff)|*.jpg;*.jpeg;*.png;*.bmp;*.gif;*.webp;*.tif;*.tiff|All files (*.*)|*.*'
$script:PictureExt = @('.jpg', '.jpeg', '.png', '.bmp', '.gif', '.webp', '.tif', '.tiff', '.jfif')

function Read-PictureFile([string]$Path) {
    <# A picture file as a frozen BitmapSource (throws if it isn't a picture Windows can read). #>
    $img = New-Object Windows.Media.Imaging.BitmapImage
    $img.BeginInit()
    $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($Path))
    $img.CacheOption = 'OnLoad'
    $img.EndInit(); $img.Freeze()
    return $img
}

function Get-ClipboardPicture {
    <# A picture from the clipboard (a copied picture, a copied picture file, or the path of one), or $null. #>
    try {
        $data = [Windows.Clipboard]::GetDataObject()
        if (-not $data) { return $null }
        if ($data.GetDataPresent('PNG')) {
            $ms = $data.GetData('PNG')
            if ($ms -is [IO.Stream]) {
                $copy = New-Object IO.MemoryStream; $ms.CopyTo($copy); $copy.Position = 0
                $img = New-Object Windows.Media.Imaging.BitmapImage
                $img.BeginInit(); $img.StreamSource = $copy; $img.CacheOption = 'OnLoad'; $img.EndInit(); $img.Freeze()
                return $img
            }
        }
        if ([Windows.Clipboard]::ContainsFileDropList()) {
            foreach ($f in [Windows.Clipboard]::GetFileDropList()) { if ($script:PictureExt -contains [IO.Path]::GetExtension($f).ToLowerInvariant()) { return (Read-PictureFile $f) } }
        }
        if ([Windows.Clipboard]::ContainsImage()) {
            # Pictures copied from many programs come with an empty see-through layer: drop it, or the cover would be blank.
            $src = [Windows.Clipboard]::GetImage()
            $conv = New-Object Windows.Media.Imaging.FormatConvertedBitmap ($src, [Windows.Media.PixelFormats]::Bgr32, $null, 0)
            $conv.Freeze()
            return $conv
        }
        if ([Windows.Clipboard]::ContainsText()) {
            $t = [Windows.Clipboard]::GetText().Trim().Trim('"')
            if ($t -and $t.Length -lt 400 -and (Test-Path -LiteralPath $t -PathType Leaf) -and $script:PictureExt -contains [IO.Path]::GetExtension($t).ToLowerInvariant()) { return (Read-PictureFile $t) }
        }
    } catch { Write-AppLog "Clipboard picture: $($_.Exception.Message)" }
    return $null
}

function Get-DroppedPicture($DataObject) {
    <# A picture dropped from File Explorer (a file) or a web browser (a picture, or a file it saved), or $null. #>
    try {
        if ($DataObject.GetDataPresent([Windows.DataFormats]::FileDrop)) {
            foreach ($f in @($DataObject.GetData([Windows.DataFormats]::FileDrop))) {
                if ($script:PictureExt -contains [IO.Path]::GetExtension($f).ToLowerInvariant()) { return (Read-PictureFile $f) }
            }
        }
        if ($DataObject.GetDataPresent('PNG')) {
            $ms = $DataObject.GetData('PNG')
            if ($ms -is [IO.Stream]) {
                $copy = New-Object IO.MemoryStream; $ms.CopyTo($copy); $copy.Position = 0
                $img = New-Object Windows.Media.Imaging.BitmapImage
                $img.BeginInit(); $img.StreamSource = $copy; $img.CacheOption = 'OnLoad'; $img.EndInit(); $img.Freeze()
                return $img
            }
        }
        if ($DataObject.GetDataPresent([Windows.DataFormats]::Bitmap)) {
            $src = $DataObject.GetData([Windows.DataFormats]::Bitmap)
            if ($src -is [Windows.Media.Imaging.BitmapSource]) { $c = New-Object Windows.Media.Imaging.FormatConvertedBitmap ($src, [Windows.Media.PixelFormats]::Bgr32, $null, 0); $c.Freeze(); return $c }
        }
    } catch { Write-AppLog "Dropped picture: $($_.Exception.Message)" }
    return $null
}

function Save-CoverPicture([Windows.Media.Imaging.BitmapSource]$Source, [string]$Id) {
    <# Saves a picture as the game's cover (a JPEG at most 600 pixels on its longer side, on white) and returns its file name. #>
    $max = 600.0
    $scale = [Math]::Min(1.0, $max / [Math]::Max($Source.PixelWidth, $Source.PixelHeight))
    $w = [int][Math]::Max(1, [Math]::Round($Source.PixelWidth * $scale))
    $h = [int][Math]::Max(1, [Math]::Round($Source.PixelHeight * $scale))
    $dv = New-Object Windows.Media.DrawingVisual
    $dc = $dv.RenderOpen()
    $rect = New-Object Windows.Rect 0, 0, $w, $h
    $dc.DrawRectangle([Windows.Media.Brushes]::White, $null, $rect)
    $dc.DrawImage($Source, $rect)
    $dc.Close()
    $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap ($w, $h, 96, 96, [Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($dv)
    $enc = New-Object Windows.Media.Imaging.JpegBitmapEncoder
    $enc.QualityLevel = 88
    $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $name = '{0}-{1}.jpg' -f $Id, (Get-Date).ToString('yyyyMMddHHmmss')
    $fs = [IO.File]::Create((Join-Path $script:CoversDir $name))
    try { $enc.Save($fs) } finally { $fs.Dispose() }
    return $name
}

function Get-CoverImage([string]$Name, [int]$Width = 300) {
    <# A small frozen copy of a cover (the file isn't kept open), or $null. #>
    if (-not $Name) { return $null }
    $p = Join-Path $script:CoversDir $Name
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    try {
        $img = New-Object Windows.Media.Imaging.BitmapImage
        $img.BeginInit()
        $img.StreamSource = New-Object IO.MemoryStream (, [IO.File]::ReadAllBytes($p))
        $img.DecodePixelWidth = $Width
        $img.CacheOption = 'OnLoad'
        $img.EndInit(); $img.Freeze()
        return $img
    } catch { Write-AppLog "Cover couldn't be read: $Name"; return $null }
}
#endregion COVERS



#region CSV
# ---------------------------------------------------------------------------
#  CSV export and import
# ---------------------------------------------------------------------------
# The app's own fields, the column names they export as, and other names a CSV file may use for them.
$script:GameColumns = @(
    @{ Key = 'Title';     Label = 'Title';        Words = @('title', 'name', 'game', 'gametitle', 'gamename') }
    @{ Key = 'Console';   Label = 'Console';      Words = @('console', 'platform', 'system', 'machine', 'consolename') }
    @{ Key = 'Format';    Label = 'Format';       Words = @('format', 'media', 'type', 'physicaldigital') }
    @{ Key = 'Status';    Label = 'Status';       Words = @('status', 'progress', 'completion', 'played', 'state') }
    @{ Key = 'Bought';    Label = 'Date bought';  Words = @('datebought', 'bought', 'purchased', 'purchasedate', 'dateofpurchase', 'boughton', 'date') }
    @{ Key = 'Price';     Label = 'Price paid';   Words = @('pricepaid', 'price', 'cost', 'paid', 'amount') }
    @{ Key = 'Where';     Label = 'Where bought'; Words = @('wherebought', 'shop', 'store', 'retailer', 'boughtfrom', 'where', 'seller') }
    @{ Key = 'Condition'; Label = 'Condition';    Words = @('condition', 'state') }
    @{ Key = 'Hours';     Label = 'Hours played'; Words = @('hoursplayed', 'hours', 'playtime', 'timeplayed', 'hrs') }
    @{ Key = 'Rating';    Label = 'Rating';       Words = @('rating', 'stars', 'score', 'myrating') }
    @{ Key = 'Edition';   Label = 'Edition';      Words = @('edition', 'version', 'release') }
    @{ Key = 'LentTo';    Label = 'Lent to';      Words = @('lentto', 'lent', 'borrowedby', 'borrower', 'loanedto') }
    @{ Key = 'LentOn';    Label = 'Lent on';      Words = @('lenton', 'lentdate', 'datelent', 'borrowedon') }
    @{ Key = 'Notes';     Label = 'Notes';        Words = @('notes', 'note', 'comments', 'comment', 'remarks') }
)
$script:WishColumns = @(
    @{ Key = 'Title';    Label = 'Title';        Words = @('title', 'name', 'game', 'gametitle', 'gamename') }
    @{ Key = 'Console';  Label = 'Console';      Words = @('console', 'platform', 'system', 'machine') }
    @{ Key = 'MaxPrice'; Label = 'Most I''d pay'; Words = @('mostidpay', 'maxprice', 'maximumprice', 'price', 'budget', 'upto', 'cost') }
    @{ Key = 'Notes';    Label = 'Notes';        Words = @('notes', 'note', 'comments', 'comment') }
)

function Export-GamesCsv([string]$Path, [object[]]$Games) {
    $rows = foreach ($g in $Games) {
        [pscustomobject][ordered]@{
            'Title' = $g.Title; 'Console' = (Get-ConsoleName $g.Console); 'Format' = $g.Format; 'Status' = $g.Status
            'Date bought' = $g.Bought; 'Price paid' = $g.Price; 'Where bought' = $g.Where; 'Condition' = $g.Condition
            'Hours played' = $g.Hours; 'Rating' = $(if ($g.Rating) { $g.Rating } else { '' }); 'Edition' = $g.Edition
            'Lent to' = $g.LentTo; 'Lent on' = $g.LentOn; 'Notes' = $g.Notes
        }
    }
    $rows | Export-Csv -LiteralPath $Path -NoTypeInformation -Encoding UTF8   # UTF-8 with a BOM, so Excel shows the pound sign
}

function Export-WishCsv([string]$Path, [object[]]$Items) {
    $rows = foreach ($g in $Items) {
        [pscustomobject][ordered]@{ 'Title' = $g.Title; 'Console' = (Get-ConsoleName $g.Console); 'Most I''d pay' = $g.MaxPrice; 'Notes' = $g.Notes; 'Added' = $g.Added }
    }
    $rows | Export-Csv -LiteralPath $Path -NoTypeInformation -Encoding UTF8
}

function Read-CsvRows([string]$Path) {
    <# The rows of a CSV file (comma, semicolon or tab between columns; UTF-8 or Windows' own text). #>
    $bytes = [IO.File]::ReadAllBytes($Path)
    try { $text = (New-Object Text.UTF8Encoding($false, $true)).GetString($bytes) } catch { $text = [Text.Encoding]::Default.GetString($bytes) }
    $text = $text.TrimStart([char]0xFEFF)
    if (-not $text.Trim()) { return @() }
    $first = ($text -split "`r?`n", 2)[0]
    $counts = @{ ',' = ($first.Split(',').Count - 1); ';' = ($first.Split(';').Count - 1); "`t" = ($first.Split("`t").Count - 1) }
    $delim = ($counts.GetEnumerator() | Sort-Object Value -Descending | Select-Object -First 1).Key
    if (-not $counts[$delim]) { $delim = ',' }
    return @($text | ConvertFrom-Csv -Delimiter $delim)
}

function Get-ColumnKey([string]$Name) { return ($Name -replace '[^A-Za-z0-9]', '').ToLowerInvariant() }

function Find-CsvColumn([string[]]$Headers, [hashtable]$Field, [string[]]$Taken) {
    <# The CSV column that best matches one of the app's fields, or ''. #>
    foreach ($w in $Field.Words) { foreach ($h in $Headers) { if ($Taken -notcontains $h -and (Get-ColumnKey $h) -eq $w) { return $h } } }
    foreach ($w in $Field.Words) { if ($w.Length -lt 4) { continue }; foreach ($h in $Headers) { if ($Taken -notcontains $h -and (Get-ColumnKey $h).Contains($w)) { return $h } } }
    return ''
}

function ConvertFrom-CsvRow($Row, [hashtable]$Map, [string]$Target) {
    <# One CSV row as a game (or wish list item), using the chosen columns. Returns $null for a row with no title. #>
    $get = { param($k) $col = $Map[$k]; if ($col) { [string]$Row.$col } else { '' } }
    $title = (& $get 'Title').Trim()
    if (-not $title) { return $null }
    $consoleText = (& $get 'Console').Trim()
    if ($Target -eq 'Wish') {
        $mp = ConvertTo-Money (& $get 'MaxPrice'); if ($null -eq $mp) { $mp = '' }
        return [pscustomobject]@{ Title = $title; ConsoleText = $consoleText; MaxPrice = $mp; Notes = (& $get 'Notes').Trim() }
    }
    $bought = ConvertTo-IsoDate (& $get 'Bought'); if ($null -eq $bought) { $bought = '' }
    $lentOn = ConvertTo-IsoDate (& $get 'LentOn'); if ($null -eq $lentOn) { $lentOn = '' }
    $price = ConvertTo-Money (& $get 'Price'); if ($null -eq $price) { $price = '' }
    $hours = ConvertTo-Hours (& $get 'Hours'); if ($null -eq $hours) { $hours = '' }
    $format = Find-Choice (& $get 'Format') $script:Formats $script:FormatWords
    $status = Find-Choice (& $get 'Status') $script:Statuses $script:StatusWords
    return [pscustomobject]@{
        Title = $title; ConsoleText = $consoleText
        Format = $(if ($format) { $format } else { 'Disc' }); Status = $(if ($status) { $status } else { 'Not started' })
        Bought = $bought; Price = $price; Where = (& $get 'Where').Trim()
        Condition = (Find-Choice (& $get 'Condition') $script:Conditions $script:ConditionWords); Hours = $hours
        Rating = (ConvertTo-Rating (& $get 'Rating')); Edition = (& $get 'Edition').Trim()
        LentTo = (& $get 'LentTo').Trim(); LentOn = $lentOn; Notes = (& $get 'Notes').Trim()
    }
}

function Get-ImportPlan([object[]]$Rows, [hashtable]$Map, [string]$Target, [bool]$SkipSame) {
    <# What an import would do: the items to add, how many are skipped, and the consoles it would add. #>
    $have = @{}
    $list = if ($Target -eq 'Wish') { $script:Wish.ToArray() } else { $script:Games.ToArray() }
    foreach ($g in $list) { $have["$($g.Title.Trim().ToLowerInvariant())|$((Get-ConsoleName $g.Console).ToLowerInvariant())"] = $true }
    $add = New-Object Collections.Generic.List[object]
    $newConsoles = New-Object Collections.Generic.List[string]
    $skipped = 0; $noTitle = 0
    foreach ($r in $Rows) {
        $item = ConvertFrom-CsvRow $r $Map $Target
        if (-not $item) { $noTitle++; continue }
        $c = Find-ConsoleByName $item.ConsoleText
        $cName = if ($c) { $c.Name } elseif ($item.ConsoleText) {
            $alias = $script:ConsoleAliases[$item.ConsoleText.ToLowerInvariant()]
            if ($alias) { $alias } else { $item.ConsoleText }
        } else { 'Retro/Other' }
        $item | Add-Member -NotePropertyName ConsoleName -NotePropertyValue $cName -Force
        $key = "$($item.Title.ToLowerInvariant())|$($cName.ToLowerInvariant())"
        if ($SkipSame -and $have[$key]) { $skipped++; continue }
        $have[$key] = $true
        if (-not (Find-ConsoleByName $cName) -and -not ($newConsoles | Where-Object { $_ -ieq $cName })) { $newConsoles.Add($cName) }
        $add.Add($item)
    }
    return [pscustomobject]@{ Add = $add.ToArray(); Skipped = $skipped; NoTitle = $noTitle; NewConsoles = $newConsoles.ToArray() }
}

function Invoke-Import($Plan, [string]$Target) {
    <# Adds the planned items (and any new consoles) and saves. #>
    foreach ($n in $Plan.NewConsoles) { [void](Add-Console $n) }
    $now = (Get-Date).ToString('s')
    foreach ($i in $Plan.Add) {
        $c = Find-ConsoleByName $i.ConsoleName
        if (-not $c) { $c = Add-Console $i.ConsoleName }
        if ($Target -eq 'Wish') {
            $script:Wish.Add((ConvertTo-Record ([pscustomobject]@{ Title = $i.Title; Console = $c.Id; MaxPrice = $i.MaxPrice; Notes = $i.Notes; Added = $now }) $script:WishFields))
        } else {
            $src = [pscustomobject]@{
                Title = $i.Title; Console = $c.Id; Format = $i.Format; Status = $i.Status; Bought = $i.Bought; Price = $i.Price; Where = $i.Where
                Condition = $i.Condition; Hours = $i.Hours; Rating = $i.Rating; Edition = $i.Edition; Notes = $i.Notes; Cover = ''; LentTo = $i.LentTo; LentOn = $i.LentOn; Added = $now
            }
            $script:Games.Add((ConvertTo-Record $src $script:GameFields))
        }
    }
    Save-Shelf
}
#endregion CSV

#region WEB
# ---------------------------------------------------------------------------
#  The web page: a small read-only web server for the home network (a TcpListener,
#  so it needs no admin rights or URL reservations), and the page itself.
# ---------------------------------------------------------------------------
if (-not ('VideoGamesShelf.ShelfServer' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;

namespace VideoGamesShelf
{
    // Answers GET (and HEAD) only: the page, the shelf as JSON, the covers and the icon. Devices on the
    // home network only; each request is handled on the thread pool. The app hands it fresh copies of the
    // page and the shelf whenever they change.
    public class ShelfServer
    {
        TcpListener listener;
        Thread thread;
        volatile bool running;
        public volatile byte[] Page = new byte[0];
        public volatile byte[] Json = Encoding.UTF8.GetBytes("{}");
        public volatile byte[] IconPng;
        public volatile string CoversDir = "";
        public volatile string[] Names = new string[0];   // this PC's own names, allowed as well as addresses and localhost
        public volatile string LastVisit = "";
        public int Port { get; private set; }
        public bool Running { get { return running; } }
        static readonly Regex CoverName = new Regex("^[A-Za-z0-9_-]{1,80}\\.(jpg|png)$");

        public string Start(int port, bool thisPcOnly)
        {
            if (running) return null;
            try
            {
                listener = new TcpListener(thisPcOnly ? IPAddress.Loopback : IPAddress.Any, port);
                listener.Start();
            }
            catch (Exception e) { listener = null; return e.Message; }
            Port = port;
            running = true;
            thread = new Thread(Loop);
            thread.IsBackground = true;
            thread.Name = "Video Games Shelf web page";
            thread.Start();
            return null;
        }

        public void Stop()
        {
            running = false;
            try { if (listener != null) listener.Stop(); } catch { }  // best effort: the listener may already be closed
            listener = null;
        }

        // Empty if nothing else is using the port, else why it can't be used.
        public static string PortProblem(int port)
        {
            try
            {
                foreach (IPAddress a in new IPAddress[] { IPAddress.Any, IPAddress.Loopback })
                {
                    TcpListener l = new TcpListener(a, port);
                    l.ExclusiveAddressUse = true;
                    l.Start(); l.Stop();
                }
                return "";
            }
            catch (Exception e) { return e.Message; }
        }

        void Loop()
        {
            while (running)
            {
                try
                {
                    TcpClient c = listener.AcceptTcpClient();
                    ThreadPool.QueueUserWorkItem(Handle, c);
                }
                catch
                {
                    if (!running) break;
                    Thread.Sleep(50);
                }
            }
        }

        public static bool IsHomeNetwork(IPAddress a)
        {
            if (a.IsIPv4MappedToIPv6) a = a.MapToIPv4();
            if (IPAddress.IsLoopback(a)) return true;
            byte[] b = a.GetAddressBytes();
            if (a.AddressFamily == AddressFamily.InterNetworkV6) return a.IsIPv6LinkLocal || a.IsIPv6SiteLocal || (b[0] & 0xFE) == 0xFC;
            return b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] <= 31) || (b[0] == 192 && b[1] == 168) || (b[0] == 169 && b[1] == 254);
        }

        bool HostLooksRight(string host)
        {
            // An address, localhost or this PC's own name only, so a web site can't reach the page through a made-up name (DNS rebinding).
            if (string.IsNullOrEmpty(host)) return true;
            string h = host.Trim();
            if (h.StartsWith("["))
            {
                int end = h.IndexOf(']');
                if (end < 0) return false;
                h = h.Substring(1, end - 1);
            }
            else
            {
                int colon = h.LastIndexOf(':');
                if (colon > 0 && h.IndexOf(':') == colon) h = h.Substring(0, colon);
            }
            if (h.Equals("localhost", StringComparison.OrdinalIgnoreCase)) return true;
            IPAddress ip;
            if (IPAddress.TryParse(h, out ip)) return true;
            string first = h.Split('.')[0];
            string rest = h.Length > first.Length ? h.Substring(first.Length + 1).ToLowerInvariant() : "";
            bool homeSuffix = rest == "" || rest == "local" || rest == "lan" || rest == "home" || rest == "home.arpa" || rest == "localdomain";
            foreach (string n in Names) if (homeSuffix && string.Equals(n, first, StringComparison.OrdinalIgnoreCase)) return true;
            return false;
        }

        void Handle(object o)
        {
            using (TcpClient c = (TcpClient)o)
            {
                try
                {
                    c.ReceiveTimeout = 10000;
                    c.SendTimeout = 30000;
                    IPEndPoint ep = (IPEndPoint)c.Client.RemoteEndPoint;
                    NetworkStream s = c.GetStream();
                    IPAddress addr = ep.Address.IsIPv4MappedToIPv6 ? ep.Address.MapToIPv4() : ep.Address;
                    if (!IsHomeNetwork(addr)) { SendText(s, 403, "Only devices on the same home network can open this page."); return; }
                    MemoryStream head = new MemoryStream();
                    int state = 0;
                    while (head.Length < 16384)
                    {
                        int b = s.ReadByte();
                        if (b < 0) return;
                        head.WriteByte((byte)b);
                        if ((state % 2 == 0 && b == '\r') || (state % 2 == 1 && b == '\n')) state++; else state = (b == '\r') ? 1 : 0;
                        if (state == 4) break;
                    }
                    if (state != 4) { SendText(s, 400, "Bad request"); return; }
                    string[] lines = Encoding.ASCII.GetString(head.ToArray()).Split(new[] { "\r\n" }, StringSplitOptions.None);
                    string[] first = lines[0].Split(' ');
                    if (first.Length < 2) { SendText(s, 400, "Bad request"); return; }
                    string method = first[0].ToUpperInvariant();
                    string path = first[1];
                    int q = path.IndexOf('?');
                    if (q >= 0) path = path.Substring(0, q);
                    string host = null;
                    for (int i = 1; i < lines.Length; i++)
                    {
                        int colon = lines[i].IndexOf(':');
                        if (colon > 0 && lines[i].Substring(0, colon).Trim().Equals("host", StringComparison.OrdinalIgnoreCase)) host = lines[i].Substring(colon + 1).Trim();
                    }
                    if (!HostLooksRight(host)) { SendText(s, 403, "Open the page by this PC's address."); return; }
                    if (method != "GET" && method != "HEAD") { SendText(s, 405, "This page can only be read."); return; }
                    bool onlyHead = method == "HEAD";
                    if (path == "/" || path == "/index.html")
                    {
                        LastVisit = addr.ToString() + "|" + DateTime.Now.ToString("s");
                        SendRaw(s, 200, "text/html; charset=utf-8", Page, onlyHead, "Cache-Control: no-store\r\n");
                        return;
                    }
                    if (path == "/shelf.json") { SendRaw(s, 200, "application/json; charset=utf-8", Json, onlyHead, "Cache-Control: no-store\r\n"); return; }
                    if (path == "/icon.png" || path == "/favicon.ico")
                    {
                        byte[] ic = IconPng;
                        if (ic == null) SendText(s, 404, "Not found"); else SendRaw(s, 200, "image/png", ic, onlyHead, "Cache-Control: max-age=86400\r\n");
                        return;
                    }
                    if (path.StartsWith("/cover/"))
                    {
                        string name = Uri.UnescapeDataString(path.Substring(7));
                        string dir = CoversDir;
                        if (!CoverName.IsMatch(name) || string.IsNullOrEmpty(dir)) { SendText(s, 404, "Not found"); return; }
                        string full = Path.Combine(dir, name);
                        if (!File.Exists(full)) { SendText(s, 404, "Not found"); return; }
                        byte[] img = File.ReadAllBytes(full);
                        // A cover's file name changes whenever the cover does, so devices may keep it.
                        SendRaw(s, 200, name.EndsWith(".png") ? "image/png" : "image/jpeg", img, onlyHead, "Cache-Control: max-age=604800\r\n");
                        return;
                    }
                    SendText(s, 404, "Not found");
                }
                catch { }  // a device that drops the connection or times out just asks again
            }
        }

        static void SendText(NetworkStream s, int code, string text) { SendRaw(s, code, "text/plain; charset=utf-8", Encoding.UTF8.GetBytes(text ?? ""), false, "Cache-Control: no-store\r\n"); }

        static string Reason(int code)
        {
            switch (code)
            {
                case 200: return "OK";
                case 400: return "Bad Request";
                case 403: return "Forbidden";
                case 404: return "Not Found";
                case 405: return "Method Not Allowed";
                default: return "Error";
            }
        }

        static void SendRaw(NetworkStream s, int code, string type, byte[] body, bool onlyHead, string extra)
        {
            if (body == null) body = new byte[0];
            string h = "HTTP/1.1 " + code + " " + Reason(code) + "\r\nContent-Type: " + type + "\r\nContent-Length: " + body.Length + "\r\n" + (extra ?? "") +
                       "X-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\nX-Frame-Options: DENY\r\nAllow: GET, HEAD\r\nConnection: close\r\n\r\n";
            byte[] hb = Encoding.ASCII.GetBytes(h);
            s.Write(hb, 0, hb.Length);
            if (!onlyHead && body.Length > 0) s.Write(body, 0, body.Length);
            s.Flush();
        }
    }
}
'@
}

# The page. It draws itself from the shelf's JSON: fetched from the app when served (and again every 20
# seconds, so it keeps up), or put inside the file by Save as web page. Plain old JavaScript, so it also
# works in the browsers on smart TVs. PAGE_DATA, PAGE_ICON and the colours are filled in by Get-WebPage.
$script:PageTemplate = @'
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="color-scheme" content="light dark">
<meta name="robots" content="noindex">
<title>Video Games Shelf</title>
<link rel="icon" href="PAGE_ICON">
<style>
:root{--gold:PAGE_GOLD;--on-gold:PAGE_ONGOLD;--page:#F6F4EE;--card:#FFFFFF;--line:#E0DBCC;--ink:#1E1B14;--soft:#5F5A4C;--accent:PAGE_GOLDTEXT;--hover:#FAF3DD}
@media (prefers-color-scheme: dark){:root{--page:#131210;--card:#1C1A16;--line:#36322A;--ink:#EDE9DF;--soft:#A8A190;--accent:#E4C460;--hover:#2A2519}}
*{box-sizing:border-box}
html{-webkit-text-size-adjust:100%}
body{margin:0;font-family:"Segoe UI",system-ui,-apple-system,Roboto,"Helvetica Neue",Arial,sans-serif;background:var(--page);color:var(--ink);font-size:16px;line-height:1.35}
header{background:var(--card);border-bottom:1px solid var(--line);padding:12px 18px;display:flex;align-items:center;gap:12px;position:sticky;top:0;z-index:3}
header img{width:42px;height:42px;border-radius:9px;flex:none}
h1{font-size:21px;margin:0;font-weight:600}
#counts{color:var(--soft);font-size:13.5px;margin-top:1px}
#tabs{display:flex;gap:8px;padding:12px 18px 4px;overflow-x:auto;-webkit-overflow-scrolling:touch}
#tabs button{flex:none;border:1px solid var(--line);background:var(--card);color:var(--ink);border-radius:22px;padding:9px 16px;font:inherit;font-size:15px;cursor:pointer;white-space:nowrap}
#tabs button:hover,#tabs button:focus{border-color:var(--gold);outline:none}
#tabs button[aria-selected=true]{background:var(--gold);border-color:var(--gold);color:var(--on-gold);font-weight:600}
.bar{display:flex;gap:8px;padding:8px 18px 4px;align-items:center;max-width:760px}
.bar input{flex:1;min-width:0;font:inherit;padding:10px 12px;border-radius:8px;border:1px solid var(--line);background:var(--card);color:var(--ink)}
.bar input:focus{outline:2px solid var(--gold);outline-offset:-1px}
.btn{font:inherit;padding:10px 16px;border-radius:8px;border:1px solid var(--line);background:var(--card);color:var(--ink);cursor:pointer}
.btn:hover,.btn:focus{border-color:var(--gold);outline:none}
.btn[disabled]{opacity:.45;cursor:default}
#grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:14px;padding:12px 18px 24px}
.tile{display:block;align-self:start;width:100%;background:none;border:2px solid transparent;border-radius:12px;padding:6px;text-align:left;color:inherit;font:inherit;cursor:pointer}
.tile:hover,.tile:focus{background:var(--hover);border-color:var(--gold);outline:none}
.cover{position:relative;padding-top:125%;border-radius:8px;overflow:hidden;background:var(--gold);color:var(--on-gold)}
.ph{position:absolute;top:0;left:0;right:0;bottom:0;display:flex;align-items:center;justify-content:center;text-align:center;font-weight:600;padding:12px;font-size:15px;word-break:break-word}
.cover img{position:absolute;top:0;left:0;width:100%;height:100%;object-fit:cover}
.badge{position:absolute;left:6px;bottom:6px;right:6px;background:var(--gold);color:var(--on-gold);font-size:12px;font-weight:600;border-radius:10px;padding:2px 8px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;width:auto;max-width:max-content}
.t{font-weight:600;margin-top:8px;overflow:hidden;display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical}
.s{color:var(--soft);font-size:13px;margin-top:2px}
.stars{color:var(--accent);font-size:14px;letter-spacing:1px;margin-top:2px}
.empty{grid-column:1/-1;text-align:center;color:var(--soft);padding:48px 10px;font-size:17px}
#ov{display:none;position:fixed;top:0;left:0;right:0;bottom:0;background:rgba(0,0,0,.55);z-index:9;overflow-y:auto;padding:24px 12px}
#ov.on{display:block}
.sheet{background:var(--card);color:var(--ink);border-radius:14px;max-width:680px;margin:0 auto;box-shadow:0 10px 40px rgba(0,0,0,.35)}
.dl{display:flex;gap:20px;padding:22px;flex-wrap:wrap}
.dl .cover{width:210px;padding-top:0;height:262px;flex:none}
.facts{flex:1;min-width:230px}
.facts h2{margin:0 0 2px;font-size:23px;line-height:1.2}
.facts .sub{color:var(--soft)}
table{border-collapse:collapse;margin-top:12px;width:100%}
th{text-align:left;color:var(--soft);font-weight:normal;padding:5px 14px 5px 0;vertical-align:top;white-space:nowrap;width:1%}
td{padding:5px 0;word-break:break-word}
td.st{color:var(--accent);letter-spacing:1px}
.close{display:flex;justify-content:flex-end;padding:0 22px 20px}
footer{color:var(--soft);font-size:12.5px;text-align:center;padding:6px 18px 26px}
@media (max-width:520px){#grid{grid-template-columns:repeat(auto-fill,minmax(118px,1fr));gap:10px;padding:10px 12px 20px}.ph{font-size:13.5px}header{padding:10px 12px}#tabs,.bar{padding-left:12px;padding-right:12px}.dl .cover{width:150px;height:188px}}
@media (min-width:1700px){body{font-size:19px}#grid{grid-template-columns:repeat(auto-fill,minmax(200px,1fr))}h1{font-size:26px}#tabs button{font-size:18px;padding:11px 20px}.ph{font-size:18px}.s{font-size:15px}}
</style>
</head>
<body>
<header><img src="PAGE_ICON" alt=""><div><h1>Video Games Shelf</h1><div id="counts">Loading&#8230;</div></div></header>
<div id="tabs" role="tablist"></div>
<div class="bar"><input id="q" type="search" placeholder="Find a game" aria-label="Find a game" autocomplete="off"><button id="clear" class="btn" type="button" disabled>Clear</button></div>
<div id="grid"></div>
<footer id="foot"></footer>
<div id="ov" role="dialog" aria-modal="true" aria-label="Game details"><div class="sheet" id="sheet"></div></div>
<script>window.SHELF_DATA = PAGE_DATA;</script>
<script>
(function () {
  var data = window.SHELF_DATA, served = !data, tab = 'all', query = '', opener = null;
  function $(id) { return document.getElementById(id); }
  function make(tag, cls, text) { var e = document.createElement(tag); if (cls) { e.className = cls; } if (text !== undefined && text !== null) { e.textContent = text; } return e; }
  function n(count, one, many) { return count + ' ' + (count === 1 ? one : many); }
  function tabsList() {
    var list = [{ id: 'all', name: 'All', count: data.games.length }];
    for (var i = 0; i < data.consoles.length; i++) { var c = data.consoles[i]; if (c.count) { list.push({ id: c.id, name: c.name, count: c.count }); } }
    if (data.wish.length) { list.push({ id: 'wish', name: '\u2606 Wish list', count: data.wish.length }); }
    return list;
  }
  function drawTabs() {
    var box = $('tabs'), list = tabsList(), found = false, i;
    for (i = 0; i < list.length; i++) { if (list[i].id === tab) { found = true; } }
    if (!found) { tab = 'all'; }
    box.innerHTML = '';
    for (i = 0; i < list.length; i++) {
      (function (t) {
        var b = make('button', null, t.name + ' (' + t.count + ')');
        b.type = 'button'; b.setAttribute('role', 'tab'); b.setAttribute('aria-selected', t.id === tab ? 'true' : 'false');
        b.onclick = function () { tab = t.id; drawTabs(); drawGrid(); };
        box.appendChild(b);
      })(list[i]);
    }
  }
  function fits(g) {
    if (!query) { return true; }
    var text = [g.title, g.edition, g.notes, g.consoleName, g.where, g.lentTo, g.status, g.format].join(' | ').toLowerCase();
    return text.indexOf(query.toLowerCase()) >= 0;
  }
  function drawGrid() {
    var grid = $('grid'), wish = tab === 'wish', items = [], i, src = wish ? data.wish : data.games;
    grid.innerHTML = '';
    for (i = 0; i < src.length; i++) { if ((wish || tab === 'all' || src[i].console === tab) && fits(src[i])) { items.push(src[i]); } }
    if (!items.length) {
      grid.appendChild(make('div', 'empty', query ? 'Nothing matches \u201C' + query + '\u201D.' : (data.games.length || data.wish.length ? 'No games here.' : 'The shelf is empty.')));
      return;
    }
    for (i = 0; i < items.length; i++) {
      (function (g) {
        var b = make('button', 'tile'), c = make('div', 'cover'), sub;
        b.type = 'button';
        c.appendChild(make('div', 'ph', g.title));
        if (g.cover) { var img = make('img'); img.alt = ''; img.src = g.cover; img.setAttribute('loading', 'lazy'); c.appendChild(img); }
        if (g.lentTo) { c.appendChild(make('span', 'badge', 'Lent to ' + g.lentTo)); }
        b.appendChild(c);
        b.appendChild(make('div', 't', g.title));
        if (wish) { sub = g.consoleName + (g.maxPrice ? ' \u00B7 up to ' + g.maxPrice : ''); }
        else { sub = (tab === 'all' ? g.consoleName + ' \u00B7 ' : '') + g.status; }
        b.appendChild(make('div', 's', sub));
        if (g.stars) { b.appendChild(make('div', 'stars', g.stars)); }
        b.onclick = function () { opener = b; show(g, wish); };
        grid.appendChild(b);
      })(items[i]);
    }
  }
  function row(table, label, value, cls) {
    if (!value) { return; }
    var tr = make('tr'); tr.appendChild(make('th', null, label)); tr.appendChild(make('td', cls || null, value)); table.appendChild(tr);
  }
  function show(g, wish) {
    var sheet = $('sheet'), dl = make('div', 'dl'), c = make('div', 'cover'), facts = make('div', 'facts'), t = make('table'), close, bar;
    sheet.innerHTML = '';
    c.appendChild(make('div', 'ph', g.title));
    if (g.cover) { var img = make('img'); img.alt = 'Cover of ' + g.title; img.src = g.cover; c.appendChild(img); }
    dl.appendChild(c);
    facts.appendChild(make('h2', null, g.title));
    facts.appendChild(make('div', 'sub', wish ? 'On the wish list' : g.consoleName + (g.format ? ' \u00B7 ' + g.format : '')));
    if (wish) {
      row(t, 'Console', g.consoleName); row(t, 'Most I\u2019d pay', g.maxPrice); row(t, 'Notes', g.notes); row(t, 'Added', g.added);
    } else {
      row(t, 'Status', g.status); row(t, 'Rating', g.stars, 'st'); row(t, 'Edition', g.edition); row(t, 'Bought', g.bought);
      row(t, 'Price paid', g.price); row(t, 'Where bought', g.where); row(t, 'Condition', g.condition); row(t, 'Hours played', g.hours);
      row(t, 'Lent to', g.lentTo ? g.lentTo + (g.lentOn ? ' (since ' + g.lentOn + ')' : '') : ''); row(t, 'Notes', g.notes);
    }
    facts.appendChild(t);
    dl.appendChild(facts);
    sheet.appendChild(dl);
    bar = make('div', 'close'); close = make('button', 'btn', 'Close'); close.type = 'button'; close.onclick = hide; bar.appendChild(close); sheet.appendChild(bar);
    $('ov').className = 'on';
    close.focus();
  }
  function hide() { $('ov').className = ''; if (opener) { opener.focus(); } }
  function counts() {
    var consoles = 0, i, parts;
    for (i = 0; i < data.consoles.length; i++) { if (data.consoles[i].count) { consoles++; } }
    parts = [n(data.games.length, 'game', 'games') + ' on ' + n(consoles, 'console', 'consoles')];
    if (data.wish.length) { parts.push(data.wish.length + ' on the wish list'); }
    if (data.total) { parts.push(data.total + ' spent'); }
    $('counts').textContent = parts.join(' \u00B7 ');
    $('foot').textContent = data.note || '';
  }
  function draw() { counts(); drawTabs(); drawGrid(); }
  function load() {
    var x = new XMLHttpRequest();
    x.open('GET', 'shelf.json?t=' + new Date().getTime(), true);
    x.onreadystatechange = function () {
      if (x.readyState !== 4) { return; }
      if (x.status === 200) {
        try { var d = JSON.parse(x.responseText); if (!data || d.stamp !== data.stamp) { data = d; draw(); } }
        catch (e) { $('counts').textContent = 'The shelf couldn\u2019t be read.'; }
      } else if (!data) { $('counts').textContent = 'The app isn\u2019t answering. Is Video Games Shelf still open with its web page on?'; }
    };
    x.send();
  }
  $('q').oninput = function () { query = this.value.replace(/^\s+|\s+$/g, ''); $('clear').disabled = !this.value; drawGrid(); };
  $('q').onkeydown = function (e) { if ((e.key === 'Escape' || e.keyCode === 27) && this.value) { this.value = ''; query = ''; $('clear').disabled = true; drawGrid(); } };
  $('clear').onclick = function () { var q = $('q'); q.value = ''; query = ''; this.disabled = true; drawGrid(); q.focus(); };
  $('ov').onclick = function (e) { if (e.target === this) { hide(); } };
  document.onkeydown = function (e) { if ((e.key === 'Escape' || e.keyCode === 27) && $('ov').className === 'on') { hide(); } };
  if (served) {
    load();
    setInterval(function () { if (!document.hidden) { load(); } }, 20000);
    document.addEventListener('visibilitychange', function () { if (!document.hidden) { load(); } });
  } else { draw(); }
})();
</script>
</body>
</html>
'@

function Get-WebData([switch]$Embed) {
    <# The shelf as the page's JSON. -Embed puts the covers and icon inside it (for Save as web page). #>
    $prices = [bool]$script:Settings.WebPrices
    $counts = @{}
    foreach ($g in $script:Games) { $counts[$g.Console] = 1 + [int]$counts[$g.Console] }
    $consoles = foreach ($c in $script:Consoles) { [ordered]@{ id = $c.Id; name = $c.Name; count = [int]$counts[$c.Id] } }
    $coverUrl = {
        param($name)
        if (-not $name) { return '' }
        $p = Join-Path $script:CoversDir $name
        if (-not (Test-Path -LiteralPath $p)) { return '' }
        if ($Embed) { return 'data:image/jpeg;base64,' + [Convert]::ToBase64String([IO.File]::ReadAllBytes($p)) }
        return "cover/$([Uri]::EscapeDataString($name))"
    }
    $total = [decimal]0
    $sorted = @($script:Games.ToArray() | Sort-Object @{ e = { Get-SortTitle $_.Title } })
    $games = foreach ($g in $sorted) {
        $n = [decimal]0
        if ($g.Price -and [decimal]::TryParse($g.Price, [Globalization.NumberStyles]::Number, $script:Inv, [ref]$n)) { $total += $n }
        [ordered]@{
            id = $g.Id; title = $g.Title; console = $g.Console; consoleName = (Get-ConsoleName $g.Console); format = $g.Format; status = $g.Status
            stars = (Get-Stars $g.Rating); edition = $g.Edition; bought = (Format-Date $g.Bought); price = $(if ($prices) { Format-Money $g.Price } else { '' })
            where = $g.Where; condition = $g.Condition; hours = (Format-Hours $g.Hours); lentTo = $g.LentTo; lentOn = (Format-Date $g.LentOn)
            notes = $g.Notes; cover = (& $coverUrl $g.Cover)
        }
    }
    $wish = foreach ($w in @($script:Wish.ToArray() | Sort-Object @{ e = { Get-SortTitle $_.Title } })) {
        [ordered]@{ id = $w.Id; title = $w.Title; console = $w.Console; consoleName = (Get-ConsoleName $w.Console); maxPrice = $(if ($prices) { Format-Money $w.MaxPrice } else { '' })
                    notes = $w.Notes; added = $(if ($w.Added) { Format-Date ($w.Added.Substring(0, [Math]::Min(10, $w.Added.Length))) } else { '' }); cover = '' }
    }
    $note = if ($Embed) { "Saved from $script:AppName on $((Get-Date).ToString('d MMMM yyyy', $script:UK)). A snapshot: save it again from the app after changes." }
            else { "A read-only page from $script:AppName. It keeps itself up to date while the app is open." }
    $o = [ordered]@{
        app = $script:AppName; version = $script:AppVersion; stamp = [string]$script:DataStamp; note = $note; prices = $prices
        total = $(if ($prices -and $total -gt 0) { [char]0x00A3 + $total.ToString('#,0.00', $script:Inv) } else { '' })
        consoles = [object[]]@($consoles | Where-Object { $_ }); games = [object[]]@($games | Where-Object { $_ }); wish = [object[]]@($wish | Where-Object { $_ })
    }
    return (ConvertTo-Json -InputObject $o -Depth 5 -Compress)
}

function Get-WebPage([string]$Data = 'null', [string]$Icon = 'icon.png') {
    $Data = $Data.Replace('</', '<\/')
    return $script:PageTemplate.Replace('PAGE_GOLDTEXT', $script:GoldText).Replace('PAGE_GOLD', $script:AccentColour).Replace('PAGE_ONGOLD', $script:GoldInk).Replace('PAGE_ICON', $Icon).Replace('PAGE_DATA', $Data)
}

$script:Web = New-Object VideoGamesShelf.ShelfServer
$script:Web.CoversDir = $script:CoversDir
$script:Web.Names = [string[]]@($env:COMPUTERNAME)
try { $script:Web.IconPng = [IO.File]::ReadAllBytes((Join-Path $script:AssetsDir 'Video-Games-Shelf.png')) } catch { Write-Verbose 'no icon for the page' }
$script:Web.Page = (New-Object Text.UTF8Encoding($false)).GetBytes((Get-WebPage))
$script:DataStamp = (Get-Date).Ticks

function Update-WebData {
    <# Hands the server a fresh copy of the shelf (the page picks it up within 20 seconds). #>
    $script:DataStamp = (Get-Date).Ticks
    if (-not $script:Web.Running) { return }
    try { $script:Web.Json = (New-Object Text.UTF8Encoding($false)).GetBytes((Get-WebData)) }
    catch { Write-AppLog "Web data: $($_.Exception.Message)" }
}

function Get-LanAddress {
    <# This PC's IPv4 addresses on the home network: the one with a gateway (the router) first. #>
    $list = New-Object System.Collections.ArrayList
    foreach ($nic in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        if ($nic.OperationalStatus -ne 'Up' -or $nic.NetworkInterfaceType -in 'Loopback', 'Tunnel') { continue }
        # Virtual adapters (VirtualBox, VMware, Hyper-V, WSL, Docker and the like) only reach this PC, never a phone or TV.
        if (($nic.Name + ' ' + $nic.Description) -match $script:VirtualNic) { continue }
        $p = $nic.GetIPProperties()
        $gw = @($p.GatewayAddresses | Where-Object { $_.Address.AddressFamily -eq 'InterNetwork' -and $_.Address.ToString() -ne '0.0.0.0' }).Count -gt 0
        foreach ($u in $p.UnicastAddresses) {
            if ($u.Address.AddressFamily -ne 'InterNetwork') { continue }
            if (-not [VideoGamesShelf.ShelfServer]::IsHomeNetwork($u.Address) -or $u.Address.ToString().StartsWith('169.254.')) { continue }
            [void]$list.Add([pscustomobject]@{ Address = $u.Address.ToString(); Name = $nic.Name; Gateway = $gw })
        }
    }
    # When some have a router (gateway), those are the home network: the rest are virtual or direct links.
    if (@($list | Where-Object { $_.Gateway }).Count) { $list = @($list | Where-Object { $_.Gateway }) }
    return @($list | Sort-Object Name)
}
$script:VirtualNic = 'VirtualBox|VMware|Hyper-V|vEthernet|WSL|Docker|Host-Only|Virtual Adapter|Virtual Ethernet|TAP-|Npcap|Loopback|Bluetooth'

function Get-OwnAddress {
    <# Every address this PC has (virtual adapters too), so visits from this PC can be told apart from a phone or TV. #>
    $own = @('127.0.0.1', '::1')
    try {
        foreach ($nic in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
            foreach ($u in $nic.GetIPProperties().UnicastAddresses) { $own += $u.Address.ToString() }
        }
    } catch { Write-AppLog "Couldn't list this PC's addresses: $($_.Exception.Message)" }
    return $own
}

function Test-ThisPcAddress([string]$Ip) {
    if (-not $Ip) { return $false }
    $a = $Ip -replace '^::ffff:', ''
    return ($a -match '^127\.' -or $a -eq '::1' -or (Get-OwnAddress) -contains $a)
}

function Set-ClipboardText([string]$Text) {
    <# The clipboard is sometimes busy (another program has it open for a moment): try a few times before giving up. #>
    for ($i = 0; $i -lt 8; $i++) {
        try { [Windows.Clipboard]::SetDataObject($Text, $true); return $true }
        catch { Start-Sleep -Milliseconds 80 }
    }
    return $false
}

function Get-WebAddress {
    <# The page's addresses: by this PC's network address(es), then by its name. #>
    $port = $script:Web.Port
    if (-not $port) { $port = $script:Settings.WebPort }
    if ($env:VGS_SHOW_ADDRESS) {
        # Only for README screenshots, so they never show a real address: "192.168.1.20|GAMES-PC"
        $parts = $env:VGS_SHOW_ADDRESS -split '\|'
        return @("http://$($parts[0]):$port", "http://$($parts[1]):$port")
    }
    if ($env:VGS_THIS_PC_ONLY) { return @("http://localhost:$port") }
    $list = @(Get-LanAddress | Select-Object -First 2 | ForEach-Object { "http://$($_.Address):$port" })
    $list += "http://$($env:COMPUTERNAME):$port"
    return $list
}

function Get-OtherFirewall {
    <# The firewall programs Windows Security knows about other than Windows' own (such as ESET), or none. Asked once. #>
    if ($null -ne $script:OtherFirewall) { return $script:OtherFirewall }
    $script:OtherFirewall = @()
    try { $script:OtherFirewall = @(Get-CimInstance -Namespace 'root/SecurityCenter2' -ClassName FirewallProduct -ErrorAction Stop | ForEach-Object { [string]$_.displayName } | Where-Object { $_ } | Select-Object -Unique) }
    catch { Write-AppLog "Couldn't ask Windows Security about firewalls: $($_.Exception.Message)" }
    return $script:OtherFirewall
}

function Get-FirewallRuleName([int]$Port) { return "Video Games Shelf web page (port $Port)" }

function Test-FirewallRule([int]$Port) {
    try { return [bool](Get-NetFirewallRule -DisplayName (Get-FirewallRuleName $Port) -ErrorAction Stop | Where-Object { $_.Enabled -eq 'True' }) } catch { return $false }  # no firewall cmdlets or no rule: treated as no rule
}

function Add-FirewallRule([int]$Port) {
    <# One UAC prompt: a Windows Firewall rule that lets devices on private networks reach the page's port. Returns a problem, or ''. #>
    $name = Get-FirewallRuleName $Port
    $cmd = "New-NetFirewallRule -DisplayName '$name' -Description 'Lets phones, tablets, computers and TVs on the home network open the Video Games Shelf page.' -Direction Inbound -Action Allow -Protocol TCP -LocalPort $Port -Profile Private,Domain -RemoteAddress LocalSubnet | Out-Null"
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    try {
        $p = Start-Process -FilePath $ps -ArgumentList @('-NoProfile', '-WindowStyle', 'Hidden', '-Command', $cmd) -Verb RunAs -WindowStyle Hidden -PassThru
        [void]$p.WaitForExit(30000)
    } catch { return "The firewall rule wasn't added: $($_.Exception.Message)" }
    if (Test-FirewallRule $Port) { return '' }
    return "The firewall rule wasn't added."
}

function Start-WebPage {
    <# Turns the web page on. Returns a problem in plain words, or ''. #>
    if ($script:Web.Running) { return '' }
    $port = [int]$script:Settings.WebPort
    $script:Web.Json = (New-Object Text.UTF8Encoding($false)).GetBytes((Get-WebData))
    $err = $script:Web.Start($port, [bool]$env:VGS_THIS_PC_ONLY)
    if ($err) {
        Write-AppLog "Web page couldn't start on port ${port}: $err"
        if ($err -match 'only one usage|in use|normally permitted|access permissions') { return "Something else on this PC is using port $port, so the web page can't use it. Pick another port in Settings (such as $($port + 1)) and try again." }
        return "The web page couldn't start: $err"
    }
    Update-WebData
    Write-AppLog "Web page on, port $port"
    return ''
}

function Stop-WebPage {
    if (-not $script:Web.Running) { return }
    $script:Web.Stop()
    Write-AppLog 'Web page off'
}

function Save-WebPageFile([string]$Path) {
    <# The whole shelf, covers and all, as one .html file that works anywhere without the app. #>
    $iconUri = 'data:,'
    if ($script:Web.IconPng) { $iconUri = 'data:image/png;base64,' + [Convert]::ToBase64String($script:Web.IconPng) }
    $html = Get-WebPage -Data (Get-WebData -Embed) -Icon $iconUri
    [IO.File]::WriteAllText($Path, $html, (New-Object Text.UTF8Encoding($false)))
}
#endregion WEB



#region FORMS
# ---------------------------------------------------------------------------
#  Consoles: the starter pick list, and adding, renaming, moving and removing
# ---------------------------------------------------------------------------
$script:PickXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="760" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,16,22,16">
    <TextBlock Text="Which consoles do you have?" FontSize="19" FontWeight="SemiBold"/>
    <TextBlock Text="Tick the ones you own: each gets its own tab. You can add more, rename them or change their order later with Consoles." Foreground="{Soft}" TextWrapping="Wrap" Margin="0,4,0,12"/>
    <Border BorderBrush="{Line}" BorderThickness="1" CornerRadius="8" Padding="14,10">
      <UniformGrid x:Name="PkGrid" Columns="4"/>
    </Border>
    <TextBlock Text="Not on the list? Type its name:" Style="{StaticResource Section}"/>
    <DockPanel>
      <Button x:Name="PkAdd" DockPanel.Dock="Right" Content="Add" Style="{StaticResource Small}" Margin="6,0,0,0" ToolTip="Add this console to the list above, ticked"/>
      <Button x:Name="PkClear" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0" ToolTip="Empty the box"/>
      <TextBox x:Name="PkName" Height="32" ToolTip="Such as Neo Geo, Atari 2600 or Steam Deck"/>
    </DockPanel>
    <DockPanel Margin="0,20,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="PkOk" Content="Add ticked consoles" Style="{StaticResource Accent}" MinWidth="90" IsDefault="True"/>
        <Button x:Name="PkCancel" Content="Cancel" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="PkMessage" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0" Foreground="{Soft}"/>
    </DockPanel>
  </StackPanel>
</Window>
'@

function Show-ConsolePicker([Windows.Window]$Owner = $script:Window) {
    <# Tick the consoles you own from the starter list (or type your own). Returns how many were added. #>
    $w = New-XamlWindow $script:PickXaml $Owner
    $w.Title = 'Pick your consoles'
    $grid = $w.FindName('PkGrid'); $name = $w.FindName('PkName'); $msg = $w.FindName('PkMessage')
    Connect-ClearButton $w.FindName('PkClear') $name
    $have = @($script:Consoles | ForEach-Object { $_.Name })
    $addBox = {
        param([string]$Text, [bool]$Ticked)
        $cb = New-Object Windows.Controls.CheckBox
        $cb.Content = $Text; $cb.Margin = '0,6,12,6'; $cb.IsChecked = $Ticked
        if ($have | Where-Object { $_ -ieq $Text }) { $cb.IsChecked = $true; $cb.IsEnabled = $false; $cb.ToolTip = 'Already on your list' }
        [void]$grid.Children.Add($cb)
    }
    foreach ($c in $script:StarterConsoles) { & $addBox $c $false }
    foreach ($c in $have) { if (-not ($script:StarterConsoles | Where-Object { $_ -ieq $c })) { & $addBox $c $true } }
    $w.FindName('PkAdd').Add_Click({
            $t = $name.Text.Trim()
            if (-not $t) { $msg.Text = 'Type the console''s name first.'; return }
            foreach ($cb in $grid.Children) { if ([string]$cb.Content -ieq $t) { $cb.IsChecked = $true; $msg.Text = "$($cb.Content) is on the list (ticked)."; $name.Clear(); return } }
            & $addBox $t $true
            $msg.Text = "Added $t to the list, ticked."
            $name.Clear()
        })
    $name.Add_KeyDown({ param($s, $e) if ($e.Key -eq 'Return') { $e.Handled = $true; $w.FindName('PkAdd').RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent))) } })
    $w.FindName('PkCancel').Add_Click({ $w.Close() })
    $script:PickAdded = 0
    $w.FindName('PkOk').Add_Click({
            $n = 0
            foreach ($cb in $grid.Children) {
                if ($cb.IsChecked -and $cb.IsEnabled) { [void](Add-Console ([string]$cb.Content)); $n++ }
            }
            if ($n) { Save-Shelf; Write-AppLog "Added $n console(s)." }
            $script:PickAdded = $n
            $w.Close()
        })
    [void]$w.ShowDialog()
    return $script:PickAdded
}

$script:ConsolesXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="600" Height="620" ResizeMode="CanResize" MinWidth="520" MinHeight="460" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="22,16,22,16">
    <TextBlock DockPanel.Dock="Top" Text="Your consoles" FontSize="19" FontWeight="SemiBold"/>
    <TextBlock DockPanel.Dock="Top" Text="Each console has its own tab, in this order. Changes are saved as you make them." Foreground="{Soft}" TextWrapping="Wrap" Margin="0,4,0,10"/>
    <DockPanel DockPanel.Dock="Bottom" Margin="0,14,0,0">
      <Button x:Name="CnClose" DockPanel.Dock="Right" Content="Close" MinWidth="90" Margin="0" IsCancel="True" IsDefault="True"/>
      <TextBlock x:Name="CnMessage" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0" Foreground="{Soft}"/>
    </DockPanel>
    <StackPanel DockPanel.Dock="Right" Margin="12,0,0,0" Width="150">
      <Button x:Name="CnPick" Content="Add from list..." Margin="0,0,0,8" ToolTip="Tick more consoles from the starter list"/>
      <Button x:Name="CnAdd" Content="Add your own..." Margin="0,0,0,8" ToolTip="Type the name of a console"/>
      <Button x:Name="CnRename" Content="Rename..." Margin="0,0,0,8" IsEnabled="False"/>
      <Button x:Name="CnUp" Content="Move left" Margin="0,0,0,8" IsEnabled="False" ToolTip="Move its tab one place to the left"/>
      <Button x:Name="CnDown" Content="Move right" Margin="0,0,0,8" IsEnabled="False" ToolTip="Move its tab one place to the right"/>
      <Button x:Name="CnRemove" Content="Remove..." Margin="0,0,0,8" IsEnabled="False" ToolTip="Take this console off the list (only when it has no games)"/>
    </StackPanel>
    <Border BorderBrush="{Line}" BorderThickness="1" CornerRadius="6" Padding="3">
      <Grid>
        <ListBox x:Name="CnList" BorderThickness="0" Background="Transparent" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
          <ListBox.ItemTemplate><DataTemplate>
            <DockPanel>
              <TextBlock DockPanel.Dock="Right" Text="{Binding Count}" Foreground="{Soft}" FontSize="12.5" VerticalAlignment="Center" Margin="8,0,0,0"/>
              <TextBlock Text="{Binding Name}" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/>
            </DockPanel>
          </DataTemplate></ListBox.ItemTemplate>
        </ListBox>
        <TextBlock x:Name="CnNone" Text="No consoles yet: click Add from list." Foreground="{Soft}" Margin="10,8" IsHitTestVisible="False"/>
      </Grid>
    </Border>
  </DockPanel>
</Window>
'@

function Show-Consoles {
    <# Add, rename, move and remove consoles. #>
    $w = New-XamlWindow $script:ConsolesXaml $script:Window
    $w.Title = 'Consoles'
    $f = @{}
    foreach ($n in 'CnList', 'CnNone', 'CnPick', 'CnAdd', 'CnRename', 'CnUp', 'CnDown', 'CnRemove', 'CnClose', 'CnMessage') { $f[$n] = $w.FindName($n) }
    $fill = {
        param([string]$SelectId)
        $items = for ($i = 0; $i -lt $script:Consoles.Count; $i++) {
            $c = $script:Consoles[$i]
            $g = Get-GameCount $c.Id
            $wl = @($script:Wish.ToArray() | Where-Object { $_.Console -eq $c.Id }).Count
            $text = if ($g -eq 1) { '1 game' } else { "$g games" }
            if ($wl) { $text += ", $wl wanted" }
            [pscustomobject]@{ Id = $c.Id; Name = $c.Name; Count = $text; Index = $i }
        }
        $f.CnList.ItemsSource = @($items)
        $f.CnNone.Visibility = if ($script:Consoles.Count) { 'Collapsed' } else { 'Visible' }
        if ($SelectId) { foreach ($it in $f.CnList.Items) { if ($it.Id -eq $SelectId) { $f.CnList.SelectedItem = $it } } }
    }
    $changed = { Save-Shelf; Update-Everything }
    & $fill ''
    $f.CnList.Add_SelectionChanged({
            $it = $f.CnList.SelectedItem
            $f.CnRename.IsEnabled = [bool]$it; $f.CnRemove.IsEnabled = [bool]$it
            $f.CnUp.IsEnabled = $it -and $it.Index -gt 0
            $f.CnDown.IsEnabled = $it -and $it.Index -lt $script:Consoles.Count - 1
        })
    $f.CnPick.Add_Click({ Invoke-Safely { $n = Show-ConsolePicker $w; if ($n) { Update-Everything; & $fill ''; $f.CnMessage.Text = "Added $n." } } })
    $f.CnAdd.Add_Click({
            Invoke-Safely {
                $t = Show-AppInput -Text 'The new console''s name:' -Title 'Add a console' -OkText 'Add' -Owner $w -Check { param($v) if (Find-ConsoleByName $v) { "$v is on the list already." } }
                if ($t) { $c = Add-Console $t; & $changed; & $fill $c.Id; $f.CnMessage.Text = "Added $t." }
            }
        })
    $f.CnRename.Add_Click({
            Invoke-Safely {
                $it = $f.CnList.SelectedItem
                if (-not $it) { return }
                $id = $it.Id
                $t = Show-AppInput -Text "A new name for $($it.Name):" -Title 'Rename a console' -Value $it.Name -OkText 'Rename' -Owner $w -Check { param($v) $o = Find-ConsoleByName $v; if ($o -and $o.Id -ne $id -and $o.Name -ieq $v) { "$v is on the list already." } }
                if ($t) { $script:ConsoleById[$id].Name = $t; & $changed; & $fill $id; $f.CnMessage.Text = "Renamed to $t." }
            }
        })
    $move = {
        param([int]$By)
        $it = $f.CnList.SelectedItem
        if (-not $it) { return }
        $i = $it.Index; $j = $i + $By
        if ($j -lt 0 -or $j -ge $script:Consoles.Count) { return }
        $c = $script:Consoles[$i]; $script:Consoles.RemoveAt($i); $script:Consoles.Insert($j, $c)
        Update-ConsoleIndex
        & $changed; & $fill $c.Id
    }
    $f.CnUp.Add_Click({ Invoke-Safely { & $move -1 } })
    $f.CnDown.Add_Click({ Invoke-Safely { & $move 1 } })
    $f.CnRemove.Add_Click({
            Invoke-Safely {
                $it = $f.CnList.SelectedItem
                if (-not $it) { return }
                $g = Get-GameCount $it.Id
                if ($g) {
                    [void](Show-AppMessage "$($it.Name) has $(if ($g -eq 1) { 'a game' } else { "$g games" }) on it, so it can't be removed yet.`n`nMove $(if ($g -eq 1) { 'it' } else { 'them' }) to another console (Edit) or delete $(if ($g -eq 1) { 'it' } else { 'them' }) first. Nothing has been changed." -Title 'Remove a console' -Owner $w)
                    return
                }
                $wl = @($script:Wish.ToArray() | Where-Object { $_.Console -eq $it.Id })
                $extra = if ($wl.Count) { "`n`n$(if ($wl.Count -eq 1) { 'The game' } else { "The $($wl.Count) games" }) on your wish list for it stay on the wish list, with no console." } else { '' }
                if (-not (Show-AppMessage "Remove $($it.Name) from your consoles?$extra" -Title 'Remove a console' -YesText 'Remove' -NoText 'Cancel' -Owner $w)) { return }
                foreach ($x in $wl) { $x.Console = '' }
                $script:Consoles.RemoveAt($it.Index); Update-ConsoleIndex
                & $changed; & $fill ''
                $f.CnMessage.Text = "Removed $($it.Name)."
            }
        })
    $f.CnClose.Add_Click({ $w.Close() })
    [void]$w.ShowDialog()
}

# ---------------------------------------------------------------------------
#  Adding and editing a game
# ---------------------------------------------------------------------------
$script:GameXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1000" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
    <Style x:Key="Lbl" TargetType="TextBlock"><Setter Property="Foreground" Value="{Soft}"/><Setter Property="VerticalAlignment" Value="Center"/><Setter Property="Margin" Value="0,0,12,0"/></Style>
    <Style x:Key="Star" TargetType="Button" BasedOn="{StaticResource Round}">
      <Setter Property="FontFamily" Value="Segoe UI Symbol"/><Setter Property="FontSize" Value="24"/><Setter Property="Width" Value="38"/><Setter Property="Height" Value="38"/><Setter Property="Margin" Value="0"/>
    </Style>
  </Window.Resources>
  <StackPanel Margin="22,16,22,16">
    <TextBlock x:Name="GmHeading" FontSize="19" FontWeight="SemiBold" Margin="0,0,0,12"/>
    <Grid>
      <Grid.ColumnDefinitions><ColumnDefinition Width="236"/><ColumnDefinition Width="22"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <!-- The cover -->
      <StackPanel>
        <Border x:Name="GmCoverBox" Width="236" Height="295" CornerRadius="8" Background="{Shade}" BorderBrush="{Line}" BorderThickness="1" AllowDrop="True" ToolTip="Drag a picture here from File Explorer or a web browser">
          <Grid>
            <StackPanel x:Name="GmCoverHint" VerticalAlignment="Center" Margin="18">
              <TextBlock Text="&#xEB9F;" FontFamily="Segoe MDL2 Assets" FontSize="34" Foreground="{Soft}" HorizontalAlignment="Center"/>
              <TextBlock Text="Drag a picture here, or use Browse or Paste below" Foreground="{Soft}" TextWrapping="Wrap" TextAlignment="Center" Margin="0,10,0,0"/>
            </StackPanel>
            <Border x:Name="GmCover" CornerRadius="7" Visibility="Collapsed"><Border.Background><ImageBrush x:Name="GmCoverBrush" Stretch="UniformToFill"/></Border.Background></Border>
          </Grid>
        </Border>
        <WrapPanel Margin="0,10,0,0" HorizontalAlignment="Center">
          <Button x:Name="GmBrowse" Content="Browse..." Style="{StaticResource Small}" ToolTip="Pick a picture file for the cover"/>
          <Button x:Name="GmPaste" Content="Paste" Style="{StaticResource Small}" ToolTip="Use a picture you've copied (Ctrl+V)"/>
          <Button x:Name="GmRemoveCover" Content="Remove" Style="{StaticResource Small}" Margin="0" ToolTip="No cover (a gold one with the title is shown)"/>
        </WrapPanel>
        <TextBlock x:Name="GmCoverNote" Foreground="{Soft}" FontSize="12" TextWrapping="Wrap" TextAlignment="Center" Margin="0,8,0,0"/>
      </StackPanel>
      <!-- The details -->
      <Grid Grid.Column="2">
        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/><ColumnDefinition Width="18"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
        <Grid.RowDefinitions>
          <RowDefinition Height="44"/><RowDefinition Height="44"/><RowDefinition Height="44"/><RowDefinition Height="44"/><RowDefinition Height="44"/>
          <RowDefinition Height="44"/><RowDefinition Height="48"/><RowDefinition Height="44"/><RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>
        <TextBlock Text="Title" Style="{StaticResource Lbl}"/>
        <DockPanel Grid.Column="1" Grid.ColumnSpan="4" VerticalAlignment="Center">
          <Button x:Name="ClrTitle" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0"/>
          <TextBox x:Name="GmTitle" Height="34" FontSize="15"/>
        </DockPanel>

        <TextBlock Grid.Row="1" Text="Console" Style="{StaticResource Lbl}"/>
        <ComboBox x:Name="GmConsole" Grid.Row="1" Grid.Column="1" ToolTip="Consoles (at the bottom of the main window) adds more"/>
        <TextBlock Grid.Row="1" Grid.Column="3" Text="Format" Style="{StaticResource Lbl}"/>
        <ComboBox x:Name="GmFormat" Grid.Row="1" Grid.Column="4"/>

        <TextBlock Grid.Row="2" Text="Status" Style="{StaticResource Lbl}"/>
        <ComboBox x:Name="GmStatus" Grid.Row="2" Grid.Column="1" ToolTip="How far you've got"/>
        <TextBlock Grid.Row="2" Grid.Column="3" Text="Condition" Style="{StaticResource Lbl}"/>
        <ComboBox x:Name="GmCondition" Grid.Row="2" Grid.Column="4"/>

        <TextBlock Grid.Row="3" Text="Date bought" Style="{StaticResource Lbl}"/>
        <DockPanel Grid.Row="3" Grid.Column="1" VerticalAlignment="Center">
          <Button x:Name="ClrBought" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0"/>
          <Button x:Name="GmToday" DockPanel.Dock="Right" Content="Today" Style="{StaticResource Small}" Margin="6,0,0,0" ToolTip="Today's date"/>
          <TextBox x:Name="GmBought" Height="32" ToolTip="Such as 18/12/2026, 18 Dec 2026 or 2026-12-18"/>
        </DockPanel>
        <TextBlock Grid.Row="3" Grid.Column="3" Text="Price paid (&#163;)" Style="{StaticResource Lbl}"/>
        <DockPanel Grid.Row="3" Grid.Column="4" VerticalAlignment="Center">
          <Button x:Name="ClrPrice" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0"/>
          <TextBox x:Name="GmPrice" Height="32" ToolTip="Such as 29.99"/>
        </DockPanel>

        <TextBlock Grid.Row="4" Text="Where bought" Style="{StaticResource Lbl}"/>
        <DockPanel Grid.Row="4" Grid.Column="1" VerticalAlignment="Center">
          <Button x:Name="ClrWhere" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0"/>
          <TextBox x:Name="GmWhere" Height="32" ToolTip="The shop, web site or person"/>
        </DockPanel>
        <TextBlock Grid.Row="4" Grid.Column="3" Text="Hours played" Style="{StaticResource Lbl}"/>
        <DockPanel Grid.Row="4" Grid.Column="4" VerticalAlignment="Center">
          <Button x:Name="ClrHours" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0"/>
          <TextBox x:Name="GmHours" Height="32" ToolTip="Such as 40 or 12.5"/>
        </DockPanel>

        <TextBlock Grid.Row="5" Text="Edition" Style="{StaticResource Lbl}"/>
        <DockPanel Grid.Row="5" Grid.Column="1" Grid.ColumnSpan="4" VerticalAlignment="Center">
          <Button x:Name="ClrEdition" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0"/>
          <TextBox x:Name="GmEdition" Height="32" ToolTip="Such as Collector's edition, Game of the Year or Platinum"/>
        </DockPanel>

        <TextBlock Grid.Row="6" Text="Rating" Style="{StaticResource Lbl}"/>
        <StackPanel Grid.Row="6" Grid.Column="1" Grid.ColumnSpan="4" Orientation="Horizontal" VerticalAlignment="Center">
          <StackPanel x:Name="GmStars" Orientation="Horizontal"/>
          <Button x:Name="GmNoRating" Content="No rating" Style="{StaticResource Small}" Margin="12,0,0,0"/>
          <TextBlock x:Name="GmRatingText" Foreground="{Soft}" VerticalAlignment="Center" Margin="8,0,0,0"/>
        </StackPanel>

        <TextBlock Grid.Row="7" Text="Lent to" Style="{StaticResource Lbl}"/>
        <DockPanel Grid.Row="7" Grid.Column="1" VerticalAlignment="Center">
          <Button x:Name="ClrLentTo" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0"/>
          <TextBox x:Name="GmLentTo" Height="32" ToolTip="Who has borrowed it (leave empty when it's at home)"/>
        </DockPanel>
        <TextBlock Grid.Row="7" Grid.Column="3" Text="Lent on" Style="{StaticResource Lbl}"/>
        <DockPanel Grid.Row="7" Grid.Column="4" VerticalAlignment="Center">
          <Button x:Name="ClrLentOn" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0"/>
          <TextBox x:Name="GmLentOn" Height="32" ToolTip="When they borrowed it"/>
        </DockPanel>

        <TextBlock Grid.Row="8" Text="Notes" Style="{StaticResource Lbl}" VerticalAlignment="Top" Margin="0,12,12,0"/>
        <DockPanel Grid.Row="8" Grid.Column="1" Grid.ColumnSpan="4" Margin="0,6,0,0">
          <Button x:Name="ClrNotes" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0" VerticalAlignment="Top"/>
          <TextBox x:Name="GmNotes" Height="96" AcceptsReturn="True" TextWrapping="Wrap" VerticalContentAlignment="Top" Padding="8,6" VerticalScrollBarVisibility="Auto"/>
        </DockPanel>
      </Grid>
    </Grid>
    <DockPanel Margin="0,18,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="GmSave" Content="Save" Style="{StaticResource Accent}" MinWidth="96" IsDefault="True"/>
        <Button x:Name="GmSaveNext" Content="Save and add another" Visibility="Collapsed"/>
        <Button x:Name="GmCancel" Content="Cancel" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="GmMessage" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
    </DockPanel>
  </StackPanel>
</Window>
'@

function Show-GameEdit {
    <# Adds a game (no -Game) or edits one. -FromWish fills it in from a wish list item, which leaves the wish list once saved. #>
    param($Game, $FromWish, [string]$ConsoleId)
    if (-not $script:Consoles.Count) {
        if (-not (Show-AppMessage 'First pick the consoles you have, so the game has somewhere to go.' -YesText 'Pick consoles' -NoText 'Cancel')) { return }
        if (-not (Show-ConsolePicker)) { return }
        Update-Everything
    }
    $new = -not $Game
    $w = New-XamlWindow $script:GameXaml $script:Window
    $w.Title = if ($new) { 'Add a game' } else { 'Edit a game' }
    $f = @{}
    foreach ($n in 'GmHeading', 'GmCoverBox', 'GmCoverHint', 'GmCover', 'GmCoverBrush', 'GmBrowse', 'GmPaste', 'GmRemoveCover', 'GmCoverNote', 'GmTitle', 'GmConsole', 'GmFormat', 'GmStatus',
                   'GmCondition', 'GmBought', 'GmToday', 'GmPrice', 'GmWhere', 'GmHours', 'GmEdition', 'GmStars', 'GmNoRating', 'GmRatingText', 'GmLentTo', 'GmLentOn', 'GmNotes',
                   'GmSave', 'GmSaveNext', 'GmCancel', 'GmMessage') { $f[$n] = $w.FindName($n) }
    foreach ($p in @(('ClrTitle', 'GmTitle'), ('ClrBought', 'GmBought'), ('ClrPrice', 'GmPrice'), ('ClrWhere', 'GmWhere'), ('ClrHours', 'GmHours'), ('ClrEdition', 'GmEdition'),
                     ('ClrLentTo', 'GmLentTo'), ('ClrLentOn', 'GmLentOn'), ('ClrNotes', 'GmNotes'))) { Connect-ClearButton $w.FindName($p[0]) $f[$p[1]] }
    $f.GmConsole.ItemsSource = [object[]]@(foreach ($c in $script:Consoles) { New-Object VideoGamesShelf.Choice $c.Id, $c.Name })
    $f.GmFormat.ItemsSource = $script:Formats
    $f.GmStatus.ItemsSource = $script:Statuses
    $f.GmCondition.ItemsSource = @('Not set') + $script:Conditions
    $state = @{ Picture = $null; Removed = $false; Rating = 0; OldCover = '' }

    # The stars: click one to rate; the stars up to it go gold.
    $paintStars = {
        for ($i = 0; $i -lt 5; $i++) {
            $b = $f.GmStars.Children[$i]
            $on = $i -lt $state.Rating
            $b.Content = if ($on) { [string][char]0x2605 } else { [string][char]0x2606 }
            $b.Foreground = if ($on) { Get-Brush 'Fill' } else { Get-Brush 'Soft' }
        }
        $f.GmRatingText.Text = switch ($state.Rating) { 0 { 'Not rated' } 1 { '1 star' } default { "$($state.Rating) stars" } }
    }
    for ($i = 1; $i -le 5; $i++) {
        $b = New-Object Windows.Controls.Button
        $b.Style = $w.FindResource('Star'); $b.Tag = $i; $b.ToolTip = if ($i -eq 1) { '1 star' } else { "$i stars" }
        $b.Add_Click({ $state.Rating = [int]$this.Tag; & $paintStars })
        [void]$f.GmStars.Children.Add($b)
    }
    $f.GmNoRating.Add_Click({ $state.Rating = 0; & $paintStars })

    $showCover = {
        param($Image)
        if ($Image) { $f.GmCoverBrush.ImageSource = $Image; $f.GmCover.Visibility = 'Visible'; $f.GmCoverHint.Visibility = 'Collapsed' }
        else { $f.GmCover.Visibility = 'Collapsed'; $f.GmCoverHint.Visibility = 'Visible' }
        $f.GmRemoveCover.IsEnabled = [bool]$Image
    }
    $usePicture = {
        param($Picture, [string]$From)
        if (-not $Picture) { $f.GmCoverNote.Text = "That isn't a picture the app can read."; $f.GmCoverNote.Foreground = Get-Brush 'Bad'; return }
        $state.Picture = $Picture; $state.Removed = $false
        & $showCover $Picture
        $f.GmCoverNote.Foreground = Get-Brush 'Soft'
        $f.GmCoverNote.Text = "New cover $From ($($Picture.PixelWidth) x $($Picture.PixelHeight)). It's copied in when you save."
    }
    $fillForm = {
        param($G, $Wish)
        $f.GmTitle.Text = ''; $f.GmBought.Text = ''; $f.GmPrice.Text = ''; $f.GmWhere.Text = ''; $f.GmHours.Text = ''; $f.GmEdition.Text = ''
        $f.GmLentTo.Text = ''; $f.GmLentOn.Text = ''; $f.GmNotes.Text = ''; $state.Rating = 0; $f.GmCondition.SelectedIndex = 0
        $state.Picture = $null; $state.Removed = $false; $state.OldCover = ''; $f.GmCoverNote.Text = ''
        if ($G) {
            $f.GmTitle.Text = $G.Title; $f.GmBought.Text = Format-Date $G.Bought; $f.GmPrice.Text = $G.Price; $f.GmWhere.Text = $G.Where
            $f.GmHours.Text = $G.Hours; $f.GmEdition.Text = $G.Edition; $f.GmLentTo.Text = $G.LentTo; $f.GmLentOn.Text = Format-Date $G.LentOn; $f.GmNotes.Text = $G.Notes
            $state.Rating = [int]$G.Rating
            $f.GmFormat.SelectedItem = $(if ($script:Formats -contains $G.Format) { $G.Format } else { 'Disc' })
            $f.GmStatus.SelectedItem = $(if ($script:Statuses -contains $G.Status) { $G.Status } else { 'Not started' })
            if ($G.Condition -and $script:Conditions -contains $G.Condition) { $f.GmCondition.SelectedItem = $G.Condition }
            $state.OldCover = $G.Cover
            & $showCover (Get-CoverImage $G.Cover 472)
        } else {
            & $showCover $null
            if ($Wish) { $f.GmTitle.Text = $Wish.Title; $f.GmNotes.Text = $Wish.Notes; $f.GmBought.Text = (Get-Date).ToString('d MMM yyyy', $script:UK) }
        }
        & $paintStars
    }
    $pickConsole = { param([string]$Id) $f.GmConsole.SelectedIndex = 0; for ($i = 0; $i -lt $script:Consoles.Count; $i++) { if ($script:Consoles[$i].Id -eq $Id) { $f.GmConsole.SelectedIndex = $i } } }

    & $fillForm $Game $FromWish
    if ($new) {
        $f.GmFormat.SelectedItem = 'Disc'; $f.GmStatus.SelectedItem = 'Not started'
        $f.GmSaveNext.Visibility = if ($FromWish) { 'Collapsed' } else { 'Visible' }
        & $pickConsole $(if ($FromWish -and $FromWish.Console) { $FromWish.Console } elseif ($ConsoleId) { $ConsoleId } else { '' })
        $f.GmHeading.Text = if ($FromWish) { "Got it: $($FromWish.Title)" } else { 'Add a game' }
    } else {
        & $pickConsole $Game.Console
        $f.GmHeading.Text = "Edit $($Game.Title)"
    }

    # Cover: browse, paste (also Ctrl+V when not typing), drag and drop, remove.
    $f.GmBrowse.Add_Click({
            $dlg = New-Object Microsoft.Win32.OpenFileDialog
            $dlg.Title = 'Pick a picture for the cover'; $dlg.Filter = $script:PictureFilter
            if ($script:Settings.LastFolder -and (Test-Path -LiteralPath $script:Settings.LastFolder)) { $dlg.InitialDirectory = $script:Settings.LastFolder }
            if ($dlg.ShowDialog($w)) {
                $script:Settings.LastFolder = Split-Path -Parent $dlg.FileName
                $pic = $null; try { $pic = Read-PictureFile $dlg.FileName } catch { Write-AppLog "Couldn't read $($dlg.FileName): $($_.Exception.Message)" }
                & $usePicture $pic 'from the file'
            }
        })
    $paste = {
        $pic = Get-ClipboardPicture
        if ($pic) { & $usePicture $pic 'pasted' }
        else { $f.GmCoverNote.Foreground = Get-Brush 'Warn'; $f.GmCoverNote.Text = 'There''s no picture on the clipboard. Copy one first (right-click a picture, Copy image).' }
    }
    $f.GmPaste.Add_Click({ & $paste })
    $w.Add_PreviewKeyDown({
            param($s, $e)
            if ($e.Key -eq 'V' -and [Windows.Input.Keyboard]::Modifiers -eq [Windows.Input.ModifierKeys]::Control -and -not ([Windows.Input.Keyboard]::FocusedElement -is [Windows.Controls.TextBox])) { $e.Handled = $true; & $paste }
        })
    $f.GmRemoveCover.Add_Click({ $state.Picture = $null; $state.Removed = $true; & $showCover $null; $f.GmCoverNote.Foreground = Get-Brush 'Soft'; $f.GmCoverNote.Text = 'No cover: it gets a gold one with its title.' })
    $f.GmCoverBox.Add_DragOver({ param($s, $e) $e.Effects = 'Copy'; $e.Handled = $true })
    $f.GmCoverBox.Add_Drop({ param($s, $e) & $usePicture (Get-DroppedPicture $e.Data) 'dropped in'; $e.Handled = $true })
    $f.GmToday.Add_Click({ $f.GmBought.Text = (Get-Date).ToString('d MMM yyyy', $script:UK) })

    $say = { param([string]$Text, [string]$Tone = 'Bad') $f.GmMessage.Foreground = Get-Brush $Tone; $f.GmMessage.Text = $Text }
    $save = {
        param([bool]$Next)
        $title = $f.GmTitle.Text.Trim()
        if (-not $title) { & $say 'Type the game''s title.'; [void]$f.GmTitle.Focus(); return }
        $console = $f.GmConsole.SelectedItem
        if (-not $console) { & $say 'Pick a console.'; return }
        $bought = ConvertTo-IsoDate $f.GmBought.Text
        if ($null -eq $bought) { & $say 'The date bought isn''t a date the app understands: try 18/12/2026.'; [void]$f.GmBought.Focus(); return }
        $lentOn = ConvertTo-IsoDate $f.GmLentOn.Text
        if ($null -eq $lentOn) { & $say 'The lent on date isn''t a date the app understands: try 18/12/2026.'; [void]$f.GmLentOn.Focus(); return }
        $price = ConvertTo-Money $f.GmPrice.Text
        if ($null -eq $price) { & $say 'The price isn''t a price: type it like 29.99.'; [void]$f.GmPrice.Focus(); return }
        $hours = ConvertTo-Hours $f.GmHours.Text
        if ($null -eq $hours) { & $say 'Hours played must be a number, like 40 or 12.5.'; [void]$f.GmHours.Focus(); return }
        $lentTo = $f.GmLentTo.Text.Trim()
        if ($lentTo -and -not $lentOn) { $lentOn = (Get-Date).ToString('yyyy-MM-dd') }
        if (-not $lentTo) { $lentOn = '' }
        $g = if ($new) { ConvertTo-Record ([pscustomobject]@{ Added = (Get-Date).ToString('s') }) $script:GameFields } else { $Game }
        $g.Title = $title; $g.Console = $console.Id; $g.Format = [string]$f.GmFormat.SelectedItem; $g.Status = [string]$f.GmStatus.SelectedItem
        $g.Bought = $bought; $g.Price = $price; $g.Where = $f.GmWhere.Text.Trim(); $g.Hours = $hours; $g.Edition = $f.GmEdition.Text.Trim()
        $g.Condition = if ($f.GmCondition.SelectedIndex -gt 0) { [string]$f.GmCondition.SelectedItem } else { '' }
        $g.Rating = $state.Rating; $g.LentTo = $lentTo; $g.LentOn = $lentOn; $g.Notes = $f.GmNotes.Text.Trim()
        if ($state.Picture) {
            $g.Cover = Save-CoverPicture $state.Picture $g.Id   # the old picture stays until no backup uses it (Clear-UnusedCovers)
        } elseif ($state.Removed) { $g.Cover = '' }
        if ($new) { $script:Games.Add($g) }
        if ($FromWish) { [void]$script:Wish.Remove($FromWish) }
        Save-Shelf
        $script:SelectedId = $g.Id
        Update-Everything
        $verb = if ($new) { 'Added' } else { 'Saved' }
        Set-Status "$verb $title ($($console.Name))." 'Good'
        Write-AppLog "$verb game: $title"
        if ($Next) {
            $keepConsole = $console.Id; $keepFormat = $f.GmFormat.SelectedItem
            & $fillForm $null $null
            & $pickConsole $keepConsole; $f.GmFormat.SelectedItem = $keepFormat; $f.GmStatus.SelectedItem = 'Not started'
            & $say "Added $title. Now the next one." 'Good'
            [void]$f.GmTitle.Focus()
        } else { $w.Close() }
    }
    $f.GmSave.Add_Click({ Invoke-Safely { & $save $false } })
    $f.GmSaveNext.Add_Click({ Invoke-Safely { & $save $true } })
    $f.GmCancel.Add_Click({ $w.Close() })
    foreach ($tb in $f.GmTitle, $f.GmBought, $f.GmPrice, $f.GmHours, $f.GmLentOn) { $tb.Add_TextChanged({ $f.GmMessage.Text = '' }) }
    $w.Add_ContentRendered({ [void]$f.GmTitle.Focus(); $f.GmTitle.SelectAll() })
    [void]$w.ShowDialog()
}

# ---------------------------------------------------------------------------
#  Lending, the wish list
# ---------------------------------------------------------------------------
$script:LendXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="520" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,16,22,16">
    <TextBlock x:Name="LnHeading" FontSize="18" FontWeight="SemiBold" TextWrapping="Wrap"/>
    <TextBlock Text="Who has borrowed it?" Style="{StaticResource Section}"/>
    <DockPanel>
      <Button x:Name="LnClearName" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0"/>
      <TextBox x:Name="LnName" Height="32"/>
    </DockPanel>
    <TextBlock Text="When?" Style="{StaticResource Section}"/>
    <DockPanel>
      <Button x:Name="LnClearDate" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0"/>
      <Button x:Name="LnToday" DockPanel.Dock="Right" Content="Today" Style="{StaticResource Small}" Margin="6,0,0,0"/>
      <TextBox x:Name="LnDate" Height="32" ToolTip="Such as 18/12/2026"/>
    </DockPanel>
    <DockPanel Margin="0,20,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="LnOk" Content="Lend it" Style="{StaticResource Accent}" MinWidth="90" IsDefault="True"/>
        <Button x:Name="LnCancel" Content="Cancel" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="LnMessage" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0" Foreground="{Bad}"/>
    </DockPanel>
  </StackPanel>
</Window>
'@

function Show-Lend($Game) {
    <# Notes who has borrowed a game, and since when. #>
    if (-not $Game) { return }
    $w = New-XamlWindow $script:LendXaml $script:Window
    $w.Title = 'Lend a game'
    $name = $w.FindName('LnName'); $date = $w.FindName('LnDate'); $msg = $w.FindName('LnMessage')
    $w.FindName('LnHeading').Text = "Lend $($Game.Title)"
    Connect-ClearButton $w.FindName('LnClearName') $name
    Connect-ClearButton $w.FindName('LnClearDate') $date
    $name.Text = $Game.LentTo
    $date.Text = if ($Game.LentOn) { Format-Date $Game.LentOn } else { (Get-Date).ToString('d MMM yyyy', $script:UK) }
    $w.FindName('LnToday').Add_Click({ $date.Text = (Get-Date).ToString('d MMM yyyy', $script:UK) })
    $w.FindName('LnCancel').Add_Click({ $w.Close() })
    $w.FindName('LnOk').Add_Click({
            Invoke-Safely {
                $who = $name.Text.Trim()
                if (-not $who) { $msg.Text = 'Type who has it.'; [void]$name.Focus(); return }
                $on = ConvertTo-IsoDate $date.Text
                if ($null -eq $on) { $msg.Text = 'That isn''t a date: try 18/12/2026.'; return }
                if (-not $on) { $on = (Get-Date).ToString('yyyy-MM-dd') }
                $Game.LentTo = $who; $Game.LentOn = $on
                Save-Shelf; Update-Everything
                Set-Status "$($Game.Title) is lent to $who." 'Good'
                $w.Close()
            }
        })
    $w.Add_ContentRendered({ [void]$name.Focus() })
    [void]$w.ShowDialog()
}

$script:WishXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="600" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,16,22,16">
    <TextBlock x:Name="WsHeading" FontSize="19" FontWeight="SemiBold"/>
    <TextBlock Text="Title" Style="{StaticResource Section}"/>
    <DockPanel>
      <Button x:Name="WsClearTitle" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0"/>
      <TextBox x:Name="WsTitle" Height="34" FontSize="15"/>
    </DockPanel>
    <Grid Margin="0,4,0,0">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="18"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
      <StackPanel>
        <TextBlock Text="Console" Style="{StaticResource Section}"/>
        <ComboBox x:Name="WsConsole"/>
      </StackPanel>
      <StackPanel Grid.Column="2">
        <TextBlock Text="The most you'd pay (&#163;)" Style="{StaticResource Section}"/>
        <DockPanel>
          <Button x:Name="WsClearPrice" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0"/>
          <TextBox x:Name="WsPrice" Height="32" ToolTip="Such as 25"/>
        </DockPanel>
      </StackPanel>
    </Grid>
    <TextBlock Text="Notes" Style="{StaticResource Section}"/>
    <DockPanel>
      <Button x:Name="WsClearNotes" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0" VerticalAlignment="Top"/>
      <TextBox x:Name="WsNotes" Height="90" AcceptsReturn="True" TextWrapping="Wrap" VerticalContentAlignment="Top" Padding="8,6" VerticalScrollBarVisibility="Auto"/>
    </DockPanel>
    <DockPanel Margin="0,20,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="WsSave" Content="Save" Style="{StaticResource Accent}" MinWidth="90" IsDefault="True"/>
        <Button x:Name="WsCancel" Content="Cancel" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="WsMessage" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0" Foreground="{Bad}"/>
    </DockPanel>
  </StackPanel>
</Window>
'@

function Show-WishEdit($Item, [string]$ConsoleId) {
    <# Adds a game to the wish list (no -Item) or edits one. #>
    $new = -not $Item
    $w = New-XamlWindow $script:WishXaml $script:Window
    $w.Title = if ($new) { 'Add to the wish list' } else { 'Edit a wish' }
    $f = @{}
    foreach ($n in 'WsHeading', 'WsTitle', 'WsConsole', 'WsPrice', 'WsNotes', 'WsSave', 'WsCancel', 'WsMessage') { $f[$n] = $w.FindName($n) }
    Connect-ClearButton $w.FindName('WsClearTitle') $f.WsTitle
    Connect-ClearButton $w.FindName('WsClearPrice') $f.WsPrice
    Connect-ClearButton $w.FindName('WsClearNotes') $f.WsNotes
    $f.WsHeading.Text = if ($new) { 'Add a game you want' } else { "Edit $($Item.Title)" }
    $choices = [object[]]@((New-Object VideoGamesShelf.Choice '', 'Any console'); foreach ($c in $script:Consoles) { New-Object VideoGamesShelf.Choice $c.Id, $c.Name })
    $f.WsConsole.ItemsSource = $choices
    $want = if ($Item) { $Item.Console } else { $ConsoleId }
    $f.WsConsole.SelectedIndex = 0
    for ($i = 0; $i -lt $choices.Count; $i++) { if ($want -and $choices[$i].Id -eq $want) { $f.WsConsole.SelectedIndex = $i } }
    if ($Item) { $f.WsTitle.Text = $Item.Title; $f.WsPrice.Text = $Item.MaxPrice; $f.WsNotes.Text = $Item.Notes }
    $f.WsCancel.Add_Click({ $w.Close() })
    $f.WsSave.Add_Click({
            Invoke-Safely {
                $t = $f.WsTitle.Text.Trim()
                if (-not $t) { $f.WsMessage.Text = 'Type the game''s title.'; [void]$f.WsTitle.Focus(); return }
                $mp = ConvertTo-Money $f.WsPrice.Text
                if ($null -eq $mp) { $f.WsMessage.Text = 'The price isn''t a price: type it like 25 or 24.99.'; return }
                $it = if ($new) { ConvertTo-Record ([pscustomobject]@{ Added = (Get-Date).ToString('s') }) $script:WishFields } else { $Item }
                $it.Title = $t; $it.Console = [string]$f.WsConsole.SelectedItem.Id; $it.MaxPrice = $mp; $it.Notes = $f.WsNotes.Text.Trim()
                if ($new) { $script:Wish.Add($it) }
                Save-Shelf
                $script:SelectedId = $it.Id
                Update-Everything
                Set-Status "$(if ($new) { 'Added' } else { 'Saved' }) $t $(if ($new) { 'to' } else { 'on' }) the wish list." 'Good'
                $w.Close()
            }
        })
    $w.Add_ContentRendered({ [void]$f.WsTitle.Focus() })
    [void]$w.ShowDialog()
}

# ---------------------------------------------------------------------------
#  Settings
# ---------------------------------------------------------------------------
$script:SettingsXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="640" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,8,22,16">
    <TextBlock Text="Look" Style="{StaticResource Section}"/>
    <StackPanel Orientation="Horizontal">
      <RadioButton x:Name="StLight" Content="Light" GroupName="Look" Margin="0,4,22,0"/>
      <RadioButton x:Name="StDark" Content="Dark" GroupName="Look" Margin="0,4,22,0"/>
      <RadioButton x:Name="StSystem" Content="The same as Windows" GroupName="Look" Margin="0,4,0,0"/>
    </StackPanel>
    <TextBlock Text="The look is used the next time the app starts." Foreground="{Soft}" FontSize="12.5" Margin="0,8,0,0"/>

    <TextBlock Text="Web page" Style="{StaticResource Section}"/>
    <StackPanel Orientation="Horizontal">
      <TextBlock Text="Port" VerticalAlignment="Center" Margin="0,0,10,0"/>
      <TextBox x:Name="StPort" Width="110" Height="32" ToolTip="A number from 1024 to 65535 that nothing else on this PC uses (8190 to start with)"/>
      <Button x:Name="StClearPort" Content="Clear" Style="{StaticResource Small}" Margin="6,0,0,0"/>
      <TextBlock x:Name="StPortInfo" VerticalAlignment="Center" Foreground="{Soft}" FontSize="12.5" Margin="6,0,0,0" TextWrapping="Wrap" MaxWidth="330"/>
    </StackPanel>
    <CheckBox x:Name="StWebAtStart" Content="Turn the web page on when the app starts" Margin="0,12,0,0"/>
    <CheckBox x:Name="StWebPrices" Content="Show prices on the web page (and the total spent)" Margin="0,10,0,0"/>

    <TextBlock Text="Your data" Style="{StaticResource Section}"/>
    <TextBlock x:Name="StDataPath" Foreground="{Soft}" FontSize="12.5" TextWrapping="Wrap"/>
    <WrapPanel Margin="0,8,0,0">
      <Button x:Name="StOpenData" Content="Open the folder" Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Open the folder with your shelf, covers and backups"/>
      <Button x:Name="StCopyOut" Content="Copy my shelf to a folder..." Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="A copy of your shelf and covers, on a USB stick or network drive for example"/>
      <Button x:Name="StCopyIn" Content="Bring in a copy..." Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Replace this shelf with a copy you made with Copy my shelf to a folder"/>
    </WrapPanel>

    <DockPanel Margin="0,20,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="StSave" Content="Save" Style="{StaticResource Accent}" MinWidth="90" IsDefault="True"/>
        <Button x:Name="StClose" Content="Close" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
      <TextBlock x:Name="StMessage" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
    </DockPanel>
  </StackPanel>
</Window>
'@

function Show-Settings {
    <# Settings: stays open after Save (house rule); Close shuts it. #>
    $w = New-XamlWindow $script:SettingsXaml $script:Window
    $w.Title = 'Settings'
    $f = @{}
    foreach ($n in 'StLight', 'StDark', 'StSystem', 'StPort', 'StClearPort', 'StPortInfo', 'StWebAtStart', 'StWebPrices', 'StDataPath', 'StOpenData', 'StCopyOut', 'StCopyIn', 'StSave', 'StClose', 'StMessage') { $f[$n] = $w.FindName($n) }
    switch ($script:Settings.Look) { 'Dark' { $f.StDark.IsChecked = $true } 'Light' { $f.StLight.IsChecked = $true } default { $f.StSystem.IsChecked = $true } }
    $f.StPort.Text = [string]$script:Settings.WebPort
    Connect-ClearButton $f.StClearPort $f.StPort
    $f.StWebAtStart.IsChecked = [bool]$script:Settings.WebAtStart
    $f.StWebPrices.IsChecked = [bool]$script:Settings.WebPrices
    $f.StDataPath.Text = "Your shelf, covers and the five newest backups are kept in $script:DataDir"
    $say = { param([string]$Text, [string]$Tone = 'Good') $f.StMessage.Foreground = Get-Brush $Tone; $f.StMessage.Text = $Text }
    $checkPort = {
        $p = 0
        $t = $f.StPort.Text.Trim()
        if (-not [int]::TryParse($t, [ref]$p) -or $p -lt 1024 -or $p -gt 65535) { $f.StPortInfo.Foreground = Get-Brush 'Bad'; $f.StPortInfo.Text = 'A number from 1024 to 65535.'; return 0 }
        if ($script:Web.Running -and $script:Web.Port -eq $p) { $f.StPortInfo.Foreground = Get-Brush 'Good'; $f.StPortInfo.Text = 'In use by the web page now.'; return $p }
        $why = [VideoGamesShelf.ShelfServer]::PortProblem($p)
        if ($why) { $f.StPortInfo.Foreground = Get-Brush 'Bad'; $f.StPortInfo.Text = 'Something else on this PC uses it: pick another.'; return -1 }
        $f.StPortInfo.Foreground = Get-Brush 'Good'; $f.StPortInfo.Text = 'Free to use.'
        return $p
    }
    [void](& $checkPort)
    $f.StPort.Add_TextChanged({ $f.StMessage.Text = ''; [void](& $checkPort) })
    foreach ($c in $f.StLight, $f.StDark, $f.StSystem, $f.StWebAtStart, $f.StWebPrices) { $c.Add_Click({ $f.StMessage.Text = '' }) }
    $f.StOpenData.Add_Click({ Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$script:DataDir`"" })
    $f.StCopyOut.Add_Click({ Invoke-Safely { Copy-ShelfOut $w } })
    $f.StCopyIn.Add_Click({ Invoke-Safely { if (Copy-ShelfIn $w) { & $say 'Brought in the copy.' } } })
    $f.StClose.Add_Click({ $w.Close() })
    $f.StSave.Add_Click({
            Invoke-Safely {
                $port = & $checkPort
                if ($port -eq 0) { & $say 'The port must be a number from 1024 to 65535.' 'Bad'; return }
                if ($port -lt 0) { & $say 'Another program uses that port: pick another (or leave it as it was).' 'Bad'; return }
                $oldPort = [int]$script:Settings.WebPort; $oldPrices = [bool]$script:Settings.WebPrices
                $script:Settings.Look = if ($f.StDark.IsChecked) { 'Dark' } elseif ($f.StLight.IsChecked) { 'Light' } else { 'System' }
                $script:Settings.WebPort = $port
                $script:Settings.WebAtStart = [bool]$f.StWebAtStart.IsChecked
                $script:Settings.WebPrices = [bool]$f.StWebPrices.IsChecked
                Save-AppSetting
                $msg = 'Saved.'
                if ($script:Settings.Look -ne $script:StartLook) { $msg += ' The new look is used the next time the app starts.' }
                if ($oldPrices -ne $script:Settings.WebPrices) { Update-WebData }
                if ($port -ne $oldPort -and $script:Web.Running) {
                    Stop-WebPage
                    $err = Start-WebPage
                    if ($err) { & $say $err 'Bad'; Update-WebButton; return }
                    $msg += " The web page now uses port $port."
                    if (-not (Get-OtherFirewall).Count -and -not (Test-FirewallRule $port)) { $msg += ' The firewall may need to let devices in on the new port: see Web page.' }
                }
                Update-WebButton
                & $say $msg
            }
        })
    [void]$w.ShowDialog()
}

function Copy-ShelfOut([Windows.Window]$Owner) {
    <# Copies shelf.json and the covers into a new folder in a folder the user picks. #>
    $dlg = New-Object HomeTools.FolderDialog
    $dlg.Description = 'Where should the copy of your shelf go?'
    if (-not ($dlg.ShowDialog($Owner) -eq 'OK' -and $dlg.SelectedPath)) { return }
    $dest = Join-Path $dlg.SelectedPath ('Video Games Shelf copy {0}' -f (Get-Date).ToString('yyyy-MM-dd HHmm'))
    New-Item -ItemType Directory -Path $dest -Force | Out-Null
    Save-Shelf
    Copy-Item -LiteralPath $script:ShelfPath -Destination (Join-Path $dest 'shelf.json')
    $covers = Join-Path $dest 'Covers'
    New-Item -ItemType Directory -Path $covers -Force | Out-Null
    Get-ChildItem -LiteralPath $script:CoversDir -File | Copy-Item -Destination $covers
    Write-AppLog "Copied the shelf to $dest"
    [void](Show-AppMessage "Your shelf and its covers are copied to:`n`n$dest`n`nBring in a copy (in Settings) puts it back, on this PC or another one." -Owner $Owner)
}

function Copy-ShelfIn([Windows.Window]$Owner) {
    <# Replaces the shelf with a copy made by Copy-ShelfOut (the current one is backed up first). Returns $true if it did. #>
    $dlg = New-Object HomeTools.FolderDialog
    $dlg.Description = 'Pick the "Video Games Shelf copy" folder to bring in'
    if (-not ($dlg.ShowDialog($Owner) -eq 'OK' -and $dlg.SelectedPath)) { return $false }
    $src = Join-Path $dlg.SelectedPath 'shelf.json'
    if (-not (Test-Path -LiteralPath $src)) { [void](Show-AppMessage "There's no shelf.json in that folder. Pick the folder that Copy my shelf to a folder made (its name starts with Video Games Shelf copy)." -Owner $Owner); return $false }
    try { $j = Get-Content -LiteralPath $src -Raw -Encoding UTF8 | ConvertFrom-Json } catch { [void](Show-AppMessage "That shelf.json couldn't be read: $($_.Exception.Message)" -Owner $Owner); return $false }
    $n = @($j.Games).Count; $m = @($j.Consoles).Count
    if (-not (Show-AppMessage "Replace your shelf ($($script:Games.Count) games) with the copy ($n games on $m consoles)?`n`nYour shelf as it is now is kept in the Backups folder first." -YesText 'Replace' -NoText 'Cancel' -Owner $Owner)) { return $false }
    Copy-Item -LiteralPath $script:ShelfPath -Destination (Join-Path $script:BackupsDir ('shelf-{0}.json' -f (Get-Date).ToString('yyyyMMdd-HHmmss'))) -ErrorAction SilentlyContinue
    Copy-Item -LiteralPath $src -Destination $script:ShelfPath -Force
    $covers = Join-Path $dlg.SelectedPath 'Covers'
    if (Test-Path -LiteralPath $covers) { Get-ChildItem -LiteralPath $covers -File | Where-Object { $_.Name -match '^[A-Za-z0-9_-]{1,80}\.(jpg|png)$' } | Copy-Item -Destination $script:CoversDir -Force }
    Import-Shelf
    Update-WebData
    Update-Everything
    Write-AppLog "Brought in a copy from $($dlg.SelectedPath)"
    Set-Status "Brought in the copy: $n games." 'Good'
    return $true
}

# ---------------------------------------------------------------------------
#  The web page window
# ---------------------------------------------------------------------------
$script:WebXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="660" SizeToContent="Height" ResizeMode="NoResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <StackPanel Margin="22,16,22,16">
    <DockPanel>
      <Button x:Name="WbToggle" DockPanel.Dock="Right" Style="{StaticResource Accent}" MinWidth="120" Margin="0" VerticalAlignment="Center"/>
      <StackPanel Orientation="Horizontal">
        <Ellipse x:Name="WbDot" Width="12" Height="12" VerticalAlignment="Center" Margin="0,0,10,0"/>
        <TextBlock x:Name="WbState" FontSize="19" FontWeight="SemiBold" VerticalAlignment="Center"/>
      </StackPanel>
    </DockPanel>
    <TextBlock Text="A read-only page of your shelf for phones, tablets, computers and smart TVs at home: they open it in their web browser. Nothing can be changed from it, and it only answers devices on your home network." Foreground="{Soft}" TextWrapping="Wrap" Margin="0,8,0,0"/>
    <TextBlock x:Name="WbAddrHead" Text="Type this address on the other device" Style="{StaticResource Section}"/>
    <StackPanel x:Name="WbAddresses"/>
    <TextBlock x:Name="WbVisit" Foreground="{Soft}" FontSize="12.5" TextWrapping="Wrap" Margin="0,6,0,0"/>
    <CheckBox x:Name="WbAtStart" Content="Turn the web page on when the app starts" Margin="0,14,0,0"/>
    <CheckBox x:Name="WbPrices" Content="Show prices on the web page (and the total spent)" Margin="0,10,0,0"/>
    <TextBlock Text="If other devices can't open it" Style="{StaticResource Section}"/>
    <TextBlock x:Name="WbNetwork" TextWrapping="Wrap" FontSize="13"/>
    <TextBlock x:Name="WbFirewall" TextWrapping="Wrap" FontSize="13" Margin="0,6,0,0"/>
    <Button x:Name="WbAddRule" Content="Let devices through the Windows firewall" Style="{StaticResource Small}" HorizontalAlignment="Left" Margin="0,8,0,0" Visibility="Collapsed"/>
    <DockPanel Margin="0,20,0,0">
      <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
        <Button x:Name="WbHelp" Content="Help" MinWidth="80"/>
        <Button x:Name="WbClose" Content="Close" MinWidth="90" Margin="0" IsCancel="True" IsDefault="True"/>
      </StackPanel>
      <TextBlock x:Name="WbMessage" VerticalAlignment="Center" TextWrapping="Wrap" Margin="0,0,12,0"/>
    </DockPanel>
  </StackPanel>
</Window>
'@

function Show-WebWindow {
    <# Turn the web page on or off, see its address (Copy, Open) and what to do about the firewall. #>
    $w = New-XamlWindow $script:WebXaml $script:Window
    $w.Title = 'Web page'
    $f = @{}
    foreach ($n in 'WbToggle', 'WbDot', 'WbState', 'WbAddrHead', 'WbAddresses', 'WbVisit', 'WbAtStart', 'WbPrices', 'WbNetwork', 'WbFirewall', 'WbAddRule', 'WbHelp', 'WbClose', 'WbMessage') { $f[$n] = $w.FindName($n) }
    $say = { param([string]$Text, [string]$Tone = 'Good') $f.WbMessage.Foreground = Get-Brush $Tone; $f.WbMessage.Text = $Text }
    $paint = {
        $on = $script:Web.Running
        $f.WbState.Text = if ($on) { 'The web page is on' } else { 'The web page is off' }
        $f.WbDot.Fill = if ($on) { Get-Brush 'Good' } else { Get-Brush 'Soft' }
        $f.WbToggle.Content = if ($on) { 'Turn off' } else { 'Turn on' }
        $f.WbAddrHead.Text = if ($on) { 'Type this address on the other device' } else { 'When it''s on, its address will be' }
        $f.WbAddresses.Children.Clear()
        $first = $true
        foreach ($a in (Get-WebAddress)) {
            $row = New-Object Windows.Controls.DockPanel
            $row.Margin = '0,0,0,6'
            $open = New-Object Windows.Controls.Button; $open.Content = 'Open'; $open.Style = $w.FindResource('Small'); $open.Margin = '6,0,0,0'; $open.Tag = $a
            $open.ToolTip = 'Open the page in this PC''s web browser'; $open.IsEnabled = $on
            $copy = New-Object Windows.Controls.Button; $copy.Content = 'Copy'; $copy.Style = $w.FindResource('Small'); $copy.Margin = '6,0,0,0'; $copy.Tag = $a
            $copy.ToolTip = 'Copy the address'
            [Windows.Controls.DockPanel]::SetDock($open, 'Right'); [Windows.Controls.DockPanel]::SetDock($copy, 'Right')
            $open.Add_Click({ Start-Process $this.Tag })
            $copy.Add_Click({ if (Set-ClipboardText $this.Tag) { & $say "Copied $($this.Tag)." } else { & $say 'The address couldn''t be copied (another program is holding the clipboard): try again.' 'Bad' } })
            $tb = New-Object Windows.Controls.TextBlock
            $tb.Text = $a; $tb.VerticalAlignment = 'Center'; $tb.FontSize = if ($first) { 17 } else { 14 }
            if ($first) { $tb.FontWeight = 'SemiBold'; $tb.Foreground = Get-Brush 'Accent' } else { $tb.Foreground = Get-Brush 'Ink'; $tb.ToolTip = 'By this PC''s name: works on most computers, but not on every phone or TV' }
            [void]$row.Children.Add($open); [void]$row.Children.Add($copy); [void]$row.Children.Add($tb)
            [void]$f.WbAddresses.Children.Add($row)
            $first = $false
        }
        $v = [string]$script:Web.LastVisit
        $f.WbVisit.Text = if ($on -and $v) {
            $p = $v -split '\|'; $when = [datetime]::Parse($p[1], $script:Inv)
            "Last opened by $(if (Test-ThisPcAddress $p[0]) { 'this PC' } else { 'another device (' + $p[0] + ')' }) at $($when.ToString('HH:mm'))$(if ($when.Date -ne (Get-Date).Date) { ' on ' + $when.ToString('d MMM') })."
        } elseif ($on) { 'Nobody has opened it yet.' } else { '' }
        # The network and the firewall, in plain words. Never a warning: whether a phone or TV gets in depends on firewalls
        # the app can't see into (a Public network often works anyway), so it gives hints and says so once a device has opened it.
        $port = [int]$script:Settings.WebPort
        $f.WbAddRule.Visibility = 'Collapsed'
        $f.WbFirewall.Text = ''
        $seen = ''
        if ($v) { $ip = ($v -split '\|')[0]; if (-not (Test-ThisPcAddress $ip)) { $seen = $ip } }
        $other = @(Get-OtherFirewall)
        $neutral = "Type the address on your phone, tablet or TV (on the same Wi-Fi or network as this PC), with the :$port at the end. If it doesn't load, your firewall may be blocking port ${port}: Help says what to do."
        if ($on -and $seen) {
            $f.WbNetwork.Foreground = Get-Brush 'Good'
            $f.WbNetwork.Text = "Another device ($seen) has opened the page, so devices on your network can reach it."
        } elseif ($other.Count) {
            $names = $other -join ', '
            $f.WbNetwork.Foreground = Get-Brush 'Soft'; $f.WbNetwork.Text = $neutral
            $f.WbFirewall.Foreground = Get-Brush 'Soft'
            $f.WbFirewall.Text = "This PC's firewall is $names. If the page doesn't load on another device, add a rule in $names that allows incoming TCP on port $port from your local network." +
                $(if ($names -match 'ESET') { ' In ESET: press F5 for Advanced setup, then Network access protection > Firewall > Rules > Edit > Add.' } else { '' })
        } else {
            $hasRule = Test-FirewallRule $port
            $pub = @()
            try { $pub = @(Get-NetConnectionProfile -ErrorAction Stop | Where-Object { $_.NetworkCategory -eq 'Public' }) } catch { Write-AppLog "Couldn't read the network profile: $($_.Exception.Message)" }
            $pubOn = $false
            try { $pubOn = [bool]((Get-NetFirewallProfile -Name Public -ErrorAction Stop).Enabled -eq 'True') } catch { $pubOn = $false }  # can't tell: treated as off
            if ($pub.Count -and $pubOn -and -not $hasRule) {
                $f.WbNetwork.Foreground = Get-Brush 'Soft'
                $f.WbNetwork.Text = $neutral + " Windows has this network set to Public: if the page doesn't load and this is your home network, setting it to Private can help (Settings > Network & internet > your connection > Private network)."
            } else {
                $f.WbNetwork.Foreground = Get-Brush 'Soft'; $f.WbNetwork.Text = $neutral
            }
            if ($hasRule) {
                $f.WbFirewall.Foreground = Get-Brush 'Good'; $f.WbFirewall.Text = "Firewall: a Windows firewall rule lets devices on your home network in on port $port."
            } else {
                $f.WbFirewall.Foreground = Get-Brush 'Soft'
                $f.WbFirewall.Text = "Firewall: Windows may ask the first time the page is turned on (tick Private networks and Allow). If devices still can't open it, let them through with the button below (Windows asks for permission once)."
                $f.WbAddRule.Visibility = 'Visible'
            }
        }
    }
    & $paint
    $f.WbAtStart.IsChecked = [bool]$script:Settings.WebAtStart
    $f.WbPrices.IsChecked = [bool]$script:Settings.WebPrices
    $f.WbAtStart.Add_Click({ $script:Settings.WebAtStart = [bool]$f.WbAtStart.IsChecked; Save-AppSetting; & $say $(if ($script:Settings.WebAtStart) { 'It will turn on when the app starts.' } else { 'It will stay off when the app starts.' }) })
    $f.WbPrices.Add_Click({ $script:Settings.WebPrices = [bool]$f.WbPrices.IsChecked; Save-AppSetting; Update-WebData; & $say $(if ($script:Settings.WebPrices) { 'Prices are shown on the page.' } else { 'Prices are hidden on the page.' }) })
    $f.WbToggle.Add_Click({
            Invoke-Safely {
                if ($script:Web.Running) { Stop-WebPage; & $say 'Turned off.' 'Soft' }
                else {
                    $err = Start-WebPage
                    if ($err) { & $say $err 'Bad' } else { & $say 'Turned on.' }
                }
                Update-WebButton
                & $paint
            }
        })
    $f.WbAddRule.Add_Click({
            Invoke-Safely {
                $err = Add-FirewallRule ([int]$script:Settings.WebPort)
                if ($err) { & $say $err 'Bad' } else { & $say 'Windows firewall rule added.' }
                & $paint
            }
        })
    $f.WbHelp.Add_Click({ Show-Help 'Web page' })
    $f.WbClose.Add_Click({ $w.Close() })
    [void]$w.ShowDialog()
}

# ---------------------------------------------------------------------------
#  Import from CSV
# ---------------------------------------------------------------------------
$script:ImportXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="680" Height="820" MinHeight="560" ResizeMode="CanResize" ShowInTaskbar="False" WindowStartupLocation="CenterOwner"
        FontFamily="Segoe UI" FontSize="14" Background="{Card}" Foreground="{Ink}">
  <Window.Resources>
STYLES
  </Window.Resources>
  <DockPanel Margin="22,16,22,16">
    <StackPanel DockPanel.Dock="Top">
      <TextBlock x:Name="ImFile" FontSize="18" FontWeight="SemiBold" TextWrapping="Wrap"/>
      <TextBlock x:Name="ImRows" Foreground="{Soft}" Margin="0,2,0,0"/>
      <TextBlock Text="Add them to" Style="{StaticResource Section}"/>
      <StackPanel Orientation="Horizontal">
        <RadioButton x:Name="ImToShelf" Content="My shelf" GroupName="To" Margin="0,4,22,0" IsChecked="True"/>
        <RadioButton x:Name="ImToWish" Content="The wish list" GroupName="To" Margin="0,4,0,0"/>
      </StackPanel>
      <TextBlock Text="Which column is which" Style="{StaticResource Section}"/>
      <TextBlock Text="The app has matched the file's columns by their names. Change any that are wrong." Foreground="{Soft}" FontSize="12.5" TextWrapping="Wrap" Margin="0,0,0,6"/>
    </StackPanel>
    <StackPanel DockPanel.Dock="Bottom">
      <CheckBox x:Name="ImSkip" Content="Skip games that are already there (the same title on the same console)" IsChecked="True" Margin="0,12,0,0"/>
      <Border Background="{Band}" CornerRadius="6" Padding="12,10" Margin="0,12,0,0">
        <TextBlock x:Name="ImPlan" TextWrapping="Wrap"/>
      </Border>
      <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,16,0,0">
        <Button x:Name="ImGo" Content="Import" Style="{StaticResource Accent}" MinWidth="96" IsDefault="True"/>
        <Button x:Name="ImCancel" Content="Cancel" MinWidth="90" Margin="0" IsCancel="True"/>
      </StackPanel>
    </StackPanel>
    <Border BorderBrush="{Line}" BorderThickness="1" CornerRadius="6">
      <ScrollViewer VerticalScrollBarVisibility="Auto"><StackPanel x:Name="ImMap" Margin="12,8"/></ScrollViewer>
    </Border>
  </DockPanel>
</Window>
'@

function Show-Import {
    <# Import games (or wish list items) from a CSV file, matching its columns to the app's. #>
    $dlg = New-Object Microsoft.Win32.OpenFileDialog
    $dlg.Title = 'Import games from a CSV file'; $dlg.Filter = 'CSV files (*.csv; *.txt)|*.csv;*.txt|All files (*.*)|*.*'
    if ($script:Settings.LastFolder -and (Test-Path -LiteralPath $script:Settings.LastFolder)) { $dlg.InitialDirectory = $script:Settings.LastFolder }
    if (-not $dlg.ShowDialog($script:Window)) { return }
    $script:Settings.LastFolder = Split-Path -Parent $dlg.FileName
    $rows = @()
    try { $rows = @(Read-CsvRows $dlg.FileName) } catch { [void](Show-AppMessage "That file couldn't be read as a CSV file:`n`n$($_.Exception.Message)"); return }
    if (-not $rows.Count) { [void](Show-AppMessage 'That file has no rows to import (only a heading line, or nothing at all).'); return }
    $headers = [string[]]@($rows[0].PSObject.Properties | ForEach-Object { $_.Name })
    $w = New-XamlWindow $script:ImportXaml $script:Window
    $w.Title = 'Import from CSV'
    $f = @{}
    foreach ($n in 'ImFile', 'ImRows', 'ImToShelf', 'ImToWish', 'ImMap', 'ImSkip', 'ImPlan', 'ImGo', 'ImCancel') { $f[$n] = $w.FindName($n) }
    $f.ImFile.Text = Split-Path -Leaf $dlg.FileName
    $f.ImRows.Text = "$($rows.Count) $(if ($rows.Count -eq 1) { 'row' } else { 'rows' }), $($headers.Count) columns"
    $none = '(not in the file)'
    $state = @{ Target = 'Shelf'; Boxes = @{}; Plan = $null }
    $target = if ($script:Settings.Tab -eq 'Wish') { 'Wish' } else { 'Shelf' }
    $replan = {
        $map = @{}
        foreach ($k in $state.Boxes.Keys) { $v = [string]$state.Boxes[$k].SelectedItem; if ($v -and $v -ne $none) { $map[$k] = $v } }
        if (-not $map['Title']) { $f.ImPlan.Text = 'Pick the column with the games'' titles.'; $f.ImPlan.Foreground = Get-Brush 'Bad'; $f.ImGo.IsEnabled = $false; $state.Plan = $null; return }
        $plan = Get-ImportPlan $rows $map $state.Target ([bool]$f.ImSkip.IsChecked)
        $state.Plan = $plan
        $what = if ($state.Target -eq 'Wish') { 'the wish list' } else { 'your shelf' }
        $t = if ($plan.Add.Count -eq 1) { "1 game will be added to $what." } else { "$($plan.Add.Count) games will be added to $what." }
        if ($plan.Skipped) { $t += " $($plan.Skipped) skipped: already there." }
        if ($plan.NoTitle) { $t += " $($plan.NoTitle) $(if ($plan.NoTitle -eq 1) { 'row has' } else { 'rows have' }) no title, so $(if ($plan.NoTitle -eq 1) { 'it is' } else { 'they are' }) left out." }
        if ($plan.NewConsoles.Count) { $t += " New $(if ($plan.NewConsoles.Count -eq 1) { 'console' } else { 'consoles' }) added: $($plan.NewConsoles -join ', ')." }
        $f.ImPlan.Text = $t; $f.ImPlan.Foreground = Get-Brush 'Ink'
        $f.ImGo.IsEnabled = $plan.Add.Count -gt 0
    }
    $build = {
        param([string]$To)
        $state.Target = $To; $state.Boxes = @{}
        $f.ImMap.Children.Clear()
        $fields = if ($To -eq 'Wish') { $script:WishColumns } else { $script:GameColumns }
        $taken = @()
        foreach ($fd in $fields) {
            $col = Find-CsvColumn $headers $fd $taken
            if ($col) { $taken += $col }
            $row = New-Object Windows.Controls.DockPanel
            $row.Margin = '0,4,0,4'
            $lbl = New-Object Windows.Controls.TextBlock
            $lbl.Text = $fd.Label; $lbl.Width = 150; $lbl.VerticalAlignment = 'Center'; $lbl.Foreground = Get-Brush 'Soft'
            $cb = New-Object Windows.Controls.ComboBox
            $cb.ItemsSource = @($none) + $headers
            $cb.SelectedItem = if ($col) { $col } else { $none }
            $cb.Add_SelectionChanged({ & $replan })
            [void]$row.Children.Add($lbl); [void]$row.Children.Add($cb)
            [void]$f.ImMap.Children.Add($row)
            $state.Boxes[$fd.Key] = $cb
        }
        & $replan
    }
    if ($target -eq 'Wish') { $f.ImToWish.IsChecked = $true }
    & $build $target
    $f.ImToShelf.Add_Click({ & $build 'Shelf' })
    $f.ImToWish.Add_Click({ & $build 'Wish' })
    $f.ImSkip.Add_Click({ & $replan })
    $f.ImCancel.Add_Click({ $w.Close() })
    $f.ImGo.Add_Click({
            Invoke-Safely {
                $plan = $state.Plan
                if (-not $plan -or -not $plan.Add.Count) { return }
                Invoke-Import $plan $state.Target
                Write-AppLog "Imported $($plan.Add.Count) from $($dlg.FileName) to $($state.Target)"
                Update-Everything
                Set-Status "Imported $($plan.Add.Count) $(if ($plan.Add.Count -eq 1) { 'game' } else { 'games' })$(if ($plan.Skipped) { ", skipped $($plan.Skipped) already there" })." 'Good'
                $w.Close()
            }
        })
    [void]$w.ShowDialog()
}
#endregion FORMS



#region SCREEN
# ---------------------------------------------------------------------------
#  Main window: console tabs, the shelf of covers, the game's details
# ---------------------------------------------------------------------------
$mainXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Width="1480" Height="980" MinWidth="1100" MinHeight="720" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI" FontSize="14" Background="{Page}" Foreground="{Ink}">
  <Window.Resources>
STYLES
    <Style x:Key="TabPill" TargetType="RadioButton">
      <Setter Property="Foreground" Value="{Ink}"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Margin" Value="0,0,6,6"/><Setter Property="FontSize" Value="14"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="RadioButton">
        <Border x:Name="B" Background="{Card}" BorderBrush="{Line}" BorderThickness="1" CornerRadius="16" Padding="14,6"><ContentPresenter VerticalAlignment="Center"/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="B" Property="BorderBrush" Value="{Accent}"/></Trigger>
          <Trigger Property="IsChecked" Value="True">
            <Setter TargetName="B" Property="Background" Value="{Fill}"/><Setter TargetName="B" Property="BorderBrush" Value="{Fill}"/>
            <Setter Property="Foreground" Value="{AccentInk}"/><Setter Property="FontWeight" Value="SemiBold"/>
          </Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
    <Style x:Key="ShelfItem" TargetType="ListBoxItem">
      <Setter Property="Cursor" Value="Hand"/><Setter Property="Foreground" Value="{Ink}"/>
      <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="ListBoxItem">
        <Border x:Name="B" Background="Transparent" BorderBrush="Transparent" BorderThickness="2" CornerRadius="10" Padding="8" Margin="4"><ContentPresenter/></Border>
        <ControlTemplate.Triggers>
          <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="B" Property="Background" Value="{Hover}"/></Trigger>
          <Trigger Property="IsSelected" Value="True"><Setter TargetName="B" Property="Background" Value="{Select}"/><Setter TargetName="B" Property="BorderBrush" Value="{Fill}"/></Trigger>
        </ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
    </Style>
  </Window.Resources>
  <DockPanel x:Name="Root">
    <!-- Top: name, web page, add -->
    <Border DockPanel.Dock="Top" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,0,0,1" Padding="18,12">
      <DockPanel>
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnWeb" ToolTip="A read-only page of your shelf for phones, tablets and TVs at home">
            <StackPanel Orientation="Horizontal">
              <Ellipse x:Name="WebDot" Width="10" Height="10" VerticalAlignment="Center" Margin="0,0,8,0"/>
              <TextBlock x:Name="WebText" Text="Web page" VerticalAlignment="Center"/>
            </StackPanel>
          </Button>
          <Button x:Name="BtnAdd" Style="{StaticResource Accent}" Margin="0" Padding="16,7" ToolTip="Ctrl+N">
            <StackPanel Orientation="Horizontal">
              <TextBlock Text="&#xE710;" FontFamily="Segoe MDL2 Assets" FontSize="13" VerticalAlignment="Center" Margin="0,0,8,0"/>
              <TextBlock x:Name="AddText" Text="Add game" VerticalAlignment="Center"/>
            </StackPanel>
          </Button>
        </StackPanel>
        <StackPanel Orientation="Horizontal">
          <Image x:Name="ImgLogo" Width="36" Height="36" Margin="0,0,12,0" RenderOptions.BitmapScalingMode="HighQuality"/>
          <StackPanel VerticalAlignment="Center">
            <TextBlock Text="Video Games Shelf" FontSize="20" FontWeight="SemiBold"/>
            <TextBlock x:Name="TxtTagline" Text="The games you own, the ones you want, and who has borrowed what" Foreground="{Soft}" FontSize="12"/>
          </StackPanel>
        </StackPanel>
      </DockPanel>
    </Border>

    <!-- Bottom: counts, status and buttons -->
    <Border DockPanel.Dock="Bottom" Background="{Card}" BorderBrush="{Line}" BorderThickness="0,1,0,0" Padding="18,8">
      <DockPanel VerticalAlignment="Center">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="BtnConsoles" Content="Consoles" Style="{StaticResource Small}" ToolTip="Add, rename, move or remove consoles"/>
          <Button x:Name="BtnImport" Content="Import" Style="{StaticResource Small}" ToolTip="Add games from a CSV file"/>
          <Button x:Name="BtnExport" Content="Export" Style="{StaticResource Small}" ToolTip="Save the shelf (or this tab) as a CSV file for Excel"/>
          <Button x:Name="BtnSavePage" Content="Save as web page" Style="{StaticResource Small}" ToolTip="Your whole shelf, covers and all, in one .html file that works anywhere"/>
          <Button x:Name="BtnSettings" Content="Settings" Style="{StaticResource Small}"/>
          <Button x:Name="BtnHelp" Content="Help" Style="{StaticResource Small}" ToolTip="F1"/>
          <Button x:Name="BtnAbout" Content="About" Style="{StaticResource Small}" Margin="0"/>
        </StackPanel>
        <TextBlock x:Name="TxtCounts" VerticalAlignment="Center" FontWeight="SemiBold" Margin="0,0,14,0"/>
        <TextBlock x:Name="TxtStatus" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" Foreground="{Soft}" Margin="0,0,16,0"/>
      </DockPanel>
    </Border>

    <!-- Console tabs -->
    <WrapPanel x:Name="TabHost" DockPanel.Dock="Top" Margin="16,12,16,0"/>

    <!-- The shelf and the game's details -->
    <Grid Margin="16,6,16,12">
      <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="420"/></Grid.ColumnDefinitions>
      <Border Style="{StaticResource Card}">
        <DockPanel>
          <DockPanel DockPanel.Dock="Top" Margin="14,12,14,8">
            <StackPanel DockPanel.Dock="Right" Orientation="Horizontal">
              <TextBlock Text="Sort" Foreground="{Soft}" VerticalAlignment="Center" Margin="16,0,8,0"/>
              <ComboBox x:Name="CmbSort" Width="150">
                <ComboBoxItem Content="Title" Tag="Title"/><ComboBoxItem Content="Console" Tag="Console"/><ComboBoxItem Content="Date bought" Tag="Bought"/>
                <ComboBoxItem Content="Rating" Tag="Rating"/><ComboBoxItem Content="Status" Tag="Status"/><ComboBoxItem Content="Recently added" Tag="Added"/>
              </ComboBox>
              <TextBlock Text="Show" Foreground="{Soft}" VerticalAlignment="Center" Margin="16,0,8,0"/>
              <ComboBox x:Name="CmbStatus" Width="170" ToolTip="Only games with this status, or only the ones lent out"/>
              <ComboBox x:Name="CmbFormat" Width="150" Margin="8,0,0,0" ToolTip="Only games in this format"/>
            </StackPanel>
            <Button x:Name="BtnClearSearch" DockPanel.Dock="Right" Content="Clear" Style="{StaticResource Small}" Margin="8,0,0,0" IsEnabled="False" ToolTip="Empty the search box (Esc)"/>
            <Grid>
              <TextBox x:Name="TxtSearch" Height="32" ToolTip="Find a game by its title, edition, notes, where you bought it or who has it (Ctrl+F)"/>
              <StackPanel x:Name="TxtSearchHint" Orientation="Horizontal" Margin="11,0,0,0" VerticalAlignment="Center" IsHitTestVisible="False">
                <TextBlock Text="&#xE721;" FontFamily="Segoe MDL2 Assets" FontSize="12" Foreground="{Soft}" VerticalAlignment="Center" Margin="0,1,8,0"/>
                <TextBlock x:Name="TxtSearchHintText" Text="Find a game" Foreground="{Soft}" VerticalAlignment="Center"/>
              </StackPanel>
            </Grid>
          </DockPanel>
          <Grid>
            <ListBox x:Name="LstShelf" BorderThickness="0" Background="Transparent" Padding="8,0,4,8" ItemContainerStyle="{StaticResource ShelfItem}"
                     ScrollViewer.HorizontalScrollBarVisibility="Disabled" VirtualizingPanel.IsVirtualizing="False">
              <ListBox.ItemsPanel><ItemsPanelTemplate><WrapPanel/></ItemsPanelTemplate></ListBox.ItemsPanel>
              <ListBox.ContextMenu>
                <ContextMenu>
                  <MenuItem x:Name="MnuGotIt" Header="Got it: move to the shelf"/>
                  <MenuItem x:Name="MnuEdit" Header="Edit..."/>
                  <MenuItem x:Name="MnuLend" Header="Lend..."/>
                  <MenuItem x:Name="MnuReturned" Header="Got it back"/>
                  <MenuItem x:Name="MnuDelete" Header="Delete..."/>
                </ContextMenu>
              </ListBox.ContextMenu>
              <ListBox.ItemTemplate><DataTemplate>
                <StackPanel Width="150">
                  <Grid Width="150" Height="188">
                    <Border CornerRadius="6" Background="{Fill}" Visibility="{Binding PlaceholderVisibility}">
                      <Grid Margin="12">
                        <TextBlock Text="&#xE7FC;" FontFamily="Segoe MDL2 Assets" FontSize="18" Foreground="{AccentInk}" Opacity="0.6" HorizontalAlignment="Left" VerticalAlignment="Top"/>
                        <TextBlock Text="{Binding Title}" Foreground="{AccentInk}" FontSize="15" FontWeight="SemiBold" TextWrapping="Wrap" TextAlignment="Center" VerticalAlignment="Center" TextTrimming="CharacterEllipsis" MaxHeight="124"/>
                      </Grid>
                    </Border>
                    <Border CornerRadius="6" Visibility="{Binding CoverVisibility}"><Border.Background><ImageBrush ImageSource="{Binding Cover}" Stretch="UniformToFill"/></Border.Background></Border>
                    <Border Background="{Fill}" CornerRadius="9" Padding="8,2" Margin="6" HorizontalAlignment="Left" VerticalAlignment="Bottom" MaxWidth="138" Visibility="{Binding BadgeVisibility}">
                      <TextBlock Text="{Binding Badge}" Foreground="{AccentInk}" FontSize="11.5" FontWeight="SemiBold" TextTrimming="CharacterEllipsis"/>
                    </Border>
                  </Grid>
                  <TextBlock Text="{Binding Title}" FontWeight="SemiBold" TextWrapping="Wrap" TextTrimming="CharacterEllipsis" MaxHeight="38" Margin="0,8,0,0" LineHeight="19"/>
                  <TextBlock Text="{Binding Sub}" Foreground="{Soft}" FontSize="12.5" TextTrimming="CharacterEllipsis"/>
                  <TextBlock Text="{Binding Line2}" Foreground="{Accent}" FontSize="13" FontFamily="Segoe UI Symbol" TextTrimming="CharacterEllipsis"/>
                </StackPanel>
              </DataTemplate></ListBox.ItemTemplate>
            </ListBox>
            <StackPanel x:Name="PanelEmpty" VerticalAlignment="Center" HorizontalAlignment="Center" MaxWidth="520" Visibility="Collapsed">
              <TextBlock x:Name="TxtEmptyHead" TextWrapping="Wrap" TextAlignment="Center" FontSize="20" FontWeight="SemiBold" Margin="0,0,0,8"/>
              <TextBlock x:Name="TxtEmpty" TextWrapping="Wrap" TextAlignment="Center" Foreground="{Soft}" FontSize="15" LineHeight="22"/>
              <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" Margin="0,16,0,0">
                <Button x:Name="BtnEmptyPick" Content="Pick your consoles" Style="{StaticResource Accent}" Visibility="Collapsed"/>
                <Button x:Name="BtnEmptyAdd" Content="Add a game" Style="{StaticResource Accent}" Visibility="Collapsed"/>
                <Button x:Name="BtnEmptyImport" Content="Import from CSV" Visibility="Collapsed" Margin="0"/>
              </StackPanel>
            </StackPanel>
          </Grid>
        </DockPanel>
      </Border>

      <!-- Details -->
      <Border Grid.Column="2" Style="{StaticResource Card}">
        <Grid>
          <ScrollViewer x:Name="PanelDetails" VerticalScrollBarVisibility="Auto" Visibility="Collapsed">
            <StackPanel Margin="20,18,16,16">
              <Border x:Name="DetCoverBox" Width="220" Height="275" HorizontalAlignment="Left" CornerRadius="8" AllowDrop="True" Background="Transparent" ToolTip="Drag a picture here to make it the cover">
                <Grid>
                  <Border x:Name="DetPlaceholder" CornerRadius="8" Background="{Fill}">
                    <Grid Margin="16">
                      <TextBlock Text="&#xE7FC;" FontFamily="Segoe MDL2 Assets" FontSize="24" Foreground="{AccentInk}" Opacity="0.6" HorizontalAlignment="Left" VerticalAlignment="Top"/>
                      <TextBlock x:Name="DetPlaceholderText" Foreground="{AccentInk}" FontSize="19" FontWeight="SemiBold" TextWrapping="Wrap" TextAlignment="Center" VerticalAlignment="Center"/>
                    </Grid>
                  </Border>
                  <Border x:Name="DetCover" CornerRadius="8" Visibility="Collapsed"><Border.Background><ImageBrush x:Name="DetCoverBrush" Stretch="UniformToFill"/></Border.Background></Border>
                </Grid>
              </Border>
              <TextBlock x:Name="DetTitle" FontSize="21" FontWeight="SemiBold" TextWrapping="Wrap" Margin="0,14,0,0"/>
              <TextBlock x:Name="DetSub" Foreground="{Soft}" TextWrapping="Wrap" Margin="0,2,0,0"/>
              <Border x:Name="DetLent" Background="{Band}" CornerRadius="6" Padding="10,7" Margin="0,10,0,0" Visibility="Collapsed">
                <TextBlock x:Name="DetLentText" TextWrapping="Wrap" FontWeight="SemiBold"/>
              </Border>
              <WrapPanel Margin="0,14,0,0">
                <Button x:Name="BtnDetGotIt" Content="Got it" Style="{StaticResource Accent}" MinWidth="90" Margin="0,0,6,6" ToolTip="You've got it: add it to your shelf (it leaves the wish list)"/>
                <Button x:Name="BtnDetEdit" Content="Edit" Style="{StaticResource Small}" MinWidth="70" Margin="0,0,6,6" ToolTip="Change its details or cover (Enter)"/>
                <Button x:Name="BtnDetLend" Content="Lend..." Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Note who has borrowed it"/>
                <Button x:Name="BtnDetReturned" Content="Got it back" Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="It's home again"/>
                <Button x:Name="BtnDetDelete" Content="Delete" Style="{StaticResource Small}" Margin="0,0,6,6" ToolTip="Take it off (after asking)"/>
              </WrapPanel>
              <Grid x:Name="DetFacts" Margin="0,10,0,0">
                <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
              </Grid>
            </StackPanel>
          </ScrollViewer>
          <TextBlock x:Name="TxtNoDetails" Text="Pick a game to see its details." Foreground="{Soft}" TextWrapping="Wrap" TextAlignment="Center" VerticalAlignment="Center" Margin="24"/>
        </Grid>
      </Border>
    </Grid>
  </DockPanel>
</Window>
'@

function Set-Status([string]$Text, [string]$Tone = 'Soft') {
    $ui = $script:UI
    if (-not $ui) { return }
    $ui.TxtStatus.Text = $Text
    $ui.TxtStatus.Foreground = Get-Brush $Tone
}

function Invoke-Safely([scriptblock]$Action) {
    try { & $Action }
    catch {
        Write-AppLog "Error: $($_.Exception.Message) $($_.InvocationInfo.PositionMessage)"
        [void](Show-AppMessage "Something went wrong:`n`n$($_.Exception.Message)")
    }
}

function Get-SortTitle([string]$Title) {
    <# Titles sort without a leading The/A/An, and with numbers in number order (FIFA 9 before FIFA 10). #>
    return ([regex]::Replace(($Title.Trim() -replace '^(?i)(the|a|an)\s+', ''), '\d+', { param($m) $m.Value.PadLeft(8, '0') })).ToLowerInvariant()
}

function Get-TabId { if ($script:Settings.Tab) { return $script:Settings.Tab } else { return 'All' } }

function Find-Item([string]$Id) {
    <# A game or wish list item by its Id: @{ Kind; Item }, or $null. #>
    if (-not $Id) { return $null }
    foreach ($g in $script:Games) { if ($g.Id -eq $Id) { return @{ Kind = 'Game'; Item = $g } } }
    foreach ($g in $script:Wish) { if ($g.Id -eq $Id) { return @{ Kind = 'Wish'; Item = $g } } }
    return $null
}

function Update-Tabs {
    <# The tab row: All, one per console (in the user's order), then the wish list. #>
    $ui = $script:UI
    $tab = Get-TabId
    if ($tab -notin 'All', 'Wish' -and -not $script:ConsoleById[$tab]) { $tab = 'All'; $script:Settings.Tab = 'All' }
    $counts = @{}
    foreach ($g in $script:Games) { $counts[$g.Console] = 1 + [int]$counts[$g.Console] }
    $script:Loading = $true
    $ui.TabHost.Children.Clear()
    $add = {
        param([string]$Id, [string]$Text, [string]$Tip)
        $rb = New-Object Windows.Controls.RadioButton
        $rb.Style = $script:Window.FindResource('TabPill'); $rb.GroupName = 'Tabs'; $rb.Tag = $Id; $rb.Content = $Text
        if ($Tip) { $rb.ToolTip = $Tip }
        $rb.IsChecked = $Id -eq $tab
        $rb.Add_Checked({ if ($script:Loading) { return }; $script:Settings.Tab = [string]$this.Tag; $script:SelectedId = ''; Invoke-Safely { Update-Shelf; Show-Details } })
        [void]$ui.TabHost.Children.Add($rb)
    }
    & $add 'All' "All ($($script:Games.Count))" 'Every game on your shelf'
    foreach ($c in $script:Consoles) { & $add $c.Id "$($c.Name) ($([int]$counts[$c.Id]))" '' }
    & $add 'Wish' ([string][char]0x2606 + " Wish list ($($script:Wish.Count))") 'Games you want'
    $script:Loading = $false
}

function Update-Counts {
    $ui = $script:UI
    $n = $script:Games.Count
    $consoles = @($script:Games.ToArray() | ForEach-Object { $_.Console } | Where-Object { $script:ConsoleById[$_] } | Select-Object -Unique).Count
    $total = [decimal]0
    foreach ($g in $script:Games) { $p = [decimal]0; if ($g.Price -and [decimal]::TryParse($g.Price, [Globalization.NumberStyles]::Number, $script:Inv, [ref]$p)) { $total += $p } }
    $ui.TxtCounts.Text = '{0} {1} on {2} {3}  {4}  Wish list: {5}  {4}  Spent {6}' -f $n, $(if ($n -eq 1) { 'game' } else { 'games' }), $consoles, $(if ($consoles -eq 1) { 'console' } else { 'consoles' }),
        $script:Dot, $script:Wish.Count, ([char]0x00A3 + $total.ToString('#,0.00', $script:Inv))
}

function New-Tile($Kind, $Item) {
    $t = New-Object VideoGamesShelf.Tile
    $t.Id = $Item.Id; $t.Kind = $Kind; $t.Item = $Item; $t.Title = $Item.Title
    $t.SortTitle = Get-SortTitle $Item.Title
    $idx = -1; for ($i = 0; $i -lt $script:Consoles.Count; $i++) { if ($script:Consoles[$i].Id -eq $Item.Console) { $idx = $i } }
    $t.SortConsole = if ($idx -ge 0) { $idx.ToString('000') } else { '999' }
    $t.SortAdded = [string]$Item.Added
    $cname = if ($Item.Console) { Get-ConsoleName $Item.Console } else { 'Any console' }
    if ($Kind -eq 'Wish') {
        $t.Sub = $cname
        $t.Line2 = if ($Item.MaxPrice) { "Up to $(Format-Money $Item.MaxPrice)" } else { '' }
        return $t
    }
    $t.SortBought = [string]$Item.Bought
    $t.Rating = [int]$Item.Rating
    $t.StatusOrder = switch ($Item.Status) { 'Playing' { 0 } 'Not started' { 1 } 'Finished' { 2 } '100% / Platinum' { 3 } 'Gave up' { 4 } default { 5 } }
    $t.Sub = if ((Get-TabId) -eq 'All') { "$cname  $script:Dot  $($Item.Status)" } else { "$($Item.Format)  $script:Dot  $($Item.Status)" }
    $t.Line2 = Get-Stars $Item.Rating
    if ($Item.LentTo) { $t.Badge = "Lent to $($Item.LentTo)" }
    $t.CoverPath = $Item.Cover
    if ($Item.Cover) {
        if ($script:CoverCache.ContainsKey($Item.Cover)) { $t.Cover = $script:CoverCache[$Item.Cover] } else { $script:CoverQueue.Enqueue($t) }
    }
    return $t
}

function Update-Shelf {
    <# Shows the tiles for the tab, search, filters and sort. #>
    $ui = $script:UI
    $tab = Get-TabId
    $wish = $tab -eq 'Wish'
    $q = $ui.TxtSearch.Text.Trim()
    $script:CoverQueue = New-Object Collections.Generic.Queue[object]
    $ui.AddText.Text = if ($wish) { 'Add to wish list' } else { 'Add game' }
    $ui.TxtSearchHintText.Text = if ($wish) { 'Find a game on the wish list' } else { 'Find a game' }
    foreach ($c in $ui.CmbStatus, $ui.CmbFormat) { $c.IsEnabled = -not $wish }
    $items = if ($wish) { $script:Wish.ToArray() } else { $script:Games.ToArray() }
    if (-not $wish -and $tab -ne 'All') { $items = @($items | Where-Object { $_.Console -eq $tab }) }
    if (-not $wish) {
        $sf = [string]$script:Settings.StatusFilter
        if ($sf -eq 'Lent') { $items = @($items | Where-Object { $_.LentTo }) } elseif ($sf -and $sf -ne 'All') { $items = @($items | Where-Object { $_.Status -eq $sf }) }
        $ff = [string]$script:Settings.FormatFilter
        if ($ff -and $ff -ne 'All') { $items = @($items | Where-Object { $_.Format -eq $ff }) }
    }
    if ($q) {
        $items = @($items | Where-Object {
                $text = if ($wish) { ($_.Title, $_.Notes, (Get-ConsoleName $_.Console)) -join ' | ' }
                        else { ($_.Title, $_.Edition, $_.Notes, $_.Where, $_.LentTo, (Get-ConsoleName $_.Console)) -join ' | ' }
                $text.IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -ge 0
            })
    }
    $tiles = @(foreach ($it in $items) { New-Tile $(if ($wish) { 'Wish' } else { 'Game' }) $it })
    $sort = [string]$script:Settings.Sort
    if ($wish -and $sort -notin 'Title', 'Console', 'Added') { $sort = 'Title' }
    $tiles = switch ($sort) {
        'Console' { @($tiles | Sort-Object SortConsole, SortTitle) }
        'Bought' { @($tiles | Sort-Object @{ e = { [bool]$_.SortBought }; Descending = $true }, @{ e = 'SortBought'; Descending = $true }, @{ e = 'SortTitle'; Descending = $false }) }
        'Rating' { @($tiles | Sort-Object @{ e = 'Rating'; Descending = $true }, @{ e = 'SortTitle'; Descending = $false }) }
        'Status' { @($tiles | Sort-Object StatusOrder, SortTitle) }
        'Added' { @($tiles | Sort-Object @{ e = 'SortAdded'; Descending = $true }, @{ e = 'SortTitle'; Descending = $false }) }
        default { @($tiles | Sort-Object SortTitle) }
    }
    # A typed list, so WPF gets the tiles themselves (not PowerShell wrappers) and sees their covers arrive.
    $typed = New-Object 'Collections.Generic.List[VideoGamesShelf.Tile]'
    foreach ($t in $tiles) { $typed.Add($t) }
    $script:ShelfLoading = $true
    $ui.LstShelf.ItemsSource = $typed
    $sel = $null
    foreach ($t in $typed) { if ($t.Id -eq $script:SelectedId) { $sel = $t } }
    $ui.LstShelf.SelectedItem = $sel
    if ($sel) { $ui.LstShelf.ScrollIntoView($sel) }
    $script:ShelfLoading = $false

    # Nothing to show: say why, and offer the next step.
    foreach ($b in $ui.BtnEmptyPick, $ui.BtnEmptyAdd, $ui.BtnEmptyImport) { $b.Visibility = 'Collapsed' }
    $ui.TxtEmptyHead.Text = ''
    if ($typed.Count) { $ui.PanelEmpty.Visibility = 'Collapsed'; return }
    $ui.PanelEmpty.Visibility = 'Visible'
    if (-not $script:Consoles.Count -and -not $script:Games.Count -and -not $wish) {
        $ui.TxtEmptyHead.Text = 'Welcome to Video Games Shelf'
        $ui.TxtEmpty.Text = "Start by ticking the consoles you have: each one gets a tab. Then add your games, with their covers, or bring in a list you keep in a spreadsheet."
        $ui.BtnEmptyPick.Visibility = 'Visible'; $ui.BtnEmptyImport.Visibility = 'Visible'
    } elseif ($q) {
        $ui.TxtEmpty.Text = "Nothing here matches `"$q`". Clear empties the search."
    } elseif ($wish) {
        $ui.TxtEmptyHead.Text = 'Your wish list is empty'
        $ui.TxtEmpty.Text = 'Add the games you want, with the most you''d pay. When you get one, Got it moves it onto your shelf.'
        $ui.BtnEmptyAdd.Content = 'Add to wish list'; $ui.BtnEmptyAdd.Visibility = 'Visible'
    } elseif (-not $script:Games.Count) {
        $ui.TxtEmptyHead.Text = 'Your shelf is empty'
        $ui.TxtEmpty.Text = 'Add your first game, or import a list from a CSV file (Excel can save one).'
        $ui.BtnEmptyAdd.Content = 'Add a game'; $ui.BtnEmptyAdd.Visibility = 'Visible'; $ui.BtnEmptyImport.Visibility = 'Visible'
    } elseif ($script:Settings.StatusFilter -ne 'All' -or $script:Settings.FormatFilter -ne 'All') {
        $ui.TxtEmpty.Text = 'No games here match what Show is set to. Set it back to All statuses and All formats to see the rest.'
    } else {
        $ui.TxtEmptyHead.Text = "No $(Get-ConsoleName $tab) games yet"
        $ui.TxtEmpty.Text = 'Add one with Add game.'
        $ui.BtnEmptyAdd.Content = 'Add a game'; $ui.BtnEmptyAdd.Visibility = 'Visible'
    }
}

function Add-FactRow([string]$Label, [string]$Value, [switch]$Gold) {
    if (-not $Value) { return }
    $ui = $script:UI
    $grid = $ui.DetFacts
    $r = $grid.RowDefinitions.Count
    $grid.RowDefinitions.Add((New-Object Windows.Controls.RowDefinition))
    $l = New-Object Windows.Controls.TextBlock
    $l.Text = $Label; $l.Foreground = Get-Brush 'Soft'; $l.Margin = '0,4,16,4'; $l.VerticalAlignment = 'Top'
    $v = New-Object Windows.Controls.TextBlock
    $v.Text = $Value; $v.TextWrapping = 'Wrap'; $v.Margin = '0,4,0,4'
    if ($Gold) { $v.Foreground = Get-Brush 'Accent'; $v.FontFamily = 'Segoe UI Symbol'; $v.FontSize = 16 }
    [Windows.Controls.Grid]::SetRow($l, $r); [Windows.Controls.Grid]::SetRow($v, $r); [Windows.Controls.Grid]::SetColumn($v, 1)
    [void]$grid.Children.Add($l); [void]$grid.Children.Add($v)
}

function Show-Details {
    <# The picked game's (or wish's) cover, details and buttons in the right-hand panel. #>
    $ui = $script:UI
    $hit = Find-Item $script:SelectedId
    if (-not $hit) { $ui.PanelDetails.Visibility = 'Collapsed'; $ui.TxtNoDetails.Visibility = 'Visible'; return }
    $ui.PanelDetails.Visibility = 'Visible'; $ui.TxtNoDetails.Visibility = 'Collapsed'
    $it = $hit.Item; $wish = $hit.Kind -eq 'Wish'
    $img = if (-not $wish -and $it.Cover) { Get-CoverImage $it.Cover 440 } else { $null }
    if ($img) { $ui.DetCoverBrush.ImageSource = $img; $ui.DetCover.Visibility = 'Visible'; $ui.DetPlaceholder.Visibility = 'Collapsed' }
    else { $ui.DetCover.Visibility = 'Collapsed'; $ui.DetPlaceholder.Visibility = 'Visible'; $ui.DetPlaceholderText.Text = $it.Title }
    $ui.DetCoverBox.AllowDrop = -not $wish
    $ui.DetCoverBox.ToolTip = if ($wish) { $null } else { 'Drag a picture here to make it the cover' }
    $ui.DetTitle.Text = $it.Title
    $cname = if ($it.Console) { Get-ConsoleName $it.Console } else { 'Any console' }
    $ui.DetFacts.Children.Clear(); $ui.DetFacts.RowDefinitions.Clear()
    $ui.BtnDetGotIt.Visibility = if ($wish) { 'Visible' } else { 'Collapsed' }
    $ui.BtnDetLend.Visibility = if ($wish -or $it.LentTo) { 'Collapsed' } else { 'Visible' }
    $ui.BtnDetReturned.Visibility = if (-not $wish -and $it.LentTo) { 'Visible' } else { 'Collapsed' }
    if ($wish) {
        $ui.DetSub.Text = "On your wish list  $script:Dot  $cname"
        $ui.DetLent.Visibility = 'Collapsed'
        Add-FactRow 'Console' $cname
        Add-FactRow 'Most I''d pay' (Format-Money $it.MaxPrice)
        Add-FactRow 'Added' (Format-Date ([string]$it.Added).Substring(0, [Math]::Min(10, ([string]$it.Added).Length)))
        Add-FactRow 'Notes' $it.Notes
        return
    }
    $sub = @($cname, $it.Format) + @($(if ($it.Edition) { $it.Edition }))
    $ui.DetSub.Text = ($sub | Where-Object { $_ }) -join "  $script:Dot  "
    if ($it.LentTo) {
        $ui.DetLent.Visibility = 'Visible'
        $ui.DetLentText.Text = "Lent to $($it.LentTo)$(if ($it.LentOn) { ' since ' + (Format-Date $it.LentOn) })"
    } else { $ui.DetLent.Visibility = 'Collapsed' }
    Add-FactRow 'Status' $it.Status
    Add-FactRow 'Rating' (Get-Stars $it.Rating) -Gold
    Add-FactRow 'Format' $it.Format
    Add-FactRow 'Edition' $it.Edition
    Add-FactRow 'Date bought' (Format-Date $it.Bought)
    Add-FactRow 'Price paid' (Format-Money $it.Price)
    Add-FactRow 'Where bought' $it.Where
    Add-FactRow 'Condition' $it.Condition
    Add-FactRow 'Hours played' (Format-Hours $it.Hours)
    Add-FactRow 'Notes' $it.Notes
    Add-FactRow 'Added' (Format-Date ([string]$it.Added).Substring(0, [Math]::Min(10, ([string]$it.Added).Length)))
}

function Update-Everything {
    Update-Tabs
    Update-Shelf
    Update-Counts
    Show-Details
}

function Update-WebButton {
    $ui = $script:UI
    if (-not $ui) { return }
    $on = $script:Web.Running
    $ui.WebDot.Fill = if ($on) { Get-Brush 'Good' } else { Get-Brush 'Soft' }
    $ui.WebText.Text = if ($on) { 'Web page: on' } else { 'Web page' }
    $ui.BtnWeb.ToolTip = if ($on) { "On at $((Get-WebAddress)[0]). Click for the address, Copy and Open." } else { 'A read-only page of your shelf for phones, tablets and TVs at home (off now)' }
}

function Show-NextCovers {
    <# Loads a few covers at a time, so the shelf shows at once and fills in. #>
    $q = $script:CoverQueue
    if (-not $q -or -not $q.Count) { return }
    for ($i = 0; $i -lt 6 -and $q.Count; $i++) {
        $t = $q.Dequeue()
        if (-not $script:CoverCache.ContainsKey($t.CoverPath)) { $script:CoverCache[$t.CoverPath] = Get-CoverImage $t.CoverPath 300 }
        $t.Cover = $script:CoverCache[$t.CoverPath]
    }
}

function Clear-UnusedCovers {
    <# Covers no longer used by the shelf or any of its backups are tidied away (a day after they were made). #>
    try {
        $used = @{}
        $files = @($script:ShelfPath) + @(Get-ChildItem -LiteralPath $script:BackupsDir -Filter 'shelf-*.json' -File | ForEach-Object { $_.FullName })
        foreach ($p in $files) {
            if (-not (Test-Path -LiteralPath $p)) { continue }
            foreach ($m in [regex]::Matches([IO.File]::ReadAllText($p), '"Cover"\s*:\s*"([^"]+)"')) { $used[$m.Groups[1].Value] = $true }
        }
        $cut = (Get-Date).AddDays(-1)
        foreach ($f in @(Get-ChildItem -LiteralPath $script:CoversDir -File)) {
            if (-not $used[$f.Name] -and $f.LastWriteTime -lt $cut) { Remove-Item -LiteralPath $f.FullName -Force }
        }
    } catch { Write-AppLog "Cover tidy-up: $($_.Exception.Message)" }
}

function Remove-ShelfItem {
    <# Deletes the picked game (or wish), after asking in the app's own box. #>
    $hit = Find-Item $script:SelectedId
    if (-not $hit) { return }
    $it = $hit.Item
    if ($hit.Kind -eq 'Wish') {
        if (-not (Show-AppMessage "Take $($it.Title) off your wish list?" -Title 'Delete' -YesText 'Delete' -NoText 'Cancel')) { return }
        [void]$script:Wish.Remove($it)
    } else {
        $text = "Delete $($it.Title) ($(Get-ConsoleName $it.Console)) from your shelf?`n`nIts details and cover go. The backup copy made when the app started still has it, if you ever need it back (Help says how)."
        if (-not (Show-AppMessage $text -Title 'Delete a game' -YesText 'Delete' -NoText 'Cancel')) { return }
        [void]$script:Games.Remove($it)
    }
    Save-Shelf
    Write-AppLog "Deleted $($hit.Kind): $($it.Title)"
    $script:SelectedId = ''
    Update-Everything
    Set-Status "Deleted $($it.Title)." 'Good'
}

function Set-Returned {
    $hit = Find-Item $script:SelectedId
    if (-not $hit -or $hit.Kind -ne 'Game' -or -not $hit.Item.LentTo) { return }
    $g = $hit.Item
    $who = $g.LentTo
    $g.LentTo = ''; $g.LentOn = ''
    Save-Shelf; Update-Everything
    Set-Status "$($g.Title) is back from $who." 'Good'
}

function Invoke-Add {
    if ((Get-TabId) -eq 'Wish') { Show-WishEdit -ConsoleId '' }
    else { Show-GameEdit -ConsoleId $(if ((Get-TabId) -ne 'All') { Get-TabId } else { '' }) }
}

function Invoke-Edit {
    $hit = Find-Item $script:SelectedId
    if (-not $hit) { return }
    if ($hit.Kind -eq 'Wish') { Show-WishEdit $hit.Item } else { Show-GameEdit -Game $hit.Item }
}

function Invoke-GotIt {
    $hit = Find-Item $script:SelectedId
    if ($hit -and $hit.Kind -eq 'Wish') { Show-GameEdit -FromWish $hit.Item }
}

function Export-Current {
    <# Export to CSV: the wish list on its tab; otherwise the whole shelf, or just the console's tab. #>
    $tab = Get-TabId
    $label = ''
    if ($tab -eq 'Wish') {
        if (-not $script:Wish.Count) { [void](Show-AppMessage 'The wish list is empty, so there''s nothing to export.'); return }
        $items = $script:Wish.ToArray(); $label = 'wish list'
    } else {
        if (-not $script:Games.Count) { [void](Show-AppMessage 'The shelf is empty, so there''s nothing to export.'); return }
        $items = $script:Games.ToArray(); $label = 'all games'
        if ($tab -ne 'All') {
            $cname = Get-ConsoleName $tab
            $mine = @($items | Where-Object { $_.Console -eq $tab })
            $pick = Show-AppChoice -Text "Export the whole shelf ($($items.Count) games), or just the $cname games ($($mine.Count))?" -Buttons @('Whole shelf', "Just $cname", 'Cancel') -Title 'Export'
            if ($pick -lt 0) { return }
            if ($pick -eq 1) {
                if (-not $mine.Count) { [void](Show-AppMessage "There are no $cname games yet."); return }
                $items = $mine; $label = $cname
            }
        }
    }
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Title = 'Export to a CSV file'; $dlg.Filter = 'CSV file (*.csv)|*.csv'; $dlg.DefaultExt = '.csv'
    $dlg.FileName = ('Video Games Shelf - {0} {1}.csv' -f $label, (Get-Date).ToString('yyyy-MM-dd')) -replace '[\\/:*?"<>|]', '-'
    if ($script:Settings.LastFolder -and (Test-Path -LiteralPath $script:Settings.LastFolder)) { $dlg.InitialDirectory = $script:Settings.LastFolder }
    if (-not $dlg.ShowDialog($script:Window)) { return }
    $script:Settings.LastFolder = Split-Path -Parent $dlg.FileName
    if ($tab -eq 'Wish') { Export-WishCsv $dlg.FileName $items } else { Export-GamesCsv $dlg.FileName $items }
    Write-AppLog "Exported $($items.Count) to $($dlg.FileName)"
    Set-Status "Exported $($items.Count) $(if ($items.Count -eq 1) { 'game' } else { 'games' }) to $(Split-Path -Leaf $dlg.FileName)." 'Good'
}

function Save-AsWebPage {
    $dlg = New-Object Microsoft.Win32.SaveFileDialog
    $dlg.Title = 'Save your shelf as a web page'; $dlg.Filter = 'Web page (*.html)|*.html'; $dlg.DefaultExt = '.html'
    $dlg.FileName = 'Video Games Shelf.html'
    if ($script:Settings.LastFolder -and (Test-Path -LiteralPath $script:Settings.LastFolder)) { $dlg.InitialDirectory = $script:Settings.LastFolder }
    if (-not $dlg.ShowDialog($script:Window)) { return }
    $script:Settings.LastFolder = Split-Path -Parent $dlg.FileName
    Save-WebPageFile $dlg.FileName
    $kb = [Math]::Max(1, [Math]::Round((Get-Item -LiteralPath $dlg.FileName).Length / 1KB))
    Write-AppLog "Saved the web page to $($dlg.FileName) ($kb KB)"
    Set-Status "Saved $(Split-Path -Leaf $dlg.FileName) ($kb KB)." 'Good'
    $pick = Show-AppChoice -Text "Your shelf is saved as one web page file ($kb KB), covers and all:`n`n$($dlg.FileName)`n`nIt opens in any web browser, without the app or the internet.$(if (-not $script:Settings.WebPrices) { ' Prices are left out (Settings can show them).' })" -Buttons @('Open it', 'Show in folder', 'Close') -Title 'Save as web page'
    if ($pick -eq 0) { Start-Process -FilePath $dlg.FileName }
    elseif ($pick -eq 1) { Start-Process -FilePath 'explorer.exe' -ArgumentList "/select,`"$($dlg.FileName)`"" }
}
#endregion SCREEN

# ---------------------------------------------------------------------------
#  Start
# ---------------------------------------------------------------------------
try {
    $window = New-XamlWindow $mainXaml
    $script:Window = $window
    $window.Title = "$script:AppName v$script:AppVersion"   # name and version, so the title bar always shows which build is running
    # Size and place: as it was last time, kept on the screen; 1480 x 980 (or the screen, if smaller) the first time.
    $area = [Windows.SystemParameters]::WorkArea
    $window.Width = [Math]::Min($area.Width, 1480); $window.Height = [Math]::Min($area.Height, 980)
    $saved = @("$($script:Settings.Window)" -split ',' | Where-Object { $_ -ne '' })
    if ($saved.Count -ge 4) {
        try {
            $l = [double]$saved[0]; $tp = [double]$saved[1]; $wd = [double]$saved[2]; $ht = [double]$saved[3]
            $vl = [Windows.SystemParameters]::VirtualScreenLeft; $vt = [Windows.SystemParameters]::VirtualScreenTop
            $vw = [Windows.SystemParameters]::VirtualScreenWidth; $vh = [Windows.SystemParameters]::VirtualScreenHeight
            $wd = [Math]::Max($window.MinWidth, [Math]::Min($wd, $vw)); $ht = [Math]::Max($window.MinHeight, [Math]::Min($ht, $vh))
            if ($l + 120 -gt $vl -and $tp -ge $vt - 10 -and $l + 120 -lt $vl + $vw -and $tp + 60 -lt $vt + $vh) {
                $window.WindowStartupLocation = 'Manual'; $window.Width = $wd; $window.Height = $ht
                $window.Left = [Math]::Min([Math]::Max($l, $vl), $vl + $vw - $wd); $window.Top = [Math]::Min([Math]::Max($tp, $vt), $vt + $vh - $ht)
                if ($saved.Count -ge 5 -and $saved[4] -eq '1') { $window.WindowState = 'Maximized' }
            }
        } catch { Write-AppLog "Saved window place ignored: $($_.Exception.Message)" }
    }
    if ($script:AppIcon) { $window.Icon = $script:AppIcon }
    $ui = @{}
    foreach ($n in 'ImgLogo', 'BtnWeb', 'WebDot', 'WebText', 'BtnAdd', 'AddText', 'BtnConsoles', 'BtnImport', 'BtnExport', 'BtnSavePage', 'BtnSettings', 'BtnHelp', 'BtnAbout',
                   'TxtCounts', 'TxtStatus', 'TabHost', 'CmbSort', 'CmbStatus', 'CmbFormat', 'BtnClearSearch', 'TxtSearch', 'TxtSearchHint', 'TxtSearchHintText', 'LstShelf',
                   'MnuGotIt', 'MnuEdit', 'MnuLend', 'MnuReturned', 'MnuDelete', 'PanelEmpty', 'TxtEmptyHead', 'TxtEmpty', 'BtnEmptyPick', 'BtnEmptyAdd', 'BtnEmptyImport',
                   'PanelDetails', 'DetCoverBox', 'DetPlaceholder', 'DetPlaceholderText', 'DetCover', 'DetCoverBrush', 'DetTitle', 'DetSub', 'DetLent', 'DetLentText',
                   'BtnDetGotIt', 'BtnDetEdit', 'BtnDetLend', 'BtnDetReturned', 'BtnDetDelete', 'DetFacts', 'TxtNoDetails') { $ui[$n] = $window.FindName($n) }
    $script:UI = $ui
    $ui.ImgLogo.Source = Get-AssetImage 'Video-Games-Shelf.png'
    $script:CoverCache = @{}
    $script:CoverQueue = New-Object Collections.Generic.Queue[object]
    $script:SelectedId = ''
    $script:Consoles = New-Object Collections.Generic.List[object]; $script:Games = New-Object Collections.Generic.List[object]; $script:Wish = New-Object Collections.Generic.List[object]
    $script:ConsoleById = @{}

    # Sort and filters, as they were.
    $script:Loading = $true
    $ui.CmbStatus.ItemsSource = @('All statuses') + $script:Statuses + @('Lent out')
    $ui.CmbFormat.ItemsSource = @('All formats') + $script:Formats
    for ($i = 0; $i -lt $ui.CmbSort.Items.Count; $i++) { if ($ui.CmbSort.Items[$i].Tag -eq $script:Settings.Sort) { $ui.CmbSort.SelectedIndex = $i } }
    $ui.CmbStatus.SelectedItem = switch ($script:Settings.StatusFilter) { 'Lent' { 'Lent out' } { $script:Statuses -contains $_ } { $_ } default { 'All statuses' } }
    $ui.CmbFormat.SelectedItem = if ($script:Formats -contains $script:Settings.FormatFilter) { $script:Settings.FormatFilter } else { 'All formats' }
    $script:Loading = $false

    $ui.CmbSort.Add_SelectionChanged({ if ($script:Loading -or -not $ui.CmbSort.SelectedItem) { return }; $script:Settings.Sort = [string]$ui.CmbSort.SelectedItem.Tag; Invoke-Safely { Update-Shelf } })
    $ui.CmbStatus.Add_SelectionChanged({
            if ($script:Loading -or -not $ui.CmbStatus.SelectedItem) { return }
            $v = [string]$ui.CmbStatus.SelectedItem
            $script:Settings.StatusFilter = if ($v -eq 'All statuses') { 'All' } elseif ($v -eq 'Lent out') { 'Lent' } else { $v }
            Invoke-Safely { Update-Shelf }
        })
    $ui.CmbFormat.Add_SelectionChanged({
            if ($script:Loading -or -not $ui.CmbFormat.SelectedItem) { return }
            $v = [string]$ui.CmbFormat.SelectedItem
            $script:Settings.FormatFilter = if ($v -eq 'All formats') { 'All' } else { $v }
            Invoke-Safely { Update-Shelf }
        })
    $ui.TxtSearch.Add_TextChanged({
            $ui.BtnClearSearch.IsEnabled = [bool]$ui.TxtSearch.Text
            $ui.TxtSearchHint.Visibility = if ($ui.TxtSearch.Text) { 'Collapsed' } else { 'Visible' }
            Invoke-Safely { Update-Shelf }
        })
    $ui.TxtSearch.Add_PreviewKeyDown({ param($s, $e) if ($e.Key -eq 'Escape' -and $ui.TxtSearch.Text) { $e.Handled = $true; $ui.TxtSearch.Clear() } })
    $ui.BtnClearSearch.Add_Click({ $ui.TxtSearch.Clear(); [void]$ui.TxtSearch.Focus() })

    # The shelf: click for details, double-click or Enter to edit, Delete to delete, right-click for the menu.
    $ui.LstShelf.Add_SelectionChanged({
            if ($script:ShelfLoading -or -not $ui.LstShelf.SelectedItem) { return }
            $script:SelectedId = $ui.LstShelf.SelectedItem.Id
            Invoke-Safely { Show-Details }
        })
    $ui.LstShelf.Add_MouseDoubleClick({
            param($s, $e)
            $o = $e.OriginalSource
            while ($o -and -not ($o -is [Windows.Controls.ListBoxItem])) { $o = [Windows.Media.VisualTreeHelper]::GetParent($o) }
            if ($o) { Invoke-Safely { Invoke-Edit } }
        })
    $ui.LstShelf.Add_PreviewKeyDown({
            param($s, $e)
            if (-not $ui.LstShelf.SelectedItem) { return }
            if ($e.Key -eq 'Return') { $e.Handled = $true; Invoke-Safely { Invoke-Edit } }
            elseif ($e.Key -eq 'Delete') { $e.Handled = $true; Invoke-Safely { Remove-ShelfItem } }
        })
    $ui.LstShelf.Add_PreviewMouseRightButtonDown({
            param($s, $e)
            $o = $e.OriginalSource
            while ($o -and -not ($o -is [Windows.Controls.ListBoxItem])) { $o = [Windows.Media.VisualTreeHelper]::GetParent($o) }
            if ($o) { $o.IsSelected = $true }
        })
    $ui.LstShelf.Add_ContextMenuOpening({
            param($s, $e)
            $hit = Find-Item $script:SelectedId
            if (-not $hit -or -not $ui.LstShelf.SelectedItem) { $e.Handled = $true; return }
            $wish = $hit.Kind -eq 'Wish'
            $ui.MnuGotIt.Visibility = if ($wish) { 'Visible' } else { 'Collapsed' }
            $ui.MnuLend.Visibility = if (-not $wish -and -not $hit.Item.LentTo) { 'Visible' } else { 'Collapsed' }
            $ui.MnuReturned.Visibility = if (-not $wish -and $hit.Item.LentTo) { 'Visible' } else { 'Collapsed' }
        })
    $ui.MnuGotIt.Add_Click({ Invoke-Safely { Invoke-GotIt } })
    $ui.MnuEdit.Add_Click({ Invoke-Safely { Invoke-Edit } })
    $ui.MnuLend.Add_Click({ Invoke-Safely { Show-Lend (Find-Item $script:SelectedId).Item } })
    $ui.MnuReturned.Add_Click({ Invoke-Safely { Set-Returned } })
    $ui.MnuDelete.Add_Click({ Invoke-Safely { Remove-ShelfItem } })

    # Details buttons, and dropping a picture on the cover.
    $ui.BtnDetGotIt.Add_Click({ Invoke-Safely { Invoke-GotIt } })
    $ui.BtnDetEdit.Add_Click({ Invoke-Safely { Invoke-Edit } })
    $ui.BtnDetLend.Add_Click({ Invoke-Safely { Show-Lend (Find-Item $script:SelectedId).Item } })
    $ui.BtnDetReturned.Add_Click({ Invoke-Safely { Set-Returned } })
    $ui.BtnDetDelete.Add_Click({ Invoke-Safely { Remove-ShelfItem } })
    $ui.DetCoverBox.Add_DragOver({ param($s, $e) $e.Effects = 'Copy'; $e.Handled = $true })
    $ui.DetCoverBox.Add_Drop({
            param($s, $e)
            $e.Handled = $true
            Invoke-Safely {
                $hit = Find-Item $script:SelectedId
                if (-not $hit -or $hit.Kind -ne 'Game') { return }
                $pic = Get-DroppedPicture $e.Data
                if (-not $pic) { Set-Status 'That isn''t a picture the app can read.' 'Bad'; return }
                $hit.Item.Cover = Save-CoverPicture $pic $hit.Item.Id
                Save-Shelf; Update-Everything
                Set-Status "New cover for $($hit.Item.Title)." 'Good'
            }
        })

    # Top and bottom buttons.
    $ui.BtnAdd.Add_Click({ Invoke-Safely { Invoke-Add } })
    $ui.BtnWeb.Add_Click({ Invoke-Safely { Show-WebWindow; Update-WebButton } })
    $ui.BtnConsoles.Add_Click({ Invoke-Safely { Show-Consoles } })
    $ui.BtnImport.Add_Click({ Invoke-Safely { Show-Import } })
    $ui.BtnExport.Add_Click({ Invoke-Safely { Export-Current } })
    $ui.BtnSavePage.Add_Click({ Invoke-Safely { Save-AsWebPage } })
    $ui.BtnSettings.Add_Click({ Invoke-Safely { Show-Settings } })
    $ui.BtnHelp.Add_Click({ Show-Help })
    $ui.BtnAbout.Add_Click({ Show-About -Owner $window })
    $ui.BtnEmptyPick.Add_Click({ Invoke-Safely { if (Show-ConsolePicker) { Update-Everything; Set-Status 'Consoles added. Now add your games.' 'Good' } } })
    $ui.BtnEmptyAdd.Add_Click({ Invoke-Safely { Invoke-Add } })
    $ui.BtnEmptyImport.Add_Click({ Invoke-Safely { Show-Import } })

    # Keys: Ctrl+N add, Ctrl+F search, F1 Help.
    $window.Add_PreviewKeyDown({
            param($s, $e)
            if ($e.Key -eq 'F1') { $e.Handled = $true; Show-Help; return }
            if ([Windows.Input.Keyboard]::Modifiers -eq [Windows.Input.ModifierKeys]::Control) {
                if ($e.Key -eq 'N') { $e.Handled = $true; Invoke-Safely { Invoke-Add } }
                elseif ($e.Key -eq 'F') { $e.Handled = $true; [void]$ui.TxtSearch.Focus(); $ui.TxtSearch.SelectAll() }
            }
        })

    $coverTimer = New-Object Windows.Threading.DispatcherTimer
    $coverTimer.Interval = [TimeSpan]::FromMilliseconds(40)
    $coverTimer.Add_Tick({ try { Show-NextCovers } catch { Write-AppLog "Covers: $($_.Exception.Message)" } })

    $window.Add_ContentRendered({
            Invoke-Safely {
                Backup-Shelf
                try { Import-Shelf }
                catch {
                    # A damaged shelf.json is put aside (never overwritten) and the app starts with an empty shelf.
                    $aside = Join-Path $script:DataDir ('shelf-damaged-{0}.json' -f (Get-Date).ToString('yyyyMMdd-HHmmss'))
                    Write-AppLog "shelf.json couldn't be read ($($_.Exception.Message)); moved to $aside"
                    Move-Item -LiteralPath $script:ShelfPath -Destination $aside -Force
                    $script:Consoles = New-Object Collections.Generic.List[object]; $script:Games = New-Object Collections.Generic.List[object]; $script:Wish = New-Object Collections.Generic.List[object]
                    Update-ConsoleIndex
                    [void](Show-AppMessage "Your shelf file couldn't be read, so it has been put aside as:`n`n$aside`n`nThe Backups folder in $script:DataDir has copies from earlier starts: Help (YOUR DATA AND BACKUPS) says how to put one back.")
                }
                Clear-UnusedCovers
                Update-Everything
                $coverTimer.Start()
                if ($script:Settings.WebAtStart) {
                    $err = Start-WebPage
                    if ($err) { Set-Status $err 'Bad' } else { Set-Status "The web page is on: $((Get-WebAddress)[0])" 'Good' }
                }
                Update-WebButton
                if ($env:VGS_TEST_HOOK) { . $env:VGS_TEST_HOOK }
            }
        })
    $window.Add_Closing({
            $b = $window.RestoreBounds
            if ($b.Width -gt 0 -and $b.Height -gt 0) {
                $script:Settings.Window = '{0},{1},{2},{3},{4}' -f [int]$b.Left, [int]$b.Top, [int]$b.Width, [int]$b.Height, $(if ($window.WindowState -eq 'Maximized') { 1 } else { 0 })
            }
            Save-AppSetting
            try { Stop-WebPage } catch { Write-Verbose 'web' }
        })
    Write-AppLog "Started v$script:AppVersion from $script:ProgramDir"
    [void]$window.ShowDialog()
} catch {
    $inner = $_.Exception.InnerException
    $where = if ($inner -and $inner.ErrorRecord) { $inner.ErrorRecord.InvocationInfo.PositionMessage + ' ' + $inner.ErrorRecord.ScriptStackTrace } else { $_.InvocationInfo.PositionMessage }
    Write-AppLog "Error: $($_.Exception.Message) $where"
    [void](Show-AppMessage "$script:AppName couldn't start:`n`n$($_.Exception.Message)`n`nDetails are in $script:LogPath" -Owner $null)
    exit 1
}
