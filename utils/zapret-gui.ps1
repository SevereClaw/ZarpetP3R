# ZAPRET // P5R-style control panel for zapret-discord-youtube
# Launch via service-gui.bat (requests admin rights).
# Original visual design inspired by stylish red/black/white JRPG menus.

param(
    [switch]$Updated,
    [switch]$RolledBack,   # restarted after a rollback to the previous version
    [string]$ResumeService = '',
    [string]$ResumeManual = '',
    [switch]$Tray,
    [switch]$SelfTest   # CI: build the whole UI, walk every section, exit without showing it
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------- bootstrap
function MM([string]$t) { if ($env:ZP3R_MEM) { $p=[Diagnostics.Process]::GetCurrentProcess(); $h0=[GC]::GetTotalMemory($false)/1MB; [IO.File]::AppendAllText($env:ZP3R_MEM, ("{0,-22} private {1,4:N0} ws {2,4:N0} heap {3,4:N0} g0 {4} g1 {5} g2 {6}`r`n" -f $t,($p.PrivateMemorySize64/1MB),($p.WorkingSet64/1MB),$h0,[GC]::CollectionCount(0),[GC]::CollectionCount(1),[GC]::CollectionCount(2))) } }
MM 'start'
$Root  = Split-Path -Parent (Split-Path -Parent $PSCommandPath)
$Bin   = Join-Path $Root 'bin'
$Lists = Join-Path $Root 'lists'
$Utils = Join-Path $Root 'utils'
$ServiceBat = Join-Path $Root 'service.bat'
$GuiLastFile = Join-Path $Utils 'gui_last_strategy.txt'

# Already running (e.g. in the tray)? Ask that copy to show its window and quit.
if (-not $Updated -and -not $RolledBack -and -not $ResumeService -and -not $ResumeManual -and -not $SelfTest) {
    try {
        $showEv = [Threading.EventWaitHandle]::OpenExisting('Local\ZarpetP3R-Show', [Security.AccessControl.EventWaitHandleRights]'Modify, Synchronize')
        if (-not $Tray) { [void]$showEv.Set() }
        $showEv.Dispose()
        exit
    } catch { }
}

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $SelfTest -and -not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $argLine = '-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "' + $PSCommandPath + '"'
    if ($Updated) { $argLine += ' -Updated' }
    if ($RolledBack) { $argLine += ' -RolledBack' }
    if ($ResumeService) { $argLine += ' -ResumeService "' + $ResumeService + '"' }
    if ($ResumeManual) { $argLine += ' -ResumeManual "' + $ResumeManual + '"' }
    if ($Tray) { $argLine += ' -Tray' }
    try { Start-Process -FilePath 'powershell.exe' -ArgumentList $argLine -Verb RunAs | Out-Null } catch { }
    exit
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
# Own taskbar button and icon instead of grouping under powershell.exe
try {
    Add-Type -Namespace ZarpetP3R -Name Shell -MemberDefinition @"
[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string id);
[DllImport("kernel32.dll")] static extern IntPtr GetCurrentProcess();
[DllImport("kernel32.dll")] static extern bool SetProcessWorkingSetSize(IntPtr process, IntPtr min, IntPtr max);
[DllImport("iphlpapi.dll")] static extern int GetIpForwardTable(byte[] table, ref int size, bool order);
static int changes;
public static void ReleaseMemory() {
    System.Runtime.GCSettings.LargeObjectHeapCompactionMode = System.Runtime.GCLargeObjectHeapCompactionMode.CompactOnce;
    GC.Collect(); GC.WaitForPendingFinalizers(); GC.Collect();
    SetProcessWorkingSetSize(GetCurrentProcess(), new IntPtr(-1), new IntPtr(-1));
}
public static void WatchNetwork() {
    System.Net.NetworkInformation.NetworkChange.NetworkAddressChanged += delegate { System.Threading.Interlocked.Increment(ref changes); };
}
// changes when an address, a default route or one of the watched processes appears or goes away
public static string NetStamp(string[] processes) {
    var sb = new System.Text.StringBuilder(changes.ToString());
    int size = 0;
    GetIpForwardTable(null, ref size, false);
    byte[] t = new byte[size + 1120]; size = t.Length;
    if (GetIpForwardTable(t, ref size, false) == 0) {
        int n = BitConverter.ToInt32(t, 0);
        for (int i = 0, o = 4; i < n; i++, o += 56) {
            uint dest = BitConverter.ToUInt32(t, o), mask = BitConverter.ToUInt32(t, o + 4);
            if ((dest == 0 && (mask == 0 || mask == 0x80)) || (dest == 0x80 && mask == 0x80))
                sb.Append('|').Append(dest).Append('/').Append(mask).Append('>').Append(BitConverter.ToUInt32(t, o + 12)).Append('@').Append(BitConverter.ToUInt32(t, o + 16));
        }
    }
    var want = new System.Collections.Generic.HashSet<string>(processes ?? new string[0], StringComparer.OrdinalIgnoreCase);
    var found = new System.Collections.Generic.SortedSet<string>();
    foreach (var p in System.Diagnostics.Process.GetProcesses()) { if (want.Contains(p.ProcessName)) found.Add(p.ProcessName); p.Dispose(); }
    foreach (string f in found) sb.Append('|').Append(f);
    return sb.ToString();
}
"@
    [void][ZarpetP3R.Shell]::SetCurrentProcessExplicitAppUserModelID('SevereClaw.ZarpetP3R')
} catch { }

# Flat shapes need no GPU, and the graphics driver takes tens of megabytes in every process that uses it
[System.Windows.Media.RenderOptions]::ProcessRenderMode = [System.Windows.Interop.RenderMode]::SoftwareOnly

function Show-FatalError([string]$msg) {
    [System.Windows.MessageBox]::Show($msg, 'ZAPRET GUI', 'OK', 'Error') | Out-Null
}

if (-not (Test-Path -LiteralPath (Join-Path $Bin 'winws2.exe'))) {
    Show-FatalError "Не найден bin\winws2.exe.`nРаспакуйте архив целиком и запустите service-gui.bat из папки zapret."
    exit 1
}

$LocalVersion = '?'
try {
    $m = Select-String -LiteralPath $ServiceBat -Pattern 'set "LOCAL_VERSION=([^"]+)"' | Select-Object -First 1
    if ($m) { $LocalVersion = $m.Matches[0].Groups[1].Value }
} catch { }

$UpdaterLib = Join-Path $Utils 'updater.ps1'
if (-not (Test-Path -LiteralPath $UpdaterLib)) {
    Show-FatalError "Не найден utils\updater.ps1. Распакуйте архив целиком."
    exit 1
}
. $UpdaterLib -LibraryOnly
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
# tells the background updater that the GUI is open (it then leaves updates to us)
$script:GuiMutex = $null
$script:ShowEvent = $null
try {
    $created = $false
    $script:GuiMutex = [System.Threading.Mutex]::new($false, $ZUpdMutex, [ref]$created)
    if (-not $created -and -not $Updated -and -not $RolledBack -and -not $ResumeService -and -not $ResumeManual -and -not $SelfTest) {
        # another elevated copy is running: bring it up and leave
        try { $e = [Threading.EventWaitHandle]::OpenExisting('Local\ZarpetP3R-Show'); if (-not $Tray) { [void]$e.Set() }; $e.Dispose() } catch { }
        exit
    }
} catch { }
try {
    # the user (non-elevated) may signal this event: second launch = show the window
    $evSec = New-Object System.Security.AccessControl.EventWaitHandleSecurity
    foreach ($sid in @([Security.Principal.WindowsIdentity]::GetCurrent().User,
                       (New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')),
                       (New-Object Security.Principal.SecurityIdentifier('S-1-5-4')))) {
        $evSec.AddAccessRule((New-Object System.Security.AccessControl.EventWaitHandleAccessRule($sid, 'Modify, Synchronize', 'Allow')))
    }
    $evNew = $false
    $script:ShowEvent = [Threading.EventWaitHandle]::new($false, [Threading.EventResetMode]::AutoReset, 'Local\ZarpetP3R-Show', [ref]$evNew, $evSec)
} catch {
    try { $script:ShowEvent = New-Object Threading.EventWaitHandle($false, [Threading.EventResetMode]::AutoReset, 'Local\ZarpetP3R-Show') } catch { }
}

$AutoTuneLib = Join-Path $Utils 'autotune.ps1'
if (-not (Test-Path -LiteralPath $AutoTuneLib)) {
    Show-FatalError "Не найден utils\autotune.ps1. Распакуйте архив целиком."
    exit 1
}
. $AutoTuneLib
MM 'libs, wpf'

# ---------------------------------------------------------------- XAML
$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="ZAPRET // CONTROL" Width="1180" Height="720"
        WindowStyle="None" ResizeMode="NoResize" WindowStartupLocation="CenterScreen"
        Background="#0B0B0B" FontFamily="Segoe UI" UseLayoutRounding="True" SnapsToDevicePixels="True">
  <Window.Resources>
    <SolidColorBrush x:Key="Red" Color="#E1121A"/>
    <SolidColorBrush x:Key="Ink" Color="#0B0B0B"/>
    <SolidColorBrush x:Key="Paper" Color="#F5F3EE"/>

    <DrawingBrush x:Key="HalftoneDark" TileMode="Tile" Viewport="0,0,12,12" ViewportUnits="Absolute">
      <DrawingBrush.Drawing>
        <DrawingGroup>
          <GeometryDrawing Brush="Transparent"><GeometryDrawing.Geometry><RectangleGeometry Rect="0,0,12,12"/></GeometryDrawing.Geometry></GeometryDrawing>
          <GeometryDrawing Brush="#38000000"><GeometryDrawing.Geometry><EllipseGeometry Center="6,6" RadiusX="2.3" RadiusY="2.3"/></GeometryDrawing.Geometry></GeometryDrawing>
        </DrawingGroup>
      </DrawingBrush.Drawing>
    </DrawingBrush>
    <DrawingBrush x:Key="HalftoneRed" TileMode="Tile" Viewport="0,0,10,10" ViewportUnits="Absolute">
      <DrawingBrush.Drawing>
        <DrawingGroup>
          <GeometryDrawing Brush="Transparent"><GeometryDrawing.Geometry><RectangleGeometry Rect="0,0,10,10"/></GeometryDrawing.Geometry></GeometryDrawing>
          <GeometryDrawing Brush="#40E1121A"><GeometryDrawing.Geometry><EllipseGeometry Center="5,5" RadiusX="1.6" RadiusY="1.6"/></GeometryDrawing.Geometry></GeometryDrawing>
        </DrawingGroup>
      </DrawingBrush.Drawing>
    </DrawingBrush>

    <!-- Main menu entries -->
    <Style x:Key="P5Menu" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#F5F3EE"/>
      <Setter Property="FontFamily" Value="Arial Black"/>
      <Setter Property="FontSize" Value="27"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="HorizontalAlignment" Value="Left"/>
      <Setter Property="GroupName" Value="Nav"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="RenderTransformOrigin" Value="0,0.5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Grid Background="Transparent" Height="51">
              <Polygon x:Name="Shadow" Points="0.03,0.12 1,0 0.96,1 0,0.88" Stretch="Fill" Fill="#0B0B0B" Opacity="0" Margin="12,9,-14,-7"/>
              <Polygon x:Name="Slab" Points="0.03,0.12 1,0 0.96,1 0,0.88" Stretch="Fill" Fill="#F5F3EE" Opacity="0"/>
              <StackPanel Orientation="Horizontal" Margin="22,0,26,0" VerticalAlignment="Center">
                <Grid>
                  <TextBlock x:Name="Back" Text="{Binding Content, RelativeSource={RelativeSource TemplatedParent}}" Foreground="#0B0B0B">
                    <TextBlock.RenderTransform><TranslateTransform X="3" Y="3"/></TextBlock.RenderTransform>
                  </TextBlock>
                  <TextBlock x:Name="Front" Text="{Binding Content, RelativeSource={RelativeSource TemplatedParent}}" Foreground="{TemplateBinding Foreground}"/>
                </Grid>
                <TextBlock x:Name="Sub" Text="{Binding Tag, RelativeSource={RelativeSource TemplatedParent}}" FontFamily="Arial Black" FontSize="11"
                           Foreground="#0B0B0B" VerticalAlignment="Bottom" Margin="10,0,0,7"/>
              </StackPanel>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Slab" Property="Opacity" Value="1"/>
                <Setter TargetName="Slab" Property="Fill" Value="#0B0B0B"/>
                <Setter TargetName="Back" Property="Foreground" Value="#E1121A"/>
                <Setter TargetName="Sub" Property="Foreground" Value="#E1121A"/>
              </Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Slab" Property="Opacity" Value="1"/>
                <Setter TargetName="Slab" Property="Fill" Value="#F5F3EE"/>
                <Setter TargetName="Shadow" Property="Opacity" Value="1"/>
                <Setter TargetName="Front" Property="Foreground" Value="#0B0B0B"/>
                <Setter TargetName="Back" Property="Foreground" Value="#E1121A"/>
                <Setter TargetName="Sub" Property="Foreground" Value="#E1121A"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- Buttons: Background = face, BorderBrush = shadow -->
    <Style x:Key="P5Btn" TargetType="Button">
      <Setter Property="Foreground" Value="#F5F3EE"/>
      <Setter Property="Background" Value="#0B0B0B"/>
      <Setter Property="BorderBrush" Value="#E1121A"/>
      <Setter Property="FontFamily" Value="Arial Black"/>
      <Setter Property="FontSize" Value="16"/>
      <Setter Property="Height" Value="46"/>
      <Setter Property="Margin" Value="0,5,8,7"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid x:Name="Root" Background="Transparent">
              <Polygon x:Name="Shadow" Points="0.03,0 1,0.1 0.97,1 0,0.88" Stretch="Fill" Fill="{TemplateBinding BorderBrush}" Margin="5,5,-5,-5"/>
              <Polygon x:Name="Face" Points="0.03,0 1,0.1 0.97,1 0,0.88" Stretch="Fill" Fill="{TemplateBinding Background}"/>
              <Viewbox Stretch="Uniform" StretchDirection="DownOnly" Margin="14,0" VerticalAlignment="Center">
                <ContentPresenter x:Name="Cp" HorizontalAlignment="Center" VerticalAlignment="Center"
                                  TextElement.Foreground="{TemplateBinding Foreground}"/>
              </Viewbox>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Face" Property="Fill" Value="#F5F3EE"/>
                <Setter TargetName="Face" Property="Stroke" Value="#0B0B0B"/>
                <Setter TargetName="Face" Property="StrokeThickness" Value="2"/>
                <Setter TargetName="Shadow" Property="Fill" Value="#E1121A"/>
                <Setter TargetName="Cp" Property="TextElement.Foreground" Value="#0B0B0B"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="Root" Property="Margin" Value="4,4,-4,-4"/>
                <Setter TargetName="Shadow" Property="Margin" Value="1,1,-1,-1"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="Root" Property="Opacity" Value="0.35"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="P5BtnRed" TargetType="Button" BasedOn="{StaticResource P5Btn}">
      <Setter Property="Background" Value="#E1121A"/>
      <Setter Property="BorderBrush" Value="#0B0B0B"/>
    </Style>

    <!-- Segment chips -->
    <Style x:Key="P5Chip" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#0B0B0B"/>
      <Setter Property="FontFamily" Value="Arial Black"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Height" Value="34"/>
      <Setter Property="MinWidth" Value="84"/>
      <Setter Property="Margin" Value="0,4,8,4"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Grid Background="Transparent">
              <Polygon x:Name="Shadow" Points="0.06,0 1,0 0.94,1 0,1" Stretch="Fill" Fill="#E1121A" Margin="4,4,-4,-4" Opacity="0"/>
              <Polygon x:Name="Face" Points="0.06,0 1,0 0.94,1 0,1" Stretch="Fill" Fill="Transparent" Stroke="#0B0B0B" StrokeThickness="2"/>
              <ContentPresenter x:Name="Cp" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="16,0"
                                TextElement.Foreground="{TemplateBinding Foreground}"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Face" Property="Fill" Value="#22E1121A"/>
              </Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Face" Property="Fill" Value="#0B0B0B"/>
                <Setter TargetName="Shadow" Property="Opacity" Value="1"/>
                <Setter TargetName="Cp" Property="TextElement.Foreground" Value="#F5F3EE"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="P5Check" TargetType="CheckBox">
      <Setter Property="Foreground" Value="#0B0B0B"/>
      <Setter Property="FontFamily" Value="Arial Black"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="Height" Value="34"/>
      <Setter Property="MinWidth" Value="84"/>
      <Setter Property="Margin" Value="0,4,8,4"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Grid Background="Transparent">
              <Polygon x:Name="Shadow" Points="0.06,0 1,0 0.94,1 0,1" Stretch="Fill" Fill="#E1121A" Margin="4,4,-4,-4" Opacity="0"/>
              <Polygon x:Name="Face" Points="0.06,0 1,0 0.94,1 0,1" Stretch="Fill" Fill="Transparent" Stroke="#0B0B0B" StrokeThickness="2"/>
              <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="14,0">
                <TextBlock x:Name="Mark" Text="✓ " FontFamily="Segoe UI Symbol" FontSize="13" Foreground="#E1121A" Visibility="Collapsed"/>
                <ContentPresenter x:Name="Cp" TextElement.Foreground="{TemplateBinding Foreground}"/>
              </StackPanel>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Face" Property="Fill" Value="#22E1121A"/>
              </Trigger>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Face" Property="Fill" Value="#0B0B0B"/>
                <Setter TargetName="Shadow" Property="Opacity" Value="1"/>
                <Setter TargetName="Mark" Property="Visibility" Value="Visible"/>
                <Setter TargetName="Cp" Property="TextElement.Foreground" Value="#F5F3EE"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter Property="Opacity" Value="0.4"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- Group label: white text on black slanted tag -->
    <Style x:Key="P5Label" TargetType="Border">
      <Setter Property="Background" Value="#0B0B0B"/>
      <Setter Property="Padding" Value="12,3,16,3"/>
      <Setter Property="HorizontalAlignment" Value="Left"/>
      <Setter Property="Margin" Value="0,14,0,4"/>
      <Setter Property="RenderTransform"><Setter.Value><SkewTransform AngleX="-12"/></Setter.Value></Setter>
    </Style>
    <Style x:Key="P5LabelText" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#F5F3EE"/>
      <Setter Property="FontFamily" Value="Arial Black"/>
      <Setter Property="FontSize" Value="15"/>
    </Style>
    <Style x:Key="Hint" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#55524D"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
      <Setter Property="Margin" Value="0,2,0,2"/>
    </Style>

    <Style x:Key="P5Text" TargetType="TextBox">
      <Setter Property="FontFamily" Value="Consolas"/>
      <Setter Property="FontSize" Value="15"/>
      <Setter Property="Foreground" Value="#0B0B0B"/>
      <Setter Property="Background" Value="#E6E3DC"/>
      <Setter Property="BorderBrush" Value="#0B0B0B"/>
      <Setter Property="BorderThickness" Value="0,0,0,3"/>
      <Setter Property="Padding" Value="8,5"/>
      <Setter Property="Margin" Value="0,4,12,4"/>
      <Setter Property="CaretBrush" Value="#E1121A"/>
      <Setter Property="SelectionBrush" Value="#E1121A"/>
    </Style>

    <!-- Strategy list -->
    <Style x:Key="P5ListItem" TargetType="ListBoxItem">
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ListBoxItem">
            <Grid Height="38" Margin="0,1,10,1" Background="Transparent">
              <Polygon x:Name="Bg" Points="0.012,0 1,0 0.988,1 0,1" Stretch="Fill" Fill="Transparent"/>
              <Polygon x:Name="Tab" Points="0,0 1,0 0.45,1 0,1" Stretch="Fill" Fill="#E1121A" Width="16" HorizontalAlignment="Left" Opacity="0"/>
              <ContentPresenter x:Name="Cp" Margin="24,0,10,0" VerticalAlignment="Center"
                                TextElement.Foreground="#0B0B0B" TextElement.FontSize="16" TextElement.FontWeight="Bold"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="Bg" Property="Fill" Value="#1F0B0B0B"/>
                <Setter TargetName="Tab" Property="Opacity" Value="0.6"/>
              </Trigger>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="Bg" Property="Fill" Value="#0B0B0B"/>
                <Setter TargetName="Tab" Property="Opacity" Value="1"/>
                <Setter TargetName="Cp" Property="TextElement.Foreground" Value="#F5F3EE"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- ComboBox -->
    <Style x:Key="P5ComboItem" TargetType="ComboBoxItem">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBoxItem">
            <Border x:Name="Bd" Background="Transparent" Padding="12,6">
              <ContentPresenter TextElement.Foreground="#F5F3EE"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="Bd" Property="Background" Value="#E1121A"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="P5Combo" TargetType="ComboBox">
      <Setter Property="Height" Value="38"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="FontWeight" Value="Bold"/>
      <Setter Property="Margin" Value="0,4,12,4"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="ItemContainerStyle" Value="{StaticResource P5ComboItem}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBox">
            <Grid>
              <ToggleButton Focusable="False" ClickMode="Press"
                            IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
                <ToggleButton.Template>
                  <ControlTemplate TargetType="ToggleButton">
                    <Grid Background="Transparent">
                      <Polygon x:Name="Bg" Points="0.02,0 1,0 0.98,1 0,1" Stretch="Fill" Fill="#0B0B0B"/>
                      <Path Data="M0,0 L12,0 L6,8 Z" Fill="#E1121A" HorizontalAlignment="Right" VerticalAlignment="Center" Margin="0,0,16,0"/>
                    </Grid>
                    <ControlTemplate.Triggers>
                      <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bg" Property="Fill" Value="#2A2A2A"/></Trigger>
                    </ControlTemplate.Triggers>
                  </ControlTemplate>
                </ToggleButton.Template>
              </ToggleButton>
              <ContentPresenter IsHitTestVisible="False" Content="{TemplateBinding SelectionBoxItem}" Margin="16,0,40,0"
                                VerticalAlignment="Center" HorizontalAlignment="Left" TextElement.Foreground="#F5F3EE"/>
              <Popup IsOpen="{TemplateBinding IsDropDownOpen}" Placement="Bottom" AllowsTransparency="True" Focusable="False" PopupAnimation="Slide">
                <Border Background="#0B0B0B" BorderBrush="#E1121A" BorderThickness="0,0,0,4" MaxHeight="280"
                        MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
                  <ScrollViewer VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                    <ItemsPresenter/>
                  </ScrollViewer>
                </Border>
              </Popup>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <!-- Thin red scrollbars -->
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="8"/>
      <Setter Property="MinWidth" Value="8"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Track x:Name="PART_Track" IsDirectionReversed="True">
              <Track.Thumb>
                <Thumb>
                  <Thumb.Template>
                    <ControlTemplate TargetType="Thumb"><Rectangle Fill="#E1121A" Margin="1,0"/></ControlTemplate>
                  </Thumb.Template>
                </Thumb>
              </Track.Thumb>
            </Track>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
      <Style.Triggers>
        <Trigger Property="Orientation" Value="Horizontal">
          <Setter Property="Width" Value="Auto"/>
          <Setter Property="MinWidth" Value="0"/>
          <Setter Property="Height" Value="8"/>
          <Setter Property="Template">
            <Setter.Value>
              <ControlTemplate TargetType="ScrollBar">
                <Track x:Name="PART_Track" IsDirectionReversed="False">
                  <Track.Thumb>
                    <Thumb>
                      <Thumb.Template>
                        <ControlTemplate TargetType="Thumb"><Rectangle Fill="#E1121A" Margin="0,1"/></ControlTemplate>
                      </Thumb.Template>
                    </Thumb>
                  </Track.Thumb>
                </Track>
              </ControlTemplate>
            </Setter.Value>
          </Setter>
        </Trigger>
      </Style.Triggers>
    </Style>

    <Style x:Key="WinBtn" TargetType="Button">
      <Setter Property="Width" Value="46"/>
      <Setter Property="Height" Value="34"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid x:Name="G" Background="Transparent">
              <TextBlock x:Name="T" Text="{Binding Content, RelativeSource={RelativeSource TemplatedParent}}" FontFamily="Arial Black"
                         FontSize="16" Foreground="#0B0B0B" HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="G" Property="Background" Value="#0B0B0B"/>
                <Setter TargetName="T" Property="Foreground" Value="#E1121A"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Grid x:Name="RootGrid" ClipToBounds="True">
    <!-- ============ BACKGROUND ============ -->
    <Rectangle Fill="{StaticResource HalftoneRed}" Opacity="0.55"/>
    <Canvas IsHitTestVisible="False">
      <TextBlock Canvas.Left="610" Canvas.Top="120" Text="DPI" FontFamily="Impact" FontSize="380" Foreground="#0DFFFFFF">
        <TextBlock.RenderTransform><RotateTransform Angle="-12"/></TextBlock.RenderTransform>
      </TextBlock>
      <Polygon Points="0,0 560,0 400,720 0,720" Fill="#E1121A"/>
      <Polygon Points="0,0 560,0 400,720 0,720" Fill="{StaticResource HalftoneDark}"/>
      <Polygon Points="586,0 604,0 444,720 426,720" Fill="#E1121A"/>
      <Polygon Points="0,600 260,520 120,720 0,720" Fill="#0B0B0B"/>
      <Polygon Points="0,640 210,575 140,720" Fill="#E1121A" Opacity="0.9"/>
      <Polygon Points="1180,0 1180,150 960,0" Fill="#F5F3EE"/>
      <Polygon Points="1180,150 1180,175 925,0 960,0" Fill="#E1121A"/>
      <Polygon Points="1180,720 1180,590 1020,720" Fill="#E1121A"/>
      <Polygon Points="470,40 520,28 506,60" Fill="#F5F3EE"/>
      <Polygon Points="380,610 430,590 410,640" Fill="#F5F3EE"/>
    </Canvas>

    <!-- ============ LAYOUT ============ -->
    <Grid Margin="0,0,0,56">
      <Grid.ColumnDefinitions>
        <ColumnDefinition Width="430"/>
        <ColumnDefinition Width="*"/>
      </Grid.ColumnDefinitions>

      <!-- LEFT: logo + menu -->
      <StackPanel Grid.Column="0" Margin="28,26,0,0">
        <StackPanel Orientation="Horizontal" HorizontalAlignment="Left">
          <StackPanel.RenderTransform><RotateTransform Angle="-5"/></StackPanel.RenderTransform>
          <Border Background="#F5F3EE" Padding="8,0,8,2" Margin="0,8,3,0">
            <Border.RenderTransform><RotateTransform Angle="-8"/></Border.RenderTransform>
            <TextBlock Text="Z" FontFamily="Impact" FontSize="54" Foreground="#0B0B0B"/>
          </Border>
          <Border Background="#0B0B0B" Padding="9,0,9,0" Margin="0,0,3,0">
            <Border.RenderTransform><RotateTransform Angle="6"/></Border.RenderTransform>
            <TextBlock Text="A" FontFamily="Georgia" FontWeight="Bold" FontSize="58" Foreground="#F5F3EE"/>
          </Border>
          <Border Background="#F5F3EE" Padding="6,0,6,0" Margin="0,14,3,0">
            <Border.RenderTransform><RotateTransform Angle="-3"/></Border.RenderTransform>
            <TextBlock Text="P" FontFamily="Courier New" FontWeight="Bold" FontSize="52" Foreground="#E1121A"/>
          </Border>
          <Border Background="#0B0B0B" Padding="7,0,7,0" Margin="0,4,3,0" BorderBrush="#F5F3EE" BorderThickness="3">
            <Border.RenderTransform><RotateTransform Angle="9"/></Border.RenderTransform>
            <TextBlock Text="R" FontFamily="Arial Black" FontSize="50" Foreground="#F5F3EE"/>
          </Border>
          <Border Background="#F5F3EE" Padding="8,0,8,0" Margin="0,10,3,0">
            <Border.RenderTransform><RotateTransform Angle="-10"/></Border.RenderTransform>
            <TextBlock Text="E" FontFamily="Times New Roman" FontWeight="Bold" FontSize="60" Foreground="#0B0B0B"/>
          </Border>
          <Border Background="#0B0B0B" Padding="7,0,7,0" Margin="0,2,0,0">
            <Border.RenderTransform><RotateTransform Angle="4"/></Border.RenderTransform>
            <TextBlock Text="T" FontFamily="Impact" FontSize="60" Foreground="#E1121A"/>
          </Border>
        </StackPanel>
        <Border Background="#0B0B0B" HorizontalAlignment="Left" Padding="14,4,22,4" Margin="18,14,0,0">
          <Border.RenderTransform><SkewTransform AngleX="-14"/></Border.RenderTransform>
          <TextBlock x:Name="LogoSub" Text="DPI BYPASS // DISCORD · YOUTUBE" FontFamily="Arial Black" FontSize="12" Foreground="#F5F3EE"/>
        </Border>

        <StackPanel Margin="0,16,0,0">
          <RadioButton x:Name="NavLaunch" Style="{StaticResource P5Menu}" Content="ЗАПУСК" Tag="01 STRATEGY" Margin="10,0,0,0" IsChecked="True">
            <RadioButton.RenderTransform><RotateTransform Angle="-4"/></RadioButton.RenderTransform>
          </RadioButton>
          <RadioButton x:Name="NavTune" Style="{StaticResource P5Menu}" Content="ПОДБОР" Tag="02 AUTO" Margin="30,0,0,0">
            <RadioButton.RenderTransform><RotateTransform Angle="-4"/></RadioButton.RenderTransform>
          </RadioButton>
          <RadioButton x:Name="NavBuilder" Style="{StaticResource P5Menu}" Content="КОНСТРУКТОР" Tag="03 CRAFT" Margin="18,0,0,0">
            <RadioButton.RenderTransform><RotateTransform Angle="-4"/></RadioButton.RenderTransform>
          </RadioButton>
          <RadioButton x:Name="NavLists" Style="{StaticResource P5Menu}" Content="СПИСКИ" Tag="04 SITES" Margin="40,0,0,0">
            <RadioButton.RenderTransform><RotateTransform Angle="-4"/></RadioButton.RenderTransform>
          </RadioButton>
          <RadioButton x:Name="NavService" Style="{StaticResource P5Menu}" Content="СЛУЖБА" Tag="05 SERVICE" Margin="24,0,0,0">
            <RadioButton.RenderTransform><RotateTransform Angle="-4"/></RadioButton.RenderTransform>
          </RadioButton>
          <RadioButton x:Name="NavSettings" Style="{StaticResource P5Menu}" Content="НАСТРОЙКИ" Tag="06 CONFIG" Margin="46,0,0,0">
            <RadioButton.RenderTransform><RotateTransform Angle="-4"/></RadioButton.RenderTransform>
          </RadioButton>
          <RadioButton x:Name="NavUpdates" Style="{StaticResource P5Menu}" Content="ОБНОВЛЕНИЯ" Tag="07 UPDATE" Margin="14,0,0,0">
            <RadioButton.RenderTransform><RotateTransform Angle="-4"/></RadioButton.RenderTransform>
          </RadioButton>
          <RadioButton x:Name="NavDiag" Style="{StaticResource P5Menu}" Content="ДИАГНОСТИКА" Tag="08 CHECK" Margin="34,0,0,0">
            <RadioButton.RenderTransform><RotateTransform Angle="-4"/></RadioButton.RenderTransform>
          </RadioButton>
        </StackPanel>
      </StackPanel>

      <!-- RIGHT: header + card + log -->
      <Grid Grid.Column="1" Margin="18,30,34,8">
        <Grid.RowDefinitions>
          <RowDefinition Height="Auto"/>
          <RowDefinition Height="*"/>
          <RowDefinition Height="108"/>
        </Grid.RowDefinitions>

        <StackPanel Grid.Row="0" Orientation="Horizontal" Margin="30,0,0,8">
          <Grid>
            <Grid.RenderTransform><RotateTransform Angle="-3"/></Grid.RenderTransform>
            <TextBlock x:Name="SectionShadow" Text="ЗАПУСК" FontFamily="Arial Black" FontSize="48" Foreground="#E1121A">
              <TextBlock.RenderTransform><TranslateTransform X="5" Y="4"/></TextBlock.RenderTransform>
            </TextBlock>
            <TextBlock x:Name="SectionTitle" Text="ЗАПУСК" FontFamily="Arial Black" FontSize="48" Foreground="#F5F3EE"/>
          </Grid>
          <Border Background="#F5F3EE" VerticalAlignment="Bottom" Margin="16,0,0,16" Padding="10,2,14,2">
            <Border.RenderTransform><SkewTransform AngleX="-14"/></Border.RenderTransform>
            <TextBlock x:Name="SectionTag" Text="01 STRATEGY" FontFamily="Arial Black" FontSize="13" Foreground="#0B0B0B"/>
          </Border>
        </StackPanel>

        <!-- Card -->
        <Grid Grid.Row="1">
          <Polygon Points="0.015,0.02 1,0 0.99,1 0,0.985" Stretch="Fill" Fill="#E1121A" Margin="12,12,-10,-8"/>
          <Polygon Points="0.015,0.02 1,0 0.99,1 0,0.985" Stretch="Fill" Fill="#F5F3EE"/>
          <Grid x:Name="PanelHost" Margin="34,26,26,22">

            <!-- ===== LAUNCH ===== -->
            <Grid x:Name="PanelLaunch">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="232"/>
              </Grid.ColumnDefinitions>
              <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
              </Grid.RowDefinitions>
              <Border Style="{StaticResource P5Label}" Margin="0,0,0,8">
                <TextBlock Style="{StaticResource P5LabelText}" Text="ВЫБЕРИ СТРАТЕГИЮ"/>
              </Border>
              <ListBox x:Name="StrategyList" Grid.Row="1" Background="Transparent" BorderThickness="0"
                       ItemContainerStyle="{StaticResource P5ListItem}"
                       ScrollViewer.HorizontalScrollBarVisibility="Disabled"/>
              <StackPanel Grid.Column="1" Grid.RowSpan="2" Margin="18,0,0,0">
                <TextBlock Text="ЦЕЛЬ" FontFamily="Arial Black" FontSize="12" Foreground="#E1121A"/>
                <TextBlock x:Name="SelStrategy" Text="—" FontFamily="Arial Black" FontSize="21" Foreground="#0B0B0B" TextWrapping="Wrap" Margin="0,0,0,10"/>
                <Button x:Name="BtnRun" Style="{StaticResource P5BtnRed}" Content="▶ ЗАПУСТИТЬ"/>
                <Button x:Name="BtnStop" Style="{StaticResource P5Btn}" Content="■ ОСТАНОВИТЬ"/>
                <Button x:Name="BtnInstall" Style="{StaticResource P5Btn}" Content="★ В СЛУЖБУ"/>
                <Button x:Name="BtnRunLog" Style="{StaticResource P5Btn}" Content="▶ С ЛОГОМ" FontSize="16" Height="38"/>
                <TextBlock Style="{StaticResource Hint}" Margin="0,8,0,0"
                           Text="Запуск — до перезагрузки. «В службу» — вместе с Windows. «С логом» пишет отладку winws2 в utils\logs\winws2-debug.log. Двойной клик — быстрый запуск."/>
              </StackPanel>
            </Grid>

            <!-- ===== TUNE ===== -->
            <Grid x:Name="PanelTune" Visibility="Collapsed">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="232"/>
              </Grid.ColumnDefinitions>
              <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
              </Grid.RowDefinitions>
              <StackPanel Grid.Row="0">
                <Grid Margin="0,0,12,10">
                  <Rectangle Fill="#140B0B0B"/>
                  <Rectangle Width="6" HorizontalAlignment="Left" Fill="#E1121A"/>
                  <DockPanel Margin="18,8,10,8">
                    <CheckBox x:Name="NetAutoSwitch" DockPanel.Dock="Right" Style="{StaticResource P5Check}" Content="АВТОСМЕНА" VerticalAlignment="Center" Margin="10,0,0,0"
                              ToolTip="Когда компьютер попадает в сеть, для которой уже есть подобранная стратегия, переключаться на неё самому"/>
                    <StackPanel>
                      <TextBlock Text="СЕТЬ И ПРОВАЙДЕР" FontFamily="Arial Black" FontSize="11" Foreground="#E1121A"/>
                      <TextBlock x:Name="NetInfo" Text="Определяю сеть…" FontSize="13" Foreground="#0B0B0B" TextWrapping="Wrap" Margin="0,2,0,0"/>
                    </StackPanel>
                  </DockPanel>
                </Grid>
                <TextBlock Text="ЧТО ПОДБИРАЕМ" FontFamily="Arial Black" FontSize="11" Foreground="#E1121A"/>
                <DockPanel LastChildFill="True">
                  <RadioButton x:Name="TuneModeAll" GroupName="TuneMode" Style="{StaticResource P5Chip}" Content="ВСЕ СТРАТЕГИИ" IsChecked="True"/>
                  <RadioButton x:Name="TuneModeParams" GroupName="TuneMode" Style="{StaticResource P5Chip}" Content="ПАРАМЕТРЫ ДЛЯ:"/>
                  <ComboBox x:Name="TuneBase" Style="{StaticResource P5Combo}" IsEnabled="False" Height="34"/>
                </DockPanel>
              </StackPanel>
              <StackPanel Grid.Row="1" Margin="0,4,0,0">
                <TextBlock Text="НА ЧЁМ ПРОВЕРЯТЬ" FontFamily="Arial Black" FontSize="11" Foreground="#E1121A"/>
                <WrapPanel x:Name="TuneTargets"/>
              </StackPanel>
              <Grid Grid.Row="2" Margin="0,6,12,6">
                <TextBlock x:Name="TuneStatus" Text="Подбор проверяет стратегии по очереди: запускает, скачивает начало каждого сайта по TLS 1.2 и 1.3 (так видна и «заморозка» после 16–20 КБ), замеряет скорость YouTube и считает, что прошло. Лучшие три перепроверяет ещё дважды. Звонки Discord и QUIC (UDP) не проверяются." Style="{StaticResource Hint}" Margin="0,0,0,14"/>
                <Grid Height="8" VerticalAlignment="Bottom" x:Name="TuneBarHost">
                  <Rectangle Fill="#1F0B0B0B"/>
                  <Rectangle x:Name="TuneBar" Fill="#E1121A" HorizontalAlignment="Left" Width="0"/>
                </Grid>
              </Grid>
              <ScrollViewer Grid.Row="3" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                <StackPanel x:Name="TuneRows" Margin="0,0,12,0"/>
              </ScrollViewer>
              <StackPanel Grid.Column="1" Grid.RowSpan="4" Margin="18,0,0,0">
                <Button x:Name="BtnNetSetup" Style="{StaticResource P5BtnRed}" Content="◆ АВТОНАСТРОЙКА" Height="42"
                        ToolTip="Определить роутер и провайдера, проверить, что блокируется, подобрать стратегию и запомнить её для этой сети"/>
                <Button x:Name="BtnTuneStart" Style="{StaticResource P5Btn}" Content="▶ ПОДБОР" Height="38" FontSize="17"/>
                <Button x:Name="BtnTuneStop" Style="{StaticResource P5Btn}" Content="■ СТОП" Height="38" FontSize="17" IsEnabled="False"/>
                <Button x:Name="BtnTuneRun" Style="{StaticResource P5Btn}" Content="ЗАПУСТИТЬ ЛУЧШУЮ" Height="38" FontSize="16" IsEnabled="False"/>
                <Button x:Name="BtnTuneInstall" Style="{StaticResource P5Btn}" Content="★ ЛУЧШУЮ В СЛУЖБУ" Height="38" FontSize="16" IsEnabled="False"/>
                <Button x:Name="BtnTuneEdit" Style="{StaticResource P5Btn}" Content="В КОНСТРУКТОР" Height="38" FontSize="16" IsEnabled="False"/>
                <Button x:Name="BtnTuneReport" Style="{StaticResource P5Btn}" Content="ОТЧЁТ" Height="38" FontSize="16" IsEnabled="False"/>
              </StackPanel>
            </Grid>

            <!-- ===== BUILDER ===== -->
            <ScrollViewer x:Name="PanelBuilder" Visibility="Collapsed" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
              <StackPanel Margin="0,0,14,0">
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="*"/>
                  </Grid.ColumnDefinitions>
                  <StackPanel>
                    <TextBlock Text="ОСНОВА" FontFamily="Arial Black" FontSize="11" Foreground="#E1121A"/>
                    <ComboBox x:Name="BldBase" Style="{StaticResource P5Combo}"/>
                  </StackPanel>
                  <StackPanel Grid.Column="1">
                    <TextBlock Text="ПРОФИЛЬ (ЧТО ОБХОДИМ)" FontFamily="Arial Black" FontSize="11" Foreground="#E1121A"/>
                    <ComboBox x:Name="BldProfile" Style="{StaticResource P5Combo}"/>
                  </StackPanel>
                </Grid>
                <Border Style="{StaticResource P5Label}" Margin="0,10,0,4">
                  <TextBlock Style="{StaticResource P5LabelText}" Text="БЫСТРЫЕ ПАРАМЕТРЫ"/>
                </Border>
                <TextBlock Style="{StaticResource Hint}" Text="seqovl — сколько байт «перекрытия» подсунуть DPI · repeats — сколько раз слать фейк · pos — где резать ClientHello (1, 2, midsld, sld+2…) · blob — чей пакет имитирует фейк. Пустое поле — не менять."/>
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="90"/>
                    <ColumnDefinition Width="90"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="150"/>
                  </Grid.ColumnDefinitions>
                  <StackPanel>
                    <TextBlock Text="SEQOVL" FontFamily="Arial Black" FontSize="11" Foreground="#E1121A"/>
                    <TextBox x:Name="BldSeqovl" Style="{StaticResource P5Text}"/>
                  </StackPanel>
                  <StackPanel Grid.Column="1">
                    <TextBlock Text="REPEATS" FontFamily="Arial Black" FontSize="11" Foreground="#E1121A"/>
                    <TextBox x:Name="BldRepeats" Style="{StaticResource P5Text}"/>
                  </StackPanel>
                  <StackPanel Grid.Column="2">
                    <TextBlock Text="POS" FontFamily="Arial Black" FontSize="11" Foreground="#E1121A"/>
                    <TextBox x:Name="BldPos" Style="{StaticResource P5Text}"/>
                  </StackPanel>
                  <StackPanel Grid.Column="3">
                    <TextBlock Text="BLOB" FontFamily="Arial Black" FontSize="11" Foreground="#E1121A"/>
                    <ComboBox x:Name="BldBlob" Style="{StaticResource P5Combo}"/>
                  </StackPanel>
                  <Button x:Name="BtnBldApply" Grid.Column="4" Style="{StaticResource P5BtnRed}" Content="ПОДСТАВИТЬ" VerticalAlignment="Bottom" FontSize="16" Height="38"/>
                </Grid>
                <Border Style="{StaticResource P5Label}" Margin="0,10,0,4">
                  <TextBlock Style="{StaticResource P5LabelText}" Text="ДЕЙСТВИЯ ПРОФИЛЯ"/>
                </Border>
                <TextBox x:Name="BldEditor" Style="{StaticResource P5Text}" AcceptsReturn="True" TextWrapping="NoWrap" Height="128" FontSize="12.5"
                         HorizontalScrollBarVisibility="Auto" VerticalScrollBarVisibility="Auto" Margin="0,4,0,4"/>
                <TextBlock Style="{StaticResource Hint}" Text="Строка = один аргумент: --payload=… выбирает тип пакетов, --lua-desync=… — что с ними делать. Порядок важен."/>
                <DockPanel Margin="0,6,0,0">
                  <TextBlock Text="general (CUSTOM " FontFamily="Consolas" FontSize="15" FontWeight="Bold" VerticalAlignment="Center"/>
                  <TextBox x:Name="BldName" Style="{StaticResource P5Text}" Width="150" Margin="0,4,0,4"/>
                  <TextBlock Text=")" FontFamily="Consolas" FontSize="15" FontWeight="Bold" VerticalAlignment="Center" Margin="2,0,12,0"/>
                  <Button x:Name="BtnBldDelete" DockPanel.Dock="Right" Style="{StaticResource P5Btn}" Content="УДАЛИТЬ" FontSize="15" Height="36" Width="110" IsEnabled="False"/>
                  <TextBlock/>
                </DockPanel>
                <WrapPanel Margin="0,2,0,0">
                  <Button x:Name="BtnBldCheck" Style="{StaticResource P5Btn}" Content="ПРОВЕРИТЬ" FontSize="16" Height="38" Width="140"/>
                  <Button x:Name="BtnBldSave" Style="{StaticResource P5Btn}" Content="СОХРАНИТЬ" FontSize="16" Height="38" Width="140"/>
                  <Button x:Name="BtnBldSaveRun" Style="{StaticResource P5BtnRed}" Content="СОХРАНИТЬ И ЗАПУСТИТЬ" FontSize="16" Height="38" Width="250"/>
                </WrapPanel>
              </StackPanel>
            </ScrollViewer>

            <!-- ===== LISTS ===== -->
            <ScrollViewer x:Name="PanelLists" Visibility="Collapsed" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
              <StackPanel Margin="0,0,14,0">
                <Border Style="{StaticResource P5Label}" Margin="0,0,0,4">
                  <TextBlock Style="{StaticResource P5LabelText}" Text="СЕРВИСЫ"/>
                </Border>
                <TextBlock Style="{StaticResource Hint}" Text="Включённый сервис добавляется в list-general-user.txt и работает во всех стратегиях, в том числе в службе. После изменения — перезапуск."/>
                <WrapPanel x:Name="PresetChips"/>
                <StackPanel x:Name="PresetInfo" Margin="0,2,0,0"/>
                <Border Style="{StaticResource P5Label}">
                  <TextBlock Style="{StaticResource P5LabelText}" Text="АВТОСПИСОК"/>
                </Border>
                <TextBlock Style="{StaticResource Hint}" Text="Вы заходите на сайт, а он заблокирован — программа замечает это сама (соединение сбрасывается или молчит), добавляет домен сюда и включает для него обход. Обычно хватает двух неудачных попыток: подождите пару секунд и обновите страницу. Не поможет, если сайт заблокирован по IP или подменён DNS."/>
                <WrapPanel>
                  <RadioButton x:Name="AlOn" GroupName="Al" Style="{StaticResource P5Chip}" Content="ВКЛ"/>
                  <RadioButton x:Name="AlOff" GroupName="Al" Style="{StaticResource P5Chip}" Content="ВЫКЛ"/>
                </WrapPanel>
                <DockPanel>
                  <StackPanel DockPanel.Dock="Right" Width="210">
                    <Button x:Name="BtnAlExclude" Style="{StaticResource P5Btn}" Content="→ В ИСКЛЮЧЕНИЯ" FontSize="15" Height="36"
                            ToolTip="Убрать выбранный сайт из автосписка и больше никогда не применять к нему обход"/>
                    <Button x:Name="BtnAlClear" Style="{StaticResource P5Btn}" Content="ОЧИСТИТЬ" FontSize="15" Height="36"/>
                  </StackPanel>
                  <ListBox x:Name="AutoDomains" Height="100" Margin="0,4,12,4" Background="#E6E3DC" BorderBrush="#0B0B0B" BorderThickness="0,0,0,3"
                           FontFamily="Consolas" FontSize="13" ScrollViewer.HorizontalScrollBarVisibility="Disabled"/>
                </DockPanel>
                <TextBlock x:Name="AlInfo" Style="{StaticResource Hint}" Text=""/>
                <Border Style="{StaticResource P5Label}">
                  <TextBlock Style="{StaticResource P5LabelText}" Text="ИГРЫ"/>
                </Border>
                <DockPanel>
                  <Button x:Name="BtnGoGameFilter" DockPanel.Dock="Right" Style="{StaticResource P5Btn}" Content="→ GAME FILTER" FontSize="15" Height="36" Width="160"/>
                  <TextBlock Style="{StaticResource Hint}" VerticalAlignment="Center"
                             Text="Игровой трафик — это UDP/TCP на сотнях портов, его обходит Game Filter. Steam, Epic и Riot автор сборки специально исключил: обход их ломает. Для Roblox включите сервис выше и Game Filter."/>
                </DockPanel>
                <Grid Margin="0,8,0,0">
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="*"/>
                  </Grid.ColumnDefinitions>
                  <StackPanel Margin="0,0,8,0">
                    <Border Style="{StaticResource P5Label}" Margin="0,0,0,4">
                      <TextBlock Style="{StaticResource P5LabelText}" Text="СВОИ ДОМЕНЫ"/>
                    </Border>
                    <TextBox x:Name="UserDomains" Style="{StaticResource P5Text}" AcceptsReturn="True" Height="108" FontSize="13"
                             VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" Margin="0,4,0,4"/>
                  </StackPanel>
                  <StackPanel Grid.Column="1" Margin="8,0,0,0">
                    <Border Style="{StaticResource P5Label}" Margin="0,0,0,4">
                      <TextBlock Style="{StaticResource P5LabelText}" Text="ИСКЛЮЧЕНИЯ"/>
                    </Border>
                    <TextBox x:Name="UserExcludes" Style="{StaticResource P5Text}" AcceptsReturn="True" Height="108" FontSize="13"
                             VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled" Margin="0,4,0,4"/>
                  </StackPanel>
                </Grid>
                <TextBlock Style="{StaticResource Hint}" Text="По домену в строке, поддомены учитываются сами. Можно вставлять ссылки — останется только домен. ^site.ru — только точное совпадение. Кириллица переводится в punycode."/>
                <WrapPanel Margin="0,4,0,0">
                  <Button x:Name="BtnListsSave" Style="{StaticResource P5BtnRed}" Content="СОХРАНИТЬ СПИСКИ" FontSize="16" Height="38" Width="210"/>
                  <Button x:Name="BtnListsRestart" Style="{StaticResource P5Btn}" Content="⟳ ПЕРЕЗАПУСК" FontSize="16" Height="38" Width="170" Visibility="Collapsed"/>
                </WrapPanel>
              </StackPanel>
            </ScrollViewer>

            <!-- ===== SERVICE ===== -->
            <Grid x:Name="PanelService" Visibility="Collapsed">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="232"/>
              </Grid.ColumnDefinitions>
              <StackPanel>
                <Border Style="{StaticResource P5Label}" Margin="0,0,0,8">
                  <TextBlock Style="{StaticResource P5LabelText}" Text="СОСТОЯНИЕ"/>
                </Border>
                <StackPanel x:Name="StatusRows"/>
              </StackPanel>
              <StackPanel Grid.Column="1" Margin="18,0,0,0">
                <Button x:Name="BtnRefresh" Style="{StaticResource P5Btn}" Content="↻ ОБНОВИТЬ"/>
                <Button x:Name="BtnRestart" Style="{StaticResource P5BtnRed}" Content="⟳ ПЕРЕЗАПУСК"/>
                <Button x:Name="BtnRemove" Style="{StaticResource P5Btn}" Content="✖ УДАЛИТЬ СЛУЖБЫ"/>
                <TextBlock Style="{StaticResource Hint}" Margin="0,10,0,0"
                           Text="«Перезапуск» переустанавливает службу с той же стратегией (или перезапускает ручной запуск) — нужен после смены настроек. «Удалить службы» убирает zapret и WinDivert и останавливает winws2."/>
              </StackPanel>
            </Grid>

            <!-- ===== SETTINGS ===== -->
            <ScrollViewer x:Name="PanelSettings" Visibility="Collapsed" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
              <StackPanel Margin="0,0,14,0">
                <Border Style="{StaticResource P5Label}" Margin="0,0,0,4">
                  <TextBlock Style="{StaticResource P5LabelText}" Text="GAME FILTER"/>
                </Border>
                <TextBlock Style="{StaticResource Hint}" Text="Обход для игр: широкие диапазоны портов через ipset. Может мешать другим программам."/>
                <WrapPanel>
                  <RadioButton x:Name="GfOff" GroupName="Gf" Style="{StaticResource P5Chip}" Content="ВЫКЛ"/>
                  <RadioButton x:Name="GfAll" GroupName="Gf" Style="{StaticResource P5Chip}" Content="TCP + UDP"/>
                  <RadioButton x:Name="GfTcp" GroupName="Gf" Style="{StaticResource P5Chip}" Content="TCP"/>
                  <RadioButton x:Name="GfUdp" GroupName="Gf" Style="{StaticResource P5Chip}" Content="UDP"/>
                </WrapPanel>
                <Grid Margin="0,4,0,0">
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="170"/>
                  </Grid.ColumnDefinitions>
                  <StackPanel>
                    <TextBlock Text="TCP ПОРТЫ" FontFamily="Arial Black" FontSize="11" Foreground="#E1121A"/>
                    <TextBox x:Name="GfTcpPorts" Style="{StaticResource P5Text}"/>
                  </StackPanel>
                  <StackPanel Grid.Column="1">
                    <TextBlock Text="UDP ПОРТЫ" FontFamily="Arial Black" FontSize="11" Foreground="#E1121A"/>
                    <TextBox x:Name="GfUdpPorts" Style="{StaticResource P5Text}"/>
                  </StackPanel>
                  <Button x:Name="BtnGfSave" Grid.Column="2" Style="{StaticResource P5BtnRed}" Content="ПРИМЕНИТЬ" VerticalAlignment="Bottom" FontSize="17" Height="40"/>
                </Grid>

                <Border Style="{StaticResource P5Label}">
                  <TextBlock Style="{StaticResource P5LabelText}" Text="IPSET FILTER"/>
                </Border>
                <TextBlock Style="{StaticResource Hint}" Text="loaded — обход по списку IP · none — IP-фильтр выключен · any — обход для любых IP (агрессивно)."/>
                <WrapPanel>
                  <RadioButton x:Name="IpLoaded" GroupName="Ip" Style="{StaticResource P5Chip}" Content="LOADED"/>
                  <RadioButton x:Name="IpNone" GroupName="Ip" Style="{StaticResource P5Chip}" Content="NONE"/>
                  <RadioButton x:Name="IpAny" GroupName="Ip" Style="{StaticResource P5Chip}" Content="ANY"/>
                </WrapPanel>

                <Border Style="{StaticResource P5Label}">
                  <TextBlock Style="{StaticResource P5LabelText}" Text="YOUTUBE WS"/>
                </Border>
                <TextBlock Style="{StaticResource Hint}" Text="Дополнительный профиль для googlevideo.com (window size). По умолчанию ws-disorder."/>
                <WrapPanel>
                  <RadioButton x:Name="WsDisabled" GroupName="Ws" Style="{StaticResource P5Chip}" Content="ВЫКЛ" Tag="disabled"/>
                  <RadioButton x:Name="WsFake" GroupName="Ws" Style="{StaticResource P5Chip}" Content="WS-FAKE" Tag="ws-fake"/>
                  <RadioButton x:Name="WsDisorder" GroupName="Ws" Style="{StaticResource P5Chip}" Content="WS-DISORDER" Tag="ws-disorder"/>
                  <RadioButton x:Name="WsDisorder2" GroupName="Ws" Style="{StaticResource P5Chip}" Content="WS-DISORDER2" Tag="ws-disorder2"/>
                </WrapPanel>

                <Border Style="{StaticResource P5Label}">
                  <TextBlock Style="{StaticResource P5LabelText}" Text="АКТИВНЫЕ ФЕЙКИ"/>
                </Border>
                <TextBlock Style="{StaticResource Hint}" Text="Какой .bin подставлять как фейковый UDP-пакет для голоса Discord и для Game Filter."/>
                <Grid>
                  <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="170"/>
                  </Grid.ColumnDefinitions>
                  <StackPanel>
                    <TextBlock Text="DISCORD UDP" FontFamily="Arial Black" FontSize="11" Foreground="#E1121A"/>
                    <ComboBox x:Name="FakeDiscord" Style="{StaticResource P5Combo}"/>
                  </StackPanel>
                  <StackPanel Grid.Column="1">
                    <TextBlock Text="GAME FILTER UDP" FontFamily="Arial Black" FontSize="11" Foreground="#E1121A"/>
                    <ComboBox x:Name="FakeGame" Style="{StaticResource P5Combo}"/>
                  </StackPanel>
                  <Button x:Name="BtnFakeSave" Grid.Column="2" Style="{StaticResource P5BtnRed}" Content="ЗАМЕНИТЬ" VerticalAlignment="Bottom" FontSize="17" Height="40"/>
                </Grid>

                <Border Style="{StaticResource P5Label}">
                  <TextBlock Style="{StaticResource P5LabelText}" Text="ЗВУК"/>
                </Border>
                <TextBlock Style="{StaticResource Hint}" Text="Звуки нажатий, меню, «ГОТОВО!» и экрана результатов. Пока окно свёрнуто в трей, программа молчит."/>
                <WrapPanel>
                  <RadioButton x:Name="SndOn" GroupName="Snd" Style="{StaticResource P5Chip}" Content="ВКЛ"/>
                  <RadioButton x:Name="SndOff" GroupName="Snd" Style="{StaticResource P5Chip}" Content="ВЫКЛ"/>
                  <RadioButton x:Name="Vol30" GroupName="Vol" Style="{StaticResource P5Chip}" Content="ТИХО" Tag="30"/>
                  <RadioButton x:Name="Vol60" GroupName="Vol" Style="{StaticResource P5Chip}" Content="НОРМ" Tag="60"/>
                  <RadioButton x:Name="Vol100" GroupName="Vol" Style="{StaticResource P5Chip}" Content="ГРОМКО" Tag="100"/>
                </WrapPanel>

                <Border Style="{StaticResource P5Label}">
                  <TextBlock Style="{StaticResource P5LabelText}" Text="АВТОЗАПУСК"/>
                </Border>
                <TextBlock Style="{StaticResource Hint}" Text="Запускать ZarpetP3R вместе с Windows сразу в трей — без окна и без запроса прав (через Планировщик задач). Звезда в трее цветная, когда обход работает, и серая, когда выключен. Сторож и автообновление работают из трея."/>
                <WrapPanel>
                  <RadioButton x:Name="AsOn" GroupName="As" Style="{StaticResource P5Chip}" Content="ВКЛ"/>
                  <RadioButton x:Name="AsOff" GroupName="As" Style="{StaticResource P5Chip}" Content="ВЫКЛ"/>
                </WrapPanel>

                <Border Style="{StaticResource P5Label}">
                  <TextBlock Style="{StaticResource P5LabelText}" Text="VPN"/>
                </Border>
                <TextBlock Style="{StaticResource Hint}" Text="Когда включается VPN (WireGuard, OpenVPN, Amnezia, WARP, v2rayN / sing-box в режиме TUN и т.п.) или запускается прокси-ядро из списка ниже, обход встаёт на паузу, чтобы не ломать VPN. Когда VPN выключается, обход запускается снова — так же, как был (службой или вручную). Работает, пока ZarpetP3R запущен; удобнее всего вместе с автозапуском в трее."/>
                <WrapPanel>
                  <RadioButton x:Name="VpnPause" GroupName="Vpn" Style="{StaticResource P5Chip}" Content="ПАУЗА ПРИ VPN"/>
                  <RadioButton x:Name="VpnIgnore" GroupName="Vpn" Style="{StaticResource P5Chip}" Content="НЕ ТРОГАТЬ"/>
                </WrapPanel>
                <TextBlock Text="ПРОКСИ-ПРОГРАММЫ (ИМЕНА ПРОЦЕССОВ ЧЕРЕЗ ЗАПЯТУЮ)" FontFamily="Arial Black" FontSize="11" Foreground="#E1121A" Margin="0,6,0,0"/>
                <DockPanel>
                  <Button x:Name="BtnVpnSave" DockPanel.Dock="Right" Style="{StaticResource P5BtnRed}" Content="СОХРАНИТЬ" Width="170" Height="40"/>
                  <TextBox x:Name="VpnProcs" Style="{StaticResource P5Text}" VerticalAlignment="Center"/>
                </DockPanel>
                <TextBlock x:Name="VpnInfo" Style="{StaticResource Hint}" Text="VPN: проверяю..."/>

                <Border Style="{StaticResource P5Label}">
                  <TextBlock Style="{StaticResource P5LabelText}" Text="ЗАШИФРОВАННЫЙ DNS"/>
                </Border>
                <TextBlock Style="{StaticResource Hint}" Text="Если провайдер подменяет DNS (сайт «не находится» даже с обходом), zapret это не исправит — нужен DNS-over-HTTPS. Кнопка включает его в Windows 11 на активных сетевых адаптерах: проверяет, какой сервер отвечает из вашей сети, переключает на него DNS, включает шифрование и проверяет, что сайты открываются. Если что-то пошло не так — сразу возвращает как было. «Вернуть как было» восстанавливает прежние настройки DNS."/>
                <WrapPanel>
                  <RadioButton x:Name="DohAuto" GroupName="Doh" Style="{StaticResource P5Chip}" Content="АВТО" IsChecked="True" ToolTip="Проверить все и взять самый быстрый из отвечающих"/>
                  <RadioButton x:Name="DohCf" GroupName="Doh" Style="{StaticResource P5Chip}" Content="CLOUDFLARE"/>
                  <RadioButton x:Name="DohGoogle" GroupName="Doh" Style="{StaticResource P5Chip}" Content="GOOGLE"/>
                  <RadioButton x:Name="DohQuad9" GroupName="Doh" Style="{StaticResource P5Chip}" Content="QUAD9"/>
                </WrapPanel>
                <WrapPanel>
                  <Button x:Name="BtnDohOn" Style="{StaticResource P5BtnRed}" Content="ВКЛЮЧИТЬ" Width="200" Height="40" Margin="0,4,10,4"/>
                  <Button x:Name="BtnDohOff" Style="{StaticResource P5Btn}" Content="ВЕРНУТЬ КАК БЫЛО" Width="240" Height="40" FontSize="16" Margin="0,4,10,4"/>
                </WrapPanel>
                <TextBlock x:Name="DohInfo" Style="{StaticResource Hint}" Text="DNS: ..."/>

                <Border Style="{StaticResource P5Label}">
                  <TextBlock Style="{StaticResource P5LabelText}" Text="СТОРОЖ"/>
                </Border>
                <TextBlock Style="{StaticResource Hint}" Text="Пока обход включён, сторож раз в N минут проверяет сайты. Если они перестали открываться, а интернет есть (провайдер сменил блокировку) — уведомит. ЧИНИТЬ САМ — запустит подбор по всем стратегиям и поставит лучшую, если она работает лучше текущей."/>
                <WrapPanel>
                  <RadioButton x:Name="WdOff" GroupName="Wd" Style="{StaticResource P5Chip}" Content="ВЫКЛ"/>
                  <RadioButton x:Name="WdNotify" GroupName="Wd" Style="{StaticResource P5Chip}" Content="УВЕДОМЛЯТЬ"/>
                  <RadioButton x:Name="WdFix" GroupName="Wd" Style="{StaticResource P5Chip}" Content="ЧИНИТЬ САМ"/>
                </WrapPanel>
                <TextBlock Text="КАК ЧАСТО И ЧТО ПРОВЕРЯТЬ" FontFamily="Arial Black" FontSize="11" Foreground="#E1121A" Margin="0,6,0,0"/>
                <WrapPanel>
                  <RadioButton x:Name="Wd5" GroupName="WdInt" Style="{StaticResource P5Chip}" Content="5 МИН" Tag="5"/>
                  <RadioButton x:Name="Wd15" GroupName="WdInt" Style="{StaticResource P5Chip}" Content="15 МИН" Tag="15"/>
                  <RadioButton x:Name="Wd30" GroupName="WdInt" Style="{StaticResource P5Chip}" Content="30 МИН" Tag="30"/>
                  <RadioButton x:Name="Wd60" GroupName="WdInt" Style="{StaticResource P5Chip}" Content="ЧАС" Tag="60"/>
                  <CheckBox x:Name="WdDiscord" Style="{StaticResource P5Check}" Content="DISCORD" Tag="discord"/>
                  <CheckBox x:Name="WdYoutube" Style="{StaticResource P5Check}" Content="YOUTUBE" Tag="youtube"/>
                </WrapPanel>
                <DockPanel Margin="0,4,0,0">
                  <Button x:Name="BtnWdNow" DockPanel.Dock="Right" Style="{StaticResource P5Btn}" Content="ПРОВЕРИТЬ СЕЙЧАС" Width="200" Height="40"/>
                  <TextBlock x:Name="WdInfo" Style="{StaticResource Hint}" VerticalAlignment="Center" Text="Ещё не проверял."/>
                </DockPanel>

                <Border x:Name="RestartNotice" Background="#0B0B0B" Margin="0,18,0,4" Padding="14,8" Visibility="Collapsed">
                  <DockPanel>
                    <Button x:Name="BtnRestart2" DockPanel.Dock="Right" Style="{StaticResource P5BtnRed}" Content="⟳ ПЕРЕЗАПУСК" FontSize="16" Height="36" Margin="10,0,4,4"/>
                    <TextBlock Text="Настройки сохранены. Перезапустите стратегию или службу, чтобы они вступили в силу."
                               Foreground="#F5F3EE" TextWrapping="Wrap" VerticalAlignment="Center" FontWeight="Bold"/>
                  </DockPanel>
                </Border>
              </StackPanel>
            </ScrollViewer>

            <!-- ===== UPDATES ===== -->
            <Grid x:Name="PanelUpdates" Visibility="Collapsed">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="232"/>
              </Grid.ColumnDefinitions>
              <StackPanel>
                <Border Style="{StaticResource P5Label}" Margin="0,0,0,8">
                  <TextBlock Style="{StaticResource P5LabelText}" Text="ВЕРСИЯ"/>
                </Border>
                <StackPanel Orientation="Horizontal">
                  <StackPanel Margin="0,0,40,0">
                    <TextBlock Text="УСТАНОВЛЕНА" FontFamily="Arial Black" FontSize="11" Foreground="#E1121A"/>
                    <Viewbox MaxWidth="200" HorizontalAlignment="Left" Stretch="Uniform" StretchDirection="DownOnly"><TextBlock x:Name="VerLocal" Text="?" FontFamily="Arial Black" FontSize="32" Foreground="#0B0B0B"/></Viewbox>
                  </StackPanel>
                  <StackPanel>
                    <TextBlock Text="ПОСЛЕДНИЙ РЕЛИЗ" FontFamily="Arial Black" FontSize="11" Foreground="#E1121A"/>
                    <Viewbox MaxWidth="200" HorizontalAlignment="Left" Stretch="Uniform" StretchDirection="DownOnly"><TextBlock x:Name="VerRemote" Text="—" FontFamily="Arial Black" FontSize="32" Foreground="#0B0B0B"/></Viewbox>
                  </StackPanel>
                </StackPanel>
                <TextBlock x:Name="UpdInfo" Style="{StaticResource Hint}" Text="Нажмите «ПРОВЕРИТЬ ВЕРСИЮ»."/>
                <TextBlock x:Name="VerUpstream" Style="{StaticResource Hint}" Text=""/>
                <Border Style="{StaticResource P5Label}">
                  <TextBlock Style="{StaticResource P5LabelText}" Text="АВТООБНОВЛЕНИЕ"/>
                </Border>
                <TextBlock Style="{StaticResource Hint}" Text="САМО — ставит новые версии без вопросов: при запуске, раз в 6 часов пока окно открыто или свёрнуто в трей, и раз в день фоновой задачей Windows, даже если программа закрыта (служба переустанавливается с той же стратегией). СПРАШИВАТЬ — только предлагает. Списки, настройки, фейки и свои стратегии сохраняются. Архив проверяется по SHA-256; если что-то пошло не так, файлы возвращаются, а прошлую версию можно вернуть кнопкой «↩ ВЕРНУТЬ ПРОШЛУЮ»."/>
                <WrapPanel>
                  <RadioButton x:Name="UpdAuto" GroupName="Upd" Style="{StaticResource P5Chip}" Content="САМО"/>
                  <RadioButton x:Name="UpdOn" GroupName="Upd" Style="{StaticResource P5Chip}" Content="СПРАШИВАТЬ"/>
                  <RadioButton x:Name="UpdOff" GroupName="Upd" Style="{StaticResource P5Chip}" Content="ВЫКЛ"/>
                </WrapPanel>
                <TextBlock x:Name="UpdTaskInfo" Style="{StaticResource Hint}" Text=""/>
                <TextBlock x:Name="UpdBackupInfo" Style="{StaticResource Hint}" Text=""/>
                <Border Style="{StaticResource P5Label}">
                  <TextBlock Style="{StaticResource P5LabelText}" Text="СПИСКИ"/>
                </Border>
                <TextBlock x:Name="IpsetInfo" Style="{StaticResource Hint}" Text=""/>
                <TextBlock Style="{StaticResource Hint}" Text="Проверка hosts: если файл устарел, откроется Блокнот с новыми строками и папка с hosts — скопируйте вручную."/>
              </StackPanel>
              <StackPanel Grid.Column="1" Margin="18,0,0,0">
                <Button x:Name="BtnCheckVer" Style="{StaticResource P5Btn}" Content="ПРОВЕРИТЬ ВЕРСИЮ"/>
                <Button x:Name="BtnDoUpdate" Style="{StaticResource P5BtnRed}" Content="★ ОБНОВИТЬ" IsEnabled="False"/>
                <Button x:Name="BtnRollback" Style="{StaticResource P5Btn}" Content="↩ ВЕРНУТЬ ПРОШЛУЮ" IsEnabled="False"/>
                <Button x:Name="BtnOpenRelease" Style="{StaticResource P5Btn}" Content="СТРАНИЦА РЕЛИЗОВ"/>
                <Button x:Name="BtnIpsetUpd" Style="{StaticResource P5Btn}" Content="ОБНОВИТЬ IPSET"/>
                <Button x:Name="BtnHostsUpd" Style="{StaticResource P5Btn}" Content="ПРОВЕРИТЬ HOSTS"/>
              </StackPanel>
            </Grid>

            <!-- ===== DIAGNOSTICS ===== -->
            <Grid x:Name="PanelDiag" Visibility="Collapsed">
              <Grid.ColumnDefinitions>
                <ColumnDefinition Width="*"/>
                <ColumnDefinition Width="232"/>
              </Grid.ColumnDefinitions>
              <Grid.RowDefinitions>
                <RowDefinition Height="Auto"/>
                <RowDefinition Height="*"/>
              </Grid.RowDefinitions>
              <Border Style="{StaticResource P5Label}" Margin="0,0,0,8">
                <TextBlock Style="{StaticResource P5LabelText}" Text="РЕЗУЛЬТАТЫ"/>
              </Border>
              <ScrollViewer Grid.Row="1" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
                <StackPanel x:Name="DiagRows" Margin="0,0,12,0">
                  <TextBlock Style="{StaticResource Hint}" Text="Нажмите «ПРОВЕРИТЬ», чтобы найти конфликты (VPN, Adguard, Killer, прокси, DNS и т.д.)."/>
                </StackPanel>
              </ScrollViewer>
              <StackPanel Grid.Column="1" Grid.RowSpan="2" Margin="18,0,0,0">
                <Button x:Name="BtnDiag" Style="{StaticResource P5BtnRed}" Content="ПРОВЕРИТЬ"/>
                <Button x:Name="BtnFixConflicts" Style="{StaticResource P5Btn}" Content="УБРАТЬ КОНФЛИКТЫ" IsEnabled="False"/>
                <Button x:Name="BtnDiscordCache" Style="{StaticResource P5Btn}" Content="КЭШ DISCORD"/>
                <Button x:Name="BtnTests" Style="{StaticResource P5Btn}" Content="ТЕСТ СТРАТЕГИЙ"/>
                <Button x:Name="BtnLogs" Style="{StaticResource P5Btn}" Content="ПАПКА ЛОГОВ"/>
                <TextBlock Style="{StaticResource Hint}" Margin="0,10,0,0"
                           Text="«Тест стратегий» — оригинальный тест Flowseal в отдельном окне. Удобнее — раздел ПОДБОР."/>
              </StackPanel>
            </Grid>
          </Grid>
        </Grid>

        <!-- Log -->
        <Grid Grid.Row="2" Margin="6,18,0,0">
          <Border Background="#141414" BorderBrush="#E1121A" BorderThickness="6,0,0,0">
            <TextBox x:Name="LogBox" Background="Transparent" BorderThickness="0" Foreground="#C9C6BF" FontFamily="Consolas" FontSize="12"
                     IsReadOnly="True" IsUndoEnabled="False" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" Padding="10,6" CaretBrush="Transparent"
                     SelectionBrush="#E1121A"/>
          </Border>
          <Border Background="#E1121A" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,-12,14,0" Padding="8,1,10,1">
            <Border.RenderTransform><SkewTransform AngleX="-14"/></Border.RenderTransform>
            <TextBlock Text="LOG" FontFamily="Arial Black" FontSize="11" Foreground="#F5F3EE"/>
          </Border>
        </Grid>
      </Grid>
    </Grid>

    <!-- ============ STATUS TICKER ============ -->
    <Grid VerticalAlignment="Bottom" Height="56">
      <Polygon Points="0,0.2 1,0 1,1 0,1" Stretch="Fill" Fill="#0B0B0B"/>
      <Polygon Points="0,0.2 1,0 1,0.07 0,0.27" Stretch="Fill" Fill="#E1121A"/>
      <DockPanel Margin="26,20,30,4">
        <Button DockPanel.Dock="Right" x:Name="UpdateBadge" Style="{StaticResource P5BtnRed}" Content="★ ОБНОВЛЕНИЕ" FontSize="14"
                Height="28" Margin="0,-2,22,0" Visibility="Collapsed"/>
        <TextBlock DockPanel.Dock="Right" x:Name="VersionText" Text="v?" FontFamily="Arial Black" FontSize="12" Foreground="#77736C" VerticalAlignment="Center"/>
        <StackPanel x:Name="BusyPanel" DockPanel.Dock="Right" Orientation="Horizontal" Margin="0,0,24,0" Visibility="Collapsed" VerticalAlignment="Center">
          <TextBlock Text="✸" FontSize="20" Foreground="#E1121A" RenderTransformOrigin="0.5,0.55" Margin="0,-4,8,0">
            <TextBlock.RenderTransform><RotateTransform x:Name="BusySpin"/></TextBlock.RenderTransform>
          </TextBlock>
          <TextBlock Text="ВЫПОЛНЯЕТСЯ..." FontFamily="Arial Black" FontSize="12" Foreground="#F5F3EE" VerticalAlignment="Center"/>
        </StackPanel>
        <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
          <Rectangle x:Name="StatusDot" Width="13" Height="13" Fill="#77736C" Margin="0,0,14,0" RenderTransformOrigin="0.5,0.5">
            <Rectangle.RenderTransform><RotateTransform Angle="45"/></Rectangle.RenderTransform>
          </Rectangle>
          <Border Background="#F5F3EE" Padding="10,1,10,2" Margin="0,0,14,0" VerticalAlignment="Center">
            <Border.RenderTransform><SkewTransform AngleX="-14"/></Border.RenderTransform>
            <TextBlock Text="СТАТУС" FontFamily="Arial Black" FontSize="14" Foreground="#0B0B0B"/>
          </Border>
          <TextBlock x:Name="StatusText" Text="..." FontFamily="Arial Black" FontSize="14" Foreground="#F5F3EE" VerticalAlignment="Center"/>
        </StackPanel>
      </DockPanel>
    </Grid>

    <!-- ============ WINDOW BUTTONS ============ -->
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Top" Margin="0,6,8,0">
      <Button x:Name="BtnMin" Style="{StaticResource WinBtn}" Content="—"/>
      <Button x:Name="BtnClose" Style="{StaticResource WinBtn}" Content="✕"/>
    </StackPanel>

    <!-- ============ CONFIRM ============ -->
    <!-- ============ RESULTS (after auto-tune) ============ -->
    <Grid x:Name="Results" Background="#E6000000" Visibility="Collapsed">
      <Grid x:Name="ResCard" Width="920" Height="560" HorizontalAlignment="Center" VerticalAlignment="Center" RenderTransformOrigin="0.5,0.5">
        <Grid.RenderTransform>
          <TransformGroup>
            <TranslateTransform x:Name="ResCardMove" X="0"/>
            <RotateTransform Angle="-2"/>
          </TransformGroup>
        </Grid.RenderTransform>
        <Polygon Points="0.02,0 1,0.04 0.98,1 0,0.95" Stretch="Fill" Fill="#E1121A" Margin="16,16,-16,-16"/>
        <Polygon Points="0.02,0 1,0.04 0.98,1 0,0.95" Stretch="Fill" Fill="#F5F3EE"/>
        <Grid Margin="44,30,44,30">
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
          </Grid.RowDefinitions>
          <StackPanel Orientation="Horizontal">
            <Border Background="#0B0B0B" Padding="16,4" VerticalAlignment="Center">
              <Border.RenderTransform><SkewTransform AngleX="-12"/></Border.RenderTransform>
              <TextBlock Text="РЕЗУЛЬТАТЫ" FontFamily="Arial Black" FontSize="30" Foreground="#F5F3EE"/>
            </Border>
            <TextBlock x:Name="ResSub" Text="" FontFamily="Arial Black" FontSize="13" Foreground="#E1121A" VerticalAlignment="Center" Margin="18,0,0,0"/>
          </StackPanel>
          <Grid Grid.Row="1" Margin="0,14,0,8">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="300"/>
              <ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>
            <StackPanel VerticalAlignment="Center">
              <TextBlock Text="РАНГ" FontFamily="Arial Black" FontSize="14" Foreground="#0B0B0B" HorizontalAlignment="Center"/>
              <Grid x:Name="ResRankBox" HorizontalAlignment="Center" RenderTransformOrigin="0.5,0.5" Opacity="0">
                <Grid.RenderTransform>
                  <TransformGroup>
                    <ScaleTransform x:Name="ResRankScale" ScaleX="1" ScaleY="1"/>
                    <RotateTransform Angle="-10"/>
                  </TransformGroup>
                </Grid.RenderTransform>
                <TextBlock x:Name="ResRankShadow" Text="S" FontFamily="Arial Black" FontSize="190" Foreground="#0B0B0B">
                  <TextBlock.RenderTransform><TranslateTransform X="9" Y="9"/></TextBlock.RenderTransform>
                </TextBlock>
                <TextBlock x:Name="ResRank" Text="S" FontFamily="Arial Black" FontSize="190" Foreground="#E1121A"/>
              </Grid>
              <Viewbox MaxWidth="290" StretchDirection="DownOnly" HorizontalAlignment="Center">
                <TextBlock x:Name="ResBestName" Text="" FontFamily="Arial Black" FontSize="22" Foreground="#0B0B0B"/>
              </Viewbox>
              <TextBlock x:Name="ResBestStats" Text="" FontFamily="Consolas" FontSize="14" Foreground="#55524D" HorizontalAlignment="Center" TextAlignment="Center" Margin="0,4,0,0"/>
            </StackPanel>
            <StackPanel Grid.Column="1" Margin="24,0,0,0">
              <StackPanel x:Name="ResRows"/>
              <TextBlock x:Name="ResFoot" Style="{StaticResource Hint}" Text="" Margin="0,10,0,0"/>
            </StackPanel>
          </Grid>
          <StackPanel Grid.Row="2" Orientation="Horizontal" HorizontalAlignment="Right">
            <Button x:Name="BtnResClose" Style="{StaticResource P5Btn}" Content="ЗАКРЫТЬ" Width="150"/>
            <Button x:Name="BtnResEdit" Style="{StaticResource P5Btn}" Content="В КОНСТРУКТОР" Width="190"/>
            <Button x:Name="BtnResInstall" Style="{StaticResource P5Btn}" Content="★ В СЛУЖБУ" Width="170"/>
            <Button x:Name="BtnResRun" Style="{StaticResource P5BtnRed}" Content="▶ ЗАПУСТИТЬ" Width="190"/>
          </StackPanel>
        </Grid>
      </Grid>
    </Grid>

    <Grid x:Name="Confirm" Background="#D9000000" Visibility="Collapsed">
      <Grid Width="620" Height="250" HorizontalAlignment="Center" VerticalAlignment="Center">
        <Grid.RenderTransform><RotateTransform Angle="-3"/></Grid.RenderTransform>
        <Polygon Points="0.03,0 1,0.06 0.97,1 0,0.92" Stretch="Fill" Fill="#F5F3EE" Margin="12,12,-12,-12"/>
        <Polygon Points="0.03,0 1,0.06 0.97,1 0,0.92" Stretch="Fill" Fill="#E1121A"/>
        <StackPanel Margin="48,30,48,20">
          <TextBlock Text="ВНИМАНИЕ!" FontFamily="Arial Black" FontSize="32" Foreground="#0B0B0B"/>
          <TextBlock x:Name="ConfirmText" Text="?" Foreground="#F5F3EE" FontSize="16" FontWeight="Bold" TextWrapping="Wrap" Margin="0,4,0,14"/>
          <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
            <Button x:Name="BtnNo" Style="{StaticResource P5Btn}" Content="НЕТ" Width="140" BorderBrush="#F5F3EE"/>
            <Button x:Name="BtnYes" Style="{StaticResource P5Btn}" Content="ДА" Width="140" BorderBrush="#F5F3EE"/>
          </StackPanel>
        </StackPanel>
      </Grid>
    </Grid>

    <!-- ============ TOAST ============ -->
    <Grid x:Name="Toast" Visibility="Collapsed" IsHitTestVisible="False" Width="460" Height="300"
          HorizontalAlignment="Center" VerticalAlignment="Center" RenderTransformOrigin="0.5,0.5" Margin="200,0,0,0">
      <Grid.RenderTransform>
        <TransformGroup>
          <ScaleTransform x:Name="ToastScale" ScaleX="1" ScaleY="1"/>
          <RotateTransform Angle="-8"/>
        </TransformGroup>
      </Grid.RenderTransform>
      <Polygon x:Name="ToastOuter" Fill="#0B0B0B"
               Points="230,8 263,55 326,19 326,71 402,60 368,106 421,121 370,150 452,183 361,191 407,242 310,216 321,274 259,235 230,289 198,241 144,265 147,217 69,233 91,193 13,182 98,150 12,117 112,113 60,61 148,83 145,35 196,53"/>
      <Polygon x:Name="ToastInner" Fill="#E1121A"
               Points="230,37 255,77 316,34 312,83 369,78 351,112 411,123 357,150 401,175 351,187 379,226 314,217 315,263 256,223 230,265 204,221 154,250 160,205 90,221 116,184 64,174 102,150 54,124 123,117 77,72 153,88 152,46 202,73"/>
      <StackPanel HorizontalAlignment="Center" VerticalAlignment="Center">
        <Grid HorizontalAlignment="Center">
          <TextBlock x:Name="ToastTitleShadow" Text="ГОТОВО!" FontFamily="Arial Black" FontSize="40" Foreground="#0B0B0B">
            <TextBlock.RenderTransform><TranslateTransform X="4" Y="4"/></TextBlock.RenderTransform>
          </TextBlock>
          <TextBlock x:Name="ToastTitle" Text="ГОТОВО!" FontFamily="Arial Black" FontSize="40" Foreground="#F5F3EE"/>
        </Grid>
        <TextBlock x:Name="ToastSub" Text="" FontFamily="Arial Black" FontSize="13" Foreground="#F5F3EE" HorizontalAlignment="Center"
                   TextAlignment="Center" TextWrapping="Wrap" MaxWidth="250"/>
      </StackPanel>
    </Grid>
  </Grid>
</Window>
'@

# ---------------------------------------------------------------- build window
try {
    $window = [Windows.Markup.XamlReader]::Parse($xaml)
    try {
        $icoPath = Join-Path $Utils 'zarpet.ico'
        if (Test-Path -LiteralPath $icoPath) {
            # load from memory: a file handle on the icon would block updates
            $icoStream = New-Object System.IO.MemoryStream(,[IO.File]::ReadAllBytes($icoPath))
            $window.Icon = [Windows.Media.Imaging.BitmapFrame]::Create($icoStream, 'None', 'OnLoad')
        }
    } catch { }
} catch {
    Show-FatalError ("Не удалось построить интерфейс:`n" + $_.Exception.Message)
    exit 1
}

MM 'xaml'
$ui = @{}
foreach ($m in [regex]::Matches($xaml, 'x:Name="([^"]+)"')) {
    $n = $m.Groups[1].Value
    $el = $window.FindName($n)
    if ($el) { $ui[$n] = $el }
}

$BrushRed   = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromRgb(0xE1, 0x12, 0x1A))
$BrushInk   = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromRgb(0x0B, 0x0B, 0x0B))
$BrushPaper = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromRgb(0xF5, 0xF3, 0xEE))
$BrushGray  = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromRgb(0x77, 0x73, 0x6C))
$BrushGreen = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromRgb(0x2E, 0xD1, 0x6B))
$BrushAmber = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromRgb(0xF2, 0xA9, 0x00))

function New-Duration([int]$ms) { New-Object System.Windows.Duration ([TimeSpan]::FromMilliseconds($ms)) }

# ---------------------------------------------------------------- sound
# Original synthesized sounds (utils\sfx, made by launcher\make_sfx.py).
# Loaded into memory with the volume baked in, so files are never locked.
try {
    Add-Type -Namespace ZarpetP3R -Name Sfx -MemberDefinition @"
public static byte[] Scale(byte[] wav, double vol) {
    byte[] o = (byte[])wav.Clone();
    int i = 12;
    while (i + 8 <= o.Length) {
        string id = System.Text.Encoding.ASCII.GetString(o, i, 4);
        int len = System.BitConverter.ToInt32(o, i + 4);
        if (id == "data") {
            int end = System.Math.Min(o.Length - 1, i + 8 + len);
            for (int k = i + 8; k + 1 <= end; k += 2) {
                int v = (short)(o[k] | (o[k + 1] << 8));
                v = (int)System.Math.Round(v * vol);
                if (v > 32767) v = 32767; if (v < -32768) v = -32768;
                o[k] = (byte)(v & 0xFF); o[k + 1] = (byte)((v >> 8) & 0xFF);
            }
            break;
        }
        i += 8 + len + (len & 1);
    }
    return o;
}
"@
} catch { }
$SfxDir  = Join-Path $Utils 'sfx'
$SndFile = Join-Path $Utils 'sound.txt'
$script:Snd = @{ On = $true; Vol = 60 }
if (Test-Path -LiteralPath $SndFile) {
    foreach ($line in [IO.File]::ReadAllLines($SndFile)) {
        if ($line -match '^\s*on\s*=\s*([01])') { $script:Snd.On = $Matches[1] -eq '1' }
        elseif ($line -match '^\s*volume\s*=\s*(\d+)') { $script:Snd.Vol = [Math]::Min(100, [Math]::Max(5, [int]$Matches[1])) }
    }
}
$script:SfxPlayers = @{}
function Load-Sfx {
    $script:SfxPlayers = @{}
    if (-not (Test-Path -LiteralPath $SfxDir)) { return }
    foreach ($f in @(Get-ChildItem -LiteralPath $SfxDir -Filter '*.wav' -File)) {
        try {
            $bytes = [IO.File]::ReadAllBytes($f.FullName)
            try { $bytes = [ZarpetP3R.Sfx]::Scale($bytes, $script:Snd.Vol / 100.0) } catch { }
            $pl = New-Object System.Media.SoundPlayer (New-Object System.IO.MemoryStream (,$bytes))
            $pl.Load()
            $script:SfxPlayers[$f.BaseName] = $pl
        } catch { }
    }
}
function Save-Snd {
    $on = 0; if ($script:Snd.On) { $on = 1 }
    [IO.File]::WriteAllText($SndFile, "on=$on`r`nvolume=$($script:Snd.Vol)`r`n", [Text.Encoding]::ASCII)
}
function Play-Sfx([string]$name) {
    if (-not $script:Snd.On) { return }
    if (-not $window.IsVisible) { return }
    $pl = $script:SfxPlayers[$name]
    if ($pl) { try { $pl.Play() } catch { } }
}
Load-Sfx

MM 'sfx'
# ---------------------------------------------------------------- log / toast / confirm
$LogDir = Join-Path $Utils 'logs'
function Write-Log([string]$text) {
    if ($null -eq $text) { return }
    $stamp = (Get-Date).ToString('HH:mm:ss')
    $sb = New-Object System.Text.StringBuilder
    foreach ($line in ($text -split "`r?`n")) {
        if ($line.Trim().Length -eq 0) { continue }
        [void]$sb.Append("[$stamp] $line`r`n")
    }
    if ($sb.Length -eq 0) { return }
    if ($ui.LogBox.Text.Length -gt 60000) {
        $old = $ui.LogBox.Text
        $ui.LogBox.Text = $old.Substring($old.IndexOf("`n", 30000) + 1)   # the whole log stays in the file
    }
    $ui.LogBox.AppendText($sb.ToString())
    $ui.LogBox.ScrollToEnd()
    try {
        if (-not (Test-Path -LiteralPath $LogDir)) { New-Item -ItemType Directory -Path $LogDir -Force | Out-Null }
        [IO.File]::AppendAllText((Join-Path $LogDir ('gui-' + (Get-Date -Format 'yyyy-MM-dd') + '.log')), $sb.ToString(), [Text.Encoding]::UTF8)
    } catch { }
}

function Show-Toast([string]$title, [string]$sub, [bool]$bad = $false) {
    if ($bad) { Play-Sfx 'fail' } else { Play-Sfx 'ok' }
    $ui.ToastTitle.Text = $title
    $ui.ToastTitleShadow.Text = $title
    $ui.ToastSub.Text = $sub
    if ($bad) { $ui.ToastOuter.Fill = $BrushRed; $ui.ToastInner.Fill = $BrushInk }
    else      { $ui.ToastOuter.Fill = $BrushInk; $ui.ToastInner.Fill = $BrushRed }

    $ui.Toast.Visibility = 'Visible'
    $ease = New-Object System.Windows.Media.Animation.BackEase
    $ease.EasingMode = 'EaseOut'; $ease.Amplitude = 0.5
    foreach ($prop in @([System.Windows.Media.ScaleTransform]::ScaleXProperty, [System.Windows.Media.ScaleTransform]::ScaleYProperty)) {
        $a = New-Object System.Windows.Media.Animation.DoubleAnimation
        $a.From = 0.2; $a.To = 1; $a.Duration = New-Duration 280; $a.EasingFunction = $ease
        $ui.ToastScale.BeginAnimation($prop, $a)
    }
    $fade = New-Object System.Windows.Media.Animation.DoubleAnimation
    $fade.From = 1; $fade.To = 0; $fade.BeginTime = [TimeSpan]::FromMilliseconds(1500); $fade.Duration = New-Duration 350
    $fade.Add_Completed({ if ($ui.Toast.Opacity -le 0.01) { $ui.Toast.Visibility = 'Collapsed' } })
    $ui.Toast.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $fade)
}

$script:ConfirmYes = $null
function Ask-Confirm([string]$text, [scriptblock]$onYes) {
    $script:ConfirmYes = $onYes
    $ui.ConfirmText.Text = $text
    $ui.Confirm.Visibility = 'Visible'
    Play-Sfx 'open'
}

# ---------------------------------------------------------------- async runner
# Work runs in a separate runspace so the window keeps animating.
$AsyncPrelude = @'
$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'   # the progress bar slows Invoke-WebRequest down many times in PowerShell 5.1
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
function Invoke-Cmd([string]$CmdLine) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $env:ComSpec
    $psi.Arguments = '/d /s /c "' + $CmdLine + ' 2>&1"'
    $psi.WorkingDirectory = $Root
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardInput = $true
    $psi.CreateNoWindow = $true
    try { $psi.StandardOutputEncoding = [Text.Encoding]::GetEncoding([Globalization.CultureInfo]::CurrentCulture.TextInfo.OEMCodePage) } catch { }
    $p = [Diagnostics.Process]::Start($psi)
    $p.StandardInput.Close()
    $out = $p.StandardOutput.ReadToEnd()
    $p.WaitForExit()
    [pscustomobject]@{ Code = $p.ExitCode; Out = $out }
}
'@

$script:Jobs = New-Object System.Collections.ArrayList
$script:BusyButtons = @('BtnRun','BtnStop','BtnInstall','BtnRemove','BtnRestart','BtnRestart2','BtnCheckVer','BtnIpsetUpd',
                        'BtnHostsUpd','BtnDiag','BtnFixConflicts','BtnDiscordCache','BtnDoUpdate','BtnRollback','UpdateBadge',
                        'BtnRunLog','BtnTuneStart','BtnTuneRun','BtnTuneInstall','BtnTuneEdit','BtnBldCheck','BtnBldSave','BtnBldSaveRun',
                        'BtnBldDelete','BtnListsSave','BtnGfSave','BtnFakeSave')

$script:BusyShown = $false
function Update-Busy {
    $busy = $script:Jobs.Count -gt 0
    if ($busy -ne $script:BusyShown) {
        $script:BusyShown = $busy
        $spin = $null
        if ($busy) {
            $spin = New-Object System.Windows.Media.Animation.DoubleAnimation
            $spin.From = 0; $spin.To = 360; $spin.Duration = New-Duration 900
            $spin.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
        }
        $ui.BusySpin.BeginAnimation([System.Windows.Media.RotateTransform]::AngleProperty, $spin)
    }
    if ($busy) { $ui.BusyPanel.Visibility = 'Visible' } else { $ui.BusyPanel.Visibility = 'Collapsed' }
    $ui.BtnTuneStop.IsEnabled = [bool]$script:TuneSync
    $ui.BtnTuneReport.IsEnabled = [bool]($script:TuneResult -and $script:TuneResult.Report)
    $ui.TuneModeAll.IsEnabled = -not $busy; $ui.TuneModeParams.IsEnabled = -not $busy
    $ui.TuneBase.IsEnabled = (-not $busy) -and [bool]$ui.TuneModeParams.IsChecked
    foreach ($b in $script:BusyButtons) {
        if (-not $ui.ContainsKey($b)) { continue }
        if ($busy) { $ui[$b].IsEnabled = $false }
        elseif ($b -eq 'BtnFixConflicts') { $ui[$b].IsEnabled = $script:HasConflicts }
        elseif ($b -eq 'BtnDoUpdate') { $ui[$b].IsEnabled = [bool]$script:Release }
        elseif ($b -eq 'BtnRollback') { $ui[$b].IsEnabled = [bool]$script:Backup }
        elseif ($b -in @('BtnTuneRun', 'BtnTuneInstall', 'BtnTuneEdit')) { $ui[$b].IsEnabled = [bool]($script:TuneResult -and $script:TuneResult.Best) }
        elseif ($b -eq 'BtnBldDelete') { $ui[$b].IsEnabled = [bool]($script:Bld -and $script:Bld.Path -and $script:Bld.Name -like 'general (CUSTOM*') }
        else { $ui[$b].IsEnabled = $true }
    }
}

function Start-Async([string]$Label, [scriptblock]$Work, [hashtable]$Vars, [scriptblock]$OnDone, $Ctx = $null) {
    if ($script:Jobs.Count -gt 0) { Write-Log 'Подождите, предыдущее действие ещё выполняется.'; return }
    $rs = [runspacefactory]::CreateRunspace()
    $rs.Open()
    $rs.SessionStateProxy.SetVariable('Root', $Root)
    if ($Vars) { foreach ($k in $Vars.Keys) { $rs.SessionStateProxy.SetVariable($k, $Vars[$k]) } }
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    $null = $ps.AddScript($AsyncPrelude + "`n" + $Work.ToString())
    $handle = $ps.BeginInvoke()
    $null = $script:Jobs.Add([pscustomobject]@{ PS = $ps; RS = $rs; Handle = $handle; OnDone = $OnDone; Ctx = $Ctx; Label = $Label })
    Write-Log ("» " + $Label)
    Update-Busy
}

function Complete-Jobs {
    foreach ($job in @($script:Jobs)) {
        if (-not $job.Handle.IsCompleted) { continue }
        $result = $null; $errs = @()
        try { $result = $job.PS.EndInvoke($job.Handle) } catch { $errs += $_.Exception.Message }
        foreach ($e in $job.PS.Streams.Error) { $errs += $e.ToString() }
        $job.PS.Dispose(); $job.RS.Close(); $job.RS.Dispose()
        $script:Jobs.Remove($job)
        Update-Busy
        $out = $null
        if ($result -and $result.Count -gt 0) { $out = $result[$result.Count - 1] }
        try { & $job.OnDone $out $errs $job.Ctx } catch { Write-Log ("Ошибка: " + $_.Exception.Message) }
        Refresh-Status
    }
}

# ---------------------------------------------------------------- state helpers
function Get-Strategies {
    Get-ChildItem -LiteralPath $Root -Filter '*.bat' -File |
        Where-Object { $_.Name -notlike 'service*' } |
        Sort-Object { [regex]::Replace($_.BaseName, '\d+', { $args[0].Value.PadLeft(8, '0') }) } |
        ForEach-Object { $_.BaseName }
}

function Get-SvcState([string]$name) {
    $s = Get-Service -Name $name -ErrorAction SilentlyContinue
    if ($s) { return $s.Status.ToString() }
    return $null
}

function Get-InstalledStrategy {
    try {
        $p = Get-ItemProperty -LiteralPath 'HKLM:\System\CurrentControlSet\Services\zapret' -Name 'zapret-discord-youtube' -ErrorAction Stop
        return $p.'zapret-discord-youtube'
    } catch { return $null }
}

function Get-ManualStrategy {
    foreach ($p in @(Get-Process -Name winws2 -ErrorAction SilentlyContinue)) {
        if ($p.MainWindowTitle -match '^zapret:\s*(.+)$') { return $Matches[1].Trim() }
    }
    if (Test-Path -LiteralPath $GuiLastFile) {
        try { return ([IO.File]::ReadAllText($GuiLastFile)).Trim() } catch { }
    }
    return $null
}

function Ensure-UserLists {
    $pairs = @(
        @{ F = 'ipset-exclude-user.txt'; C = "203.0.113.113/32`r`n" },
        @{ F = 'list-general-user.txt';  C = "# Never leave this file empty`r`ndomain.example.abc`r`n" },
        @{ F = 'list-exclude-user.txt';  C = "domain.example.abc`r`n" }
    )
    foreach ($p in $pairs) {
        $path = Join-Path $Lists $p.F
        if (-not (Test-Path -LiteralPath $path)) { [IO.File]::WriteAllText($path, $p.C, [Text.Encoding]::ASCII) }
    }
}

function New-StatusRow([string]$label, [string]$value, $brush) {
    $g = New-Object System.Windows.Controls.Grid
    $g.Margin = '0,3,0,3'
    $c1 = New-Object System.Windows.Controls.ColumnDefinition; $c1.Width = New-Object System.Windows.GridLength 190
    $c2 = New-Object System.Windows.Controls.ColumnDefinition
    $g.ColumnDefinitions.Add($c1); $g.ColumnDefinitions.Add($c2)
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text = $label; $t.FontSize = 15; $t.FontWeight = [System.Windows.FontWeights]::Bold; $t.Foreground = $BrushInk; $t.VerticalAlignment = 'Center'
    $b = New-Object System.Windows.Controls.Border
    $b.Background = $brush; $b.Padding = '12,4,16,4'; $b.HorizontalAlignment = 'Left'
    $b.RenderTransform = New-Object System.Windows.Media.SkewTransform -ArgumentList -12, 0
    $v = New-Object System.Windows.Controls.TextBlock
    $v.Text = $value; $v.FontFamily = 'Arial Black'; $v.FontSize = 14; $v.Foreground = $BrushPaper; $v.TextWrapping = 'Wrap'
    $b.Child = $v
    [System.Windows.Controls.Grid]::SetColumn($b, 1)
    $null = $g.Children.Add($t); $null = $g.Children.Add($b)
    return $g
}

function Format-SvcState($state) {
    if (-not $state)                 { return @('НЕ УСТАНОВЛЕНА', $BrushGray) }
    if ($state -eq 'Running')        { return @('РАБОТАЕТ', $BrushGreen) }
    if ($state -eq 'Stopped')        { return @('ОСТАНОВЛЕНА', $BrushGray) }
    if ($state -eq 'StopPending')    { return @('ЗАВИСЛА (STOP_PENDING) — запустите диагностику', $BrushAmber) }
    if ($state -eq 'StartPending')   { return @('ЗАПУСКАЕТСЯ', $BrushAmber) }
    return @(([string]$state).ToUpper(), $BrushAmber)
}

function Refresh-Status([switch]$Full) {
    $svc = Get-SvcState 'zapret'
    $wd  = Get-SvcState 'WinDivert'
    $procRunning = @(Get-Process -Name winws2 -ErrorAction SilentlyContinue).Count -gt 0
    $installed = Get-InstalledStrategy

    if ($svc -eq 'Running') {
        $ui.StatusDot.Fill = $BrushGreen
        $ui.StatusText.Text = "АКТИВЕН  ·  СЛУЖБА  ·  $installed"
    } elseif ($procRunning) {
        $ui.StatusDot.Fill = $BrushGreen
        $name = Get-ManualStrategy
        if (-not $name) { $name = '?' }
        $ui.StatusText.Text = "АКТИВЕН  ·  РУЧНОЙ ЗАПУСК  ·  $name"
    } elseif ($script:VpnPausedCtx) {
        $ui.StatusDot.Fill = $BrushRed
        $ui.StatusText.Text = 'ПАУЗА  ·  ВКЛЮЧЁН VPN'
    } else {
        $ui.StatusDot.Fill = $BrushRed
        $ui.StatusText.Text = 'ОБХОД ВЫКЛЮЧЕН'
    }

    $ui.StatusRows.Children.Clear()
    $s = Format-SvcState $svc
    $null = $ui.StatusRows.Children.Add((New-StatusRow 'Служба zapret' $s[0] $s[1]))
    if ($installed) { $null = $ui.StatusRows.Children.Add((New-StatusRow 'Стратегия службы' $installed $BrushInk)) }
    $s = Format-SvcState $wd
    if ($null -eq $wd) { $s = @('НЕ ЗАГРУЖЕН', $BrushGray) }
    $null = $ui.StatusRows.Children.Add((New-StatusRow 'Драйвер WinDivert' $s[0] $s[1]))
    if ($procRunning) { $p = @('ЗАПУЩЕН', $BrushGreen) } else { $p = @('НЕ ЗАПУЩЕН', $BrushRed) }
    $null = $ui.StatusRows.Children.Add((New-StatusRow 'Процесс winws2.exe' $p[0] $p[1]))
    if (-not (Test-Path -LiteralPath (Join-Path $Bin 'WinDivert64.sys'))) {
        $null = $ui.StatusRows.Children.Add((New-StatusRow 'WinDivert64.sys' 'ФАЙЛ НЕ НАЙДЕН' $BrushRed))
    }
    if (-not $Full) {
        if ($script:LastTsRow) { $null = $ui.StatusRows.Children.Add((New-StatusRow 'TCP timestamps' $script:LastTsRow[0] $script:LastTsRow[1])) }
        return
    }
    $ts = 'выкл'
    try {
        $line = (netsh interface tcp show global) | Where-Object { $_ -match '(?i)timestamps|метк' } | Select-Object -First 1
        if ($line -match '(?i)enabled|включ') { $ts = 'вкл' }
    } catch { }
    if ($ts -eq 'вкл') { $script:LastTsRow = @('ВКЛЮЧЕНЫ', $BrushGreen) }
    else { $script:LastTsRow = @('ВЫКЛ (включатся при запуске)', $BrushAmber) }
    $null = $ui.StatusRows.Children.Add((New-StatusRow 'TCP timestamps' $script:LastTsRow[0] $script:LastTsRow[1]))
}

# ---------------------------------------------------------------- settings: files
$GameFile    = Join-Path $Utils 'game_filter.enabled'
$WsFile      = Join-Path $Utils 'youtube_ws.enabled'
$UpdFile     = Join-Path $Utils 'check_updates.enabled'
$IpsetFile   = Join-Path $Lists 'ipset-all.txt'
$IpsetBackup = Join-Path $Lists 'ipset-all.txt.backup'
$IpsetNone   = '203.0.113.113/32'

function Test-PortRange([string]$s) {
    if ($null -eq $s) { return $null }
    $s = $s -replace '\s', ''
    if (-not $s) { return $null }
    foreach ($item in $s.Split(',')) {
        if ($item -notmatch '^([1-9]\d{0,4})(?:-([1-9]\d{0,4}))?$') { return $null }
        $a = [int]$Matches[1]
        $b = $a
        if ($Matches[2]) { $b = [int]$Matches[2] }
        if ($a -gt 65535 -or $b -gt 65535 -or $a -gt $b) { return $null }
    }
    return $s
}

function Read-GameFilter {
    $r = @{ Mode = 'disabled'; Tcp = '1024-65535'; Udp = '1024-65535' }
    if (-not (Test-Path -LiteralPath $GameFile)) { return $r }
    $tcpC = $null; $udpC = $null
    foreach ($line in [IO.File]::ReadAllLines($GameFile)) {
        $parts = $line.Split('=', 2)
        $k = $parts[0].Trim().ToLower()
        $v = $null
        if ($parts.Count -gt 1) { $v = $parts[1].Trim() }
        switch ($k) {
            'mode' { if ($v) { $r.Mode = $v.ToLower() } }
            'all'  { $r.Mode = 'all' }
            'tcp'  { if ($v) { $tcpC = $v } else { $r.Mode = 'tcp' } }
            'udp'  { if ($v) { $udpC = $v } else { $r.Mode = 'udp' } }
        }
    }
    $t = Test-PortRange $tcpC; if ($t) { $r.Tcp = $t }
    $u = Test-PortRange $udpC; if ($u) { $r.Udp = $u }
    if (@('all', 'tcp', 'udp') -notcontains $r.Mode) { $r.Mode = 'disabled' }
    return $r
}

function Get-IpsetMode {
    if (-not (Test-Path -LiteralPath $IpsetFile)) { return 'any' }
    $txt = [IO.File]::ReadAllText($IpsetFile)
    if ($txt.Length -eq 0) { return 'any' }
    if ($txt.Contains($IpsetNone)) { return 'none' }
    return 'loaded'
}

function Set-IpsetMode([string]$target) {
    $cur = Get-IpsetMode
    if ($cur -eq $target) { return $true }
    if ($target -eq 'loaded') {
        if (-not (Test-Path -LiteralPath $IpsetBackup)) {
            Write-Log 'Нет резервной копии ipset. Сначала нажмите «ОБНОВИТЬ IPSET» в разделе ОБНОВЛЕНИЯ.'
            Show-Toast 'ОШИБКА!' 'нет копии списка IP' $true
            return $false
        }
        Move-Item -LiteralPath $IpsetBackup -Destination $IpsetFile -Force
    } else {
        if ($cur -eq 'loaded') { Move-Item -LiteralPath $IpsetFile -Destination $IpsetBackup -Force }
        if ($target -eq 'none') { [IO.File]::WriteAllText($IpsetFile, "$IpsetNone`r`n", [Text.Encoding]::ASCII) }
        else { [IO.File]::WriteAllText($IpsetFile, '', [Text.Encoding]::ASCII) }
    }
    return $true
}

function Get-WsMode {
    $modes = @('disabled', 'ws-fake', 'ws-disorder', 'ws-disorder2')
    if (-not (Test-Path -LiteralPath $WsFile)) { return 'ws-disorder' }
    foreach ($line in [IO.File]::ReadAllLines($WsFile)) {
        if ($line.Trim() -match '^(?i)mode=([a-z][a-z0-9-]*)$') {
            $m = $Matches[1].ToLower()
            if ($modes -contains $m) { return $m }
        }
    }
    return 'disabled'
}

$script:HashCache = @{}
# SHA-256 of a file, remembered until its size or time changes (Settings opens often)
function Get-CachedHash([IO.FileInfo]$f) {
    $key = $f.FullName + '|' + $f.Length + '|' + $f.LastWriteTimeUtc.Ticks
    $h = $script:HashCache[$key]
    if (-not $h) { $h = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash; $script:HashCache[$key] = $h }
    return $h
}
function Get-Fakes {
    $list = @()
    foreach ($f in @(Get-ChildItem -LiteralPath $Bin -Filter '*.bin' -File | Sort-Object Name)) {
        if ($f.BaseName -like 'ACTIVE_*') { continue }
        $list += [pscustomobject]@{ Name = $f.BaseName; Path = $f.FullName; Hash = (Get-CachedHash $f) }
    }
    return ,$list
}
$script:CountCache = @{}
function Get-LineCount([string]$path) {
    if (-not (Test-Path -LiteralPath $path)) { return 0 }
    $f = Get-Item -LiteralPath $path
    $key = $f.FullName + '|' + $f.Length + '|' + $f.LastWriteTimeUtc.Ticks
    if (-not $script:CountCache.ContainsKey($key)) {
        $n = 0
        foreach ($l in [IO.File]::ReadLines($path)) { if ($l.Trim().Length) { $n++ } }
        $script:CountCache[$key] = $n
    }
    return $script:CountCache[$key]
}

# scheduled tasks are slow to query (CIM): ask in the background, fill in when ready
$script:TaskQ = $null
function Start-TaskQuery {
    if ($script:TaskQ) { return }
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
    $rs.SessionStateProxy.SetVariable('Names', @($ZUpdTask, $AsTask))
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    $null = $ps.AddScript({
        $r = @{}
        foreach ($n in $Names) { $r[$n] = [bool](Get-ScheduledTask -TaskName $n -ErrorAction SilentlyContinue) }
        $r
    })
    $script:TaskQ = [pscustomobject]@{ PS = $ps; RS = $rs; H = $ps.BeginInvoke() }
}
function Complete-TaskQuery {
    $q = $script:TaskQ
    if (-not $q -or -not $q.H.IsCompleted) { return }
    $script:TaskQ = $null
    $r = $null
    try { $r = @($q.PS.EndInvoke($q.H))[0] } catch { }
    try { $q.PS.Dispose(); $q.RS.Close(); $q.RS.Dispose() } catch { }
    if (-not $r) { return }
    if ($r[$ZUpdTask]) { $ui.UpdTaskInfo.Text = 'Фоновая задача Windows «' + $ZUpdTask + '»: включена (ежедневно и после загрузки). Лог — utils\logs\updater.log.' }
    else { $ui.UpdTaskInfo.Text = 'Фоновая задача Windows: нет.' }
    $script:Loading = $true
    try { if ($r[$AsTask]) { $ui.AsOn.IsChecked = $true } else { $ui.AsOff.IsChecked = $true } }
    finally { $script:Loading = $false }
}

$script:Loading = $false
$script:Fakes = @()
function Load-Settings {
    $script:Loading = $true
    try {
        $gf = Read-GameFilter
        switch ($gf.Mode) { 'all' { $ui.GfAll.IsChecked = $true } 'tcp' { $ui.GfTcp.IsChecked = $true } 'udp' { $ui.GfUdp.IsChecked = $true } default { $ui.GfOff.IsChecked = $true } }
        $ui.GfTcpPorts.Text = $gf.Tcp
        $ui.GfUdpPorts.Text = $gf.Udp

        switch (Get-IpsetMode) { 'loaded' { $ui.IpLoaded.IsChecked = $true } 'none' { $ui.IpNone.IsChecked = $true } default { $ui.IpAny.IsChecked = $true } }

        switch (Get-WsMode) { 'ws-fake' { $ui.WsFake.IsChecked = $true } 'ws-disorder' { $ui.WsDisorder.IsChecked = $true } 'ws-disorder2' { $ui.WsDisorder2.IsChecked = $true } default { $ui.WsDisabled.IsChecked = $true } }

        switch (Get-ZUpdateMode $UpdFile) { 'auto' { $ui.UpdAuto.IsChecked = $true } 'ask' { $ui.UpdOn.IsChecked = $true } default { $ui.UpdOff.IsChecked = $true } }
        Start-TaskQuery
        Load-WdPanel
        Load-SndPanel
        Load-VpnPanel
        Load-DohPanel

        $script:Fakes = Get-Fakes
        $names = @($script:Fakes | ForEach-Object { $_.Name })
        $ui.FakeDiscord.ItemsSource = $names
        $ui.FakeGame.ItemsSource = $names
        foreach ($pair in @(@('ACTIVE_DISCORD_UDP.bin', $ui.FakeDiscord), @('ACTIVE_GAME_UDP.bin', $ui.FakeGame))) {
            $active = Join-Path $Bin $pair[0]
            $pair[1].SelectedIndex = -1
            if (Test-Path -LiteralPath $active) {
                $h = Get-CachedHash (Get-Item -LiteralPath $active)
                for ($i = 0; $i -lt $script:Fakes.Count; $i++) {
                    if ($script:Fakes[$i].Hash -eq $h) { $pair[1].SelectedIndex = $i; break }
                }
            }
        }

        $ipMode = Get-IpsetMode
        $ipsetCount = 0
        if ($ipMode -eq 'loaded') { $ipsetCount = Get-LineCount $IpsetFile }
        elseif (Test-Path -LiteralPath $IpsetBackup) { $ipsetCount = Get-LineCount $IpsetBackup }
        $ui.IpsetInfo.Text = "Список IP (ipset-all): $ipsetCount записей, режим «$ipMode»."
    } finally {
        $script:Loading = $false
    }
}

function Show-RestartNotice { $ui.RestartNotice.Visibility = 'Visible'; $ui.BtnListsRestart.Visibility = 'Visible' }

# ---------------------------------------------------------------- actions
function Get-SelectedStrategy {
    $s = $ui.StrategyList.SelectedItem
    if (-not $s) { Show-Toast 'СТОП!' 'сначала выберите стратегию' $true; return $null }
    return [string]$s
}

function Stop-Winws {
    foreach ($p in @(Get-Process -Name winws2, winws -ErrorAction SilentlyContinue)) {
        try { $p.Kill(); $p.WaitForExit(3000) | Out-Null } catch { }
    }
}

$script:LaunchCheck = $null
function Start-Strategy([string]$name, [switch]$WithLog) {
    if ((Get-SvcState 'zapret') -eq 'Running') {
        Write-Log 'zapret уже работает как служба. Удалите службу (раздел СЛУЖБА), чтобы запускать вручную.'
        Show-Toast 'СТОП!' 'уже работает служба' $true
        return
    }
    $file = Join-Path $Root ($name + '.bat')
    if (-not (Test-Path -LiteralPath $file)) { Write-Log "Файл не найден: $file"; return }
    Stop-Winws
    [IO.File]::WriteAllText($GuiLastFile, $name, [Text.Encoding]::UTF8)
    $runFile = $file
    if ($WithLog) {
        if (-not (Test-Path -LiteralPath $LogDir)) { New-Item -ItemType Directory -Path $LogDir -Force | Out-Null }
        $dbg = Join-Path $LogDir 'winws2-debug.log'
        if (Test-Path -LiteralPath $dbg) { Move-Item -LiteralPath $dbg -Destination (Join-Path $LogDir 'winws2-debug.prev.log') -Force -ErrorAction SilentlyContinue }
        $runFile = New-StrategyRunCopy ([IO.File]::ReadAllText($file)) 'debug' $name
    }
    Start-Process -FilePath $env:ComSpec -ArgumentList ('/d /s /c ""' + $runFile + '""') -WorkingDirectory $Root -WindowStyle Hidden | Out-Null
    if ($WithLog) { Write-Log "Запуск с отладкой: $name → utils\logs\winws2-debug.log" } else { Write-Log "Запуск стратегии: $name" }
    $script:LaunchCheck = @{ Name = $name; At = (Get-Date) }
    $ui.RestartNotice.Visibility = 'Collapsed'
    $ui.BtnListsRestart.Visibility = 'Collapsed'
}

function Check-Launch {
    if (-not $script:LaunchCheck) { return }
    $elapsed = ((Get-Date) - $script:LaunchCheck.At).TotalSeconds
    $running = @(Get-Process -Name winws2 -ErrorAction SilentlyContinue).Count -gt 0
    if ($running -and $elapsed -ge 1.5) {
        Write-Log ("winws2 запущен: " + $script:LaunchCheck.Name)
        if ($script:Jobs.Count -eq 0) { Remove-StrategyRunCopies }
        Show-Toast 'ПОЕХАЛИ!' $script:LaunchCheck.Name
        $script:LaunchCheck = $null
        Refresh-Status
    } elseif ($elapsed -gt 10) {
        Write-Log 'winws2 не запустился за 10 секунд. Запустите стратегию двойным кликом по .bat, чтобы увидеть ошибку, или откройте ДИАГНОСТИКУ.'
        Show-Toast 'ПРОВАЛ!' 'winws2 не запустился' $true
        $script:LaunchCheck = $null
        Refresh-Status
    }
}

function Install-Strategy([string]$name) {
    Stop-Winws
    $work = {
        $r = Invoke-Cmd ('"' + (Join-Path $Root 'service.bat') + '" gui_install "' + $Strategy + '.bat"')
        $r
    }
    Start-Async "Установка службы: $name" $work @{ Strategy = $name } {
        param($res, $errs, $ctx)
        if ($res) { Write-Log $res.Out }
        foreach ($e in $errs) { Write-Log $e }
        Start-Sleep -Milliseconds 300
        if ((Get-SvcState 'zapret') -eq 'Running') {
            Show-Toast 'СЛУЖБА!' ("установлена: " + $ctx)
            $ui.RestartNotice.Visibility = 'Collapsed'
        } else {
            Show-Toast 'ПРОВАЛ!' 'служба не запустилась — см. лог' $true
        }
    } $name
}

function Remove-Services {
    $work = {
        $cmds = @(
            'net stop zapret', 'sc delete zapret',
            'taskkill /IM winws.exe /IM winws2.exe /F',
            'net stop WinDivert', 'sc delete WinDivert',
            'net stop WinDivert14', 'sc delete WinDivert14'
        )
        $log = ''
        foreach ($c in $cmds) { $r = Invoke-Cmd $c; $log += "> $c`r`n" + $r.Out.Trim() + "`r`n" }
        $log
    }
    Start-Async 'Удаление служб zapret и WinDivert' $work @{} {
        param($res, $errs, $ctx)
        if ($res) { Write-Log $res }
        if (-not (Get-SvcState 'zapret')) { Show-Toast 'ЧИСТО!' 'службы удалены' } else { Show-Toast 'ХМ...' 'служба ещё на месте' $true }
    }
}

function Restart-Current {
    $installed = Get-InstalledStrategy
    if ($installed -and (Get-SvcState 'zapret')) { Install-Strategy $installed; return }
    $manual = Get-ManualStrategy
    if ($manual -and (Test-Path -LiteralPath (Join-Path $Root ($manual + '.bat')))) { Start-Strategy $manual; return }
    Show-Toast 'СТОП!' 'нечего перезапускать' $true
    Write-Log 'Нет активной службы или ручного запуска. Выберите стратегию в разделе ЗАПУСК.'
}

# ---------------------------------------------------------------- diagnostics
$DiagWork = {
    $items = New-Object System.Collections.ArrayList
    function Add-R([string]$l, [string]$t) { [void]$items.Add([pscustomobject]@{ L = $l; T = $t }) }
    $running = @(Get-Service -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Running' })
    function Find-Svc([string[]]$all) {
        @($running | Where-Object {
            $svc = $_; $ok = $false
            foreach ($field in @($svc.Name, $svc.DisplayName)) {
                $hit = $true
                foreach ($w in $all) { if ($field -notmatch [regex]::Escape($w)) { $hit = $false } }
                if ($hit) { $ok = $true }
            }
            $ok
        })
    }

    $bfe = Get-Service BFE -ErrorAction SilentlyContinue
    if ($bfe -and $bfe.Status -eq 'Running') { Add-R ok 'Base Filtering Engine работает' }
    else { Add-R fail 'Base Filtering Engine не запущен — без него zapret не работает' }

    $is = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
    if ($is -and $is.ProxyEnable -eq 1) { Add-R warn ("Включён системный прокси: " + $is.ProxyServer + ". Отключите, если не пользуетесь им") }
    else { Add-R ok 'Системный прокси не используется' }

    $line = (netsh interface tcp show global) | Where-Object { $_ -match '(?i)timestamps|метк' } | Select-Object -First 1
    if ($line -and $line -match '(?i)enabled|включ') { Add-R ok 'TCP timestamps включены' }
    else {
        netsh interface tcp set global timestamps=enabled | Out-Null
        if ($LASTEXITCODE -eq 0) { Add-R ok 'TCP timestamps были выключены — включены' } else { Add-R fail 'Не удалось включить TCP timestamps' }
    }

    if (Get-Process -Name AdguardSvc -ErrorAction SilentlyContinue) { Add-R fail 'Найден Adguard — может ломать Discord (issue #417)' } else { Add-R ok 'Adguard не найден' }
    if ((Find-Svc @('Killer')).Count) { Add-R fail 'Найдены службы Killer — конфликтуют с zapret' } else { Add-R ok 'Killer не найден' }
    if ((Find-Svc @('Intel', 'Connectivity', 'Network')).Count) { Add-R fail 'Найден Intel Connectivity Network Service — конфликтует с zapret' } else { Add-R ok 'Intel Connectivity не найден' }
    if ((Find-Svc @('TracSrvWrapper')).Count -or (Find-Svc @('EPWD')).Count) { Add-R fail 'Найден Check Point — конфликтует, попробуйте удалить' } else { Add-R ok 'Check Point не найден' }
    if ((Find-Svc @('SmartByte')).Count) { Add-R fail 'Найден SmartByte — отключите его через services.msc' } else { Add-R ok 'SmartByte не найден' }

    if ($Root -match '[а-яА-ЯёЁ]') { Add-R warn 'В пути к zapret есть кириллица. Если не работает — перенесите, например, в C:\zapret' } else { Add-R ok 'Путь без кириллицы' }
    if ($env:OneDrive -and ($Root + '\').StartsWith($env:OneDrive.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) {
        Add-R fail 'zapret лежит в папке OneDrive — перенесите, например, в C:\zapret'
    } else { Add-R ok 'Не в OneDrive' }
    if (-not (Test-Path -LiteralPath (Join-Path $Root 'bin\WinDivert64.sys'))) { Add-R fail 'Файл bin\WinDivert64.sys не найден (антивирус?)' }

    # the service, the background update and the tray autostart run this folder's files with full rights
    try {
        . (Join-Path $Root 'utils\updater.ps1') -LibraryOnly
        if (Test-Path -LiteralPath (Join-Path $Root '.git')) { Add-R warn 'Запуск из рабочей копии git: права на папку не проверяются и не меняются' }
        else {
            $fp = @(Get-ZFolderProblems $Root)
            if (-not $fp.Count) { Add-R ok 'Папка zapret защищена: менять её файлы можно только с правами администратора' }
            else {
                $err = ''
                try { $null = Protect-ZFolder $Root } catch { $err = $_.Exception.Message }
                $fp2 = @(Get-ZFolderProblems $Root)
                if (-not $fp2.Count) { Add-R ok ('Файлы zapret мог изменить кто угодно без прав администратора (' + $fp[0] + ') — запись закрыта') }
                else { Add-R fail ('Файлы zapret может изменить программа без прав администратора: ' + $fp2[0] + $(if ($err) { '. ' + $err } else { '' })) }
            }
        }
        $lp = @(Get-ZLocationProblems $Root)
        if ($lp.Count) { Add-R fail ('Папку zapret можно подменить без прав администратора: ' + $lp[0] + '. Перенесите её, например, в C:\zapret — пока она здесь, фоновое обновление и автозапуск в трей не включаются') }
        else { Add-R ok 'Папка zapret лежит там, где её не подменить без прав администратора' }
    } catch { Add-R warn ('Права на папку проверить не удалось: ' + $_.Exception.Message) }

    $vpn = @($running | Where-Object { $_.Name -match 'VPN|HappService' -or $_.DisplayName -match 'VPN|HappService' } | ForEach-Object { $_.Name })
    if ($vpn.Count) { Add-R warn ('Найдены VPN-службы: ' + ($vpn -join ', ') + '. Отключите VPN') } else { Add-R ok 'VPN-службы не найдены' }

    $doh = 0
    try {
        $doh = @(Get-ChildItem -Recurse -Path 'HKLM:\System\CurrentControlSet\Services\Dnscache\InterfaceSpecificParameters\' -ErrorAction SilentlyContinue |
            Get-ItemProperty -ErrorAction SilentlyContinue | Where-Object { $_.DohFlags -gt 0 }).Count
    } catch { }
    if ($doh -gt 0) { Add-R ok 'Защищённый DNS (DoH) настроен' }
    else { Add-R warn 'Настройте защищённый DNS (DoH) в браузере или в параметрах Windows 11' }

    $hosts = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
    if ((Test-Path -LiteralPath $hosts) -and (Select-String -LiteralPath $hosts -Pattern 'youtube\.com|youtu\.be' -Quiet)) {
        Add-R warn 'В hosts есть записи youtube.com / youtu.be — они могут мешать YouTube'
    }

    $winws = @(Get-Process -Name winws2 -ErrorAction SilentlyContinue).Count -gt 0
    $wd = Get-Service -Name WinDivert -ErrorAction SilentlyContinue
    $orphan = (-not $winws) -and $wd -and ($wd.Status -eq 'Running' -or $wd.Status -eq 'StopPending')
    if ($orphan) { Add-R warn 'winws2 не запущен, но WinDivert активен — нажмите «УБРАТЬ КОНФЛИКТЫ»' }

    $conf = @()
    foreach ($s in @('GoodbyeDPI', 'discordfix_zapret', 'winws1', 'winws2')) {
        if (Get-Service -Name $s -ErrorAction SilentlyContinue) { $conf += $s }
    }
    if ($conf.Count) { Add-R fail ('Конфликтующие обходы: ' + ($conf -join ', ') + ' — нажмите «УБРАТЬ КОНФЛИКТЫ»') }
    else { Add-R ok 'Других обходов DPI не найдено' }

    [pscustomobject]@{ Items = $items; Conflicts = $conf; Orphan = [bool]$orphan }
}

$script:HasConflicts = $false
$script:Conflicts = @()

function New-DiagRow([string]$level, [string]$text) {
    $dp = New-Object System.Windows.Controls.DockPanel
    $dp.Margin = '0,3,0,3'
    $b = New-Object System.Windows.Controls.Border
    $b.Width = 46; $b.Margin = '0,0,12,0'; $b.VerticalAlignment = 'Top'; $b.Padding = '0,2,0,2'
    $b.RenderTransform = New-Object System.Windows.Media.SkewTransform -ArgumentList -12, 0
    $mark = New-Object System.Windows.Controls.TextBlock
    $mark.FontFamily = 'Arial Black'; $mark.FontSize = 13; $mark.HorizontalAlignment = 'Center'; $mark.Foreground = $BrushPaper
    switch ($level) {
        'ok'   { $b.Background = $BrushInk;   $mark.Text = 'OK' }
        'warn' { $b.Background = $BrushAmber; $mark.Text = '?!' }
        default { $b.Background = $BrushRed;  $mark.Text = '✖' }
    }
    $b.Child = $mark
    [System.Windows.Controls.DockPanel]::SetDock($b, 'Left')
    $t = New-Object System.Windows.Controls.TextBlock
    $t.Text = $text; $t.TextWrapping = 'Wrap'; $t.FontSize = 14; $t.Foreground = $BrushInk; $t.VerticalAlignment = 'Center'
    if ($level -ne 'ok') { $t.FontWeight = [System.Windows.FontWeights]::Bold }
    $null = $dp.Children.Add($b); $null = $dp.Children.Add($t)
    return $dp
}

function Run-Diagnostics {
    Start-Async 'Диагностика' $DiagWork @{} {
        param($res, $errs, $ctx)
        foreach ($e in $errs) { Write-Log $e }
        if (-not $res) { Show-Toast 'ОШИБКА!' 'диагностика не удалась' $true; return }
        $ui.DiagRows.Children.Clear()
        $bad = 0
        foreach ($i in $res.Items) {
            $null = $ui.DiagRows.Children.Add((New-DiagRow $i.L $i.T))
            if ($i.L -ne 'ok') { $bad++ }
        }
        $script:Conflicts = @($res.Conflicts)
        $script:HasConflicts = ($script:Conflicts.Count -gt 0) -or $res.Orphan
        Update-Busy
        if ($bad -eq 0) { Show-Toast 'ВСЁ ЧИСТО!' 'проблем не найдено' } else { Show-Toast "ЗАМЕЧАНИЙ: $bad" 'смотрите список' $true }
        Write-Log "Диагностика завершена, замечаний: $bad"
    }
}

function Fix-Conflicts {
    $work = {
        $log = ''
        foreach ($s in $Conflicts) {
            foreach ($c in @("net stop `"$s`"", "sc delete `"$s`"")) { $r = Invoke-Cmd $c; $log += "> $c`r`n" + $r.Out.Trim() + "`r`n" }
        }
        foreach ($c in @('net stop WinDivert', 'sc delete WinDivert', 'net stop WinDivert14', 'sc delete WinDivert14')) {
            $r = Invoke-Cmd $c; $log += "> $c`r`n" + $r.Out.Trim() + "`r`n"
        }
        $log
    }
    Start-Async 'Удаление конфликтующих служб' $work @{ Conflicts = $script:Conflicts } {
        param($res, $errs, $ctx)
        if ($res) { Write-Log $res }
        $script:HasConflicts = $false
        Update-Busy
        Show-Toast 'ГОТОВО!' 'запустите проверку ещё раз'
    }
}

function Clear-DiscordCache {
    $work = {
        $log = ''
        $variants = @(
            @('Discord', 'discord'), @('DiscordPTB', 'discordptb'),
            @('DiscordCanary', 'discordcanary'), @('DiscordDevelopment', 'discorddevelopment')
        )
        $found = $false
        foreach ($v in $variants) {
            $dir = Join-Path $env:APPDATA $v[1]
            if (-not (Test-Path -LiteralPath $dir)) { continue }
            $found = $true
            $procs = @(Get-Process -Name $v[0] -ErrorAction SilentlyContinue)
            if ($procs.Count) {
                $procs | Stop-Process -Force -ErrorAction SilentlyContinue
                Start-Sleep -Milliseconds 800
                $log += "$($v[0]) закрыт`r`n"
            }
            foreach ($sub in @('Cache', 'Code Cache', 'GPUCache')) {
                $p = Join-Path $dir $sub
                if (Test-Path -LiteralPath $p) {
                    Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction SilentlyContinue
                    if (Test-Path -LiteralPath $p) { $log += "Не удалось удалить $p`r`n" } else { $log += "Удалено: $p`r`n" }
                }
            }
        }
        if (-not $found) { $log += "Discord не найден`r`n" }
        $log
    }
    Start-Async 'Очистка кэша Discord' $work @{} {
        param($res, $errs, $ctx)
        if ($res) { Write-Log $res }
        Show-Toast 'ГОТОВО!' 'кэш Discord очищен'
    }
}

# ---------------------------------------------------------------- updates
$AppRepo     = 'SevereClaw/ZarpetP3R'
$ReleaseUrl  = "https://github.com/$AppRepo/releases/latest"
$UpstreamUrl = 'https://raw.githubusercontent.com/Flowseal/zapret-discord-youtube/main/.service/version.txt'
$IpsetUrl    = 'https://raw.githubusercontent.com/Flowseal/zapret-discord-youtube/refs/heads/main/.service/ipset-service.txt'
$HostsUrl    = 'https://raw.githubusercontent.com/Flowseal/zapret-discord-youtube/refs/heads/main/.service/hosts'
$script:Release = $null
$script:Backup = $null    # the previous version saved by the last update, if it can be restored

# $Mode: manual (button) | startup | timer (periodic, quiet on errors)
function Check-Version([string]$Mode = 'manual') {
    $work = {
        . (Join-Path $Root 'utils\updater.ps1') -LibraryOnly
        $res = Get-ZLatestRelease
        $up = $null
        try { $up = (Invoke-WebRequest -Uri $Upstream -UseBasicParsing -TimeoutSec 8).Content.Trim() } catch { }
        $res | Add-Member -NotePropertyName Upstream -NotePropertyValue $up -PassThru
    }
    Start-Async 'Проверка обновлений ZarpetP3R' $work @{ Upstream = $UpstreamUrl } {
        param($res, $errs, $silent)
        foreach ($e in $errs) { Write-Log $e }
        if (-not $res) { return }
        $base = ($LocalVersion -split '-')[0]
        if ($res.Upstream) {
            $ui.VerUpstream.Text = "Оригинал Flowseal: $($res.Upstream) (сборка основана на $base)."
        }
        if ($res.Error) {
            $ui.VerRemote.Text = '???'
            $ui.UpdInfo.Text = 'Не удалось проверить: ' + $res.Error
            Write-Log ('Проверка обновлений: ' + $res.Error)
            if ($silent -eq 'manual') { Show-Toast 'ОШИБКА!' 'GitHub не ответил' $true }
            return
        }
        if ($res.Source -eq 'page' -and $silent -eq 'manual') { Write-Log 'GitHub API не ответил (лимит запросов?) — версия взята со страницы релизов.' }
        $ui.VerRemote.Text = $res.Version
        $cmp = Compare-AppVersion $res.Version $LocalVersion
        if ($cmp -gt 0 -and $res.ZipUrl -and -not $res.Digest) {
            $script:Release = $null
            $ui.UpdateBadge.Visibility = 'Collapsed'
            Update-Busy
            $ui.UpdInfo.Text = "Есть версия $($res.Version), но у её архива нет контрольной суммы SHA-256 — ставить его небезопасно. Скачайте архив со страницы релизов."
            Write-Log "Версия $($res.Version) без контрольной суммы SHA-256 — сама не ставится."
            if ($silent -eq 'manual') { Show-Toast 'НОВАЯ ВЕРСИЯ' 'без SHA-256 — только вручную' $true }
        } elseif ($cmp -gt 0 -and $res.ZipUrl) {
            $script:Release = $res
            $skipped = Test-ZVersionSkipped $res.Version $Root
            $ui.UpdInfo.Text = "Доступна версия $($res.Version). Нажмите «ОБНОВИТЬ»." + $(if ($skipped) { ' Сама она не поставится: с неё откатывались.' } else { '' })
            $ui.UpdateBadge.Content = "★ ОБНОВИТЬ ДО $($res.Version)"
            $ui.UpdateBadge.Visibility = 'Visible'
            Update-Busy
            Write-Log "Доступна новая версия ZarpetP3R: $($res.Version)"
            if ($silent -eq 'manual') {
                Show-Toast 'НОВАЯ ВЕРСИЯ!' $res.Version
            } elseif ($skipped) {
                Write-Log "С версии $($res.Version) откатывались — сама она не поставится, только кнопкой «ОБНОВИТЬ»."
            } elseif ((Get-ZUpdateMode $UpdFile) -eq 'auto') {
                if ($script:Jobs.Count -le 1 -and -not $script:TuneSync) {
                    Write-Log "Автообновление: ставлю $($res.Version)"
                    Show-TrayTip 'ZarpetP3R' "Обновляюсь до $($res.Version)..."
                    Start-AppUpdate
                } else {
                    Write-Log 'Автообновление отложено: идёт другая операция. Повторю позже.'
                }
            } elseif ($script:AskedVersion -ne $res.Version) {
                $script:AskedVersion = $res.Version
                $question = "Вышла ZarpetP3R $($res.Version) (у вас $LocalVersion). Обновить сейчас? Настройки и списки сохранятся, служба перезапустится."
                if ($window.IsVisible) { Ask-Confirm $question { Start-AppUpdate } }
                else {
                    $script:PendingAsk = $question
                    Show-TrayTip 'Новая версия ZarpetP3R' "Вышла $($res.Version). Нажмите, чтобы обновить."
                }
            }
        } elseif ($cmp -gt 0) {
            $ui.UpdInfo.Text = "Есть версия $($res.Version), но к релизу не приложен .zip — скачайте со страницы релизов."
        } else {
            $script:Release = $null
            $ui.UpdateBadge.Visibility = 'Collapsed'
            Update-Busy
            $ui.UpdInfo.Text = "У вас последняя версия ($LocalVersion)."
            if ($silent -eq 'manual') { Show-Toast 'АКТУАЛЬНО!' "версия $LocalVersion" }
            Write-Log "Установлена последняя версия: $LocalVersion"
        }
    } $Mode
}

$UpdateWork = {
    . (Join-Path $Root 'utils\updater.ps1') -LibraryOnly
    Invoke-ZarpetUpdateFiles $Root $ZipUrl $Digest
}
$RollbackWork = {
    . (Join-Path $Root 'utils\updater.ps1') -LibraryOnly
    Invoke-ZRollback $Root
}

function Resume-AfterFailedUpdate($ctx) {
    if ($ctx.Service -and -not (Get-SvcState 'zapret')) { Install-Strategy $ctx.Service }
    elseif ($ctx.Manual -and @(Get-Process -Name winws2 -ErrorAction SilentlyContinue).Count -eq 0) { Start-Strategy $ctx.Manual }
}

# what runs now, to bring it back after an update, a rollback or a failure
function Get-BypassContext([string]$Version = '') {
    $ctx = @{ Service = ''; Manual = ''; Version = $Version }
    if ((Get-SvcState 'zapret') -and (Get-InstalledStrategy)) { $ctx.Service = Get-InstalledStrategy }
    elseif (@(Get-Process -Name winws2 -ErrorAction SilentlyContinue).Count -gt 0) { $m = Get-ManualStrategy; if ($m) { $ctx.Manual = $m } }
    return $ctx
}

# start the GUI from the new files and leave; the new copy brings the bypass back
function Restart-Gui([string]$Flag, $ctx) {
    $argLine = '-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "' + (Join-Path $Utils 'zapret-gui.ps1') + '" ' + $Flag
    if ($ctx.Service) { $argLine += ' -ResumeService "' + $ctx.Service + '"' }
    elseif ($ctx.Manual) { $argLine += ' -ResumeManual "' + $ctx.Manual + '"' }
    if (-not $window.IsVisible) { $argLine += ' -Tray' }
    Write-Log 'Перезапуск интерфейса...'
    try { if ($script:GuiMutex) { $script:GuiMutex.Dispose(); $script:GuiMutex = $null } } catch { }
    Start-Process -FilePath 'powershell.exe' -ArgumentList $argLine -WorkingDirectory $Root -WindowStyle Hidden | Out-Null
    Exit-App
}

function Update-BackupInfo {
    $script:Backup = $null
    try { $b = Get-ZBackupInfo $Root; if ($b -and $b.Usable) { $script:Backup = $b } } catch { }
    $t = ''
    if ($script:Backup) { $t = "Резервная копия: версия $($script:Backup.From), сохранена $($script:Backup.Date) перед обновлением до $($script:Backup.To). Вернуть — «↩ ВЕРНУТЬ ПРОШЛУЮ»." }
    $skip = $null
    try { $skip = Get-ZSkippedVersion $Root } catch { }
    if ($skip) { $t = ($t + " С версии $skip откатывались: сама она не поставится.").Trim() }
    $ui.UpdBackupInfo.Text = $t
    Update-Busy
}

function Start-AppUpdate {
    $rel = $script:Release
    if (-not $rel -or -not $rel.ZipUrl) { Show-Toast 'СТОП!' 'сначала проверьте версию' $true; return }
    $ctx = Get-BypassContext $rel.Version
    Start-Async "Обновление до $($rel.Version)" $UpdateWork @{ ZipUrl = $rel.ZipUrl; Digest = $rel.Digest } {
        param($res, $errs, $ctx)
        foreach ($e in $errs) { Write-Log $e }
        if (-not $res) {
            Show-Toast 'ПРОВАЛ!' 'обновление не удалось — см. лог' $true
            Write-Log 'Файлы не изменены. Попробуйте ещё раз или скачайте архив со страницы релизов.'
            Resume-AfterFailedUpdate $ctx
            return
        }
        Write-Log $res.Log
        if (-not $res.Ok) {
            if ($res.RolledBack) { Show-Toast 'ОТМЕНЕНО' 'файл занят — прошлая версия на месте' $true }
            else { Show-Toast 'ПРОВАЛ!' 'часть файлов не вернулась — см. лог' $true }
            Resume-AfterFailedUpdate $ctx
            Update-BackupInfo
            return
        }
        Restart-Gui '-Updated' $ctx
    } $ctx
}

function Start-AppRollback {
    $b = $script:Backup
    if (-not $b) { Show-Toast 'СТОП!' 'резервной копии нет' $true; return }
    $ctx = Get-BypassContext $b.From
    Start-Async "Возврат к версии $($b.From)" $RollbackWork @{} {
        param($res, $errs, $ctx)
        foreach ($e in $errs) { Write-Log $e }
        if ($res) { Write-Log $res.Log }
        if (-not $res -or -not $res.Ok) {
            Show-Toast 'ПРОВАЛ!' 'вернуть не вышло — см. лог' $true
            Resume-AfterFailedUpdate $ctx
            Update-BackupInfo
            return
        }
        Restart-Gui '-RolledBack' $ctx
    } $ctx
}

function Update-Ipset {
    $work = {
        $tmp = [IO.Path]::GetTempFileName()
        Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec 20 -OutFile $tmp
        $len = (Get-Item -LiteralPath $tmp).Length
        if ($len -lt 16) { Remove-Item -LiteralPath $tmp -Force; throw "Список пустой ($len байт)" }
        Copy-Item -LiteralPath $tmp -Destination $Target -Force
        Remove-Item -LiteralPath $tmp -Force
        @([IO.File]::ReadAllLines($Target) | Where-Object { $_.Trim() }).Count
    }
    Start-Async 'Обновление ipset-all.txt' $work @{ Url = $IpsetUrl; Target = $IpsetFile } {
        param($res, $errs, $ctx)
        foreach ($e in $errs) { Write-Log $e }
        if ($res) {
            Write-Log "ipset-all.txt обновлён: $res записей (режим IPSet → loaded)"
            Show-Toast 'ОБНОВЛЕНО!' "$res IP-диапазонов"
            Load-Settings
            Show-RestartNotice
        } else { Show-Toast 'ОШИБКА!' 'не удалось скачать список' $true }
    }
}

function Check-Hosts {
    $work = {
        $tmp = Join-Path $env:TEMP 'zapret_hosts.txt'
        Invoke-WebRequest -Uri ($Url + '?t=' + (Get-Random)) -UseBasicParsing -TimeoutSec 15 -OutFile $tmp
        $lines = @([IO.File]::ReadAllLines($tmp) | Where-Object { $_.Trim() })
        if ($lines.Count -eq 0) { throw 'Пустой файл hosts в репозитории' }
        $hostsPath = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
        $cur = ''
        if (Test-Path -LiteralPath $hostsPath) { $cur = [IO.File]::ReadAllText($hostsPath) }
        $need = (-not $cur.Contains($lines[0])) -or (-not $cur.Contains($lines[$lines.Count - 1]))
        [pscustomobject]@{ Need = $need; Tmp = $tmp; Hosts = $hostsPath }
    }
    Start-Async 'Проверка файла hosts' $work @{ Url = $HostsUrl } {
        param($res, $errs, $ctx)
        foreach ($e in $errs) { Write-Log $e }
        if (-not $res) { Show-Toast 'ОШИБКА!' 'не удалось скачать hosts' $true; return }
        if ($res.Need) {
            Write-Log 'hosts нужно обновить: скопируйте строки из открывшегося Блокнота в файл hosts.'
            Start-Process notepad.exe -ArgumentList ('"' + $res.Tmp + '"') | Out-Null
            Start-Process explorer.exe -ArgumentList ('/select,"' + $res.Hosts + '"') | Out-Null
            Show-Toast 'НУЖНО ОБНОВИТЬ' 'скопируйте строки вручную' $true
        } else {
            Remove-Item -LiteralPath $res.Tmp -Force -ErrorAction SilentlyContinue
            Write-Log 'Файл hosts актуален.'
            Show-Toast 'АКТУАЛЬНО!' 'hosts в порядке'
        }
    }
}

# ---------------------------------------------------------------- lists & presets
$UserListFile    = Join-Path $Lists 'list-general-user.txt'
$UserExcludeFile = Join-Path $Lists 'list-exclude-user.txt'
$PresetDir       = Join-Path $Lists 'presets'
$Placeholder     = 'domain.example.abc'
$ListHeader      = '# Never leave this file empty'

function Get-Presets {
    if (-not (Test-Path -LiteralPath $PresetDir)) { return }
    foreach ($f in @(Get-ChildItem -LiteralPath $PresetDir -Filter '*.txt' -File | Sort-Object Name)) {
        $p = [pscustomobject]@{ Id = $f.Name; Name = $f.BaseName; Info = ''; Domains = @() }
        foreach ($line in [IO.File]::ReadAllLines($f.FullName, [Text.Encoding]::UTF8)) {
            $t = $line.Trim()
            if ($t -match '^#\s*name:\s*(.+)$') { $p.Name = $Matches[1].Trim() }
            elseif ($t -match '^#\s*info:\s*(.+)$') { $p.Info = $Matches[1].Trim() }
            elseif ($t -and -not $t.StartsWith('#')) { $p.Domains += $t }
        }
        $p
    }
}

function Read-UserList {
    $r = @{ Custom = New-Object System.Collections.ArrayList; Enabled = New-Object System.Collections.ArrayList }
    if (-not (Test-Path -LiteralPath $UserListFile)) { return $r }
    $block = $null
    foreach ($line in [IO.File]::ReadAllLines($UserListFile)) {
        $t = $line.Trim()
        if ($t -match '^# >>> ZarpetP3R preset: (\S+)') { $block = $Matches[1]; [void]$r.Enabled.Add($block); continue }
        if ($t -match '^# <<< ZarpetP3R preset:') { $block = $null; continue }
        if ($block) { continue }
        if (-not $t -or $t -eq $ListHeader -or $t -eq $Placeholder) { continue }
        [void]$r.Custom.Add($t)
    }
    return $r
}

function Write-UserList($custom, $enabledIds) {
    $presets = @(Get-Presets)
    $out = New-Object System.Collections.Generic.List[string]
    $out.Add($ListHeader)
    $real = 0
    foreach ($c in $custom) { $out.Add($c); if (-not $c.StartsWith('#')) { $real++ } }
    foreach ($id in $enabledIds) {
        $p = $presets | Where-Object { $_.Id -eq $id } | Select-Object -First 1
        if (-not $p) { continue }
        $out.Add("# >>> ZarpetP3R preset: $id (managed by ZarpetP3R GUI)")
        foreach ($d in $p.Domains) { $out.Add($d); $real++ }
        $out.Add("# <<< ZarpetP3R preset: $id")
    }
    if ($real -eq 0) { $out.Add($Placeholder) }
    $text = ($out -join "`r`n") + "`r`n"
    $old = ''
    if (Test-Path -LiteralPath $UserListFile) { $old = [IO.File]::ReadAllText($UserListFile) }
    if ($old -ne $text) { [IO.File]::WriteAllText($UserListFile, $text, [Text.Encoding]::ASCII); return $true }
    return $false
}

$Idn = New-Object System.Globalization.IdnMapping
# returns normalized entry, '' for blank, or $null for invalid
function ConvertTo-HostEntry([string]$raw) {
    $t = $raw.Trim()
    if (-not $t) { return '' }
    if ($t.StartsWith('#')) { return ($t -replace '[^\x20-\x7E]', '') }
    $exact = $t.StartsWith('^')
    if ($exact) { $t = $t.Substring(1) }
    $t = $t -replace '^[A-Za-z][A-Za-z0-9+.-]*://', ''
    $t = ($t -split '[/:?#\s]')[0].Trim('.').ToLower()
    if ($t -match '[^\x00-\x7F]') { try { $t = $Idn.GetAscii($t) } catch { return $null } }
    if ($t -notmatch '^[a-z0-9]([a-z0-9-]*[a-z0-9])?(\.[a-z0-9]([a-z0-9-]*[a-z0-9])?)+$') { return $null }
    if ($exact) { return '^' + $t }
    return $t
}

function Convert-HostLines([string]$text, [string]$what) {
    $ok = New-Object System.Collections.ArrayList; $bad = @()
    foreach ($line in ($text -split "`r?`n")) {
        $e = ConvertTo-HostEntry $line
        if ($null -eq $e) { $bad += $line.Trim() } elseif ($e -and -not $ok.Contains($e)) { [void]$ok.Add($e) }
    }
    if ($bad.Count) { throw "$what — не похоже на домен: " + ($bad -join ', ') }
    return ,$ok
}

$script:PresetLoading = $false
function Load-ListsPanel {
    $script:PresetLoading = $true
    try {
        $u = Read-UserList
        $ui.PresetChips.Children.Clear(); $ui.PresetInfo.Children.Clear()
        foreach ($p in @(Get-Presets)) {
            $cb = New-Object System.Windows.Controls.CheckBox
            $cb.Style = $window.FindResource('P5Check')
            $cb.Content = $p.Name.ToUpper(); $cb.Tag = $p.Id
            $cb.IsChecked = $u.Enabled.Contains($p.Id)
            $cb.ToolTip = $p.Info
            $cb.Add_Click({ Set-PresetEnabled ([string]$this.Tag) ([bool]$this.IsChecked) })
            $null = $ui.PresetChips.Children.Add($cb)
            $t = New-Object System.Windows.Controls.TextBlock
            $t.Style = $window.FindResource('Hint')
            $t.Text = "$($p.Name): $($p.Info)"
            $null = $ui.PresetInfo.Children.Add($t)
        }
        $ui.UserDomains.Text = ($u.Custom -join "`r`n")
        $ex = @()
        if (Test-Path -LiteralPath $UserExcludeFile) {
            $ex = @([IO.File]::ReadAllLines($UserExcludeFile) | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -ne $Placeholder })
        }
        $ui.UserExcludes.Text = ($ex -join "`r`n")
        Load-AutoList
    } finally { $script:PresetLoading = $false }
}

# ---------------------------------------------------------------- auto list: winws2 finds blocked sites by itself
$AutoListFile = Join-Path $Lists 'list-auto-user.txt'   # written by winws2 (--hostlist-auto), read again when it changes
$AutoListMode = Join-Path $Utils 'autolist.txt'         # mode=on|off, read by service.bat; no file = on
function Get-AutoListOn { -not ((Test-Path -LiteralPath $AutoListMode) -and [IO.File]::ReadAllText($AutoListMode) -match '(?im)^mode=off\s*$') }
function Read-AutoList {
    if (-not (Test-Path -LiteralPath $AutoListFile)) { return }
    $fs = $null
    try {
        $fs = [IO.File]::Open($AutoListFile, 'Open', 'Read', 'ReadWrite')
        $text = (New-Object IO.StreamReader($fs)).ReadToEnd()
    } finally { if ($fs) { $fs.Dispose() } }
    $text -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') }
}
function Load-AutoList {
    $wasLoading = $script:PresetLoading; $script:PresetLoading = $true
    try {
        $on = Get-AutoListOn
        if ($on) { $ui.AlOn.IsChecked = $true } else { $ui.AlOff.IsChecked = $true }
        $d = @(Read-AutoList)
        [array]::Reverse($d)
        $ui.AutoDomains.ItemsSource = $d
        $ui.BtnAlExclude.IsEnabled = $d.Count -gt 0; $ui.BtnAlClear.IsEnabled = $d.Count -gt 0
        $ui.AlInfo.Text = $(if ($d.Count) { "Найдено сайтов: $($d.Count), новые сверху." } elseif ($on) { 'Пока пусто: заблокированных сайтов не встретилось.' } else { 'Выключено.' })
    } finally { $script:PresetLoading = $wasLoading }
}
# strategies made in the constructor or by the auto-tune before the auto list existed get the profile too
function Update-CustomStrategies {
    foreach ($f in @(Get-ChildItem -LiteralPath $Root -Filter 'general (CUSTOM*.bat' -File)) {
        try {
            if ([IO.File]::ReadAllText($f.FullName).Contains('%AutoListTCP%')) { continue }
            $s = Read-Strategy $f.FullName
            if (Add-AutoProfile $s) { Save-Strategy $s $f.FullName; Write-Log "Автосписок добавлен в стратегию $($f.BaseName)." }
        } catch { Write-Log "Автосписок: $($f.BaseName) — $($_.Exception.Message)" }
    }
}
function Set-AutoList([bool]$on) {
    if ($script:PresetLoading) { return }
    [IO.File]::WriteAllText($AutoListMode, $(if ($on) { "mode=on`r`n" } else { "mode=off`r`n" }), [Text.Encoding]::ASCII)
    Write-Log $(if ($on) { 'Автосписок включён: заблокированные сайты будут добавляться сами.' } else { 'Автосписок выключен.' })
    Load-AutoList
    if (Test-BypassActive) { Show-RestartNotice }
}
function Remove-FromAutoList([string]$name) {
    # read again right before writing: winws2 may have added a site meanwhile
    $rest = @(); if ($name) { $rest = @(Read-AutoList | Where-Object { $_ -ne $name }) }
    [IO.File]::WriteAllText($AutoListFile, $(if ($rest.Count) { ($rest -join "`n") + "`n" } else { '' }), [Text.Encoding]::ASCII)
    $script:AutoKnown = $null
}
function Move-AutoToExclude {
    $name = [string]$ui.AutoDomains.SelectedItem
    if (-not $name) { Show-Toast 'СТОП!' 'сначала выберите сайт' $true; return }
    $ex = @()
    if (Test-Path -LiteralPath $UserExcludeFile) { $ex = @([IO.File]::ReadAllLines($UserExcludeFile) | Where-Object { $_.Trim() }) }
    if ($ex -notcontains $name) { $ex += $name }
    [IO.File]::WriteAllText($UserExcludeFile, ($ex -join "`r`n") + "`r`n", [Text.Encoding]::ASCII)
    Remove-FromAutoList $name
    Write-Log "Автосписок: $name — в исключениях, обход к нему не применяется."
    Load-ListsPanel
}
# tells about the sites winws2 has added since the last look
$script:AutoKnown = $null
$script:AutoSeen = ''
function Watch-AutoList {
    $f = New-Object IO.FileInfo $AutoListFile
    $seen = ''; if ($f.Exists) { $seen = "$($f.Length)|$($f.LastWriteTimeUtc.Ticks)" }
    if ($null -ne $script:AutoKnown -and $seen -eq $script:AutoSeen) { return }
    try { $now = @(Read-AutoList) } catch { return }   # being written: look again on the next tick
    $new = @(); if ($null -ne $script:AutoKnown) { $new = @($now | Where-Object { $script:AutoKnown -notcontains $_ }) }
    $script:AutoSeen = $seen; $script:AutoKnown = $now
    if (-not $new.Count) { return }
    $text = $new -join ', '
    Write-Log "Автосписок: $text — сайт заблокирован, обход для него включён. Обновите страницу."
    Show-TrayTip 'Сайт разблокирован' "$text — обновите страницу."
    if ($window.IsVisible) { Show-Toast 'РАЗБЛОКИРОВАНО!' $new[0] }
    if ($ui.PanelLists.Visibility -eq 'Visible') { Load-AutoList }
}

function Set-PresetEnabled([string]$id, [bool]$on) {
    if ($script:PresetLoading) { return }
    $u = Read-UserList
    if ($on -and -not $u.Enabled.Contains($id)) { [void]$u.Enabled.Add($id) }
    if (-not $on) { $u.Enabled.Remove($id) }
    if (Write-UserList $u.Custom $u.Enabled) {
        $name = (@(Get-Presets) | Where-Object { $_.Id -eq $id } | Select-Object -First 1).Name
        if ($on) { Write-Log "Сервис включён: $name"; Show-Toast 'ДОБАВЛЕНО!' $name } else { Write-Log "Сервис выключен: $name"; Show-Toast 'УБРАНО' $name }
        Show-RestartNotice
    }
}

function Save-ListsPanel {
    try {
        $dom = Convert-HostLines $ui.UserDomains.Text 'Свои домены'
        $exc = Convert-HostLines $ui.UserExcludes.Text 'Исключения'
    } catch { Write-Log $_.Exception.Message; Show-Toast 'ОШИБКА!' 'проверьте домены — см. лог' $true; return }
    $u = Read-UserList
    $changed = Write-UserList $dom $u.Enabled
    $exText = $Placeholder + "`r`n"
    $realEx = @($exc | Where-Object { -not $_.StartsWith('#') })
    if ($realEx.Count) { $exText = ($exc -join "`r`n") + "`r`n" }
    $oldEx = ''
    if (Test-Path -LiteralPath $UserExcludeFile) { $oldEx = [IO.File]::ReadAllText($UserExcludeFile) }
    if ($oldEx -ne $exText) { [IO.File]::WriteAllText($UserExcludeFile, $exText, [Text.Encoding]::ASCII); $changed = $true }
    Load-ListsPanel
    if ($changed) {
        Write-Log "Списки сохранены: своих доменов $($dom.Count), исключений $($realEx.Count)"
        Show-Toast 'СОХРАНЕНО!' 'списки обновлены'
        Show-RestartNotice
    } else { Show-Toast 'БЕЗ ИЗМЕНЕНИЙ' 'списки те же' }
}

# ---------------------------------------------------------------- strategy lists (shared by panels)
function Refresh-StrategyLists {
    $names = @(Get-Strategies)
    foreach ($c in @($ui.StrategyList, $ui.TuneBase, $ui.BldBase)) {
        $sel = $c.SelectedItem
        $c.ItemsSource = $names
        if ($sel -and ($names -contains $sel)) { $c.SelectedItem = $sel }
    }
    return ,$names
}

# ---------------------------------------------------------------- auto-tune
$AutoTunePath = Join-Path $Utils 'autotune.ps1'
$script:TuneSync = $null
$script:TuneResult = $null
$script:TuneShown = 0
$script:TuneNotes = 0
$script:TuneStarted = $null

# what a result row shows on hover: failures with reasons, unstable checks, YouTube speed, runs
function Get-TuneTip($r) {
    $tip = @()
    if ($r.Failed -and @($r.Failed).Count) { $tip += 'Не прошли: ' + ($r.Failed -join ', ') }
    if ($r.PSObject.Properties['Unstable'] -and @($r.Unstable).Count) { $tip += 'Нестабильно: ' + ($r.Unstable -join ', ') }
    if ($r.PSObject.Properties['Kbps'] -and $r.Kbps -gt 0) { $tip += 'Скорость YouTube: ' + (Format-Speed $r.Kbps) }
    if ($r.PSObject.Properties['Runs'] -and $r.Runs -gt 1) { $tip += "Проверено $($r.Runs) раза, засчитано то, что прошло в большинстве" }
    if ($tip.Count) { return ($tip -join "`n") }
    return $null
}

function New-TuneRow($r, [int]$rank, [bool]$best) {
    $g = New-Object System.Windows.Controls.Grid
    $g.Margin = '0,2,0,2'
    foreach ($w in @(34, 0, 120, 110)) {
        $cd = New-Object System.Windows.Controls.ColumnDefinition
        if ($w -gt 0) { $cd.Width = New-Object System.Windows.GridLength $w } else { $cd.Width = New-Object System.Windows.GridLength 1, ([System.Windows.GridUnitType]::Star) }
        $g.ColumnDefinitions.Add($cd)
    }
    $bg = New-Object System.Windows.Shapes.Rectangle
    if ($best) { $bg.Fill = $BrushInk } else { $bg.Fill = [System.Windows.Media.Brushes]::Transparent }
    [System.Windows.Controls.Grid]::SetColumnSpan($bg, 4)
    $null = $g.Children.Add($bg)
    $fg = $BrushInk; if ($best) { $fg = $BrushPaper }

    if ($rank -gt 0) {
        $t0 = New-RankBadge (Get-TuneRank $r) 12
        $t0.ToolTip = "Место $rank"
    } else {
        $t0 = New-Object System.Windows.Controls.TextBlock
        $t0.Text = '·'; $t0.FontFamily = 'Arial Black'; $t0.FontSize = 18
        $t0.Foreground = $BrushRed; $t0.HorizontalAlignment = 'Center'; $t0.VerticalAlignment = 'Center'
    }
    $t1 = New-Object System.Windows.Controls.TextBlock
    $t1.Text = $r.Label; $t1.FontWeight = [System.Windows.FontWeights]::Bold; $t1.FontSize = 13.5; $t1.Foreground = $fg
    $t1.VerticalAlignment = 'Center'; $t1.TextTrimming = 'CharacterEllipsis'; $t1.Margin = '6,3,6,3'
    $t1.ToolTip = Get-TuneTip $r
    $bar = New-Object System.Windows.Controls.Grid
    $bar.Height = 10; $bar.Margin = '0,0,10,0'; $bar.VerticalAlignment = 'Center'
    $track = New-Object System.Windows.Shapes.Rectangle; $track.Fill = $(if ($best) { $BrushGray } else { New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromArgb(0x26, 0x0B, 0x0B, 0x0B)) })
    $fill = New-Object System.Windows.Shapes.Rectangle; $fill.Fill = $BrushRed; $fill.HorizontalAlignment = 'Left'
    $frac = 0; if ($r.Total -gt 0) { $frac = $r.Ok / $r.Total }
    $fill.Width = [Math]::Max(0, 110 * $frac)
    $null = $bar.Children.Add($track); $null = $bar.Children.Add($fill)
    $t3 = New-Object System.Windows.Controls.TextBlock
    if ($r.Started) { $t3.Text = "$($r.Ok)/$($r.Total) · $($r.Ms) мс" } else { $t3.Text = 'не запустилась' }
    $t3.FontFamily = 'Consolas'; $t3.FontSize = 13; $t3.Foreground = $fg; $t3.VerticalAlignment = 'Center'
    [System.Windows.Controls.Grid]::SetColumn($t1, 1); [System.Windows.Controls.Grid]::SetColumn($bar, 2); [System.Windows.Controls.Grid]::SetColumn($t3, 3)
    $null = $g.Children.Add($t0); $null = $g.Children.Add($t1); $null = $g.Children.Add($bar); $null = $g.Children.Add($t3)
    return $g
}

function Load-TuneTargets {
    if ($ui.TuneTargets.Children.Count -gt 0) {
        # refresh preset chips' defaults only on first build
        return
    }
    $enabled = (Read-UserList).Enabled
    $items = @(@('discord', 'DISCORD', $true), @('youtube', 'YOUTUBE', $true), @('general', 'GOOGLE / CF', $true))
    foreach ($p in @(Get-Presets)) { $items += ,@("preset:$($p.Id)", $p.Name.ToUpper(), $enabled.Contains($p.Id)) }
    foreach ($it in $items) {
        $cb = New-Object System.Windows.Controls.CheckBox
        $cb.Style = $window.FindResource('P5Check')
        $cb.Content = $it[1]; $cb.Tag = $it[0]; $cb.IsChecked = $it[2]
        $null = $ui.TuneTargets.Children.Add($cb)
    }
}

# $AutoGroups: started by the watchdog — test all strategies on these groups and
# apply the best one when it beats $AutoCurrentOk (checks passed by the current one)
function Start-Tune([string[]]$AutoGroups = $null, [int]$AutoCurrentOk = -1, $Setup = $null) {
    if ($script:Jobs.Count -gt 0) { Write-Log 'Подождите, предыдущее действие ещё выполняется.'; return }
    $auto = [bool]$AutoGroups
    if ($auto) { $groups = @($AutoGroups) }
    else { $groups = @($ui.TuneTargets.Children | Where-Object { $_.IsChecked } | ForEach-Object { [string]$_.Tag }) }
    if ($groups.Count -eq 0) { Show-Toast 'СТОП!' 'отметьте, на чём проверять' $true; return }
    $mode = 'all'; $base = ''
    if (-not $auto -and $ui.TuneModeParams.IsChecked) {
        $mode = 'params'; $base = [string]$ui.TuneBase.SelectedItem
        if (-not $base) { Show-Toast 'СТОП!' 'выберите базовую стратегию' $true; return }
    }
    $ctx = @{ Manual = ''; Mode = $mode; Base = $base; Auto = $auto; CurrentOk = $AutoCurrentOk; Service = ''; Setup = $Setup }
    if ((Get-SvcState 'zapret') -eq 'Running') { $ctx.Service = Get-InstalledStrategy }
    if ((Get-SvcState 'zapret') -ne 'Running' -and @(Get-Process -Name winws2 -ErrorAction SilentlyContinue).Count -gt 0) { $ctx.Manual = Get-ManualStrategy }

    $sync = [hashtable]::Synchronized(@{})
    $sync.Total = 1; $sync.Done = 0; $sync.Current = 'подготовка'
    $script:TuneSync = $sync; $script:TuneResult = $null; $script:TuneShown = 0; $script:TuneNotes = 0; $script:TuneStarted = Get-Date
    $ui.TuneRows.Children.Clear()
    $ui.TuneBar.Width = 0
    $work = {
        . $AutoTunePath
        Invoke-AutoTune -Mode $Mode -BaseName $BaseName -Groups $Groups -Timeout 5 -Sync $Sync
    }
    $label = 'Автоподбор: все стратегии'
    if ($Setup) { $label = 'Автонастройка: подбор стратегии для этой сети' }
    if ($mode -eq 'params') { $label = "Автоподбор параметров: $base" }
    Start-Async $label $work @{ AutoTunePath = $AutoTunePath; Mode = $mode; BaseName = $base; Groups = $groups; Sync = $sync } {
        param($res, $errs, $ctx)
        Update-TuneProgress
        $script:TuneSync = $null
        foreach ($e in $errs) { Write-Log $e }
        if (-not $res) { $ui.TuneStatus.Text = 'Подбор прерван ошибкой — см. лог.'; Show-Toast 'ПРОВАЛ!' 'подбор не удался' $true; Update-Busy; return }
        $script:TuneResult = $res
        $ui.TuneRows.Children.Clear()
        if ($res.Baseline) {
            $b = $res.Baseline
            $null = $ui.TuneRows.Children.Add((New-TuneRow ([pscustomobject]@{ Label = 'без обхода (для сравнения)'; Ok = $b.Ok; Total = $b.Total; Ms = $b.Ms; Kbps = $b.Kbps; Started = $true; Failed = $b.Failed }) 0 $false))
        }
        $rank = 0
        foreach ($r in $res.Sorted) { $rank++; $null = $ui.TuneRows.Children.Add((New-TuneRow $r $rank ($rank -eq 1))) }
        $ui.TuneBar.Width = $ui.TuneBarHost.ActualWidth
        if ($res.Best) {
            $sp = Format-Speed $res.Best.Kbps; if ($sp) { $sp = ", YouTube $sp" }
            $ui.TuneStatus.Text = "Лучший вариант: $($res.Best.Label) — $($res.Best.Ok)/$($res.Best.Total), $($res.Best.Ms) мс$sp. Звонки Discord (UDP) подбор не проверял. Отчёт: $(Split-Path -Leaf $res.Report)"
            Write-Log "Автоподбор: лучший — $($res.Best.Label) ($($res.Best.Ok)/$($res.Best.Total), $($res.Best.Ms) мс$sp). Отчёт: $($res.Report)"
            if (@($res.Best.Failed).Count) { Write-Log ('Не прошли: ' + ($res.Best.Failed -join ', ')) }
            Write-Log $ZTcpOnlyNote
            if ($res.Cancelled -or $ctx.Auto -or -not $window.IsVisible) {
                if ($res.Cancelled) { Show-Toast 'ОСТАНОВЛЕНО' "лучший пока: $($res.Best.Label)" } else { Show-Toast 'НАЙДЕНО!' $res.Best.Label }
            }
        } else {
            $ui.TuneStatus.Text = 'Ни один вариант не запустился. Откройте ДИАГНОСТИКУ.'
            Show-Toast 'ПРОВАЛ!' 'ничего не запустилось' $true
        }
        if ($ctx.Setup) { Complete-NetSetup $res $ctx; if ($res.Sorted -and @($res.Sorted).Count -gt 0) { $script:ShowResultsFor = $res } }
        elseif ($ctx.Auto) { if (Complete-WdFix $res $ctx) { Update-Busy; return } }
        elseif ($res.Sorted -and @($res.Sorted).Count -gt 0) { $script:ShowResultsFor = $res }
        if ($ctx.Manual -and @(Get-Process -Name winws2 -ErrorAction SilentlyContinue).Count -eq 0 -and (Test-Path -LiteralPath (Join-Path $Root ($ctx.Manual + '.bat')))) {
            Write-Log "Возвращаю ручной запуск: $($ctx.Manual)"
            Start-Strategy $ctx.Manual
        }
        Update-Busy
        if ($script:ShowResultsFor) { $r0 = $script:ShowResultsFor; $script:ShowResultsFor = $null; if ($window.IsVisible) { Show-Results $r0 } }
        if ($script:OfferDoh) { $q = $script:OfferDoh; $script:OfferDoh = $null; Ask-Confirm $q { Start-DohEnable 'auto' } }
    } $ctx
    Update-Busy
}

function Update-TuneProgress {
    $sync = $script:TuneSync
    if (-not $sync) { return }
    if ($sync.Notes) { while ($script:TuneNotes -lt $sync.Notes.Count) { Write-Log $sync.Notes[$script:TuneNotes]; $script:TuneNotes++ } }
    if ($sync.Results) {
        while ($script:TuneShown -lt $sync.Results.Count) {
            $r = $sync.Results[$script:TuneShown]; $script:TuneShown++
            $null = $ui.TuneRows.Children.Add((New-TuneRow $r 0 $false))
        }
    }
    $total = [Math]::Max(1, [int]$sync.Total); $done = [int]$sync.Done
    $ui.TuneBar.Width = [Math]::Max(0, $ui.TuneBarHost.ActualWidth * [Math]::Min(1, $done / $total))
    $eta = ''
    if ($done -ge 2 -and $script:TuneStarted) {
        $per = ((Get-Date) - $script:TuneStarted).TotalSeconds / $done
        $left = [int]($per * ($total - $done))
        if ($left -ge 60) { $eta = " · осталось ~$([Math]::Ceiling($left / 60)) мин" } else { $eta = " · осталось ~$left с" }
    }
    $stop = ''; if ($sync.Cancel) { $stop = ' · останавливаю…' }
    $ui.TuneStatus.Text = "Проверка $([Math]::Min($done + 1, $total))/$total · $($sync.Current)$eta$stop"
}

# best variant of a params run -> a real .bat
function Get-TuneBestStrategy {
    $res = $script:TuneResult
    if (-not $res -or -not $res.Best) { return $null }
    if ($res.Mode -eq 'all') { return $res.Best.Label }
    if ($res.Best.Dim -eq 'база') { return $res.Base }
    $name = 'general (CUSTOM AUTO)'
    [IO.File]::WriteAllText((Join-Path $Root "$name.bat"), $res.Best.Text, [Text.Encoding]::ASCII)
    Write-Log "Лучший вариант сохранён как «$name» ($($res.Best.Label))"
    $null = Refresh-StrategyLists
    return $name
}

# ---------------------------------------------------------------- builder
$script:Bld = $null
$script:BldProfile = $null
$script:BldLoading = $false

function Get-BlobNames {
    $set = New-Object System.Collections.Generic.SortedSet[string]
    $lua = Join-Path $Root 'lua\blobs.lua'
    if (Test-Path -LiteralPath $lua) {
        foreach ($m in [regex]::Matches([IO.File]::ReadAllText($lua), '(?m)^\s*([A-Za-z0-9_]+)\s*=\s*"')) { [void]$set.Add($m.Groups[1].Value) }
    }
    foreach ($f in @(Get-ChildItem -LiteralPath $Root -Filter '*.bat' -File)) {
        foreach ($m in [regex]::Matches([IO.File]::ReadAllText($f.FullName), 'blob=([A-Za-z0-9_]+)')) { [void]$set.Add($m.Groups[1].Value) }
    }
    return ,@($set)
}

function Get-BlobFamily([string]$b) { if ($b -match '^(tls|quic|stun|zero|fake|ACTIVE)') { return $Matches[1] }; return $b }

function Load-Builder([string]$name, [string]$text = $null) {
    $script:BldLoading = $true
    try {
        if ($text) { $script:Bld = ConvertFrom-StrategyText $text $name }
        else { $script:Bld = Read-Strategy (Join-Path $Root ($name + '.bat')) }
        $names = @($script:Bld.Profiles | ForEach-Object { $_.Name })
        $ui.BldProfile.ItemsSource = $names
        $script:BldProfile = $null
        $pick = $names | Where-Object { $_ -match 'Youtube' } | Select-Object -First 1
        if (-not $pick -and $names.Count) { $pick = $names[0] }
        $ui.BldProfile.SelectedItem = $pick
        Show-BuilderProfile $pick
        if ($name -match '^general \(CUSTOM (.+)\)$') { $ui.BldName.Text = $Matches[1]; $ui.BtnBldDelete.IsEnabled = (-not $text) }
        else { $ui.BldName.Text = ''; $ui.BtnBldDelete.IsEnabled = $false }
    } finally { $script:BldLoading = $false }
}

function Show-BuilderProfile([string]$p) {
    $script:BldProfile = $p
    if (-not $p) { $ui.BldEditor.Text = ''; return }
    $ui.BldEditor.Text = (@(Get-ProfileActions $script:Bld $p) -join "`r`n")
}

function Commit-Builder {
    if (-not $script:Bld -or -not $script:BldProfile) { return $true }
    $lines = @($ui.BldEditor.Text -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    try { Set-ProfileActions $script:Bld $script:BldProfile $lines; return $true }
    catch { Write-Log $_.Exception.Message; Show-Toast 'ОШИБКА!' 'строка не принята — см. лог' $true; return $false }
}

function Invoke-BuilderQuick {
    $seq = $ui.BldSeqovl.Text.Trim(); $rep = $ui.BldRepeats.Text.Trim(); $pos = $ui.BldPos.Text.Trim(); $blob = [string]$ui.BldBlob.SelectedItem
    if ($seq -and $seq -notmatch '^\d{1,4}$') { Show-Toast 'ОШИБКА!' 'seqovl — число, например 568' $true; return }
    if ($rep -and $rep -notmatch '^\d{1,2}$') { Show-Toast 'ОШИБКА!' 'repeats — число 1-99' $true; return }
    if ($pos -and $pos -notmatch '^[a-z0-9,+\-]+$') { Show-Toast 'ОШИБКА!' 'pos: например 1 или 2,midsld' $true; return }
    $fam = $null; if ($blob) { $fam = Get-BlobFamily $blob }
    $n = 0
    $out = foreach ($line in ($ui.BldEditor.Text -split "`r?`n")) {
        $l = $line.Trim()
        if ($l -like '--lua-desync=*') {
            $d = $l.Substring(13); $o = $d
            if ($seq) { $d = Set-DesyncParam $d 'seqovl' $seq }
            if ($rep -and $d -like 'fake:*') { $d = Set-DesyncParam $d 'repeats' $rep }
            if ($pos -and $d -match '^(multisplit|multidisorder|fakedsplit|fakeddisorder):') { $d = Set-DesyncParam $d 'pos' $pos }
            if ($blob) {
                if ($d -match '(?<=:)blob=([A-Za-z0-9_]+)' -and (Get-BlobFamily $Matches[1]) -eq $fam) { $d = [regex]::Replace($d, '(?<=:)blob=[A-Za-z0-9_]+', "blob=$blob") }
                if ($fam -eq 'tls') { $d = [regex]::Replace($d, '(?<=:)seqovl_pattern=tls_[A-Za-z0-9_]+', "seqovl_pattern=$blob") }
            }
            if ($d -ne $o) { $n++ }
            '--lua-desync=' + $d
        } elseif ($l) { $l }
    }
    $ui.BldEditor.Text = (@($out) -join "`r`n")
    if ($n) { Show-Toast 'ПОДСТАВЛЕНО!' "строк изменено: $n" } else { Show-Toast 'НЕЧЕГО МЕНЯТЬ' 'в профиле нет таких параметров' $true }
}

function Get-BuilderTarget {
    $nick = $ui.BldName.Text.Trim()
    if ($nick -notmatch '^[A-Za-z0-9][A-Za-z0-9 _-]{0,23}$') { Show-Toast 'ИМЯ?' 'латиница, цифры, пробел, _ или -' $true; return $null }
    return "general (CUSTOM $nick)"
}

function Save-Builder([bool]$run) {
    if (-not $script:Bld) { return }
    if (-not (Commit-Builder)) { return }
    $name = Get-BuilderTarget
    if (-not $name) { return }
    $path = Join-Path $Root "$name.bat"
    $existed = Test-Path -LiteralPath $path
    Save-Strategy $script:Bld $path
    $script:Bld.Name = $name; $script:Bld.Path = $path
    Write-Log ("Стратегия {0}: {1}" -f $(if ($existed) { 'перезаписана' } else { 'сохранена' }), $name)
    $null = Refresh-StrategyLists
    $script:BldLoading = $true; $ui.BldBase.SelectedItem = $name; $script:BldLoading = $false
    $ui.BtnBldDelete.IsEnabled = $true
    $ui.StrategyList.SelectedItem = $name
    if ($run) { Start-Strategy $name } else { Show-Toast 'СОХРАНЕНО!' $name }
}

function Test-Builder {
    if (-not $script:Bld) { return }
    if (-not (Commit-Builder)) { return }
    $copy = New-StrategyRunCopy (Get-StrategyText $script:Bld) 'check'
    Start-Async 'Проверка стратегии (winws2 --dry-run)' { Invoke-Cmd ('"' + $Path + '"') } @{ Path = $copy } {
        param($res, $errs, $ctx)
        Remove-Item -LiteralPath $ctx -Force -ErrorAction SilentlyContinue
        foreach ($e in $errs) { Write-Log $e }
        if (-not $res) { Show-Toast 'ОШИБКА!' 'проверка не запустилась' $true; return }
        $out = ($res.Out -split "`r?`n" | Where-Object { $_ -and $_ -notmatch 'is ALREADY RUNNING|^\s*$' }) -join "`r`n"
        if ($out) { Write-Log $out }
        if ($res.Code -eq 0) { Show-Toast 'ВЕРНО!' 'winws2 принял параметры' } else { Show-Toast 'ОШИБКА!' "winws2: код $($res.Code), см. лог" $true }
    } $copy
}

# ---------------------------------------------------------------- results screen
function Get-TuneRank($r) {
    if (-not $r -or -not $r.Started -or $r.Total -le 0 -or $r.Ok -le 0) { return '—' }
    $q = $r.Ok / $r.Total
    if ($q -ge 0.95) { return 'S' }
    if ($q -ge 0.85) { return 'A' }
    if ($q -ge 0.70) { return 'B' }
    if ($q -ge 0.50) { return 'C' }
    return 'D'
}
function Get-RankBrushes([string]$rank) {
    switch ($rank) {
        'S' { return @($BrushRed, $BrushPaper) }
        'A' { return @($BrushInk, $BrushPaper) }
        'B' { return @($BrushPaper, $BrushInk) }
        default { return @($BrushGray, $BrushPaper) }
    }
}
function New-RankBadge([string]$rank, [double]$size = 18) {
    $b = Get-RankBrushes $rank
    $bd = New-Object System.Windows.Controls.Border
    $bd.Background = $b[0]; $bd.BorderBrush = $BrushInk; $bd.BorderThickness = '2'
    $bd.Width = $size * 1.7; $bd.Height = $size * 1.55; $bd.HorizontalAlignment = 'Center'; $bd.VerticalAlignment = 'Center'
    $bd.RenderTransform = New-Object System.Windows.Media.SkewTransform(-10, 0)
    $tb = New-Object System.Windows.Controls.TextBlock
    $tb.Text = $rank; $tb.FontFamily = 'Arial Black'; $tb.FontSize = $size; $tb.Foreground = $b[1]
    $tb.HorizontalAlignment = 'Center'; $tb.VerticalAlignment = 'Center'
    $bd.Child = $tb
    return $bd
}

function New-ResultRow($r, [int]$place) {
    $rank = Get-TuneRank $r
    $g = New-Object System.Windows.Controls.Grid
    $g.Margin = '0,3,0,3'; $g.Height = 40; $g.Opacity = 0
    foreach ($w in @(44, 52, 0, 130)) {
        $cd = New-Object System.Windows.Controls.ColumnDefinition
        if ($w -gt 0) { $cd.Width = New-Object System.Windows.GridLength $w } else { $cd.Width = New-Object System.Windows.GridLength 1, ([System.Windows.GridUnitType]::Star) }
        $g.ColumnDefinitions.Add($cd)
    }
    $bg = New-Object System.Windows.Shapes.Polygon
    $bg.Points = [System.Windows.Media.PointCollection]::Parse('0.01,0 1,0.08 0.99,1 0,0.9')
    $bg.Stretch = 'Fill'
    if ($place -eq 1) { $bg.Fill = $BrushInk } else { $bg.Fill = New-Object System.Windows.Media.SolidColorBrush ([System.Windows.Media.Color]::FromArgb(0x1C, 0x0B, 0x0B, 0x0B)) }
    [System.Windows.Controls.Grid]::SetColumnSpan($bg, 4)
    $null = $g.Children.Add($bg)
    $fg = $BrushInk; if ($place -eq 1) { $fg = $BrushPaper }
    $n = New-Object System.Windows.Controls.TextBlock
    $n.Text = "$place"; $n.FontFamily = 'Arial Black'; $n.FontSize = 20; $n.Foreground = $BrushRed
    $n.HorizontalAlignment = 'Center'; $n.VerticalAlignment = 'Center'
    $badge = New-RankBadge $rank 16
    [System.Windows.Controls.Grid]::SetColumn($badge, 1)
    $name = New-Object System.Windows.Controls.TextBlock
    $name.Text = $r.Label; $name.FontFamily = 'Arial Black'; $name.FontSize = 14; $name.Foreground = $fg
    $name.VerticalAlignment = 'Center'; $name.TextTrimming = 'CharacterEllipsis'; $name.Margin = '10,0,6,0'
    $name.ToolTip = Get-TuneTip $r
    [System.Windows.Controls.Grid]::SetColumn($name, 2)
    $st = New-Object System.Windows.Controls.TextBlock
    if ($r.Started) { $st.Text = "$($r.Ok)/$($r.Total) · $($r.Ms) мс" } else { $st.Text = 'не запустилась' }
    $st.FontFamily = 'Consolas'; $st.FontSize = 13; $st.Foreground = $fg; $st.VerticalAlignment = 'Center'; $st.Margin = '0,0,12,0'
    $st.HorizontalAlignment = 'Right'
    [System.Windows.Controls.Grid]::SetColumn($st, 3)
    foreach ($c in @($n, $badge, $name, $st)) { $null = $g.Children.Add($c) }
    $g.RenderTransform = New-Object System.Windows.Media.TranslateTransform(80, 0)
    return $g
}

function Show-Results($res) {
    if (-not $res -or -not $res.Sorted -or @($res.Sorted).Count -eq 0) { return }
    $sorted = @($res.Sorted)
    $best = $res.Best; if (-not $best) { $best = $sorted[0] }
    $rank = Get-TuneRank $best
    $sub = $(if ($res.Mode -eq 'params') { "ПАРАМЕТРЫ: $($res.Base)" } else { 'ВСЕ СТРАТЕГИИ' })
    if ($res.Cancelled) { $sub += ' · ОСТАНОВЛЕНО' }
    $ui.ResSub.Text = $sub + " · ВАРИАНТОВ: $($sorted.Count)"
    $ui.ResRank.Text = $rank; $ui.ResRankShadow.Text = $rank
    switch ($rank) {
        'S' { $ui.ResRank.Foreground = $BrushRed; $ui.ResRankShadow.Foreground = $BrushInk }
        { $_ -in @('A', 'B') } { $ui.ResRank.Foreground = $BrushInk; $ui.ResRankShadow.Foreground = $BrushRed }
        default { $ui.ResRank.Foreground = $BrushGray; $ui.ResRankShadow.Foreground = $BrushInk }
    }
    $ui.ResBestName.Text = $best.Label
    if ($best.Started) {
        $ui.ResBestStats.Text = "$($best.Ok)/$($best.Total) проверок · $($best.Ms) мс"
        if ($best.PSObject.Properties['Kbps'] -and $best.Kbps -gt 0) { $ui.ResBestStats.Text += "`nYouTube: " + (Format-Speed $best.Kbps) }
    } else { $ui.ResBestStats.Text = 'ничего не запустилось' }
    $foot = ''
    if ($res.Baseline) { $foot = "Без обхода: $($res.Baseline.Ok)/$($res.Baseline.Total). " }
    $foot += 'Ранги: S ≥ 95% проверок, A ≥ 85%, B ≥ 70%, C ≥ 50%. Первые три проверены трижды.'
    if ($sorted.Count -gt 6) { $foot += " Ещё $($sorted.Count - 6) — в разделе ПОДБОР." }
    $foot += "`n⚠ Звонки Discord и QUIC (UDP) подбор не проверяет — после выбора стратегии проверьте звонок."
    $ui.ResFoot.Text = $foot
    $hasBest = [bool]($res.Best -and $res.Best.Ok -gt 0)
    $ui.BtnResRun.IsEnabled = $hasBest; $ui.BtnResInstall.IsEnabled = $hasBest; $ui.BtnResEdit.IsEnabled = $hasBest

    $ui.ResRows.Children.Clear()
    $rows = @()
    $place = 0
    foreach ($r in ($sorted | Select-Object -First 6)) { $place++; $row = New-ResultRow $r $place; $null = $ui.ResRows.Children.Add($row); $rows += $row }

    $ui.ResRankBox.Opacity = 0
    $ui.Results.Visibility = 'Visible'
    Play-Sfx 'open'
    $slide = New-Object System.Windows.Media.Animation.DoubleAnimation
    $slide.From = -260; $slide.To = 0; $slide.Duration = New-Duration 260
    $ce = New-Object System.Windows.Media.Animation.CubicEase; $ce.EasingMode = 'EaseOut'; $slide.EasingFunction = $ce
    $ui.ResCardMove.BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, $slide)

    # rows tick in one by one, then the rank letter slams down
    $script:ResQueue = New-Object System.Collections.Queue
    foreach ($row in $rows) { $script:ResQueue.Enqueue($row) }
    if ($script:ResTimer) { $script:ResTimer.Stop() }
    $script:ResTimer = New-Object System.Windows.Threading.DispatcherTimer
    $script:ResTimer.Interval = [TimeSpan]::FromMilliseconds(110)
    $script:ResSkip = 3
    $script:ResTimer.Add_Tick({
        if ($script:ResSkip -gt 0) { $script:ResSkip--; return }
        if ($script:ResQueue.Count -gt 0) {
            $row = $script:ResQueue.Dequeue()
            $fade = New-Object System.Windows.Media.Animation.DoubleAnimation(0, 1, (New-Duration 160))
            $mv = New-Object System.Windows.Media.Animation.DoubleAnimation(80, 0, (New-Duration 200))
            $e2 = New-Object System.Windows.Media.Animation.CubicEase; $e2.EasingMode = 'EaseOut'; $mv.EasingFunction = $e2
            $row.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $fade)
            $row.RenderTransform.BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, $mv)
            Play-Sfx 'tick'
            return
        }
        $script:ResTimer.Stop()
        $ui.ResRankBox.Opacity = 1
        $ease = New-Object System.Windows.Media.Animation.BackEase; $ease.EasingMode = 'EaseOut'; $ease.Amplitude = 0.6
        foreach ($prop in @([System.Windows.Media.ScaleTransform]::ScaleXProperty, [System.Windows.Media.ScaleTransform]::ScaleYProperty)) {
            $a = New-Object System.Windows.Media.Animation.DoubleAnimation
            $a.From = 3.2; $a.To = 1; $a.Duration = New-Duration 300; $a.EasingFunction = $ease
            $ui.ResRankScale.BeginAnimation($prop, $a)
        }
        Play-Sfx 'rank'
    })
    $script:ResTimer.Start()
}
function Hide-Results {
    if ($script:ResTimer) { $script:ResTimer.Stop() }
    $ui.Results.Visibility = 'Collapsed'
}
$ui.BtnResClose.Add_Click({ Hide-Results })
$ui.BtnResRun.Add_Click({ Hide-Results; $n = Get-TuneBestStrategy; if ($n) { $ui.StrategyList.SelectedItem = $n; Start-Strategy $n } })
$ui.BtnResInstall.Add_Click({
    Hide-Results
    $n = Get-TuneBestStrategy
    if ($n) { Ask-Confirm "Установить «$n» как службу?" { Install-Strategy (Get-TuneBestStrategy) } }
})
$ui.BtnResEdit.Add_Click({ Hide-Results; $ui.BtnTuneEdit.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Button]::ClickEvent))) })

# ---------------------------------------------------------------- sound settings
function Load-SndPanel {
    if ($script:Snd.On) { $ui.SndOn.IsChecked = $true } else { $ui.SndOff.IsChecked = $true }
    $hit = $false
    foreach ($rb in @($ui.Vol30, $ui.Vol60, $ui.Vol100)) { if ([int]$rb.Tag -eq $script:Snd.Vol) { $rb.IsChecked = $true; $hit = $true } }
    if (-not $hit) { $ui.Vol60.IsChecked = $true }
}
$ui.SndOn.Add_Checked({ if ($script:Loading) { return }; $script:Snd.On = $true; Save-Snd; Play-Sfx 'ok' })
$ui.SndOff.Add_Checked({ if ($script:Loading) { return }; $script:Snd.On = $false; Save-Snd })
foreach ($rb in @($ui.Vol30, $ui.Vol60, $ui.Vol100)) {
    $rb.Add_Checked({
        param($sender)
        if ($script:Loading) { return }
        $script:Snd.Vol = [int]$sender.Tag; Save-Snd; Load-Sfx; Play-Sfx 'ok'
    })
}
# every button / chip click
try {
    [System.Windows.EventManager]::RegisterClassHandler([System.Windows.Controls.Primitives.ButtonBase],
        [System.Windows.Controls.Primitives.ButtonBase]::ClickEvent,
        [System.Windows.RoutedEventHandler]{
            param($sender, $e)
            if ($sender -is [System.Windows.Controls.RadioButton] -and $sender.GroupName -eq 'Nav') { return }   # nav plays its own
            if ($sender -in @($ui.SndOn, $ui.Vol30, $ui.Vol60, $ui.Vol100)) { return }                         # they preview 'ok'
            Play-Sfx 'click'
        })
} catch { }

# ---------------------------------------------------------------- navigation
$Sections = [ordered]@{
    NavLaunch   = 'PanelLaunch'
    NavTune     = 'PanelTune'
    NavBuilder  = 'PanelBuilder'
    NavLists    = 'PanelLists'
    NavService  = 'PanelService'
    NavSettings = 'PanelSettings'
    NavUpdates  = 'PanelUpdates'
    NavDiag     = 'PanelDiag'
}

function Show-Section([string]$nav) {
    if ($script:SessionStarted) { Play-Sfx 'nav' }
    foreach ($k in $Sections.Keys) { $ui[$Sections[$k]].Visibility = 'Collapsed' }
    $panel = $ui[$Sections[$nav]]
    $panel.Visibility = 'Visible'
    $ui.SectionTitle.Text = [string]$ui[$nav].Content
    $ui.SectionShadow.Text = [string]$ui[$nav].Content
    $ui.SectionTag.Text = [string]$ui[$nav].Tag

    $ease = New-Object System.Windows.Media.Animation.CubicEase
    $ease.EasingMode = 'EaseOut'
    $tt = New-Object System.Windows.Media.TranslateTransform
    $panel.RenderTransform = $tt
    $a = New-Object System.Windows.Media.Animation.DoubleAnimation
    $a.From = 70; $a.To = 0; $a.Duration = New-Duration 260; $a.EasingFunction = $ease
    $tt.BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, $a)
    $f = New-Object System.Windows.Media.Animation.DoubleAnimation
    $f.From = 0; $f.To = 1; $f.Duration = New-Duration 220
    $panel.BeginAnimation([System.Windows.UIElement]::OpacityProperty, $f)

    $tt2 = New-Object System.Windows.Media.TranslateTransform
    $ui.SectionTitle.RenderTransform = $tt2
    $a2 = New-Object System.Windows.Media.Animation.DoubleAnimation
    $a2.From = -40; $a2.To = 0; $a2.Duration = New-Duration 240; $a2.EasingFunction = $ease
    $tt2.BeginAnimation([System.Windows.Media.TranslateTransform]::XProperty, $a2)

    if ($nav -eq 'NavService') { Refresh-Status -Full }
    if ($nav -eq 'NavLists') { Load-ListsPanel }
    if ($nav -eq 'NavTune') { Load-TuneTargets; if (-not $ui.TuneBase.SelectedItem) { $ui.TuneBase.SelectedItem = $ui.StrategyList.SelectedItem } }
    if ($nav -eq 'NavBuilder' -and -not $script:Bld) {
        $pick = $ui.StrategyList.SelectedItem
        if ($pick) { $ui.BldBase.SelectedItem = $pick }
    }
    if ($nav -eq 'NavSettings' -or $nav -eq 'NavUpdates') { Load-Settings }
}

foreach ($k in $Sections.Keys) {
    $ui[$k].Add_Checked({ Show-Section $this.Name })
}

# ---------------------------------------------------------------- wiring
$window.Add_MouseLeftButtonDown({ try { $window.DragMove() } catch { } })
$ui.BtnClose.Add_Click({ Exit-App })
$ui.BtnMin.Add_Click({ Hide-ToTray })

$ui.BtnNo.Add_Click({ $ui.Confirm.Visibility = 'Collapsed'; $script:ConfirmYes = $null })
$ui.BtnYes.Add_Click({
    $ui.Confirm.Visibility = 'Collapsed'
    $cb = $script:ConfirmYes; $script:ConfirmYes = $null
    if ($cb) { & $cb }
})

$ui.StrategyList.Add_SelectionChanged({
    $s = $ui.StrategyList.SelectedItem
    if ($s) { $ui.SelStrategy.Text = [string]$s } else { $ui.SelStrategy.Text = '—' }
})
$ui.StrategyList.Add_MouseDoubleClick({ $s = $ui.StrategyList.SelectedItem; if ($s -and $script:Jobs.Count -eq 0) { Start-Strategy ([string]$s) } })
$ui.BtnRun.Add_Click({ $s = Get-SelectedStrategy; if ($s) { Start-Strategy $s } })
$ui.BtnStop.Add_Click({
    if ((Get-SvcState 'zapret') -eq 'Running') {
        Ask-Confirm 'zapret работает как служба. Остановить службу? (После перезагрузки она снова запустится — чтобы убрать её совсем, используйте «Удалить службы».)' {
            Start-Async 'Остановка службы zapret' { (Invoke-Cmd 'net stop zapret').Out } @{} {
                param($res, $errs, $ctx); if ($res) { Write-Log $res }; Show-Toast 'СТОП!' 'служба остановлена'
            }
        }
        return
    }
    Stop-Winws
    if (Test-Path -LiteralPath $GuiLastFile) { Remove-Item -LiteralPath $GuiLastFile -Force -ErrorAction SilentlyContinue }
    Write-Log 'winws2 остановлен.'
    Show-Toast 'СТОП!' 'обход выключен'
    Refresh-Status
})
$ui.BtnInstall.Add_Click({
    $s = Get-SelectedStrategy
    if ($s) { Ask-Confirm "Установить «$s» как службу? Она будет запускаться вместе с Windows." { Install-Strategy ([string]$ui.StrategyList.SelectedItem) } }
})

$ui.BtnRefresh.Add_Click({ Refresh-Status -Full; Write-Log 'Статус обновлён.' })
$ui.BtnRunLog.Add_Click({ $s = Get-SelectedStrategy; if ($s) { Start-Strategy $s -WithLog } })

# lists
$ui.BtnListsSave.Add_Click({ Save-ListsPanel })
$ui.BtnListsRestart.Add_Click({ Restart-Current })
$ui.BtnGoGameFilter.Add_Click({ $ui.NavSettings.IsChecked = $true })
$ui.AlOn.Add_Checked({ Set-AutoList $true })
$ui.AlOff.Add_Checked({ Set-AutoList $false })
$ui.BtnAlExclude.Add_Click({ Move-AutoToExclude })
$ui.BtnAlClear.Add_Click({ Ask-Confirm 'Очистить автосписок? Заблокированные сайты добавятся снова, когда вы на них зайдёте.' { Remove-FromAutoList ''; Load-AutoList; Write-Log 'Автосписок очищен.' } })

# tune
$ui.TuneModeParams.Add_Checked({ $ui.TuneBase.IsEnabled = $true; if (-not $ui.TuneBase.SelectedItem) { $ui.TuneBase.SelectedItem = $ui.StrategyList.SelectedItem } })
$ui.TuneModeAll.Add_Checked({ $ui.TuneBase.IsEnabled = $false })
$ui.BtnTuneStart.Add_Click({
    if ((Get-SvcState 'zapret') -eq 'Running') {
        Ask-Confirm 'Работает служба zapret. На время подбора она будет приостановлена и потом запущена снова. Продолжить?' { Start-Tune }
    } else { Start-Tune }
})
$ui.BtnTuneStop.Add_Click({ if ($script:TuneSync) { $script:TuneSync.Cancel = $true; Write-Log 'Останавливаю подбор после текущего варианта...' } })
$ui.BtnTuneRun.Add_Click({ $n = Get-TuneBestStrategy; if ($n) { $ui.StrategyList.SelectedItem = $n; Start-Strategy $n } })
$ui.BtnTuneInstall.Add_Click({
    $n = Get-TuneBestStrategy
    if ($n) { Ask-Confirm "Установить «$n» как службу?" { Install-Strategy (Get-TuneBestStrategy) } }
})
$ui.BtnTuneEdit.Add_Click({
    $res = $script:TuneResult
    if (-not $res -or -not $res.Best) { return }
    $ui.NavBuilder.IsChecked = $true
    if ($res.Mode -eq 'all') { $ui.BldBase.SelectedItem = $res.Best.Label }
    else {
        $script:BldLoading = $true; $ui.BldBase.SelectedItem = $null; $script:BldLoading = $false
        Load-Builder ("general (CUSTOM AUTO)") $res.Best.Text
        $ui.BldName.Text = 'AUTO'
        Write-Log "В конструкторе: лучший вариант подбора ($($res.Best.Label)). Дайте имя и сохраните."
    }
})
$ui.BtnTuneReport.Add_Click({ if ($script:TuneResult -and $script:TuneResult.Report) { Start-Process notepad.exe -ArgumentList ('"' + $script:TuneResult.Report + '"') | Out-Null } })

# builder
$ui.BldBase.Add_SelectionChanged({
    if ($script:BldLoading) { return }
    $n = [string]$ui.BldBase.SelectedItem
    if ($n) { Load-Builder $n; Update-Busy }
})
$ui.BldProfile.Add_SelectionChanged({
    if ($script:BldLoading) { return }
    $new = [string]$ui.BldProfile.SelectedItem
    if ($new -eq $script:BldProfile) { return }
    if (-not (Commit-Builder)) {
        $script:BldLoading = $true; $ui.BldProfile.SelectedItem = $script:BldProfile; $script:BldLoading = $false
        return
    }
    Show-BuilderProfile $new
})
$ui.BtnBldApply.Add_Click({ Invoke-BuilderQuick })
$ui.BtnBldCheck.Add_Click({ Test-Builder })
$ui.BtnBldSave.Add_Click({ Save-Builder $false })
$ui.BtnBldSaveRun.Add_Click({ Save-Builder $true })
$ui.BtnBldDelete.Add_Click({
    $n = $script:Bld.Name
    if ($n -notlike 'general (CUSTOM*') { return }
    Ask-Confirm "Удалить свою стратегию «$n»?" {
        $n = $script:Bld.Name
        if ((Get-InstalledStrategy) -eq $n -and (Get-SvcState 'zapret')) { Show-Toast 'СТОП!' 'она установлена службой' $true; return }
        Remove-Item -LiteralPath (Join-Path $Root "$n.bat") -Force -ErrorAction SilentlyContinue
        Write-Log "Удалена стратегия: $n"
        $script:Bld = $null
        $names = Refresh-StrategyLists
        if ($names.Count) { $ui.BldBase.SelectedItem = $names[0] }
        Show-Toast 'УДАЛЕНО' $n
    }
})
$ui.BtnLogs.Add_Click({
    if (-not (Test-Path -LiteralPath $LogDir)) { New-Item -ItemType Directory -Path $LogDir -Force | Out-Null }
    Start-Process explorer.exe -ArgumentList ('"' + $LogDir + '"') | Out-Null
})
$ui.BtnRestart.Add_Click({ Restart-Current })
$ui.BtnRestart2.Add_Click({ Restart-Current })
$ui.BtnRemove.Add_Click({ Ask-Confirm 'Удалить службы zapret и WinDivert и остановить winws2?' { Remove-Services } })

$ui.BtnGfSave.Add_Click({
    $mode = 'disabled'
    if ($ui.GfAll.IsChecked) { $mode = 'all' } elseif ($ui.GfTcp.IsChecked) { $mode = 'tcp' } elseif ($ui.GfUdp.IsChecked) { $mode = 'udp' }
    $tcp = Test-PortRange $ui.GfTcpPorts.Text
    $udp = Test-PortRange $ui.GfUdpPorts.Text
    if (-not $tcp -or -not $udp) {
        Show-Toast 'ОШИБКА!' 'порты: например 1024-65535 или 1024-1934,1936-65535' $true
        return
    }
    [IO.File]::WriteAllText($GameFile, "mode=$mode`r`ntcp=$tcp`r`nudp=$udp`r`n", [Text.Encoding]::ASCII)
    Write-Log "Game Filter: $mode (TCP $tcp, UDP $udp)"
    Show-Toast 'СОХРАНЕНО!' "game filter: $mode"
    Show-RestartNotice
})

foreach ($pair in @(@('IpLoaded', 'loaded'), @('IpNone', 'none'), @('IpAny', 'any'))) {
    $ui[$pair[0]].Tag = $pair[1]
    $ui[$pair[0]].Add_Checked({
        if ($script:Loading) { return }
        $target = [string]$this.Tag
        if (Set-IpsetMode $target) {
            Write-Log "IPSet: $target"
            Show-Toast 'IPSET!' $target
            Show-RestartNotice
        }
        Load-Settings
    })
}

foreach ($n in @('WsDisabled', 'WsFake', 'WsDisorder', 'WsDisorder2')) {
    $ui[$n].Add_Checked({
        if ($script:Loading) { return }
        $mode = [string]$this.Tag
        [IO.File]::WriteAllText($WsFile, "mode=$mode`r`n", [Text.Encoding]::ASCII)
        Write-Log "YouTube WS: $mode"
        Show-Toast 'YOUTUBE WS!' $mode
        Show-RestartNotice
    })
}

function Update-TaskInfo {
    $t = $null
    try { $t = Get-ZUpdateTaskScript } catch { }
    if ($null -eq $t) { $ui.UpdTaskInfo.Text = 'Фоновая задача Windows: нет.' }
    else { $ui.UpdTaskInfo.Text = 'Фоновая задача Windows «' + $ZUpdTask + '»: включена (ежедневно и после загрузки). Лог — utils\logs\updater.log.' }
}

function Set-UpdateMode([string]$mode) {
    Set-ZUpdateMode $mode $UpdFile
    if ($mode -eq 'auto') {
        try { Register-ZUpdateTask $Root; Write-Log 'Автообновление: САМО. Фоновая задача Windows создана.' }
        catch { Write-Log ('Не удалось создать фоновую задачу: ' + $_.Exception.Message) }
        Check-Version 'startup'
    } else {
        try { if (Unregister-ZUpdateTask) { Write-Log 'Фоновая задача обновления удалена.' } } catch { }
        if ($mode -eq 'ask') { Write-Log 'Автообновление: СПРАШИВАТЬ.' } else { Write-Log 'Автообновление выключено.' }
    }
    Update-TaskInfo
}
$ui.UpdAuto.Add_Checked({ if (-not $script:Loading) { Set-UpdateMode 'auto' } })
$ui.UpdOn.Add_Checked({ if (-not $script:Loading) { Set-UpdateMode 'ask' } })
$ui.UpdOff.Add_Checked({ if (-not $script:Loading) { Set-UpdateMode 'off' } })

$ui.BtnFakeSave.Add_Click({
    $changed = 0
    foreach ($pair in @(@($ui.FakeDiscord, 'ACTIVE_DISCORD_UDP.bin', 'Discord UDP'), @($ui.FakeGame, 'ACTIVE_GAME_UDP.bin', 'Game UDP'))) {
        $i = $pair[0].SelectedIndex
        if ($i -lt 0) { continue }
        $src = $script:Fakes[$i]
        $dst = Join-Path $Bin $pair[1]
        if ((Test-Path -LiteralPath $dst) -and ((Get-FileHash -LiteralPath $dst -Algorithm SHA256).Hash -eq $src.Hash)) { continue }
        Copy-Item -LiteralPath $src.Path -Destination $dst -Force
        Write-Log ("{0}: {1}" -f $pair[2], $src.Name)
        $changed++
    }
    if ($changed) { Show-Toast 'ЗАМЕНЕНО!' "фейков: $changed"; Show-RestartNotice } else { Show-Toast 'БЕЗ ИЗМЕНЕНИЙ' 'уже стоят эти фейки' }
})

$ui.BtnCheckVer.Add_Click({ Check-Version 'manual' })
# «ОБНОВИТЬ» and the red badge in the header ask right away (no release known yet: the badge opens ОБНОВЛЕНИЯ)
function Ask-AppUpdate {
    if (-not $script:Release) { $ui.NavUpdates.IsChecked = $true; return }
    Ask-Confirm "Обновить ZarpetP3R с $LocalVersion до $($script:Release.Version)? Обход ненадолго остановится, настройки и списки сохранятся." { Start-AppUpdate }
}
$ui.BtnDoUpdate.Add_Click({ Ask-AppUpdate })
$ui.BtnRollback.Add_Click({
    if ($script:Backup) {
        Ask-Confirm "Вернуть ZarpetP3R $($script:Backup.From) вместо $LocalVersion? Обход ненадолго остановится, настройки и списки сохранятся. Версия $LocalVersion потом сама не поставится — только кнопкой «ОБНОВИТЬ»." { Start-AppRollback }
    }
})
$ui.UpdateBadge.Add_Click({ Ask-AppUpdate })
$ui.BtnOpenRelease.Add_Click({ Start-Process $ReleaseUrl | Out-Null })
$ui.BtnIpsetUpd.Add_Click({ Update-Ipset })
$ui.BtnHostsUpd.Add_Click({ Check-Hosts })

$ui.BtnDiag.Add_Click({ Run-Diagnostics })
$ui.BtnFixConflicts.Add_Click({ Ask-Confirm 'Остановить и удалить конфликтующие службы обхода и WinDivert?' { Fix-Conflicts } })
$ui.BtnDiscordCache.Add_Click({ Ask-Confirm 'Закрыть Discord (Stable, PTB, Canary, Development) и очистить его кэш?' { Clear-DiscordCache } })
$ui.BtnTests.Add_Click({
    $test = Join-Path $Utils 'test zapret.ps1'
    Start-Process powershell.exe -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -File "' + $test + '"') -WorkingDirectory $Root | Out-Null
    Write-Log 'Открыто окно теста стратегий.'
})

$window.Add_PreviewKeyDown({
    if ($ui.Results.Visibility -eq 'Visible' -and $ui.Confirm.Visibility -ne 'Visible') {
        if ($_.Key -eq 'Escape') { Hide-Results; $_.Handled = $true }
        return
    }
    if ($ui.Confirm.Visibility -eq 'Visible') {
        if ($_.Key -eq 'Escape') { $ui.BtnNo.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Button]::ClickEvent))); $_.Handled = $true }
        elseif ($_.Key -eq 'Enter') { $ui.BtnYes.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Button]::ClickEvent))); $_.Handled = $true }
        return
    }
    $focus = [System.Windows.Input.Keyboard]::FocusedElement
    if ($focus -is [System.Windows.Controls.TextBox] -or $focus -is [System.Windows.Controls.ListBoxItem] -or $focus -is [System.Windows.Controls.ListBox] -or $focus -is [System.Windows.Controls.ComboBox]) { return }
    $keys = @($Sections.Keys)
    $idx = 0
    for ($i = 0; $i -lt $keys.Count; $i++) { if ($ui[$keys[$i]].IsChecked) { $idx = $i } }
    if ($_.Key -eq 'Down' -or $_.Key -eq 'S') { $ui[$keys[($idx + 1) % $keys.Count]].IsChecked = $true; $_.Handled = $true }
    elseif ($_.Key -eq 'Up' -or $_.Key -eq 'W') { $ui[$keys[($idx - 1 + $keys.Count) % $keys.Count]].IsChecked = $true; $_.Handled = $true }
})

$window.Dispatcher.Add_UnhandledException({
    Write-Log ('Ошибка: ' + $_.Exception.Message)
    $_.Handled = $true
})

MM 'functions'
# ---------------------------------------------------------------- timers
$jobTimer = New-Object System.Windows.Threading.DispatcherTimer
$jobTimer.Interval = [TimeSpan]::FromMilliseconds(150)
$jobTimer.Add_Tick({
    Update-TuneProgress; Complete-Jobs; Complete-TaskQuery; Complete-FolderGuard; Check-Launch
    if ($script:DohPending -and $script:Jobs.Count -eq 0 -and -not $script:TuneSync) { $dp = $script:DohPending; $script:DohPending = $null; Start-DohEnable $dp }
    try { if ($script:ShowEvent -and $script:ShowEvent.WaitOne(0)) { Show-FromTray } } catch { }
    $ms = 600; if ($window.IsVisible -or $script:Jobs.Count -or $script:TuneSync) { $ms = 150 }
    if ($jobTimer.Interval.TotalMilliseconds -ne $ms) { $jobTimer.Interval = [TimeSpan]::FromMilliseconds($ms) }
})
$jobTimer.Start()

$statusTimer = New-Object System.Windows.Threading.DispatcherTimer
$statusTimer.Interval = [TimeSpan]::FromSeconds(4)
$statusTimer.Add_Tick({ if ($script:Jobs.Count -eq 0 -and $window.IsVisible) { Refresh-Status } })
$statusTimer.Start()


# ---------------------------------------------------------------- autostart
$AsTask = 'ZarpetP3R Tray'
function Get-AutostartScript {
    $t = Get-ScheduledTask -TaskName $AsTask -ErrorAction SilentlyContinue
    if (-not $t) { return $null }
    $a = @($t.Actions)[0]
    if ($a -and $a.Arguments -match '-File "([^"]+)"') { return $Matches[1] }
    return ''
}
function Set-Autostart([bool]$on) {
    if ($on) {
        Assert-ZSafeLocation $Root   # the task starts this folder's GUI with admin rights at every logon
        $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
        $gui = Join-Path $Utils 'zapret-gui.ps1'
        $action = New-ScheduledTaskAction -Execute 'powershell.exe' -WorkingDirectory $Root `
            -Argument ('-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "' + $gui + '" -Tray')
        $trigger = New-ScheduledTaskTrigger -AtLogOn -User $me
        $trigger.Delay = 'PT15S'
        $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
            -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew
        $principal = New-ScheduledTaskPrincipal -UserId $me -LogonType Interactive -RunLevel Highest
        $null = Register-ScheduledTask -TaskName $AsTask -Action $action -Trigger $trigger -Settings $settings `
            -Principal $principal -Description 'ZarpetP3R: start in the tray at logon' -Force
    } elseif (Get-ScheduledTask -TaskName $AsTask -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $AsTask -Confirm:$false
    }
}
$ui.AsOn.Add_Checked({
    if ($script:Loading) { return }
    try { Set-Autostart $true; Write-Log 'Автозапуск в трее включён.'; Show-Toast 'АВТОЗАПУСК!' 'вместе с Windows, в трей' }
    catch { Write-Log ('Не удалось включить автозапуск: ' + $_.Exception.Message); Show-Toast 'ОШИБКА!' 'автозапуск не включился' $true; $script:Loading = $true; $ui.AsOff.IsChecked = $true; $script:Loading = $false }
})
$ui.AsOff.Add_Checked({
    if ($script:Loading) { return }
    try { Set-Autostart $false; Write-Log 'Автозапуск выключен.' } catch { Write-Log ('Автозапуск: ' + $_.Exception.Message) }
})

# ---------------------------------------------------------------- folder permissions
# The service (SYSTEM), the background update (SYSTEM) and the tray autostart (admin) run files from
# this folder. At start: close it for writing without admin rights; if the folder itself can be swapped
# (Desktop, Downloads, a flash drive), remove this folder's elevated tasks and say where to move it.
$script:FolderJob = $null
$script:FolderState = $null
function Start-FolderGuard {
    if ($script:FolderJob) { return }
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
    foreach ($kv in @{ Root = $Root; Lib = $UpdaterLib; Tasks = @($ZUpdTask, $AsTask) }.GetEnumerator()) { $rs.SessionStateProxy.SetVariable($kv.Key, $kv.Value) }
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    $null = $ps.AddScript({
        $ErrorActionPreference = 'Continue'
        . $Lib -LibraryOnly
        $o = [ordered]@{ Git = $false; Before = @(); After = @(); Error = ''; Location = @(); Removed = @() }
        if (Test-Path -LiteralPath (Join-Path $Root '.git')) { $o.Git = $true }
        else {
            $o.Before = @(Get-ZFolderProblems $Root)
            if ($o.Before.Count) {
                try { $null = Protect-ZFolder $Root } catch { $o.Error = $_.Exception.Message }
                $o.After = @(Get-ZFolderProblems $Root)
            }
        }
        $o.Location = @(Get-ZLocationProblems $Root)
        if ($o.Location.Count) {
            foreach ($t in $Tasks) {
                $task = Get-ScheduledTask -TaskName $t -ErrorAction SilentlyContinue
                $args0 = [string](@($task.Actions)[0].Arguments)
                if ($task -and $args0.IndexOf($Root + '\', [StringComparison]::OrdinalIgnoreCase) -ge 0) {
                    try { Unregister-ScheduledTask -TaskName $t -Confirm:$false -ErrorAction Stop; $o.Removed += $t } catch { }
                }
            }
        }
        [pscustomobject]$o
    })
    $script:FolderJob = [pscustomobject]@{ PS = $ps; RS = $rs; H = $ps.BeginInvoke() }
}

function Complete-FolderGuard {
    $j = $script:FolderJob
    if (-not $j -or -not $j.H.IsCompleted) { return }
    $script:FolderJob = $null
    $o = $null
    try { $o = @($j.PS.EndInvoke($j.H))[-1] } catch { Write-Log ('Права на папку: ' + $_.Exception.Message) }
    try { $j.PS.Dispose(); $j.RS.Close(); $j.RS.Dispose() } catch { }
    if (-not $o) { return }
    $script:FolderState = $o
    if ($o.Git) { Write-Log 'Запуск из рабочей копии git: права на папку не меняются.' }
    elseif ($o.Before.Count -and -not $o.After.Count) {
        Write-Log ('Папку zapret мог изменить кто угодно без прав администратора (' + $o.Before[0] + '). Запись закрыта: менять её файлы теперь можно только с правами администратора.')
    } elseif ($o.After.Count) {
        Write-Log ('Не удалось закрыть запись в папку zapret: ' + $o.After[0] + $(if ($o.Error) { '. ' + $o.Error } else { '' }))
    }
    if ($o.Location.Count) {
        Write-Log ('Внимание: папку zapret может подменить программа без прав администратора (' + $o.Location[0] + '). Перенесите её, например, в C:\zapret.')
        if ($o.Removed.Count) {
            Write-Log ('Пока папка здесь, отключено: ' + (($o.Removed | ForEach-Object { if ($_ -eq $ZUpdTask) { 'фоновое обновление' } else { 'автозапуск в трей' } }) -join ', ') + '.')
            Update-TaskInfo; Start-TaskQuery
        }
        Show-Toast 'НЕНАДЁЖНОЕ МЕСТО' 'перенесите zapret в C:\zapret' $true
    }
}

# ---------------------------------------------------------------- watchdog
$WdFile = Join-Path $Utils 'watchdog.txt'
function Get-WdConfig {
    $c = @{ Mode = 'off'; Interval = 15; Groups = @('discord', 'youtube') }
    if (Test-Path -LiteralPath $WdFile) {
        foreach ($line in [IO.File]::ReadAllLines($WdFile)) {
            if ($line -match '^\s*mode\s*=\s*(off|notify|fix)\s*$') { $c.Mode = $Matches[1] }
            elseif ($line -match '^\s*interval\s*=\s*(\d+)\s*$') { $c.Interval = [Math]::Max(1, [int]$Matches[1]) }
            elseif ($line -match '^\s*groups\s*=\s*(.*)$') { $c.Groups = @($Matches[1].Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ -in @('discord', 'youtube') }) }
        }
    }
    return $c
}
function Save-WdConfig {
    $c = $script:Wd
    $text = "mode=$($c.Mode)`r`ninterval=$($c.Interval)`r`ngroups=$($c.Groups -join ',')`r`n"
    [IO.File]::WriteAllText($WdFile, $text, [Text.Encoding]::ASCII)
}
$script:Wd = Get-WdConfig
$script:WdState = @{ Fails = 0; Alerted = $false; Fixed = $false; Next = (Get-Date).AddMinutes(2); Manual = $false }
$script:WdJob = $null

function Test-BypassActive {
    ((Get-SvcState 'zapret') -eq 'Running') -or (@(Get-Process -Name winws2 -ErrorAction SilentlyContinue).Count -gt 0)
}

function Reset-WdIncident([bool]$tell = $false) {
    if ($tell -and $script:WdState.Alerted) {
        Write-Log 'Сторож: сайты снова открываются.'
        Show-TrayTip 'ZarpetP3R' 'Обход снова работает.'
    }
    $script:WdState.Fails = 0; $script:WdState.Alerted = $false; $script:WdState.Fixed = $false
}

function Start-WdCheck([bool]$manual = $false) {
    if ($script:WdJob) { return }
    $script:WdState.Next = (Get-Date).AddMinutes($script:Wd.Interval)
    if (-not $manual -and ($script:Jobs.Count -gt 0 -or $script:TuneSync)) { $script:WdState.Next = (Get-Date).AddMinutes(1); return }
    if (-not (Test-BypassActive)) {
        Reset-WdIncident
        $ui.WdInfo.Text = (Get-Date).ToString('HH:mm') + ' — обход выключен, проверять нечего.'
        if ($manual) { Show-Toast 'СТОП!' 'обход выключен' $true }
        return
    }
    $groups = @($script:Wd.Groups)
    if ($groups.Count -eq 0) { $groups = @('discord') }
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
    foreach ($kv in @{ AutoTunePath = $AutoTunePath; Groups = $groups }.GetEnumerator()) { $rs.SessionStateProxy.SetVariable($kv.Key, $kv.Value) }
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    $null = $ps.AddScript({
        . $AutoTunePath
        $t = @(Get-TuneTargets $Groups)
        $t += [pscustomobject]@{ Name = 'Control'; Url = 'https://www.microsoft.com'; Group = 'control' }
        $c = Invoke-TargetChecks $t 6
        [pscustomobject]@{ Targets = $t; Checks = @($c) }
    })
    $script:WdJob = [pscustomobject]@{ PS = $ps; RS = $rs; H = $ps.BeginInvoke(); Manual = $manual }
    if ($manual) { $ui.WdInfo.Text = 'Проверяю...' }
}

function Complete-WdCheck {
    $j = $script:WdJob
    if (-not $j -or -not $j.H.IsCompleted) { return }
    $script:WdJob = $null
    $res = $null
    try { $res = $j.PS.EndInvoke($j.H) | Select-Object -Last 1 } catch { }
    try { $j.PS.Dispose(); $j.RS.Close(); $j.RS.Dispose() } catch { }
    if (-not $res) { $ui.WdInfo.Text = 'Проверка не удалась.'; return }

    $okByName = @{}
    foreach ($c in $res.Checks) { if ($c.Ok) { $okByName[$c.Name] = $true } }
    $stamp = (Get-Date).ToString('HH:mm')
    if (-not $okByName['Control']) {
        $ui.WdInfo.Text = "$stamp — нет интернета, пропускаю."
        if ($j.Manual) { Show-Toast 'НЕТ СЕТИ' 'microsoft.com не открывается' $true }
        return
    }
    $parts = @(); $broken = @(); $okTotal = 0
    foreach ($g in @($res.Targets | Where-Object { $_.Group -ne 'control' } | Group-Object Group)) {
        $ok = @($g.Group | Where-Object { $okByName[$_.Name] }).Count
        $okTotal += $ok
        $nice = $g.Name.Substring(0, 1).ToUpper() + $g.Name.Substring(1)
        $parts += "$nice $ok/$($g.Count)"
        if ($ok * 2 -lt $g.Count) {
            $bad = @($g.Group | Where-Object { -not $okByName[$_.Name] } | ForEach-Object { $_.Name })
            $broken += "$nice (" + ($bad -join ', ') + ')'
        }
    }
    $ui.WdInfo.Text = "$stamp — " + ($parts -join ' · ')
    if ($broken.Count -eq 0) {
        Reset-WdIncident $true
        if ($j.Manual) { Show-Toast 'ВСЁ ОК!' ($parts -join ' · ') }
        return
    }

    $script:WdState.Fails++
    Write-Log ('Сторож: не открывается — ' + ($broken -join '; '))
    if ($script:WdState.Fails -lt 2 -and -not $j.Manual) {
        $script:WdState.Next = (Get-Date).AddMinutes(1)   # double-check before raising the alarm
        return
    }
    if ($j.Manual) { Show-Toast 'НЕ РАБОТАЕТ!' ($broken -join '; ') $true }
    if ($script:WdState.Alerted) { return }
    $script:WdState.Alerted = $true
    Play-Sfx 'alert'
    if ($script:Wd.Mode -eq 'fix' -and -not $script:WdState.Fixed) {
        $script:WdState.Fixed = $true
        Write-Log 'Сторож: стратегия перестала работать — запускаю подбор по всем стратегиям.'
        Show-TrayTip 'Стратегия перестала работать' ('Не открывается: ' + ($broken -join '; ') + '. Подбираю новую...') 'Warning'
        if (-not $j.Manual) { Show-Toast 'ПОДБОР!' 'ищу рабочую стратегию' $true }
        Start-Tune $script:Wd.Groups $okTotal
    } else {
        Show-TrayTip 'Стратегия перестала работать' ('Не открывается: ' + ($broken -join '; ') + '. Откройте ПОДБОР.') 'Warning'
        if ($window.IsVisible -and -not $j.Manual) { Show-Toast 'НЕ РАБОТАЕТ!' 'попробуйте ПОДБОР' $true }
    }
}

# called by Start-Tune's completion when the watchdog started it; $true = handled
function Complete-WdFix($res, $ctx) {
    $best = $res.Best
    if (-not $best -or $res.Cancelled) {
        Write-Log 'Сторож: подбор не нашёл замену, оставляю как было.'
        Show-TrayTip 'ZarpetP3R' 'Рабочей стратегии не нашлось. Откройте ПОДБОР или ДИАГНОСТИКУ.' 'Warning'
        return $false
    }
    $current = $ctx.Service
    if (-not $current) { $current = $ctx.Manual }
    if ($best.Label -eq $current -or $best.Ok -le $ctx.CurrentOk) {
        Write-Log "Сторож: лучшая стратегия — $($best.Label) ($($best.Ok)/$($best.Total)), не лучше текущей. Оставляю."
        Show-TrayTip 'ZarpetP3R' "Лучше текущей стратегии не нашлось ($($best.Label))." 'Warning'
        return $false
    }
    if ($ctx.Service) {
        Write-Log "Сторож: ставлю службой $($best.Label) ($($best.Ok)/$($best.Total)) вместо $($ctx.Service)"
        Install-Strategy $best.Label
    } else {
        Write-Log "Сторож: запускаю $($best.Label) ($($best.Ok)/$($best.Total)) вместо $($ctx.Manual)"
        Start-Strategy $best.Label
    }
    Show-TrayTip 'Стратегия заменена' "$($best.Label): $($best.Ok)/$($best.Total) проверок"
    Show-Toast 'ПОЧИНЕНО!' $best.Label
    Reset-WdIncident
    return $true
}

function Load-WdPanel {
    switch ($script:Wd.Mode) { 'notify' { $ui.WdNotify.IsChecked = $true } 'fix' { $ui.WdFix.IsChecked = $true } default { $ui.WdOff.IsChecked = $true } }
    $hit = $false
    foreach ($rb in @($ui.Wd5, $ui.Wd15, $ui.Wd30, $ui.Wd60)) { if ([int]$rb.Tag -eq $script:Wd.Interval) { $rb.IsChecked = $true; $hit = $true } }
    if (-not $hit) { $ui.Wd15.IsChecked = $true }
    $ui.WdDiscord.IsChecked = $script:Wd.Groups -contains 'discord'
    $ui.WdYoutube.IsChecked = $script:Wd.Groups -contains 'youtube'
}
function Set-WdMode([string]$m) {
    if ($script:Loading) { return }
    $script:Wd.Mode = $m; Save-WdConfig
    switch ($m) { 'off' { Write-Log 'Сторож выключен.' } 'notify' { Write-Log "Сторож: уведомлять, раз в $($script:Wd.Interval) мин." } 'fix' { Write-Log "Сторож: чинить сам, раз в $($script:Wd.Interval) мин." } }
    Reset-WdIncident
    $script:WdState.Next = (Get-Date).AddSeconds(20)
}
$ui.WdOff.Add_Checked({ Set-WdMode 'off' })
$ui.WdNotify.Add_Checked({ Set-WdMode 'notify' })
$ui.WdFix.Add_Checked({ Set-WdMode 'fix' })
foreach ($rb in @($ui.Wd5, $ui.Wd15, $ui.Wd30, $ui.Wd60)) {
    $rb.Add_Checked({
        param($sender)
        if ($script:Loading) { return }
        $script:Wd.Interval = [int]$sender.Tag; Save-WdConfig
        $script:WdState.Next = (Get-Date).AddMinutes($script:Wd.Interval)
    })
}
foreach ($cb in @($ui.WdDiscord, $ui.WdYoutube)) {
    $h = {
        if ($script:Loading) { return }
        $g = @()
        if ($ui.WdDiscord.IsChecked) { $g += 'discord' }
        if ($ui.WdYoutube.IsChecked) { $g += 'youtube' }
        if ($g.Count -eq 0) { $script:Loading = $true; $ui.WdDiscord.IsChecked = $true; $script:Loading = $false; $g = @('discord') }
        $script:Wd.Groups = $g; Save-WdConfig
    }
    $cb.Add_Checked($h); $cb.Add_Unchecked($h)
}
$ui.BtnWdNow.Add_Click({ Start-WdCheck $true })

$wdTimer = New-Object System.Windows.Threading.DispatcherTimer
$wdTimer.Interval = [TimeSpan]::FromSeconds(10)
$wdTimer.Add_Tick({
    Complete-VpnDetect
    if (-not $script:VpnJob -and (Test-NetDirty)) { Start-VpnDetect }
    Complete-WdCheck
    Watch-AutoList
    if (-not $window.IsVisible -and -not $script:VpnJob -and -not $script:Jobs.Count -and (Get-Date) -ge $script:MemNext) { Clear-Memory }
    if ($script:Wd.Mode -ne 'off' -and -not $script:WdJob -and (Get-Date) -ge $script:WdState.Next) { Start-WdCheck $false }
    Update-TrayIcon
})
$wdTimer.Start()

# ---------------------------------------------------------------- VPN: pause the bypass while a VPN is on
$VpnFile      = Join-Path $Utils 'vpn.txt'
$VpnPauseFile = Join-Path $Utils 'vpn_paused.txt'
$VpnDefaultProcs = @('xray', 'v2ray', 'sing-box', 'mihomo', 'clash-meta', 'clash', 'hysteria', 'hysteria2', 'tuic-client', 'nekobox_core', 'naive')
# virtual adapters that hold a default route but are not VPNs
$VpnIgnoreRx = '(?i)Hyper-V|vEthernet|VirtualBox|VMware|Loopback|Npcap|PPPoE|Bluetooth|Docker|WSL'

function Get-VpnConfig {
    $c = @{ Mode = 'pause'; Procs = @($VpnDefaultProcs) }
    if (Test-Path -LiteralPath $VpnFile) {
        foreach ($line in [IO.File]::ReadAllLines($VpnFile)) {
            if ($line -match '^\s*mode\s*=\s*(pause|ignore)\s*$') { $c.Mode = $Matches[1] }
            elseif ($line -match '^\s*procs\s*=\s*(.*)$') { $c.Procs = @(ConvertTo-ProcList $Matches[1]) }
        }
    }
    return $c
}
function ConvertTo-ProcList([string]$text) {
    @($text.Split(',;'.ToCharArray()) | ForEach-Object { ($_.Trim() -replace '(?i)\.exe$', '') } |
        Where-Object { $_ -match '^[A-Za-z0-9_.+-]{1,64}$' } | Select-Object -Unique)
}
function Save-VpnConfig {
    [IO.File]::WriteAllText($VpnFile, "mode=$($script:Vpn.Mode)`r`nprocs=$($script:Vpn.Procs -join ',')`r`n", [Text.Encoding]::ASCII)
}
$script:Vpn = Get-VpnConfig
$script:VpnActive = $null        # $null until the first detection
$script:VpnNames = @()
$script:VpnJob = $null
$script:VpnPausedCtx = $null     # 'service' or 'manual=<strategy>' while we keep the bypass paused
if (Test-Path -LiteralPath $VpnPauseFile) { try { $script:VpnPausedCtx = ([IO.File]::ReadAllText($VpnPauseFile)).Trim() } catch { } }

# The detection loads the network cmdlets into a new runspace (tens of megabytes, a second of CPU), so it
# runs only when addresses, default routes or the watched programs change, and every 5 minutes just in case.
$script:NetStamp = $null
$script:NetNext = [datetime]::MinValue
try { [ZarpetP3R.Shell]::WatchNetwork() } catch { }
function Test-NetDirty {
    try { $stamp = [ZarpetP3R.Shell]::NetStamp([string[]]@($script:Vpn.Procs)) } catch { return $true }
    $now = Get-Date
    $changed = $stamp -ne $script:NetStamp
    if (-not $changed -and $null -ne $script:VpnActive -and -not $script:NetPending -and $now -lt $script:NetNext) { return $false }
    $script:NetStamp = $stamp
    # soon after a change look again: the address or the router's MAC may not be there yet
    if ($changed) { $script:NetNext = $now.AddSeconds(30) } else { $script:NetNext = $now.AddMinutes(5) }
    return $true
}

$script:MemNext = (Get-Date).AddSeconds(40)
function Clear-Memory {
    $script:MemNext = (Get-Date).AddMinutes(10)
    MM 'before release'; try { [ZarpetP3R.Shell]::ReleaseMemory() } catch { }; MM 'after release'
}

function Start-VpnDetect {
    if ($script:VpnJob) { return }
    $rs = [runspacefactory]::CreateRunspace(); $rs.Open()
    $rs.SessionStateProxy.SetVariable('Procs', @($script:Vpn.Procs))
    $rs.SessionStateProxy.SetVariable('IgnoreRx', $VpnIgnoreRx)
    $ps = [powershell]::Create(); $ps.Runspace = $rs
    $null = $ps.AddScript($NetIdCode + "`n" + {
        $hits = @()
        try {
            $routes = @(Get-NetRoute -AddressFamily IPv4 -ErrorAction Stop |
                Where-Object { $_.DestinationPrefix -in @('0.0.0.0/0', '0.0.0.0/1', '128.0.0.0/1') })
            $idx = @($routes | ForEach-Object { $_.InterfaceIndex } | Sort-Object -Unique)
            foreach ($a in @(Get-NetAdapter -IncludeHidden -ErrorAction Stop)) {
                if ($a.Status -ne 'Up' -or $idx -notcontains $a.ifIndex) { continue }
                if ($a.HardwareInterface) { continue }                       # the real network card
                if (("$($a.Name) $($a.InterfaceDescription)") -match $IgnoreRx) { continue }
                $hits += [string]$a.Name
            }
        } catch { }
        foreach ($p in $Procs) {
            if ($p -and (Get-Process -Name $p -ErrorAction SilentlyContinue)) { $hits += "$p.exe" }
        }
        [pscustomobject]@{ Hits = @($hits); Net = (Get-NetIdentity) }
    }.ToString())
    $script:VpnJob = [pscustomobject]@{ PS = $ps; RS = $rs; H = $ps.BeginInvoke() }
}

function Complete-VpnDetect {
    $j = $script:VpnJob
    if (-not $j -or -not $j.H.IsCompleted) { return }
    $script:VpnJob = $null
    $hits = @(); $net = $null
    try {
        $o = @($j.PS.EndInvoke($j.H))[0]
        if ($o) { $hits = @($o.Hits | Where-Object { $_ }); $net = $o.Net }
    } catch { }
    try { $j.PS.Dispose(); $j.RS.Close(); $j.RS.Dispose() } catch { }
    $active = $hits.Count -gt 0
    $was = $script:VpnActive
    $script:VpnActive = $active
    $script:VpnNames = $hits
    if ($active) { $ui.VpnInfo.Text = 'Сейчас: VPN включён — ' + ($hits -join ', ') + $(if ($script:VpnPausedCtx) { '. Обход на паузе.' } else { '.' }) }
    else { $ui.VpnInfo.Text = 'Сейчас: VPN не обнаружен.' }

    if ($active -and $was -ne $true -and $script:Vpn.Mode -eq 'pause') { Suspend-ForVpn ($hits -join ', ') }
    elseif (-not $active -and $script:VpnPausedCtx) { Resume-AfterVpn }
    Update-Network $net
}

function Suspend-ForVpn([string]$what) {
    if ($script:VpnPausedCtx) {
        # already paused (e.g. after a reboot the service came back on its own): keep it stopped
        if ($script:VpnPausedCtx -eq 'service' -and (Get-SvcState 'zapret') -eq 'Running') {
            try { Stop-Service -Name zapret -Force -ErrorAction Stop } catch { }
            Stop-Winws
            Write-Log "VPN включён ($what) — служба снова на паузе."
            Refresh-Status; Update-TrayIcon
        }
        return
    }
    if ($script:Jobs.Count -gt 0 -or $script:TuneSync) { $script:VpnActive = $null; return }   # retry after the current task
    $ctx = $null
    if ((Get-SvcState 'zapret') -eq 'Running') {
        $ctx = 'service'
        try { Stop-Service -Name zapret -Force -ErrorAction Stop } catch { Write-Log ('Не удалось остановить службу: ' + $_.Exception.Message) }
        Stop-Winws
    } elseif (@(Get-Process -Name winws2 -ErrorAction SilentlyContinue).Count -gt 0) {
        $m = Get-ManualStrategy
        if (-not $m -and (Test-Path -LiteralPath $GuiLastFile)) { $m = ([IO.File]::ReadAllText($GuiLastFile)).Trim() }
        $ctx = 'manual=' + $m
        Stop-Winws
    }
    if (-not $ctx) { return }
    $script:VpnPausedCtx = $ctx
    try { [IO.File]::WriteAllText($VpnPauseFile, $ctx, [Text.Encoding]::UTF8) } catch { }
    Write-Log "VPN включён ($what) — обход на паузе."
    Show-TrayTip 'VPN включён' 'Обход zapret на паузе, чтобы не мешать VPN.'
    Show-Toast 'ПАУЗА' 'включён VPN'
    Refresh-Status
    Update-TrayIcon
}

function Resume-AfterVpn {
    $ctx = $script:VpnPausedCtx
    $script:VpnPausedCtx = $null
    Remove-Item -LiteralPath $VpnPauseFile -Force -ErrorAction SilentlyContinue
    if (-not $ctx) { return }
    if (Test-BypassActive) { Refresh-Status; return }   # the user already started it
    if ($ctx -eq 'service') {
        if (Get-SvcState 'zapret') {
            try { Start-Service -Name zapret -ErrorAction Stop; Write-Log 'VPN выключен — служба zapret снова запущена.' }
            catch { Write-Log ('Не удалось запустить службу: ' + $_.Exception.Message) }
        }
    } elseif ($ctx -like 'manual=*') {
        $name = $ctx.Substring(7)
        if ($name -and (Test-Path -LiteralPath (Join-Path $Root ($name + '.bat')))) {
            Write-Log "VPN выключен — снова запускаю $name."
            Start-Strategy $name
        }
    }
    Show-TrayTip 'VPN выключен' 'Обход zapret снова работает.'
    Show-Toast 'СНОВА В ДЕЛЕ!' 'VPN выключен'
    Refresh-Status
    Update-TrayIcon
}

function Load-VpnPanel {
    if ($script:Vpn.Mode -eq 'ignore') { $ui.VpnIgnore.IsChecked = $true } else { $ui.VpnPause.IsChecked = $true }
    $ui.VpnProcs.Text = $script:Vpn.Procs -join ', '
}
$ui.VpnPause.Add_Checked({
    if ($script:Loading) { return }
    $script:Vpn.Mode = 'pause'; Save-VpnConfig
    Write-Log 'VPN: обход будет вставать на паузу.'
    $script:VpnActive = $null   # re-evaluate on the next detection
})
$ui.VpnIgnore.Add_Checked({
    if ($script:Loading) { return }
    $script:Vpn.Mode = 'ignore'; Save-VpnConfig
    Write-Log 'VPN: обход больше не трогаю.'
    if ($script:VpnPausedCtx) { Resume-AfterVpn }
})
$ui.BtnVpnSave.Add_Click({
    $list = @(ConvertTo-ProcList $ui.VpnProcs.Text)
    $script:Vpn.Procs = $list; Save-VpnConfig
    $ui.VpnProcs.Text = $list -join ', '
    Write-Log ('VPN: прокси-программы — ' + $(if ($list.Count) { $list -join ', ' } else { 'нет' }))
    Show-Toast 'СОХРАНЕНО' "$($list.Count) программ"
    $script:VpnActive = $null
})

# ---------------------------------------------------------------- encrypted DNS (DoH)
$DohLib = Join-Path $Utils 'doh.ps1'
$DohBackup = Join-Path $Utils 'doh_backup.json'
if (Test-Path -LiteralPath $DohLib) { . $DohLib }

function Load-DohPanel {
    if (-not (Get-Command Get-ZDohState -ErrorAction SilentlyContinue)) { $ui.DohInfo.Text = 'Нет utils\doh.ps1 — распакуйте архив целиком.'; $ui.BtnDohOn.IsEnabled = $false; $ui.BtnDohOff.IsEnabled = $false; return }
    $st = Get-ZDohState $DohBackup
    $ui.BtnDohOff.IsEnabled = [bool]$st
    if (-not (Test-ZDohSupported)) {
        $ui.BtnDohOn.IsEnabled = $false
        $ui.DohInfo.Text = 'Системный DNS-over-HTTPS есть только в Windows 11. В Windows 10 включите его в браузере: Chrome/Edge/Firefox → Настройки → Безопасность → «Безопасный DNS».'
        return
    }
    $ui.BtnDohOn.IsEnabled = $true
    if ($st) {
        $ui.BtnDohOn.Content = 'СМЕНИТЬ'
        $ui.DohInfo.Text = "Сейчас: включён $($st.Provider) (DNS-over-HTTPS) на: $((@($st.Interfaces) | ForEach-Object { $_.Alias }) -join ', '). С $($st.Date)."
    } else {
        $ui.BtnDohOn.Content = 'ВКЛЮЧИТЬ'
        $ui.DohInfo.Text = 'Сейчас: обычный DNS (от роутера или как настроено в Windows).'
    }
}

function Start-DohEnable([string]$provider) {
    if (-not $provider) {
        $provider = 'auto'
        if ($ui.DohCf.IsChecked) { $provider = 'cloudflare' } elseif ($ui.DohGoogle.IsChecked) { $provider = 'google' } elseif ($ui.DohQuad9.IsChecked) { $provider = 'quad9' }
    }
    if ($script:Jobs.Count -gt 0 -or $script:TuneSync) { $script:DohPending = $provider; Write-Log 'Зашифрованный DNS включу, как только закончится текущее действие.'; return }
    $work = { . $DohLib; Enable-ZDoh $Provider $Backup }
    Start-Async 'Зашифрованный DNS: проверяю серверы и включаю' $work @{ DohLib = $DohLib; Provider = $provider; Backup = $DohBackup } {
        param($res, $errs, $ctx)
        foreach ($e in $errs) { Write-Log $e }
        if ($res) { foreach ($l in $res.Log) { Write-Log $l } }
        if ($res -and $res.Ok) {
            Show-Toast 'DNS ЗАШИФРОВАН!' $res.Provider
            Write-Log 'Если какой-то сайт перестал открываться — НАСТРОЙКИ → ЗАШИФРОВАННЫЙ DNS → «Вернуть как было».'
        } else {
            $msg = 'неизвестная ошибка'; if ($res -and $res.Error) { $msg = $res.Error }
            Write-Log ('DNS: ' + $msg)
            Show-Toast 'ПРОВАЛ!' 'DNS не включён — см. лог' $true
        }
        Load-DohPanel
    }
}

function Start-DohRestore {
    $work = { . $DohLib; Restore-ZDoh $Backup }
    Start-Async 'Зашифрованный DNS: возвращаю как было' $work @{ DohLib = $DohLib; Backup = $DohBackup } {
        param($res, $errs, $ctx)
        foreach ($e in $errs) { Write-Log $e }
        if ($res) { foreach ($l in $res.Log) { Write-Log $l } }
        if ($res -and $res.Ok) { Show-Toast 'ВЕРНУЛ!' 'прежний DNS' } else { Write-Log ('DNS: ' + $(if ($res) { $res.Error } else { 'ошибка' })); Show-Toast 'ПРОВАЛ!' 'см. лог' $true }
        Load-DohPanel
    }
}

$ui.BtnDohOn.Add_Click({ Start-DohEnable })
$ui.BtnDohOff.Add_Click({ Ask-Confirm 'Вернуть прежние настройки DNS и выключить DNS-over-HTTPS?' { Start-DohRestore } })

# ---------------------------------------------------------------- network & ISP: auto setup, per-network strategy
# Identity of the network we are on: the router (gateway MAC) behind the real network card.
$NetIdCode = @'
function Get-NetIdentity {
    try {
        $best = $null
        foreach ($rt in @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -AddressFamily IPv4 -ErrorAction Stop)) {
            $gw = [string]$rt.NextHop
            if (-not $gw -or $gw -eq '0.0.0.0') { continue }
            $a = Get-NetAdapter -InterfaceIndex $rt.ifIndex -ErrorAction SilentlyContinue
            if (-not $a -or $a.Status -ne 'Up' -or -not $a.HardwareInterface) { continue }
            $ipi = Get-NetIPInterface -InterfaceIndex $rt.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue
            $m = [int]$rt.RouteMetric; if ($ipi) { $m += [int]$ipi.InterfaceMetric }
            if (-not $best -or $m -lt $best.M) { $best = @{ M = $m; Gw = $gw; If = [int]$rt.ifIndex; A = $a; Mtu = $(if ($ipi) { [int]$ipi.NlMtu } else { 0 }) } }
        }
        if (-not $best) { return $null }
        $mac = ''
        $nb = @(Get-NetNeighbor -IPAddress $best.Gw -ErrorAction SilentlyContinue)[0]
        if ($nb -and $nb.LinkLayerAddress -and $nb.LinkLayerAddress -notmatch '^(00-){5}00$|^(FF-){5}FF$') { $mac = ([string]$nb.LinkLayerAddress).ToUpper() }
        $name = ''
        $pr = @(Get-NetConnectionProfile -InterfaceIndex $best.If -ErrorAction SilentlyContinue)[0]
        if ($pr) { $name = [string]$pr.Name }
        $desc = "$($best.A.PhysicalMediaType) $($best.A.InterfaceDescription)"
        $type = 'Ethernet'
        if ($desc -match '(?i)802\.11|wireless|wi-?fi|wlan') { $type = 'Wi-Fi' }
        elseif ($desc -match '(?i)rndis|remote ndis|mobile|wwan|modem') { $type = 'модем' }
        $key = if ($mac) { 'mac:' + $mac } else { 'gw:' + $best.Gw + '|' + $name }
        [pscustomobject]@{ Key = $key; Gateway = $best.Gw; Mac = $mac; Name = $name; Type = $type; Mtu = $best.Mtu; IfIndex = $best.If }
    } catch { $null }
}
'@

# Full probe for the setup: provider, router model, DNS tampering, IPv6
$NetProbeWork = {
    $out = [ordered]@{ Net = (Get-NetIdentity); Ip = ''; Asn = ''; Isp = ''; City = ''; Router = ''; Dns = @(); DnsBad = @(); DnsServers = @(); Ipv6 = $false; Notes = @() }
    # provider: public IP -> AS number and name
    foreach ($u in @('https://ipinfo.io/json', 'https://ifconfig.co/json')) {
        try {
            $j = Invoke-RestMethod -Uri $u -TimeoutSec 7 -UseBasicParsing -Headers @{ Accept = 'application/json' } -ErrorAction Stop
            if ($j.org) {
                $out.Ip = [string]$j.ip; $out.City = [string]$j.city
                if ([string]$j.org -match '^(AS\d+)\s+(.*)$') { $out.Asn = $Matches[1]; $out.Isp = $Matches[2] } else { $out.Isp = [string]$j.org }
            } elseif ($j.asn) {
                $out.Ip = [string]$j.ip; $out.City = [string]$j.city; $out.Asn = [string]$j.asn; $out.Isp = [string]$j.asn_org
            }
            if ($out.Isp) { break }
        } catch { }
    }
    if (-not $out.Isp) { $out.Notes += 'Провайдера определить не удалось (сервисы ipinfo.io и ifconfig.co не ответили).' }
    # router: the title of its web page usually names the model
    if ($out.Net) {
        try {
            $rq = [Net.HttpWebRequest]::Create('http://' + $out.Net.Gateway + '/')
            $rq.Timeout = 3000; $rq.ReadWriteTimeout = 3000; $rq.Proxy = $null; $rq.AllowAutoRedirect = $true; $rq.UserAgent = 'Mozilla/5.0'
            $resp = $null
            try { $resp = $rq.GetResponse() } catch [Net.WebException] { $resp = $_.Exception.Response }
            if ($resp) {
                $server = [string]$resp.Headers['Server']
                $sr = New-Object IO.StreamReader($resp.GetResponseStream())
                $buf = New-Object char[] 65536; $n = $sr.Read($buf, 0, $buf.Length); $html = New-Object string($buf, 0, [Math]::Max(0, $n))
                $sr.Close(); $resp.Close()
                $t = ''
                if ($html -match '(?is)<title[^>]*>(.*?)</title>') { $t = $Matches[1] }
                $t = ([regex]::Replace($t, '<[^>]+>|&[a-z#0-9]+;', ' ') -replace '\s+', ' ').Trim()
                if (-not $t -and $server) { $t = $server }
                if ($t.Length -gt 60) { $t = $t.Substring(0, 60) }
                $out.Router = $t
            }
        } catch { }
        try { $out.DnsServers = @((Get-DnsClientServerAddress -InterfaceIndex $out.Net.IfIndex -AddressFamily IPv4 -ErrorAction Stop).ServerAddresses) } catch { }
    }
    $out.Ipv6 = [bool](@(Get-NetRoute -DestinationPrefix '::/0' -ErrorAction SilentlyContinue | Where-Object { $_.NextHop -and $_.NextHop -ne '::' }).Count)
    # DNS: what the system resolver says vs DNS-over-HTTPS; the verdict (block pages with a public
    # address included) is Get-ZDnsVerdicts in autotune.ps1
    . (Join-Path $Root 'utils\autotune.ps1')
    $answers = foreach ($d in @('discord.com', 'www.youtube.com', 'www.instagram.com')) {
        $sys = @(); $doh = @()
        try { $sys = @([Net.Dns]::GetHostAddresses($d) | Where-Object { $_.AddressFamily -eq 'InterNetwork' } | ForEach-Object { $_.IPAddressToString }) } catch { }
        foreach ($u in @("https://1.1.1.1/dns-query?name=$d&type=A", "https://dns.google/resolve?name=$d&type=A")) {
            try {
                $j = Invoke-RestMethod -Uri $u -TimeoutSec 5 -UseBasicParsing -Headers @{ Accept = 'application/dns-json' } -ErrorAction Stop
                $doh = @($j.Answer | Where-Object { $_.type -eq 1 } | ForEach-Object { [string]$_.data })
                if ($doh.Count) { break }
            } catch { }
        }
        [pscustomobject]@{ Domain = $d; Sys = $sys; Doh = $doh }
    }
    foreach ($v in @(Get-ZDnsVerdicts $answers)) {
        $out.Dns += [pscustomobject]@{ Domain = $v.Domain; State = $v.State; Doh = $v.Doh }
        if ($v.Bad) { $out.DnsBad += $v.Domain }
    }
    [pscustomobject]$out
}

$NetFile     = Join-Path $Utils 'networks.json'
$NetAutoFile = Join-Path $Utils 'netauto.txt'
$script:Net = $null            # identity of the current network
$script:NetKey = $null
$script:NetPending = $null     # strategy to apply once the current task finishes
$script:NetSwitch = -not ((Test-Path -LiteralPath $NetAutoFile) -and ([IO.File]::ReadAllText($NetAutoFile)).Trim() -eq 'off')

function Get-NetProfiles {
    if (-not (Test-Path -LiteralPath $NetFile)) { return ,@() }
    try { return ,@([IO.File]::ReadAllText($NetFile, [Text.Encoding]::UTF8) | ConvertFrom-Json | ForEach-Object { $_ }) } catch { return ,@() }
}
function Save-NetProfiles($list) {
    $json = ConvertTo-Json -InputObject @($list) -Depth 4
    [IO.File]::WriteAllText($NetFile, $json, (New-Object Text.UTF8Encoding($false)))
}
function Find-NetProfile([string]$key) {
    if (-not $key) { return $null }
    @(Get-NetProfiles | Where-Object { $_.Key -eq $key })[0]
}

function Format-NetName($n) {
    if (-not $n) { return 'не определена' }
    $t = $n.Type
    if ($n.Name) { $t += ' «' + $n.Name + '»' }
    return $t + ' · роутер ' + $n.Gateway
}

function Update-NetCard {
    $n = $script:Net
    $lines = @()
    if (-not $n) { $ui.NetInfo.Text = 'Сеть ещё не определена (или нет подключения).'; return }
    $p = Find-NetProfile $n.Key
    $r = Format-NetName $n
    if ($p -and $p.Router) { $r += ' (' + $p.Router + ')' }
    $lines += $r
    if ($p) {
        if ($p.Isp) { $lines += 'Провайдер: ' + ((@($p.Asn, $p.Isp) | Where-Object { $_ }) -join ' ') }
        $lines += "Стратегия для этой сети: $($p.Strategy) — $($p.Rank), $($p.Ok)/$($p.Total), подобрана $($p.Date)"
    } else {
        $lines += 'Для этой сети стратегия ещё не подобрана — нажмите «◆ АВТОНАСТРОЙКА».'
    }
    $ui.NetInfo.Text = $lines -join "`n"
}

# called from the 10-second detector with the network we are on now
function Update-Network($net) {
    $key = $null; if ($net) { $key = [string]$net.Key }
    if ($key -eq $script:NetKey) {
        if ($script:NetPending -and $script:Jobs.Count -eq 0 -and -not $script:TuneSync) { $p = $script:NetPending; $script:NetPending = $null; Apply-NetStrategy $p.Strategy $p.Why }
        return
    }
    $first = ($null -eq $script:NetKey) -and -not $script:NetSeen
    $script:NetSeen = $true
    $script:NetKey = $key; $script:Net = $net; $script:NetPending = $null
    Update-NetCard
    if (-not $net) { return }
    $p = Find-NetProfile $key
    if (-not $first) { Write-Log ('Сеть: ' + (Format-NetName $net) + $(if ($p) { " — знакомая, стратегия $($p.Strategy)" } else { ' — новая' })) }
    if ($p) { Apply-NetStrategy $p.Strategy ('сеть ' + $(if ($net.Name) { '«' + $net.Name + '»' } else { $net.Gateway })) }
    elseif (-not $first) {
        Show-TrayTip 'Новая сеть' ((Format-NetName $net) + '. ПОДБОР → АВТОНАСТРОЙКА подберёт стратегию под неё.')
    }
}

# switch the running bypass to the strategy remembered for this network
function Apply-NetStrategy([string]$name, [string]$why) {
    if (-not $script:NetSwitch -or -not $name) { return }
    if ($script:VpnPausedCtx) { return }
    if ($script:Jobs.Count -gt 0 -or $script:TuneSync) { $script:NetPending = @{ Strategy = $name; Why = $why }; return }
    if (-not (Test-Path -LiteralPath (Join-Path $Root ($name + '.bat')))) { Write-Log "Сеть: стратегии «$name» больше нет — запустите АВТОНАСТРОЙКУ заново."; return }
    $svc = (Get-SvcState 'zapret') -eq 'Running'
    $cur = $null
    if ($svc) { $cur = Get-InstalledStrategy }
    elseif (@(Get-Process -Name winws2 -ErrorAction SilentlyContinue).Count -gt 0) { $cur = Get-ManualStrategy }
    else { return }   # the bypass is off: leave it off
    if ($cur -eq $name) { return }
    Write-Log "Сеть: $why — переключаю $cur → $name"
    if ($svc) { Install-Strategy $name } else { Start-Strategy $name }
    Show-TrayTip 'Стратегия для сети' "$($why): $name"
    Show-Toast 'СЕТЬ!' $name
}

function Start-NetSetup {
    if ($script:Jobs.Count -gt 0 -or $script:TuneSync) { Write-Log 'Подождите, предыдущее действие ещё выполняется.'; return }
    if ($script:VpnActive) { Show-Toast 'СТОП!' 'выключите VPN — иначе виден его провайдер' $true; return }
    $groups = @($ui.TuneTargets.Children | Where-Object { $_.IsChecked } | ForEach-Object { [string]$_.Tag })
    if ($groups.Count -eq 0) { Show-Toast 'СТОП!' 'отметьте, на чём проверять' $true; return }
    $ui.NetInfo.Text = 'Определяю роутер, провайдера и DNS…'
    Start-Async 'Автонастройка: сеть, роутер, провайдер' ([scriptblock]::Create($NetIdCode + "`n" + $NetProbeWork.ToString())) @{} {
        param($res, $errs, $ctx)
        foreach ($e in $errs) { Write-Log $e }
        if (-not $res) { Show-Toast 'ПРОВАЛ!' 'не удалось определить сеть' $true; Update-NetCard; return }
        $script:NetProbe = $res
        if ($res.Net) { $script:Net = $res.Net; $script:NetKey = [string]$res.Net.Key }
        Write-Log ('Сеть: ' + (Format-NetName $res.Net) + $(if ($res.Router) { " ($($res.Router))" } else { '' }) + $(if ($res.Net -and $res.Net.Mtu) { ", MTU $($res.Net.Mtu)" } else { '' }))
        if ($res.Isp) { Write-Log "Провайдер: $($res.Asn) $($res.Isp)$(if ($res.City) { ', ' + $res.City })" }
        foreach ($n in $res.Notes) { Write-Log $n }
        if ($res.DnsServers.Count) {
            $via = $res.DnsServers -join ', '
            if ($res.Net -and ($res.DnsServers -contains $res.Net.Gateway)) { $via += ' (через роутер)' }
            Write-Log "DNS: $via"
        }
        foreach ($d in $res.Dns) { if ($d.State -ne 'ok') { Write-Log "DNS: $($d.Domain) — $($d.State)" } }
        if ($res.DnsBad.Count) {
            Write-Log ('Провайдер подменяет DNS для ' + ($res.DnsBad -join ', ') + '. zapret это не исправит: включите DNS-over-HTTPS: НАСТРОЙКИ → ЗАШИФРОВАННЫЙ DNS (или в браузере).')
            Show-TrayTip 'DNS подменяется' 'Провайдер подменяет DNS — включите зашифрованный DNS (DoH). Подбор продолжается.' 'Warning'
        }
        $lines = @((Format-NetName $res.Net) + $(if ($res.Router) { ' (' + $res.Router + ')' } else { '' }))
        if ($res.Isp) { $lines += 'Провайдер: ' + $res.Asn + ' ' + $res.Isp }
        $lines += 'Подбираю стратегию…'
        $ui.NetInfo.Text = $lines -join "`n"
        Start-Tune $ctx -1 @{ Probe = $res }
    } $groups
}

# tune finished inside the setup: apply the best strategy and remember it for this network
function Complete-NetSetup($res, $ctx) {
    $probe = $ctx.Setup.Probe
    $best = $res.Best
    if (-not $best -or $res.Cancelled) {
        Show-Toast 'ПРОВАЛ!' 'рабочей стратегии не нашлось' $true
        Update-NetCard; return
    }
    if ($res.Baseline) {
        $b = $res.Baseline
        if ($b.Total -and $b.Ok -ge $b.Total) { Write-Log 'Без обхода всё открывается: этот провайдер выбранные сайты не блокирует.' }
        else { Write-Log "Без обхода открылось $($b.Ok) из $($b.Total) — провайдер блокирует (DPI)." }
    }
    $net = $probe.Net
    if ($net) {
        $list = @(Get-NetProfiles | Where-Object { $_.Key -ne $net.Key })
        $list += [pscustomobject]@{
            Key = [string]$net.Key; Name = [string]$net.Name; Type = [string]$net.Type; Gateway = [string]$net.Gateway; Router = [string]$probe.Router
            Asn = [string]$probe.Asn; Isp = [string]$probe.Isp; Strategy = [string]$best.Label; Ok = [int]$best.Ok; Total = [int]$best.Total
            Rank = [string](Get-TuneRank $best); Date = (Get-Date).ToString('dd.MM.yyyy')
        }
        try { Save-NetProfiles $list; Write-Log "Запомнено для сети: $($best.Label)" } catch { Write-Log ('Не удалось сохранить профиль сети: ' + $_.Exception.Message) }
    }
    # apply: replace what is running, or start it if the bypass was off
    $current = $ctx.Service; if (-not $current) { $current = $ctx.Manual }
    if ($ctx.Service) { if ($best.Label -ne $current) { Install-Strategy $best.Label } }
    else {
        $ctx.Manual = ''   # do not bring the old manual run back
        Start-Strategy $best.Label
    }
    Show-TrayTip 'Автонастройка' "$($best.Label): $($best.Ok)/$($best.Total)"
    Update-NetCard
    if (@($probe.DnsBad).Count -and -not (Get-ZDohState $DohBackup) -and (Test-ZDohSupported)) {
        $script:OfferDoh = 'Провайдер подменяет DNS для ' + (@($probe.DnsBad) -join ', ') + '. zapret это не исправит. Включить зашифрованный DNS (DNS-over-HTTPS)? Прежние настройки можно вернуть в НАСТРОЙКАХ.'
    }
}

$ui.BtnNetSetup.Add_Click({ Start-NetSetup })
$ui.NetAutoSwitch.IsChecked = $script:NetSwitch
$h = {
    $script:NetSwitch = [bool]$ui.NetAutoSwitch.IsChecked
    [IO.File]::WriteAllText($NetAutoFile, $(if ($script:NetSwitch) { 'on' } else { 'off' }), [Text.Encoding]::ASCII)
    Write-Log $(if ($script:NetSwitch) { 'Сеть: стратегия будет меняться при смене сети.' } else { 'Сеть: автосмена стратегии выключена.' })
    if ($script:NetSwitch) { $script:NetKey = $null; $script:NetSeen = $false }   # re-apply on the next detection
}
$ui.NetAutoSwitch.Add_Checked($h); $ui.NetAutoSwitch.Add_Unchecked($h)

# ---------------------------------------------------------------- tray
$script:TrayIcon = $null
$script:TrayHinted = $false
$script:PendingAsk = $null
$script:AskedVersion = $null

function Exit-App {
    try { if ($script:TrayIcon) { $script:TrayIcon.Visible = $false; $script:TrayIcon.Dispose(); $script:TrayIcon = $null } } catch { }
    try { $window.Close() } catch { }
    try { [System.Windows.Application]::Current.Shutdown() } catch { }
}

function Show-TrayTip([string]$title, [string]$text, [string]$kind = 'Info') {
    if (-not $script:TrayIcon -or $window.IsVisible) { return }
    try { $script:TrayIcon.ShowBalloonTip(5000, $title, $text, [System.Windows.Forms.ToolTipIcon]::$kind) } catch { }
}

function Show-FromTray {
    $window.ShowInTaskbar = $true
    $window.Show()
    $window.WindowState = 'Normal'
    $window.Activate() | Out-Null
    $window.Topmost = $true; $window.Topmost = $false
    Refresh-Status
    if ($script:PendingAsk) {
        $q = $script:PendingAsk; $script:PendingAsk = $null
        if ($script:Release) { Ask-Confirm $q { Start-AppUpdate } }
    }
}

function Hide-ToTray {
    $window.Hide()
    $script:MemNext = Get-Date   # give the memory back on the next tick
    if (-not $script:TrayHinted) {
        $script:TrayHinted = $true
        Show-TrayTip 'ZarpetP3R в трее' 'Двойной клик по значку — открыть. Правый клик — меню.'
    }
}

function Update-TrayMenu {
    if (-not $script:TrayIcon) { return }
    $last = $null
    try { if (Test-Path -LiteralPath $GuiLastFile) { $last = ([IO.File]::ReadAllText($GuiLastFile)).Trim() } } catch { }
    if (-not $last) { $last = [string]$ui.StrategyList.SelectedItem }
    $running = @(Get-Process -Name winws2 -ErrorAction SilentlyContinue).Count -gt 0
    $svc = Get-SvcState 'zapret'
    $state = 'выключен'
    if ($script:VpnPausedCtx) { $state = 'на паузе (VPN)' }
    if ($svc -eq 'Running') { $state = 'служба: ' + (Get-InstalledStrategy) } elseif ($running) { $state = 'вручную: ' + (Get-ManualStrategy) }
    $script:TrayState.Text = 'Обход ' + $state
    $script:TrayRun.Text = '▶ Запустить: ' + $(if ($last) { $last } else { '—' })
    $script:TrayRun.Enabled = [bool]$last -and -not $running
    $script:TrayStop.Enabled = $running -and $svc -ne 'Running'
    $text = 'ZarpetP3R — обход ' + $state
    if ($text.Length -gt 63) { $text = $text.Substring(0, 63) }
    $script:TrayIcon.Text = $text
}

$script:TrayIconOn = $null; $script:TrayIconOff = $null; $script:TrayIconState = $null
function Read-TrayIcon([string]$name) {
    $file = Join-Path $Utils $name
    if (-not (Test-Path -LiteralPath $file)) { return [System.Drawing.SystemIcons]::Application }
    # from memory: a file handle on the icon would block updates
    return (New-Object System.Drawing.Icon((New-Object System.IO.MemoryStream(,[IO.File]::ReadAllBytes($file))), [System.Windows.Forms.SystemInformation]::SmallIconSize))
}
function Update-TrayIcon {
    if (-not $script:TrayIcon -or -not $script:TrayIconOff) { return }
    $on = Test-BypassActive
    $key = "$on|$([bool]$script:VpnPausedCtx)"
    if ($key -eq $script:TrayIconState) { return }
    $script:TrayIconState = $key
    if ($on) { $script:TrayIcon.Icon = $script:TrayIconOn } else { $script:TrayIcon.Icon = $script:TrayIconOff }
    $t = 'ZarpetP3R — обход ' + $(if ($on) { 'работает' } elseif ($script:VpnPausedCtx) { 'на паузе (VPN)' } else { 'выключен' })
    $script:TrayIcon.Text = $t
}

try {
    $ni = New-Object System.Windows.Forms.NotifyIcon
    $script:TrayIconOn = Read-TrayIcon 'zarpet.ico'
    $script:TrayIconOff = Read-TrayIcon 'zarpet-off.ico'
    $ni.Icon = $script:TrayIconOn
    $ni.Text = 'ZarpetP3R'
    $menu = New-Object System.Windows.Forms.ContextMenuStrip
    $script:TrayState = $menu.Items.Add('Обход')
    $script:TrayState.Enabled = $false
    [void]$menu.Items.Add('-')
    $miOpen = $menu.Items.Add('Открыть ZarpetP3R')
    $miOpen.Font = New-Object System.Drawing.Font($miOpen.Font, [System.Drawing.FontStyle]::Bold)
    $miOpen.Add_Click({ Show-FromTray })
    $script:TrayRun = $menu.Items.Add('▶ Запустить')
    $script:TrayRun.Add_Click({
        $last = $null
        if (Test-Path -LiteralPath $GuiLastFile) { $last = ([IO.File]::ReadAllText($GuiLastFile)).Trim() }
        if (-not $last) { $last = [string]$ui.StrategyList.SelectedItem }
        if ($last) { Start-Strategy $last; Show-TrayTip 'ZarpetP3R' "Запущено: $last" }
    })
    $script:TrayStop = $menu.Items.Add('■ Остановить')
    $script:TrayStop.Add_Click({ Stop-Winws; Write-Log 'Обход остановлен из трея.'; Refresh-Status; Show-TrayTip 'ZarpetP3R' 'Обход остановлен' })
    $miWd = $menu.Items.Add('Проверить, работает ли обход')
    $miWd.Add_Click({ Start-WdCheck $true; Show-TrayTip 'ZarpetP3R' 'Проверяю сайты...' })
    $miUpd = $menu.Items.Add('Проверить обновления')
    $miUpd.Add_Click({ $script:AskedVersion = $null; Check-Version 'startup' })
    [void]$menu.Items.Add('-')
    $miExit = $menu.Items.Add('Выход')
    $miExit.Add_Click({ Exit-App })
    $menu.Add_Opening({ Update-TrayMenu })
    $ni.ContextMenuStrip = $menu
    $ni.Add_MouseDoubleClick({ Show-FromTray })
    $ni.Add_BalloonTipClicked({ Show-FromTray })
    $ni.Visible = $true
    $script:TrayIcon = $ni
} catch {
    $script:TrayIcon = $null
}
if (-not $script:TrayIcon) {
    # no tray available: fall back to a normal minimize
    $ui.BtnMin.Add_Click({ if ($window.IsVisible -eq $false) { $window.Show() }; $window.WindowState = 'Minimized' })
}

# periodic update check while the app is open or in the tray
$updTimer = New-Object System.Windows.Threading.DispatcherTimer
$updTimer.Interval = [TimeSpan]::FromHours(6)
$updTimer.Add_Tick({ if ((Get-ZUpdateMode $UpdFile) -ne 'off' -and $script:Jobs.Count -eq 0) { Check-Version 'timer' } })
$updTimer.Start()

MM 'tray'
# ---------------------------------------------------------------- init
$ErrorActionPreference = 'Continue'
try { Ensure-UserLists } catch { }

$ui.VersionText.Text = "ZAPRET-DISCORD-YOUTUBE v$LocalVersion  //  P5R UI"
$ui.VerLocal.Text = $LocalVersion

try { Remove-StrategyRunCopies } catch { }
try { $u = Read-UserList; $null = Write-UserList $u.Custom $u.Enabled } catch { Write-Log ('Списки: ' + $_.Exception.Message) }
try { Update-CustomStrategies } catch { Write-Log ('Автосписок: ' + $_.Exception.Message) }
$ui.BldBlob.ItemsSource = @(Get-BlobNames)
$strategies = Refresh-StrategyLists
$preselect = Get-InstalledStrategy
if (-not $preselect) { $preselect = Get-ManualStrategy }
if ($preselect -and ($strategies -contains $preselect)) { $ui.StrategyList.SelectedItem = $preselect }
elseif ($strategies.Count) { $ui.StrategyList.SelectedIndex = 0 }

MM 'before settings'
$script:LastTsRow = $null
Load-Settings
MM 'settings'
Update-BackupInfo
Refresh-Status -Full
Write-Log "Готов. Стратегий найдено: $($strategies.Count). Папка: $Root"
if ($Root -match '[а-яА-ЯёЁ]') { Write-Log 'Внимание: в пути есть кириллица — если обход не работает, перенесите папку в C:\zapret' }

MM 'init done'
$script:SessionStarted = $false
function Start-Session {
    if ($script:SessionStarted) { return }
    $script:SessionStarted = $true
    Show-Section 'NavLaunch'
    if ($Updated) {
        Show-Toast 'ОБНОВЛЕНО!' "версия $LocalVersion"
        Write-Log "ZarpetP3R обновлён до $LocalVersion."
    }
    if ($RolledBack) {
        Show-Toast 'ВЕРНУЛИ!' "версия $LocalVersion"
        $skip = Get-ZSkippedVersion $Root
        Write-Log ("Возвращена версия $LocalVersion." + $(if ($skip) { " Версия $skip сама больше не поставится — только кнопкой «ОБНОВИТЬ»." } else { '' }))
    }
    Start-FolderGuard
    if ($ResumeService) {
        if (Test-Path -LiteralPath (Join-Path $Root ($ResumeService + '.bat'))) { Install-Strategy $ResumeService }
        else { Write-Log "Стратегии «$ResumeService» больше нет — выберите другую и нажмите «В СЛУЖБУ»." }
    } elseif ($ResumeManual) {
        if (Test-Path -LiteralPath (Join-Path $Root ($ResumeManual + '.bat'))) { Start-Strategy $ResumeManual }
        else { Write-Log "Стратегии «$ResumeManual» больше нет — выберите другую." }
    } elseif ((Get-ZUpdateMode $UpdFile) -ne 'off') {
        Check-Version 'startup'
    }
    if ((Get-ZUpdateMode $UpdFile) -eq 'auto') {
        # folder moved or task removed: re-create the background task for this folder
        try {
            $ts = Get-ZUpdateTaskScript
            if ($ts -ne (Join-Path $Utils 'updater.ps1')) { Register-ZUpdateTask $Root; Update-TaskInfo }
        } catch { }
    }
    try {
        $asNow = Get-AutostartScript
        if ($asNow -and $asNow -ne (Join-Path $Utils 'zapret-gui.ps1')) { Set-Autostart $true }   # folder moved: point the logon task here
    } catch { }
    if ($Tray -and $script:TrayIcon) {
        Update-TrayIcon
        if ($Updated) { Show-TrayTip 'ZarpetP3R обновлён' "Версия $LocalVersion" }
    }
}
$window.Add_ContentRendered({ Start-Session })
$window.Add_Closed({
    try { if ($script:TrayIcon) { $script:TrayIcon.Visible = $false; $script:TrayIcon.Dispose() } } catch { }
    try { [System.Windows.Application]::Current.Shutdown() } catch { }
})
# Application.Run instead of ShowDialog: the window can hide to the tray without ending the loop
if ($SelfTest) {
    $steps = [ordered]@{}
    foreach ($k in @($Sections.Keys)) { $steps["раздел $k"] = [scriptblock]::Create("Show-Section '$k'") }
    $steps['списки'] = { Load-ListsPanel }
    $steps['цели подбора'] = { Load-TuneTargets }
    $steps['конструктор'] = { Load-Builder 'general' }
    $steps['настройки'] = { Load-Settings }
    $steps['экран результатов'] = {
        $fake = [pscustomobject]@{ Mode = 'all'; Base = ''; Cancelled = $false; Report = ''
            Baseline = [pscustomobject]@{ Ok = 2; Total = 17; Ms = 300; Kbps = 40; Failed = @('YouTubeWeb: скорость (40 КБ/с — медленно)') }
            Sorted = @([pscustomobject]@{ Label = 'general (ALT)'; Ok = 17; Total = 17; Ms = 210; Kbps = 2600; Runs = 3; Unstable = @('DiscordCDN/TLS1.3'); Started = $true; Failed = @() },
                       [pscustomobject]@{ Label = 'general'; Ok = 12; Total = 16; Ms = 260; Started = $true; Failed = @('YouTubeVideo/TLS1.3') },
                       [pscustomobject]@{ Label = 'general (ALT9)'; Ok = 0; Total = 16; Ms = 0; Started = $false; Failed = @() }) }
        $fake | Add-Member Best $fake.Sorted[0]
        Show-Results $fake; Hide-Results
        foreach ($r in $fake.Sorted) { $null = New-TuneRow $r 1 $true }
    }
    $steps['меню трея'] = { Update-TrayMenu; Update-TrayIcon }
    $steps['значок паузы: рисунок, а не шум'] = {
        if ([object]::ReferenceEquals($script:TrayIconOff, [System.Drawing.SystemIcons]::Application)) { throw 'нет zarpet-off.ico' }
        $b = $script:TrayIconOff.ToBitmap()
        $mid = $b.GetPixel([int]($b.Width * 0.27), [int]($b.Height / 2)); $corner = $b.GetPixel(0, 0)
        if ($corner.A -gt 40) { throw "угол непрозрачный: $corner" }
        if ($mid.R -lt 180 -or $mid.R -ne $mid.G -or $mid.G -ne $mid.B) { throw "внутри не светло-серый: $mid" }
    }
    $steps['память и сеть: вызовы Windows'] = {
        $a = [ZarpetP3R.Shell]::NetStamp([string[]]@('explorer', 'powershell'))
        if ($a -notmatch 'powershell') { throw "не видит свой процесс: $a" }
        if ($a -ne [ZarpetP3R.Shell]::NetStamp([string[]]@('explorer', 'powershell'))) { throw 'отпечаток сети меняется сам по себе' }
        [ZarpetP3R.Shell]::ReleaseMemory()
        Write-Output "      $a"
    }
    $steps['автосписок'] = {
        $keep = @($AutoListFile, $AutoListMode, $UserExcludeFile)
        $dir = Join-Path ([IO.Path]::GetTempPath()) ('zp3r-auto-' + [guid]::NewGuid().ToString('N'))
        $null = New-Item -ItemType Directory -Path $dir
        try {
            $script:AutoListFile = Join-Path $dir 'auto.txt'; $script:AutoListMode = Join-Path $dir 'mode.txt'; $script:UserExcludeFile = Join-Path $dir 'ex.txt'
            if (-not (Get-AutoListOn)) { throw 'без файла должен быть включён' }
            Set-AutoList $false
            if (Get-AutoListOn) { throw 'не выключился' }
            Set-AutoList $true
            $script:AutoKnown = $null
            Watch-AutoList
            [IO.File]::WriteAllText($script:AutoListFile, "one.example`ntwo.example`n")
            Watch-AutoList
            if ($ui.LogBox.Text -notmatch 'one\.example, two\.example') { throw 'новые сайты не замечены' }
            Load-AutoList
            if ($ui.AutoDomains.Items.Count -ne 2 -or $ui.AutoDomains.Items[0] -ne 'two.example') { throw 'список не показан' }
            $ui.AutoDomains.SelectedIndex = 0
            Move-AutoToExclude
            if ((@(Read-AutoList) -join ',') -ne 'one.example') { throw 'сайт не убран: ' + (@(Read-AutoList) -join ',') }
            if (@([IO.File]::ReadAllLines($script:UserExcludeFile)) -notcontains 'two.example') { throw 'сайта нет в исключениях' }
        } finally {
            $script:AutoListFile = $keep[0]; $script:AutoListMode = $keep[1]; $script:UserExcludeFile = $keep[2]
            $script:AutoKnown = $null; $script:PresetLoading = $false
            Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
            Load-ListsPanel
        }
    }
    $steps['обновления: кнопка в шапке сразу спрашивает'] = {
        $keep = $script:Release
        $ui.NavLaunch.IsChecked = $true
        try {
            $script:Release = [pscustomobject]@{ Version = '9.9.9-p5r.99'; ZipUrl = 'https://github.com/SevereClaw/ZarpetP3R/releases/download/v9.9.9-p5r.99/x.zip'; Digest = 'sha256:' + ('0' * 64) }
            $ui.UpdateBadge.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Button]::ClickEvent)))
            if ($ui.Confirm.Visibility -ne 'Visible' -or $ui.ConfirmText.Text -notmatch '9\.9\.9-p5r\.99') { throw 'вопрос об обновлении не появился' }
            if ($ui.NavUpdates.IsChecked) { throw 'кнопка открыла вкладку вместо вопроса' }
        } finally {
            $ui.BtnNo.RaiseEvent((New-Object System.Windows.RoutedEventArgs ([System.Windows.Controls.Button]::ClickEvent)))
            $script:Release = $keep
        }
        if ($ui.Confirm.Visibility -eq 'Visible' -or $script:ConfirmYes) { throw 'вопрос не закрылся по «НЕТ»' }
    }
    $steps['обновления: резервная копия'] = { Update-BackupInfo; Update-Busy; if ($ui.BtnRollback.IsEnabled -and -not $script:Backup) { throw 'кнопка отката без резервной копии' } }
    $steps['папка: права (только чтение)'] = {
        # never change permissions on the CI machine: only read them
        $fp = @(Get-ZFolderProblems $Root 3)
        $lp = @(Get-ZLocationProblems $Root)
        Write-Output ('      папка: ' + $(if ($fp.Count) { $fp -join '; ' } else { 'защищена' }))
        Write-Output ('      место: ' + $(if ($lp.Count) { $lp -join '; ' } else { 'надёжное' }))
    }
    $steps['сторож: настройки'] = { Load-WdPanel; $null = Get-WdConfig }
    $steps['VPN: настройки'] = { Load-VpnPanel; $null = Get-VpnConfig; $null = ConvertTo-ProcList 'xray.exe, sing-box;bad name,mihomo' }
    $steps['VPN: определение'] = {
        Start-VpnDetect
        $t0 = Get-Date
        while (-not $script:VpnJob.H.IsCompleted -and ((Get-Date) - $t0).TotalSeconds -lt 30) { Start-Sleep -Milliseconds 200 }
        $script:Vpn.Mode = 'ignore'   # never touch services on the CI machine
        Complete-VpnDetect
        Write-Output ('      ' + $ui.VpnInfo.Text)
        Write-Output ('      сеть: ' + (Format-NetName $script:Net))
    }
    $steps['сеть: профили'] = {
        $keep = $NetFile
        $script:NetFile = Join-Path ([IO.Path]::GetTempPath()) ('zp3r-net-' + [guid]::NewGuid() + '.json')
        try {
            $script:NetSwitch = $false   # never switch strategies on the CI machine
            Save-NetProfiles @([pscustomobject]@{ Key = 'mac:00-11-22-33-44-55'; Name = 'Тест'; Type = 'Wi-Fi'; Gateway = '192.168.1.1'; Router = 'Router'
                Asn = 'AS1'; Isp = 'Test ISP'; Strategy = 'general'; Ok = 16; Total = 16; Rank = 'S'; Date = '01.01.2026' })
            $p = Find-NetProfile 'mac:00-11-22-33-44-55'
            if (-not $p -or $p.Strategy -ne 'general' -or $p.Isp -ne 'Test ISP') { throw 'профиль сети не сохранился или не читается' }
            if (@(Get-NetProfiles).Count -ne 1) { throw 'профилей должно быть 1' }
            $script:NetKey = $null; $script:NetSeen = $false
            Update-Network ([pscustomobject]@{ Key = 'mac:00-11-22-33-44-55'; Gateway = '192.168.1.1'; Mac = '00-11-22-33-44-55'; Name = 'Тест'; Type = 'Wi-Fi'; Mtu = 1500; IfIndex = 1 })
            if ($ui.NetInfo.Text -notmatch 'general') { throw ('карточка сети: ' + $ui.NetInfo.Text) }
            Update-Network $null
        } finally { Remove-Item -LiteralPath $script:NetFile -Force -ErrorAction SilentlyContinue; $script:NetFile = $keep }
    }
    $steps['DNS: настройки'] = { Load-DohPanel; Write-Output ('      ' + $ui.DohInfo.Text) }
    $steps['сеть: роутер, провайдер, DNS'] = {
        $ps = [powershell]::Create()
        $null = $ps.AddScript("`$Root = '" + ($Root -replace "'", "''") + "'`n" + $AsyncPrelude + "`n" + $NetIdCode + "`n" + $NetProbeWork.ToString())
        $r = @($ps.Invoke())[-1]
        $bad = @($ps.Streams.Error | Where-Object { $_.FullyQualifiedErrorId -match 'CommandNotFound|PropertyNotFound|ParameterBinding|MethodNotFound|InvokeMethodOnNull' })
        $ps.Dispose()
        if ($bad.Count) { throw ($bad -join ' | ') }
        if (-not $r -or -not $r.PSObject.Properties['Dns']) { throw 'опрос сети ничего не вернул' }
        Write-Output ("      сеть: $(Format-NetName $r.Net); провайдер: $($r.Asn) $($r.Isp); роутер: '$($r.Router)'; DNS: " + (($r.Dns | ForEach-Object { $_.Domain + '=' + $_.State }) -join ', '))
    }
    $failed = 0
    foreach ($k in $steps.Keys) {
        $before = $Error.Count
        try { & $steps[$k]; $msg = $null } catch { $msg = $_.Exception.Message }
        $bad = @()
        if ($Error.Count -gt $before) {
            $bad = @($Error[0..($Error.Count - $before - 1)] | Where-Object {
                $_.FullyQualifiedErrorId -match 'CommandNotFound|InvokeMethodOnNull|MethodNotFound|PropertyNotFound|PropertyAssignment|ParameterBinding|NullArray|MethodInvocation|CannotConvert|InvalidCast|NamedParameterNotFound|PositionalParameterNotFound|RuntimeException'
            })
        }
        if ($msg) { $bad += $msg }
        if ($bad.Count) {
            $failed++
            Write-Output "FAIL  $k"
            foreach ($e in $bad) {
                $where = ''
                if ($e -is [System.Management.Automation.ErrorRecord] -and $e.InvocationInfo) { $where = " (строка $($e.InvocationInfo.ScriptLineNumber))" }
                Write-Output "      $e$where"
            }
        } else { Write-Output "ok    $k" }
    }
    # errors while building the window and running init (before the steps)
    Write-Output "Ошибок PowerShell за весь запуск: $($Error.Count)"
    foreach ($e in @($Error | Select-Object -First 40)) {
        $where = ''; if ($e.InvocationInfo) { $where = " (строка $($e.InvocationInfo.ScriptLineNumber))" }
        Write-Output ("  - [{0}] {1}{2}" -f $e.FullyQualifiedErrorId, $e, $where)
    }
    try { if ($script:TrayIcon) { $script:TrayIcon.Visible = $false; $script:TrayIcon.Dispose() } } catch { }
    if ($failed) { exit 1 }
    exit 0
}

$app = New-Object System.Windows.Application
$app.ShutdownMode = 'OnExplicitShutdown'
if ($Tray -and $script:TrayIcon) {
    # start straight in the tray: the window is created but not shown until asked
    $window.ShowInTaskbar = $false
    $boot = New-Object System.Windows.Threading.DispatcherTimer
    $boot.Interval = [TimeSpan]::FromMilliseconds(300)
    $boot.Add_Tick({ $boot.Stop(); Start-Session })
    $boot.Start()
    $null = $app.Run()
} else {
    $null = $app.Run($window)
}

foreach ($job in @($script:Jobs)) { try { $job.PS.Stop(); $job.PS.Dispose(); $job.RS.Dispose() } catch { } }
