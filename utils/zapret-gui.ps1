# ZAPRET // P5R-style control panel for zapret-discord-youtube
# Launch via service-gui.bat (requests admin rights).
# Original visual design inspired by stylish red/black/white JRPG menus.

param(
    [switch]$Updated,
    [string]$ResumeService = '',
    [string]$ResumeManual = ''
)

$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------- bootstrap
$Root  = Split-Path -Parent (Split-Path -Parent $PSCommandPath)
$Bin   = Join-Path $Root 'bin'
$Lists = Join-Path $Root 'lists'
$Utils = Join-Path $Root 'utils'
$ServiceBat = Join-Path $Root 'service.bat'
$GuiLastFile = Join-Path $Utils 'gui_last_strategy.txt'

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    $argLine = '-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "' + $PSCommandPath + '"'
    if ($Updated) { $argLine += ' -Updated' }
    if ($ResumeService) { $argLine += ' -ResumeService "' + $ResumeService + '"' }
    if ($ResumeManual) { $argLine += ' -ResumeManual "' + $ResumeManual + '"' }
    try { Start-Process -FilePath 'powershell.exe' -ArgumentList $argLine -Verb RunAs | Out-Null } catch { }
    exit
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml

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
      <Setter Property="FontFamily" Value="Impact, Arial Black"/>
      <Setter Property="FontSize" Value="46"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="HorizontalAlignment" Value="Left"/>
      <Setter Property="GroupName" Value="Nav"/>
      <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
      <Setter Property="RenderTransformOrigin" Value="0,0.5"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Grid Background="Transparent" Height="64">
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
                           Foreground="#0B0B0B" VerticalAlignment="Bottom" Margin="10,0,0,10"/>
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
      <Setter Property="FontFamily" Value="Impact, Arial Black"/>
      <Setter Property="FontSize" Value="20"/>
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
              <ContentPresenter x:Name="Cp" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="18,0"
                                TextElement.Foreground="{TemplateBinding Foreground}"/>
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
      <Setter Property="FontFamily" Value="Impact, Arial Black"/>
      <Setter Property="FontSize" Value="17"/>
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
    <Grid Margin="0,0,0,48">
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

        <StackPanel Margin="0,30,0,0">
          <RadioButton x:Name="NavLaunch" Style="{StaticResource P5Menu}" Content="ЗАПУСК" Tag="01 STRATEGY" Margin="10,0,0,0" IsChecked="True">
            <RadioButton.RenderTransform><RotateTransform Angle="-4"/></RadioButton.RenderTransform>
          </RadioButton>
          <RadioButton x:Name="NavService" Style="{StaticResource P5Menu}" Content="СЛУЖБА" Tag="02 SERVICE" Margin="34,0,0,0">
            <RadioButton.RenderTransform><RotateTransform Angle="-4"/></RadioButton.RenderTransform>
          </RadioButton>
          <RadioButton x:Name="NavSettings" Style="{StaticResource P5Menu}" Content="НАСТРОЙКИ" Tag="03 CONFIG" Margin="20,0,0,0">
            <RadioButton.RenderTransform><RotateTransform Angle="-4"/></RadioButton.RenderTransform>
          </RadioButton>
          <RadioButton x:Name="NavUpdates" Style="{StaticResource P5Menu}" Content="ОБНОВЛЕНИЯ" Tag="04 UPDATE" Margin="44,0,0,0">
            <RadioButton.RenderTransform><RotateTransform Angle="-4"/></RadioButton.RenderTransform>
          </RadioButton>
          <RadioButton x:Name="NavDiag" Style="{StaticResource P5Menu}" Content="ДИАГНОСТИКА" Tag="05 CHECK" Margin="16,0,0,0">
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
            <TextBlock x:Name="SectionShadow" Text="ЗАПУСК" FontFamily="Impact, Arial Black" FontSize="64" Foreground="#E1121A">
              <TextBlock.RenderTransform><TranslateTransform X="5" Y="4"/></TextBlock.RenderTransform>
            </TextBlock>
            <TextBlock x:Name="SectionTitle" Text="ЗАПУСК" FontFamily="Impact, Arial Black" FontSize="64" Foreground="#F5F3EE"/>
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
                <TextBlock x:Name="SelStrategy" Text="—" FontFamily="Impact, Arial Black" FontSize="26" Foreground="#0B0B0B" TextWrapping="Wrap" Margin="0,0,0,10"/>
                <Button x:Name="BtnRun" Style="{StaticResource P5BtnRed}" Content="▶ ЗАПУСТИТЬ"/>
                <Button x:Name="BtnStop" Style="{StaticResource P5Btn}" Content="■ ОСТАНОВИТЬ"/>
                <Button x:Name="BtnInstall" Style="{StaticResource P5Btn}" Content="★ В СЛУЖБУ"/>
                <TextBlock Style="{StaticResource Hint}" Margin="0,10,0,0"
                           Text="Запуск — до перезагрузки, в свёрнутом окне winws2. «В службу» — стартует вместе с Windows. Двойной клик по стратегии — быстрый запуск."/>
              </StackPanel>
            </Grid>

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
                    <TextBlock x:Name="VerLocal" Text="?" FontFamily="Impact, Arial Black" FontSize="44" Foreground="#0B0B0B"/>
                  </StackPanel>
                  <StackPanel>
                    <TextBlock Text="ПОСЛЕДНИЙ РЕЛИЗ" FontFamily="Arial Black" FontSize="11" Foreground="#E1121A"/>
                    <TextBlock x:Name="VerRemote" Text="—" FontFamily="Impact, Arial Black" FontSize="44" Foreground="#0B0B0B"/>
                  </StackPanel>
                </StackPanel>
                <TextBlock x:Name="UpdInfo" Style="{StaticResource Hint}" Text="Нажмите «ПРОВЕРИТЬ ВЕРСИЮ»."/>
                <TextBlock x:Name="VerUpstream" Style="{StaticResource Hint}" Text=""/>
                <Border Style="{StaticResource P5Label}">
                  <TextBlock Style="{StaticResource P5LabelText}" Text="АВТООБНОВЛЕНИЕ"/>
                </Border>
                <TextBlock Style="{StaticResource Hint}" Text="При запуске проверяет релизы ZarpetP3R на GitHub и предлагает обновиться в один клик. Ваши списки, настройки и выбранные фейки сохраняются, служба переустанавливается с той же стратегией."/>
                <WrapPanel>
                  <RadioButton x:Name="UpdOn" GroupName="Upd" Style="{StaticResource P5Chip}" Content="ВКЛ"/>
                  <RadioButton x:Name="UpdOff" GroupName="Upd" Style="{StaticResource P5Chip}" Content="ВЫКЛ"/>
                </WrapPanel>
                <Border Style="{StaticResource P5Label}">
                  <TextBlock Style="{StaticResource P5LabelText}" Text="СПИСКИ"/>
                </Border>
                <TextBlock x:Name="IpsetInfo" Style="{StaticResource Hint}" Text=""/>
                <TextBlock Style="{StaticResource Hint}" Text="Проверка hosts: если файл устарел, откроется Блокнот с новыми строками и папка с hosts — скопируйте вручную."/>
              </StackPanel>
              <StackPanel Grid.Column="1" Margin="18,0,0,0">
                <Button x:Name="BtnCheckVer" Style="{StaticResource P5Btn}" Content="ПРОВЕРИТЬ ВЕРСИЮ"/>
                <Button x:Name="BtnDoUpdate" Style="{StaticResource P5BtnRed}" Content="★ ОБНОВИТЬ" IsEnabled="False"/>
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
                <TextBlock Style="{StaticResource Hint}" Margin="0,10,0,0"
                           Text="«Тест стратегий» откроет отдельное окно PowerShell: оно по очереди проверит все стратегии на сайтах из utils\targets.txt."/>
              </StackPanel>
            </Grid>
          </Grid>
        </Grid>

        <!-- Log -->
        <Grid Grid.Row="2" Margin="6,18,0,0">
          <Border Background="#141414" BorderBrush="#E1121A" BorderThickness="6,0,0,0">
            <TextBox x:Name="LogBox" Background="Transparent" BorderThickness="0" Foreground="#C9C6BF" FontFamily="Consolas" FontSize="12"
                     IsReadOnly="True" TextWrapping="Wrap" VerticalScrollBarVisibility="Auto" Padding="10,6" CaretBrush="Transparent"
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
    <Grid VerticalAlignment="Bottom" Height="48">
      <Polygon Points="0,0.25 1,0 1,1 0,1" Stretch="Fill" Fill="#0B0B0B"/>
      <Polygon Points="0,0.25 1,0 1,0.08 0,0.33" Stretch="Fill" Fill="#E1121A"/>
      <DockPanel Margin="26,12,30,0">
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
          <TextBlock Text="СТАТУС" FontFamily="Impact, Arial Black" FontSize="20" Foreground="#E1121A" Margin="0,0,12,0"/>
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
    <Grid x:Name="Confirm" Background="#D9000000" Visibility="Collapsed">
      <Grid Width="620" Height="250" HorizontalAlignment="Center" VerticalAlignment="Center">
        <Grid.RenderTransform><RotateTransform Angle="-3"/></Grid.RenderTransform>
        <Polygon Points="0.03,0 1,0.06 0.97,1 0,0.92" Stretch="Fill" Fill="#F5F3EE" Margin="12,12,-12,-12"/>
        <Polygon Points="0.03,0 1,0.06 0.97,1 0,0.92" Stretch="Fill" Fill="#E1121A"/>
        <StackPanel Margin="48,30,48,20">
          <TextBlock Text="ВНИМАНИЕ!" FontFamily="Impact, Arial Black" FontSize="40" Foreground="#0B0B0B"/>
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
          <TextBlock x:Name="ToastTitleShadow" Text="ГОТОВО!" FontFamily="Impact, Arial Black" FontSize="52" Foreground="#0B0B0B">
            <TextBlock.RenderTransform><TranslateTransform X="4" Y="4"/></TextBlock.RenderTransform>
          </TextBlock>
          <TextBlock x:Name="ToastTitle" Text="ГОТОВО!" FontFamily="Impact, Arial Black" FontSize="52" Foreground="#F5F3EE"/>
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
} catch {
    Show-FatalError ("Не удалось построить интерфейс:`n" + $_.Exception.Message)
    exit 1
}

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

# ---------------------------------------------------------------- log / toast / confirm
function Write-Log([string]$text) {
    if ($null -eq $text) { return }
    $stamp = (Get-Date).ToString('HH:mm:ss')
    foreach ($line in ($text -split "`r?`n")) {
        if ($line.Trim().Length -eq 0) { continue }
        $ui.LogBox.AppendText("[$stamp] $line`r`n")
    }
    $ui.LogBox.ScrollToEnd()
}

function Show-Toast([string]$title, [string]$sub, [bool]$bad = $false) {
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
}

# ---------------------------------------------------------------- async runner
# Work runs in a separate runspace so the window keeps animating.
$AsyncPrelude = @'
$ErrorActionPreference = 'Continue'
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
                        'BtnHostsUpd','BtnDiag','BtnFixConflicts','BtnDiscordCache','BtnDoUpdate','UpdateBadge')

function Update-Busy {
    $busy = $script:Jobs.Count -gt 0
    if ($busy) { $ui.BusyPanel.Visibility = 'Visible' } else { $ui.BusyPanel.Visibility = 'Collapsed' }
    foreach ($b in $script:BusyButtons) {
        if (-not $ui.ContainsKey($b)) { continue }
        if ($busy) { $ui[$b].IsEnabled = $false }
        elseif ($b -eq 'BtnFixConflicts') { $ui[$b].IsEnabled = $script:HasConflicts }
        elseif ($b -eq 'BtnDoUpdate') { $ui[$b].IsEnabled = [bool]$script:Release }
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

function Get-Fakes {
    $list = @()
    foreach ($f in @(Get-ChildItem -LiteralPath $Bin -Filter '*.bin' -File | Sort-Object Name)) {
        if ($f.BaseName -like 'ACTIVE_*') { continue }
        $list += [pscustomobject]@{ Name = $f.BaseName; Path = $f.FullName; Hash = (Get-FileHash -LiteralPath $f.FullName -Algorithm SHA256).Hash }
    }
    return ,$list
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

        if (Test-Path -LiteralPath $UpdFile) { $ui.UpdOn.IsChecked = $true } else { $ui.UpdOff.IsChecked = $true }

        $script:Fakes = Get-Fakes
        $names = @($script:Fakes | ForEach-Object { $_.Name })
        $ui.FakeDiscord.ItemsSource = $names
        $ui.FakeGame.ItemsSource = $names
        foreach ($pair in @(@('ACTIVE_DISCORD_UDP.bin', $ui.FakeDiscord), @('ACTIVE_GAME_UDP.bin', $ui.FakeGame))) {
            $active = Join-Path $Bin $pair[0]
            $pair[1].SelectedIndex = -1
            if (Test-Path -LiteralPath $active) {
                $h = (Get-FileHash -LiteralPath $active -Algorithm SHA256).Hash
                for ($i = 0; $i -lt $script:Fakes.Count; $i++) {
                    if ($script:Fakes[$i].Hash -eq $h) { $pair[1].SelectedIndex = $i; break }
                }
            }
        }

        $ipsetCount = 0
        if ((Get-IpsetMode) -eq 'loaded') { $ipsetCount = @([IO.File]::ReadAllLines($IpsetFile) | Where-Object { $_.Trim() }).Count }
        elseif (Test-Path -LiteralPath $IpsetBackup) { $ipsetCount = @([IO.File]::ReadAllLines($IpsetBackup) | Where-Object { $_.Trim() }).Count }
        $ui.IpsetInfo.Text = "Список IP (ipset-all): $ipsetCount записей, режим «$(Get-IpsetMode)»."
    } finally {
        $script:Loading = $false
    }
}

function Show-RestartNotice { $ui.RestartNotice.Visibility = 'Visible' }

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
function Start-Strategy([string]$name) {
    if ((Get-SvcState 'zapret') -eq 'Running') {
        Write-Log 'zapret уже работает как служба. Удалите службу (раздел СЛУЖБА), чтобы запускать вручную.'
        Show-Toast 'СТОП!' 'уже работает служба' $true
        return
    }
    $file = Join-Path $Root ($name + '.bat')
    if (-not (Test-Path -LiteralPath $file)) { Write-Log "Файл не найден: $file"; return }
    Stop-Winws
    [IO.File]::WriteAllText($GuiLastFile, $name, [Text.Encoding]::UTF8)
    Start-Process -FilePath $env:ComSpec -ArgumentList ('/d /s /c ""' + $file + '""') -WorkingDirectory $Root -WindowStyle Hidden | Out-Null
    Write-Log "Запуск стратегии: $name"
    $script:LaunchCheck = @{ Name = $name; At = (Get-Date) }
    $ui.RestartNotice.Visibility = 'Collapsed'
}

function Check-Launch {
    if (-not $script:LaunchCheck) { return }
    $elapsed = ((Get-Date) - $script:LaunchCheck.At).TotalSeconds
    $running = @(Get-Process -Name winws2 -ErrorAction SilentlyContinue).Count -gt 0
    if ($running -and $elapsed -ge 1.5) {
        Write-Log ("winws2 запущен: " + $script:LaunchCheck.Name)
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
$ReleaseApi  = "https://api.github.com/repos/$AppRepo/releases/latest"
$ReleaseUrl  = "https://github.com/$AppRepo/releases/latest"
$UpstreamUrl = 'https://raw.githubusercontent.com/Flowseal/zapret-discord-youtube/main/.service/version.txt'
$IpsetUrl    = 'https://raw.githubusercontent.com/Flowseal/zapret-discord-youtube/refs/heads/main/.service/ipset-service.txt'
$HostsUrl    = 'https://raw.githubusercontent.com/Flowseal/zapret-discord-youtube/refs/heads/main/.service/hosts'
$script:Release = $null

# 1 if $a is newer than $b, -1 if older, 0 if equal ("2.0.0-p5r.2" -> 2,0,0,2)
function Compare-AppVersion([string]$a, [string]$b) {
    $pa = @([regex]::Matches(($a -replace '(?i)p5r', ''), '\d+') | ForEach-Object { [int64]$_.Value })
    $pb = @([regex]::Matches(($b -replace '(?i)p5r', ''), '\d+') | ForEach-Object { [int64]$_.Value })
    $n = [Math]::Max($pa.Count, $pb.Count)
    for ($i = 0; $i -lt $n; $i++) {
        $x = 0; $y = 0
        if ($i -lt $pa.Count) { $x = $pa[$i] }
        if ($i -lt $pb.Count) { $y = $pb[$i] }
        if ($x -gt $y) { return 1 }
        if ($x -lt $y) { return -1 }
    }
    return 0
}

function Check-Version([bool]$Silent = $false) {
    $work = {
        $res = [ordered]@{ Tag = $null; Version = $null; ZipUrl = $null; ZipName = $null; Digest = $null; Notes = ''; Upstream = $null; Error = $null }
        try {
            $r = Invoke-RestMethod -Uri $Api -UseBasicParsing -TimeoutSec 10 -Headers @{ Accept = 'application/vnd.github+json' }
            $res.Tag = [string]$r.tag_name
            $res.Version = $res.Tag.TrimStart('v', 'V')
            $res.Notes = [string]$r.body
            $asset = @($r.assets | Where-Object { $_.name -like '*.zip' }) | Select-Object -First 1
            if ($asset) {
                $res.ZipUrl = [string]$asset.browser_download_url
                $res.ZipName = [string]$asset.name
                if ($asset.PSObject.Properties['digest'] -and $asset.digest) { $res.Digest = [string]$asset.digest }
            }
        } catch {
            $code = $null
            try { $code = [int]$_.Exception.Response.StatusCode } catch { }
            if ($code -eq 404) { $res.Error = 'В репозитории ещё нет релизов' } else { $res.Error = $_.Exception.Message }
        }
        try { $res.Upstream = (Invoke-WebRequest -Uri $Upstream -UseBasicParsing -TimeoutSec 8).Content.Trim() } catch { }
        [pscustomobject]$res
    }
    Start-Async 'Проверка обновлений ZarpetP3R' $work @{ Api = $ReleaseApi; Upstream = $UpstreamUrl } {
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
            if (-not $silent) { Show-Toast 'ОШИБКА!' 'GitHub не ответил' $true }
            return
        }
        $ui.VerRemote.Text = $res.Version
        $cmp = Compare-AppVersion $res.Version $LocalVersion
        if ($cmp -gt 0 -and $res.ZipUrl) {
            $script:Release = $res
            $ui.UpdInfo.Text = "Доступна версия $($res.Version). Нажмите «ОБНОВИТЬ»."
            $ui.UpdateBadge.Content = "★ ОБНОВИТЬ ДО $($res.Version)"
            $ui.UpdateBadge.Visibility = 'Visible'
            Update-Busy
            Write-Log "Доступна новая версия ZarpetP3R: $($res.Version)"
            if ($silent) {
                Ask-Confirm "Вышла ZarpetP3R $($res.Version) (у вас $LocalVersion). Обновить сейчас? Настройки и списки сохранятся, служба перезапустится." { Start-AppUpdate }
            } else {
                Show-Toast 'НОВАЯ ВЕРСИЯ!' $res.Version
            }
        } elseif ($cmp -gt 0) {
            $ui.UpdInfo.Text = "Есть версия $($res.Version), но к релизу не приложен .zip — скачайте со страницы релизов."
        } else {
            $script:Release = $null
            $ui.UpdateBadge.Visibility = 'Collapsed'
            Update-Busy
            $ui.UpdInfo.Text = "У вас последняя версия ($LocalVersion)."
            if (-not $silent) { Show-Toast 'АКТУАЛЬНО!' "версия $LocalVersion" }
            Write-Log "Установлена последняя версия: $LocalVersion"
        }
    } $Silent
}

$UpdateWork = {
    $log = New-Object System.Text.StringBuilder
    $tmp = Join-Path $env:TEMP ('zarpet-update-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null
    try {
        $zip = Join-Path $tmp 'update.zip'
        Invoke-WebRequest -Uri $ZipUrl -OutFile $zip -UseBasicParsing -TimeoutSec 180
        if (-not (Test-Path -LiteralPath $zip) -or (Get-Item -LiteralPath $zip).Length -lt 100000) { throw 'Архив обновления не скачался' }
        if ($Digest -and $Digest -match '^sha256:([0-9a-fA-F]{64})$') {
            $want = $Matches[1].ToUpper()
            $got = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
            if ($got -ne $want) { throw "Контрольная сумма архива не совпала ($got)" }
            [void]$log.AppendLine('SHA-256 архива совпадает с GitHub')
        }

        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $ex = Join-Path $tmp 'x'
        [IO.Compression.ZipFile]::ExtractToDirectory($zip, $ex)
        $svcBat = Get-ChildItem -LiteralPath $ex -Recurse -Filter 'service.bat' -File | Select-Object -First 1
        if (-not $svcBat) { throw 'В архиве нет service.bat' }
        $src = $svcBat.DirectoryName
        foreach ($must in @('bin\winws2.exe', 'utils\zapret-gui.ps1')) {
            if (-not (Test-Path -LiteralPath (Join-Path $src $must))) { throw "В архиве нет $must" }
        }

        # stop the bypass: files in bin are locked while winws2/WinDivert run
        foreach ($c in @('net stop zapret', 'sc delete zapret', 'taskkill /IM winws.exe /IM winws2.exe /F',
                         'net stop WinDivert', 'sc delete WinDivert', 'net stop WinDivert14', 'sc delete WinDivert14')) {
            $null = Invoke-Cmd $c
        }
        [void]$log.AppendLine('Обход остановлен, службы удалены на время обновления')
        Start-Sleep -Milliseconds 1200

        # user state that must survive an update
        $preserve = @('lists\ipset-all.txt', 'lists\ipset-all.txt.backup', 'bin\ACTIVE_DISCORD_UDP.bin', 'bin\ACTIVE_GAME_UDP.bin')
        $copied = 0; $failed = @()
        foreach ($f in @(Get-ChildItem -LiteralPath $src -Recurse -File)) {
            $rel = $f.FullName.Substring($src.Length).TrimStart('\')
            $dst = Join-Path $Root $rel
            if (($preserve -contains $rel) -and (Test-Path -LiteralPath $dst)) { continue }
            if ($rel -eq 'utils\check_updates.enabled' -and -not (Test-Path -LiteralPath $dst)) { continue }  # user turned it off
            $dir = Split-Path -Parent $dst
            if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
            $ok = $false
            for ($i = 0; $i -lt 6 -and -not $ok; $i++) {
                try { Copy-Item -LiteralPath $f.FullName -Destination $dst -Force -ErrorAction Stop; $ok = $true }
                catch { Start-Sleep -Milliseconds 700 }
            }
            if ($ok) { $copied++ } else { $failed += $rel }
        }
        [void]$log.AppendLine("Обновлено файлов: $copied")

        # strategies removed upstream
        $newBats = @(Get-ChildItem -LiteralPath $src -Filter '*.bat' -File | ForEach-Object { $_.Name })
        foreach ($b in @(Get-ChildItem -LiteralPath $Root -Filter '*.bat' -File)) {
            if ($b.Name -notlike 'service*' -and $newBats -notcontains $b.Name) {
                Remove-Item -LiteralPath $b.FullName -Force -ErrorAction SilentlyContinue
                [void]$log.AppendLine("Удалена устаревшая стратегия: $($b.Name)")
            }
        }
        [pscustomobject]@{ Ok = ($failed.Count -eq 0); Failed = $failed; Log = $log.ToString() }
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Resume-AfterFailedUpdate($ctx) {
    if ($ctx.Service -and -not (Get-SvcState 'zapret')) { Install-Strategy $ctx.Service }
    elseif ($ctx.Manual -and @(Get-Process -Name winws2 -ErrorAction SilentlyContinue).Count -eq 0) { Start-Strategy $ctx.Manual }
}

function Start-AppUpdate {
    $rel = $script:Release
    if (-not $rel -or -not $rel.ZipUrl) { Show-Toast 'СТОП!' 'сначала проверьте версию' $true; return }
    $ctx = @{ Service = ''; Manual = ''; Version = $rel.Version }
    if ((Get-SvcState 'zapret') -and (Get-InstalledStrategy)) { $ctx.Service = Get-InstalledStrategy }
    elseif (@(Get-Process -Name winws2 -ErrorAction SilentlyContinue).Count -gt 0) { $m = Get-ManualStrategy; if ($m) { $ctx.Manual = $m } }
    Start-Async "Обновление до $($rel.Version)" $UpdateWork @{ ZipUrl = $rel.ZipUrl; Digest = $rel.Digest } {
        param($res, $errs, $ctx)
        foreach ($e in $errs) { Write-Log $e }
        if (-not $res) {
            Show-Toast 'ПРОВАЛ!' 'обновление не удалось — см. лог' $true
            Write-Log 'Файлы не тронуты или обновлены частично. Попробуйте ещё раз или скачайте архив со страницы релизов.'
            Resume-AfterFailedUpdate $ctx
            return
        }
        Write-Log $res.Log
        if (-not $res.Ok) {
            Write-Log ('Не удалось заменить: ' + ($res.Failed -join ', '))
            Show-Toast 'ЧАСТИЧНО' 'часть файлов занята — см. лог' $true
            Resume-AfterFailedUpdate $ctx
            return
        }
        $argLine = '-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "' + (Join-Path $Utils 'zapret-gui.ps1') + '" -Updated'
        if ($ctx.Service) { $argLine += ' -ResumeService "' + $ctx.Service + '"' }
        elseif ($ctx.Manual) { $argLine += ' -ResumeManual "' + $ctx.Manual + '"' }
        Write-Log 'Перезапуск интерфейса...'
        Start-Process -FilePath 'powershell.exe' -ArgumentList $argLine -WorkingDirectory $Root -WindowStyle Hidden | Out-Null
        $window.Close()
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

# ---------------------------------------------------------------- navigation
$Sections = [ordered]@{
    NavLaunch   = 'PanelLaunch'
    NavService  = 'PanelService'
    NavSettings = 'PanelSettings'
    NavUpdates  = 'PanelUpdates'
    NavDiag     = 'PanelDiag'
}

function Show-Section([string]$nav) {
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
    if ($nav -eq 'NavSettings' -or $nav -eq 'NavUpdates') { Load-Settings }
}

foreach ($k in $Sections.Keys) {
    $ui[$k].Add_Checked({ Show-Section $this.Name })
}

# ---------------------------------------------------------------- wiring
$window.Add_MouseLeftButtonDown({ try { $window.DragMove() } catch { } })
$ui.BtnClose.Add_Click({ $window.Close() })
$ui.BtnMin.Add_Click({ $window.WindowState = 'Minimized' })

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

$ui.UpdOn.Add_Checked({
    if ($script:Loading) { return }
    [IO.File]::WriteAllText($UpdFile, "ENABLED`r`n", [Text.Encoding]::ASCII)
    Write-Log 'Автопроверка обновлений включена.'
})
$ui.UpdOff.Add_Checked({
    if ($script:Loading) { return }
    Remove-Item -LiteralPath $UpdFile -Force -ErrorAction SilentlyContinue
    Write-Log 'Автопроверка обновлений выключена.'
})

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

$ui.BtnCheckVer.Add_Click({ Check-Version $false })
$ui.BtnDoUpdate.Add_Click({
    if ($script:Release) { Ask-Confirm "Обновить ZarpetP3R до $($script:Release.Version)? Обход ненадолго остановится, настройки сохранятся." { Start-AppUpdate } }
})
$ui.UpdateBadge.Add_Click({ $ui.NavUpdates.IsChecked = $true })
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

# ---------------------------------------------------------------- timers
$jobTimer = New-Object System.Windows.Threading.DispatcherTimer
$jobTimer.Interval = [TimeSpan]::FromMilliseconds(150)
$jobTimer.Add_Tick({ Complete-Jobs; Check-Launch })
$jobTimer.Start()

$statusTimer = New-Object System.Windows.Threading.DispatcherTimer
$statusTimer.Interval = [TimeSpan]::FromSeconds(4)
$statusTimer.Add_Tick({ if ($script:Jobs.Count -eq 0) { Refresh-Status } })
$statusTimer.Start()

$spin = New-Object System.Windows.Media.Animation.DoubleAnimation
$spin.From = 0; $spin.To = 360; $spin.Duration = New-Duration 900
$spin.RepeatBehavior = [System.Windows.Media.Animation.RepeatBehavior]::Forever
$ui.BusySpin.BeginAnimation([System.Windows.Media.RotateTransform]::AngleProperty, $spin)

# ---------------------------------------------------------------- init
$ErrorActionPreference = 'Continue'
try { Ensure-UserLists } catch { }

$ui.VersionText.Text = "ZAPRET-DISCORD-YOUTUBE v$LocalVersion  //  P5R UI"
$ui.VerLocal.Text = $LocalVersion

$strategies = @(Get-Strategies)
$ui.StrategyList.ItemsSource = $strategies
$preselect = Get-InstalledStrategy
if (-not $preselect) { $preselect = Get-ManualStrategy }
if ($preselect -and ($strategies -contains $preselect)) { $ui.StrategyList.SelectedItem = $preselect }
elseif ($strategies.Count) { $ui.StrategyList.SelectedIndex = 0 }

$script:LastTsRow = $null
Load-Settings
Refresh-Status -Full
Write-Log "Готов. Стратегий найдено: $($strategies.Count). Папка: $Root"
if ($Root -match '[а-яА-ЯёЁ]') { Write-Log 'Внимание: в пути есть кириллица — если обход не работает, перенесите папку в C:\zapret' }

$window.Add_ContentRendered({
    Show-Section 'NavLaunch'
    if ($Updated) {
        Show-Toast 'ОБНОВЛЕНО!' "версия $LocalVersion"
        Write-Log "ZarpetP3R обновлён до $LocalVersion."
    }
    if ($ResumeService) {
        if (Test-Path -LiteralPath (Join-Path $Root ($ResumeService + '.bat'))) { Install-Strategy $ResumeService }
        else { Write-Log "Стратегии «$ResumeService» больше нет — выберите другую и нажмите «В СЛУЖБУ»." }
    } elseif ($ResumeManual) {
        if (Test-Path -LiteralPath (Join-Path $Root ($ResumeManual + '.bat'))) { Start-Strategy $ResumeManual }
        else { Write-Log "Стратегии «$ResumeManual» больше нет — выберите другую." }
    } elseif (Test-Path -LiteralPath $UpdFile) {
        Check-Version $true
    }
})
$null = $window.ShowDialog()

foreach ($job in @($script:Jobs)) { try { $job.PS.Stop(); $job.PS.Dispose(); $job.RS.Dispose() } catch { } }
