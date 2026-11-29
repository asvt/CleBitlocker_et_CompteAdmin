# ============================================================
# INSTALL PC - Executable unique
# Version 1.2 - Fix Handy/PDF-XChange/OneNote/Polices
#               winget source update global, scope machine Handy,
#               fallback MSI PDF-XChange, log polices detaille
# ============================================================

$IsAdmin = ([Security.Principal.WindowsPrincipal] [Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $IsAdmin) {
    if ($PSCommandPath) {
        Start-Process powershell.exe -ArgumentList "-ExecutionPolicy Bypass -NoProfile -File `"$PSCommandPath`"" -Verb RunAs
    } else {
        $self = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
        Start-Process $self -Verb RunAs
    }
    exit
}

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName Microsoft.VisualBasic

# --- Anti-double-lancement ---
$mutex = New-Object System.Threading.Mutex($false, "Global\InstallPC_Mutex")
if (-not $mutex.WaitOne(0)) {
    [System.Windows.Forms.MessageBox]::Show("Une installation est deja en cours sur ce PC. Attends sa fin.", "Install_PC") | Out-Null
    exit
}

# --- Log ---
$Source = Split-Path -Parent ([System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName)
$LogFile = Join-Path $Source "install_PC_log.txt"
function Log-File {
    param([string]$msg)
    try {
        $line = ("[{0}] {1}" -f (Get-Date -Format "HH:mm:ss"), $msg)
        [System.IO.File]::AppendAllText($LogFile, $line + [Environment]::NewLine)
    } catch {}
}

# --- Capture du compte cible AVANT toute modification ---
$targetUser = $null
$active = (Get-CimInstance Win32_ComputerSystem -ErrorAction SilentlyContinue).UserName
if ($active) {
    $n = ($active -split '\\')[-1]
    if ($n -like "ordi*") { $targetUser = $n }
}
if (-not $targetUser) {
    $c = Get-ChildItem "C:\Users" -Directory -Filter "ordi*" -ErrorAction SilentlyContinue |
         Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($c) { $targetUser = $c.Name }
}

# --- URLs ---
$UrlPolices    = "https://github.com/user-attachments/files/35419368/Polices.zip"
$UrlBalabolka  = "https://www.cross-plus-a.com/balabolka_portable.zip"

$PublicDesktop = [Environment]::GetFolderPath("CommonDesktopDirectory")
$UserDesktop   = [Environment]::GetFolderPath("Desktop")
$Desktop = $PublicDesktop
$testFile = Join-Path $PublicDesktop (".write_test_" + (Get-Random))
try {
    "test" | Out-File $testFile -Force -ErrorAction Stop
    Remove-Item $testFile -Force -ErrorAction SilentlyContinue
} catch { $Desktop = $UserDesktop }

# --- Lecture config.json ---
$cfgPath = Join-Path $Source "config.json"
if (-not (Test-Path $cfgPath)) {
    $cfg = [PSCustomObject]@{
        bitlocker = $true; voix = $true; balabolka = $true; handy = $false
        extensions = $true; pdfx = $false; onenote = $false; polices = $false; bureautique = $false
    }
} else {
    try { $cfg = Get-Content $cfgPath -Raw | ConvertFrom-Json }
    catch {
        $cfg = [PSCustomObject]@{
            bitlocker = $true; voix = $true; balabolka = $true; handy = $false
            extensions = $true; pdfx = $false; onenote = $false; polices = $false; bureautique = $false
        }
    }
}

# --- Detection internet ---
function Test-Internet {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    foreach ($probe in @("https://github.com", "https://www.google.com", "https://www.microsoft.com")) {
        try {
            $null = Invoke-WebRequest -Uri $probe -UseBasicParsing -TimeoutSec 8 -ErrorAction Stop
            Log-File "Connexion OK via $probe"
            return $true
        } catch { Log-File "Probe echouee : $probe" }
    }
    return $false
}

# --- Helper registre ---
function Test-WingetInstalled {
    param([string]$pattern)
    $regBases = @("HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall",
                  "HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall")
    foreach ($base in $regBases) {
        $hit = Get-ChildItem $base -ErrorAction SilentlyContinue | Where-Object {
            (Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue).DisplayName -like "*$pattern*"
        }
        if ($hit) { return $true }
    }
    return $false
}

# ============================================================
# CLE BITLOCKER + COMPTE ADMIN
# ============================================================
function Invoke-CleBitlocker {
    if (($env:COMPUTERNAME -notlike "PNL*") -and ($env:USERNAME -notlike "ordi*")) {
        $null = [System.Windows.MessageBox]::Show(
            "Cet outil est reserve aux PC et comptes lyceens de la Region Normandie.`nSi tu es dans le bon cadre, rapproche-toi du mediateur numerique.",
            "Acces refuse", [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning)
        return $false
    }
    $SelfPath = [System.Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    if ($SelfPath.Substring(0,1) -ne "C") {
        $null = [System.Windows.MessageBox]::Show(
            "Copie et lance cet outil depuis le disque C: de cet ordi.",
            "Information", [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning)
        return $false
    }
    try {
        $ComputerName = $env:COMPUTERNAME
        $UserName     = $env:USERNAME
        $Date         = Get-Date -Format "yyyy-MM-dd_HH-mm-ss"
        $FilePath = Join-Path $Desktop ("Cle-BitLocker_" + $ComputerName + "_" + $UserName + "_" + $Date + ".txt")
        $BLV = Get-BitLockerVolume -MountPoint "C:"
        $Recovery = ($BLV.KeyProtector | Where-Object { $_.KeyProtectorType -eq "RecoveryPassword" }).RecoveryPassword
        $OtherAccounts = Get-LocalUser | Where-Object { $_.Name -ne $UserName -and $_.Name -ne "Admin" } | Select-Object -ExpandProperty Name
        $AccountsText = $OtherAccounts -join ", "
        if (-not $AccountsText) { $AccountsText = "Aucun autre compte local" }
        $Text = @(
            "==== INFORMATIONS DE CET ORDINATEUR ===="
            "Nom du PC   : $ComputerName"
            "Utilisateur : $UserName"
            "Date        : $(Get-Date)"
            ""
            "==== CLE BITLOCKER DU DISQUE DUR (C:) ===="
            $Recovery
            ""
            "==== COMPTES DE CONNEXION ===="
            "Compte Region : $UserName@educ.normandie.fr (existe tant que tu es lyceen)"
            "Compte personnel : .\Admin"
            "Autres comptes locaux eventuels : $AccountsText"
        )
        $Text | Out-File -FilePath $FilePath -Encoding UTF8 -Force
        $LocalUser = "Admin"
        $jour = (Get-Date).DayOfWeek
        $PlainPassword = switch ($jour) {
            "Monday"    { [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String("bGF2YW5kZQ==")) }
            "Tuesday"   { [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String("bWF1dmU=")) }
            "Wednesday" { [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String("bWVudGhl")) }
            "Thursday"  { [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String("amF1bmU=")) }
            "Friday"    { [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String("dmVydA==")) }
            "Saturday"  { [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String("c2FmcmFu")) }
            "Sunday"    { [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String("ZGVuaW0=")) }
        }
        $Password = ConvertTo-SecureString $PlainPassword -AsPlainText -Force
        if (-not (Get-LocalUser -Name $LocalUser -ErrorAction SilentlyContinue)) {
            New-LocalUser -Name $LocalUser -Password $Password | Out-Null
            net user $LocalUser /logonpasswordchg:yes | Out-Null
        }
        $AdminGroup = (Get-LocalGroup | Where-Object { $_.SID -eq "S-1-5-32-544" }).Name
        Add-LocalGroupMember -Group $AdminGroup -Member $LocalUser -ErrorAction SilentlyContinue | Out-Null
        $msg = @(
            "Cle BitLocker obtenue !"
            "La cle BitLocker de ce PC est :"
            "$Recovery"
            "Elle est enregistree dans un fichier sur le bureau."
            "Il FAUT absolument en garder une copie ailleurs !"
            "Prends une photo de cet ecran des maintenant !"
            ""
            "Nouveau compte cree !"
            "Ton compte .\Admin a ete cree."
            "Son mot de passe va t'etre donne par le mediateur numerique."
            "Ce mot de passe DOIT etre change des la premiere connexion."
            ""
            "A RETENIR :"
            "Ton compte personnel : .\Admin"
            "Compte Region : $UserName@educ.normandie.fr"
            "Tant que tu es lyceen, le compte Region peut etre utilise."
            "Lorsque tu ne seras plus lyceen, utilise ton compte personnel."
        ) -join [Environment]::NewLine
        $null = [System.Windows.MessageBox]::Show($msg, "Confirmation", [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Information)
        return $true
    } catch {
        $null = [System.Windows.MessageBox]::Show($_.Exception.Message, "Erreur", [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Error)
        return $false
    }
}
# ============================================================
# INTERFACE
# ============================================================
[xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Installation des logiciels" Height="540" Width="520"
        WindowStartupLocation="CenterScreen" ResizeMode="NoResize"
        Background="#FFFFFF" FontFamily="Segoe UI">
    <Grid>
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>
        <Border Grid.Row="0" Padding="24,18,24,18">
            <Border.Background>
                <LinearGradientBrush StartPoint="0,0" EndPoint="1,0">
                    <GradientStop Color="#003C7D" Offset="0"/>
                    <GradientStop Color="#0066B3" Offset="1"/>
                </LinearGradientBrush>
            </Border.Background>
            <StackPanel>
                <TextBlock Text="Installation des logiciels" FontSize="22" FontWeight="Bold" Foreground="White"/>
                <TextBlock Text="Tout se fait automatiquement. Connexion internet requise." FontSize="13" Foreground="#D6E4F0" Margin="0,4,0,0"/>
            </StackPanel>
        </Border>
        <Border x:Name="BannerWarn" Grid.Row="1" Background="#FFF3E0" Padding="16,12,16,12" Visibility="Collapsed">
            <TextBlock Text="Pas de connexion internet detectee. Certaines installations ne pourront pas se faire." FontSize="13" Foreground="#B26A00" TextWrapping="Wrap"/>
        </Border>
        <ScrollViewer Grid.Row="2" VerticalScrollBarVisibility="Auto" Padding="24,12,24,8">
            <StackPanel x:Name="PanelStatus"/>
        </ScrollViewer>
        <StackPanel Grid.Row="3" Margin="24,8,24,20">
            <ProgressBar x:Name="Progress" Height="10" Minimum="0" Maximum="100" Value="0" Foreground="#00A651" Background="#E6E6E6" BorderThickness="0"/>
            <TextBlock x:Name="StatusText" Text="Preparation..." FontSize="12" Foreground="#444444" Margin="0,8,0,0"/>
            <Button x:Name="BtnDone" Content="Terminer" Height="48" FontSize="16" FontWeight="Bold" Foreground="White" BorderThickness="0" Cursor="Hand" Margin="0,12,0,0" Visibility="Collapsed">
                <Button.Template>
                    <ControlTemplate TargetType="Button">
                        <Border Background="#003C7D" CornerRadius="10">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                    </ControlTemplate>
                </Button.Template>
            </Button>
        </StackPanel>
    </Grid>
</Window>
"@

$reader = New-Object System.Xml.XmlNodeReader $xaml
$Window = [Windows.Markup.XamlReader]::Load($reader)
$PanelStatus = $Window.FindName("PanelStatus")
$Progress    = $Window.FindName("Progress")
$StatusText  = $Window.FindName("StatusText")
$BtnDone     = $Window.FindName("BtnDone")
$BannerWarn  = $Window.FindName("BannerWarn")

function Add-Step {
    param([string]$text)
    $tb = New-Object System.Windows.Controls.TextBlock
    $tb.Text = "  En cours : $text"
    $tb.FontSize = 13
    $tb.Margin = New-Object System.Windows.Thickness(0,3,0,3)
    $tb.Tag = $text
    $PanelStatus.Children.Add($tb) | Out-Null
    Log-File "DEBUT $text"
    $Window.Dispatcher.Invoke([Action]{}, [System.Windows.Threading.DispatcherPriority]::Render)
}
function Done-Step {
    param([string]$text)
    foreach ($c in $PanelStatus.Children) { if ($c.Tag -eq $text) { $c.Text = "  OK  $text"; $c.Foreground = [System.Windows.Media.Brushes]::Green } }
    Log-File "OK   $text"
    $Window.Dispatcher.Invoke([Action]{}, [System.Windows.Threading.DispatcherPriority]::Render)
}
function Fail-Step {
    param([string]$text)
    foreach ($c in $PanelStatus.Children) { if ($c.Tag -eq $text) { $c.Text = "  !!  $text"; $c.Foreground = [System.Windows.Media.Brushes]::Orange } }
    Log-File "ECHEC $text"
    $Window.Dispatcher.Invoke([Action]{}, [System.Windows.Threading.DispatcherPriority]::Render)
}
function Skip-Step {
    param([string]$text)
    foreach ($c in $PanelStatus.Children) { if ($c.Tag -eq $text) { $c.Text = "  --  $text"; $c.Foreground = [System.Windows.Media.Brushes]::Gray } }
    Log-File "SKIP $text"
}

# ============================================================
# EXECUTION
# ============================================================
$Window.Add_ContentRendered({
    $online = Test-Internet
    if (-not $online) { $BannerWarn.Visibility = "Visible" }
    Log-File "=== Debut. En ligne=$online. Compte cible=$targetUser. PC=$env:COMPUTERNAME. User=$env:USERNAME ==="

    $totalSteps = 3
    if ($cfg.bitlocker)   { $totalSteps++ }
    if ($cfg.voix)        { $totalSteps++ }
    if ($cfg.balabolka)   { $totalSteps++ }
    if ($cfg.handy -or $cfg.pdfx -or $cfg.onenote -or $cfg.bureautique) { $totalSteps++ }
    if ($cfg.handy)       { $totalSteps++ }
    if ($cfg.pdfx)        { $totalSteps++ }
    if ($cfg.onenote)     { $totalSteps++ }
    if ($cfg.polices)     { $totalSteps++ }
    if ($cfg.extensions)  { $totalSteps++ }
    if ($cfg.bureautique) { $totalSteps++ }
    $stepIndex = 0
    function Inc-Progress { $script:stepIndex++; $Progress.Value = [math]::Min(100, ($script:stepIndex / $totalSteps * 100)) }

    # --- SmartScreen OFF ---
    Add-Step "Desactivation SmartScreen"
    try {
        $regPath = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\System"
        if (-not (Test-Path $regPath)) { New-Item -Path $regPath -Force | Out-Null }
        Set-ItemProperty -Path $regPath -Name "EnableSmartScreen" -Value 0 -Type DWord
        Done-Step "Desactivation SmartScreen"
    } catch { Fail-Step "Desactivation SmartScreen" }
    Inc-Progress

    # --- Cle BitLocker ---
    if ($cfg.bitlocker) {
        Add-Step "Cle BitLocker + Compte Admin"
        try {
            $res = Invoke-CleBitlocker
            if ($res) { Done-Step "Cle BitLocker + Compte Admin" } else { Fail-Step "Cle BitLocker (refusee)" }
        } catch { Fail-Step "Cle BitLocker + Compte Admin" }
        Inc-Progress
    }

    # --- Voix NVSA ---
    if ($cfg.voix) {
        Add-Step "Voix naturelles NVSA"
        if (-not $online) { Fail-Step "Voix NVSA (hors-ligne)" }
        else {
            try {
                $nvsaDst = "C:\Tools\NVSA"
                $verFile = Join-Path $nvsaDst "version.txt"
                $api = "https://api.github.com/repos/gexgd0419/NaturalVoiceSAPIAdapter/releases/latest"
                $release = Invoke-RestMethod -Uri $api -Headers @{ "User-Agent" = "InstallPC" } -UseBasicParsing
                $asset = $release.assets | Where-Object { $_.name -like "*x86_x64.zip" } | Select-Object -First 1
                if (-not $asset) { throw "Asset x86_x64 introuvable" }
                $installedVer = $null
                if (Test-Path $verFile) { $installedVer = (Get-Content $verFile -Raw).Trim() }
                if ($installedVer -eq $asset.name -and (Test-Path (Join-Path $nvsaDst "Installer.exe"))) {
                    Log-File "NVSA deja a jour ($($asset.name)) - relance installateur"
                    $installer = Get-ChildItem -Path $nvsaDst -Filter "Installer.exe" -Recurse | Select-Object -First 1
                    Unblock-File $installer.FullName -ErrorAction SilentlyContinue
                    Start-Process $installer.FullName -ArgumentList "/S" -WorkingDirectory $installer.DirectoryName -Wait
                    Done-Step "Voix naturelles NVSA"
                } else {
                    Log-File "NVSA a telecharger ($($asset.name))"
                    $zipPath = Join-Path $env:TEMP $asset.name
                    Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $zipPath -UseBasicParsing -TimeoutSec 120
                    Unblock-File $zipPath -ErrorAction SilentlyContinue
                    if (Test-Path $nvsaDst) { Remove-Item $nvsaDst -Recurse -Force -ErrorAction SilentlyContinue }
                    New-Item -ItemType Directory -Path $nvsaDst -Force | Out-Null
                    Expand-Archive -Path $zipPath -DestinationPath $nvsaDst -Force
                    $installer = Get-ChildItem -Path $nvsaDst -Filter "Installer.exe" -Recurse | Select-Object -First 1
                    if ($installer) {
                        Unblock-File $installer.FullName -ErrorAction SilentlyContinue
                        Start-Process $installer.FullName -ArgumentList "/S" -WorkingDirectory $installer.DirectoryName -Wait
                        $asset.name | Out-File $verFile -Encoding ASCII -Force
                        Done-Step "Voix naturelles NVSA"
                    } else { Fail-Step "Voix naturelles NVSA" }
                }
            } catch { Fail-Step "Voix naturelles NVSA" }
        }
        Inc-Progress
    }

    # --- Balabolka (portable) ---
    if ($cfg.balabolka) {
        Add-Step "Balabolka (portable)"
        $dst  = "C:\Tools\balabolka_portable"
        $exe  = Get-ChildItem -Path $dst -Filter "balabolka.exe" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($exe) {
            Log-File "Balabolka deja installe - raccourci seul"
            $WScript = New-Object -ComObject WScript.Shell
            $lnk = $WScript.CreateShortcut((Join-Path $Desktop "Balabolka.lnk"))
            $lnk.TargetPath = $exe.FullName
            $lnk.WorkingDirectory = $exe.DirectoryName
            $lnk.Description = "Balabolka - lecture a voix haute"
            $lnk.Save()
            Done-Step "Balabolka (portable)"
        }
        elseif (-not $online) { Fail-Step "Balabolka (hors-ligne)" }
        else {
            try {
                $zipP = Join-Path $env:TEMP "balabolka.zip"
                [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
                Invoke-WebRequest -Uri $UrlBalabolka -OutFile $zipP -UseBasicParsing -TimeoutSec 90
                Unblock-File $zipP -ErrorAction SilentlyContinue
                if (Test-Path $dst) { Remove-Item $dst -Recurse -Force -ErrorAction SilentlyContinue }
                New-Item -ItemType Directory -Path $dst -Force | Out-Null
                Expand-Archive -Path $zipP -DestinationPath $dst -Force
                $exe = Get-ChildItem -Path $dst -Filter "balabolka.exe" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($exe) {
                    Unblock-File $exe.FullName -ErrorAction SilentlyContinue
                    $WScript = New-Object -ComObject WScript.Shell
                    $lnk = $WScript.CreateShortcut((Join-Path $Desktop "Balabolka.lnk"))
                    $lnk.TargetPath = $exe.FullName
                    $lnk.WorkingDirectory = $exe.DirectoryName
                    $lnk.Description = "Balabolka - lecture a voix haute"
                    $lnk.Save()
                    Done-Step "Balabolka (portable)"
                } else { Fail-Step "Balabolka (exe introuvable)" }
                Remove-Item $zipP -Force -ErrorAction SilentlyContinue
            } catch { Fail-Step "Balabolka (portable)" }
        }
        Inc-Progress
    }

    # --- WINGET SOURCE UPDATE (une seule fois, avant toute utilisation winget) ---
    $wingetReady = $false
    if ($online -and ($cfg.handy -or $cfg.pdfx -or $cfg.onenote -or $cfg.bureautique)) {
        Add-Step "Initialisation winget"
        try {
            $p = Start-Process "winget" -ArgumentList "source update --accept-source-agreements" -Wait -NoNewWindow -PassThru
            Log-File "winget source update : code=$($p.ExitCode)"
            $wingetReady = ($p.ExitCode -eq 0)
            if ($wingetReady) { Done-Step "Initialisation winget" }
            else { Fail-Step "Initialisation winget (code $($p.ExitCode))" }
        } catch { Fail-Step "Initialisation winget" }
        Inc-Progress
    }
# --- Handy (winget, scope machine + verification reelle) ---
    if ($cfg.handy) {
        Add-Step "Handy (dictee vocale)"
        if (-not $online) { Fail-Step "Handy (hors-ligne)" }
        elseif (-not $wingetReady) { Fail-Step "Handy (winget non initialise)" }
        else {
            try {
                $handyExe = Get-ChildItem "C:\Program Files\Handy","C:\Program Files (x86)\Handy","$env:LOCALAPPDATA\Programs\Handy" -Filter "Handy.exe" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($handyExe) {
                    Log-File "Handy deja present : $($handyExe.FullName)"
                } else {
                    $p = Start-Process "winget" -ArgumentList "install -e --id cjpais.Handy --source winget --scope machine --accept-package-agreements --accept-source-agreements --silent" -Wait -NoNewWindow -PassThru
                    Log-File "Handy : code retour winget = $($p.ExitCode)"
                    $deadline = (Get-Date).AddSeconds(45)
                    while ((Get-Date) -lt $deadline -and -not $handyExe) {
                        Start-Sleep -Seconds 3
                        $handyExe = Get-ChildItem "C:\Program Files\Handy","C:\Program Files (x86)\Handy","$env:LOCALAPPDATA\Programs\Handy" -Filter "Handy.exe" -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
                    }
                }
                if ($handyExe) {
                    $WScript = New-Object -ComObject WScript.Shell
                    $lnk = $WScript.CreateShortcut((Join-Path $Desktop "Handy.lnk"))
                    $lnk.TargetPath = $handyExe.FullName
                    $lnk.WorkingDirectory = $handyExe.DirectoryName
                    $lnk.Description = "Handy - dictee vocale"
                    $lnk.Save()
                    Done-Step "Handy (dictee vocale)"
                } else {
                    Log-File "Handy : exe introuvable apres install"
                    Fail-Step "Handy (non installe)"
                }
            } catch { Fail-Step "Handy (dictee vocale)" }
        }
        Inc-Progress
    } else {
        Log-File "Handy non demande (case decochee) - skip"
    }

    # --- PDF-XChange (winget + fallback MSI direct) ---
    if ($cfg.pdfx) {
        Add-Step "PDF-XChange Editor"
        if (-not $online) { Fail-Step "PDF-XChange (hors-ligne)" }
        else {
            try {
                if (Test-WingetInstalled "PDF-XChange") {
                    Log-File "PDF-XChange deja present - skip"
                    Done-Step "PDF-XChange Editor"
                } else {
                    $installed = $false
                    if ($wingetReady) {
                        $p = Start-Process "winget" -ArgumentList "install -e --id TrackerSoftware.PDF-XChangeEditor --source winget --accept-package-agreements --accept-source-agreements --silent" -Wait -NoNewWindow -PassThru
                        Log-File "PDF-XChange winget : code=$($p.ExitCode)"
                        $deadline = (Get-Date).AddSeconds(60)
                        while ((Get-Date) -lt $deadline -and -not $installed) {
                            Start-Sleep -Seconds 3
                            if (Test-WingetInstalled "PDF-XChange") { $installed = $true }
                        }
                    } else {
                        Log-File "PDF-XChange : winget non initialise, fallback direct"
                    }
                    if (-not $installed) {
                        Log-File "PDF-XChange : tentative MSI direct..."
                        try {
                            $msiUrl = "https://cdn.pdf-xchange.com/production/Editor_10.5.2.395_x64.msi"
                            $msiPath = Join-Path $env:TEMP "pdfx_editor.msi"
                            Invoke-WebRequest -Uri $msiUrl -OutFile $msiPath -UseBasicParsing -TimeoutSec 180
                            Unblock-File $msiPath -ErrorAction SilentlyContinue
                            $p2 = Start-Process "msiexec.exe" -ArgumentList "/i `"$msiPath`" /quiet /norestart" -Wait -NoNewWindow -PassThru
                            Log-File "PDF-XChange MSI direct : code=$($p2.ExitCode)"
                            Start-Sleep -Seconds 5
                            if (Test-WingetInstalled "PDF-XChange") { $installed = $true }
                            Remove-Item $msiPath -Force -ErrorAction SilentlyContinue
                        } catch {
                            Log-File "PDF-XChange MSI direct erreur : $($_.Exception.Message)"
                        }
                    }
                    if ($installed) { Done-Step "PDF-XChange Editor" }
                    else { Fail-Step "PDF-XChange Editor" }
                }
            } catch { Fail-Step "PDF-XChange Editor" }
        }
        Inc-Progress
    }

    # --- OneNote (PC neuf : msstore puis winget) ---
    if ($cfg.onenote) {
        Add-Step "OneNote"
        if (-not $online) { Fail-Step "OneNote (hors-ligne)" }
        else {
            try {
                $found = $false
                if (Get-AppxPackage -AllUsers | Where-Object { $_.Name -match "OneNote" }) { $found = $true }
                if (-not $found) { if (Test-WingetInstalled "OneNote") { $found = $true } }
                if ($found) {
                    Log-File "OneNote deja present - AUCUNE action (protection donnees eleve)"
                    Done-Step "OneNote (deja present)"
                } else {
                    if (-not $wingetReady) { Log-File "OneNote : winget non initialise, tentative quand meme" }
                    $p = Start-Process "winget" -ArgumentList "install -e --id Microsoft.OneNote --source msstore --accept-package-agreements --accept-source-agreements" -Wait -NoNewWindow -PassThru
                    Log-File "OneNote msstore : code=$($p.ExitCode)"
                    if ($p.ExitCode -ne 0) {
                        Log-File "OneNote : msstore a echoue, tentative source winget..."
                        $p2 = Start-Process "winget" -ArgumentList "install -e --id Microsoft.OneNote --source winget --accept-package-agreements --accept-source-agreements --silent" -Wait -NoNewWindow -PassThru
                        Log-File "OneNote winget : code=$($p2.ExitCode)"
                    }
                    $deadline = (Get-Date).AddSeconds(60); $installed = $false
                    while ((Get-Date) -lt $deadline -and -not $installed) {
                        Start-Sleep -Seconds 5
                        if (Get-AppxPackage -AllUsers | Where-Object { $_.Name -match "OneNote" }) { $installed = $true }
                    }
                    if ($installed) { Done-Step "OneNote" }
                    else { Log-File "OneNote : non installe apres toutes tentatives"; Fail-Step "OneNote (non installe)" }
                }
            } catch { Fail-Step "OneNote" }
        }
        Inc-Progress
    }

    # --- Polices (zip, log detaille) ---
    if ($cfg.polices) {
        Add-Step "Polices dyslexie"
        $regName = "HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Fonts"
        $already = $false
        try {
            $fonts = (Get-ItemProperty -Path $regName -ErrorAction SilentlyContinue).PSObject.Properties.Name
            $match = $fonts | Where-Object { $_ -match "OpenDyslexic|Atkinson|Lexend" }
            if ($match) { $already = $true; Log-File "Polices deja detectees : $($match -join ', ')" }
        } catch { Log-File "Polices : erreur lecture registre - $($_.Exception.Message)" }
        if ($already) {
            Done-Step "Polices dyslexie (deja presentes)"
        }
        elseif (-not $online) { Fail-Step "Polices (hors-ligne)" }
        else {
            try {
                Log-File "Polices : telechargement..."
                $zipP = Join-Path $env:TEMP "polices.zip"
                $extP = Join-Path $env:TEMP "polices_ext"
                [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
                Invoke-WebRequest -Uri $UrlPolices -OutFile $zipP -UseBasicParsing -TimeoutSec 90
                Unblock-File $zipP -ErrorAction SilentlyContinue
                $bytes = [System.IO.File]::ReadAllBytes($zipP)
                if ($bytes.Length -lt 4 -or $bytes[0] -ne 0x50 -or $bytes[1] -ne 0x4B) { throw "Lien invalide (pas un zip, taille=$($bytes.Length) octets)" }
                if (Test-Path $extP) { Remove-Item $extP -Recurse -Force -ErrorAction SilentlyContinue }
                New-Item -ItemType Directory -Path $extP -Force | Out-Null
                Expand-Archive -Path $zipP -DestinationPath $extP -Force
                $fontDir = [Environment]::GetFolderPath("Fonts")
                $fontFiles = Get-ChildItem -Path $extP -Recurse -File | Where-Object { $_.Extension -in ".ttf",".otf",".ttc" }
                Log-File "Polices : $($fontFiles.Count) fichier(s) trouve(s) dans le zip"
                $nb = 0
                foreach ($f in $fontFiles) {
                    Copy-Item $f.FullName -Destination $fontDir -Force
                    $value = $f.BaseName + " (TrueType)"
                    if ($f.Extension -eq ".otf") { $value = $f.BaseName + " (OpenType)" }
                    if ($f.Extension -eq ".ttc") { $value = $f.BaseName + " (TrueType Collection)" }
                    New-ItemProperty -Path $regName -Name $value -Value (Join-Path $fontDir $f.Name) -PropertyType String -Force | Out-Null
                    Log-File "  -> $($f.Name)"
                    $nb++
                }
                Log-File "Polices : BILAN = $nb fichier(s) installe(s)"
                Remove-Item $zipP -Force -ErrorAction SilentlyContinue
                Remove-Item $extP -Recurse -Force -ErrorAction SilentlyContinue
                Done-Step "Polices dyslexie ($nb polices)"
            } catch {
                Log-File "Polices ERREUR : $($_.Exception.Message)"
                Fail-Step "Polices dyslexie"
            }
        }
        Inc-Progress
    }

    # --- Extensions navigateur ---
    if ($cfg.extensions) {
        Add-Step "Extensions navigateur"
        try {
            $extSettings = '{"ifjafammaookpiajfbedmacfldaiamgg":{"installation_mode":"normal_installed","update_url":"https://clients2.google.com/service/update2/crx"},"emgfmfgandmhbgleikkoaebngboghfpe":{"installation_mode":"normal_installed","update_url":"https://clients2.google.com/service/update2/crx"},"kohfgcgbkjodfcfkcackpagifgbcmimk":{"installation_mode":"normal_installed","update_url":"https://clients2.google.com/service/update2/crx"}}'
            $edgePol = "HKLM:\SOFTWARE\Policies\Microsoft\Edge"
            if (-not (Test-Path $edgePol)) { New-Item -Path $edgePol -Force | Out-Null }
            Set-ItemProperty -Path $edgePol -Name "ExtensionSettings" -Value $extSettings -Type String
            $chromePol = "HKLM:\SOFTWARE\Policies\Google\Chrome"
            if (-not (Test-Path $chromePol)) { New-Item -Path $chromePol -Force | Out-Null }
            Set-ItemProperty -Path $chromePol -Name "ExtensionSettings" -Value $extSettings -Type String
            Done-Step "Extensions navigateur"
        } catch { Fail-Step "Extensions navigateur" }
        Inc-Progress
    }

    # --- Bureautique (dormant) ---
    if ($cfg.bureautique) {
        Add-Step "Logiciels bureautique"
        if (-not $online) { Fail-Step "Bureautique (hors-ligne)" }
        elseif (-not $wingetReady) { Fail-Step "Bureautique (winget non initialise)" }
        else {
            try {
                $apps = @("TheDocumentFoundation.LibreOffice","Google.Chrome","languagetool.LanguageTool")
                foreach ($app in $apps) {
                    $p = Start-Process "winget" -ArgumentList "install -e --id $app --source winget --accept-package-agreements --accept-source-agreements --silent" -Wait -NoNewWindow -PassThru
                    Log-File "Bureautique $app : code=$($p.ExitCode)"
                }
                Done-Step "Logiciels bureautique"
            } catch { Fail-Step "Logiciels bureautique" }
        }
        Inc-Progress
    }

    # --- Raccourci CompteRegion ---
    Add-Step "Raccourci CompteRegion"
    try {
        Get-ChildItem $Desktop -Filter "Mes fichiers*.lnk" -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
        Get-ChildItem $Desktop -Filter "Mes fichiers*.cmd"  -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
        if ($targetUser) {
            $userFolder = "C:\Users\$targetUser"
            if ($userFolder -match "\\Admin$") { throw "cible admin refusee" }
            if (-not (Test-Path $userFolder)) { New-Item -ItemType Directory -Path $userFolder -Force | Out-Null }
            $lnkPath = Join-Path $Desktop ("Mes fichiers - $targetUser.lnk")
            $shell = New-Object -ComObject WScript.Shell
            $lnk = $shell.CreateShortcut($lnkPath)
            $lnk.TargetPath = "C:\Windows\explorer.exe"
            $lnk.Arguments  = "`"$userFolder`""
            $lnk.WorkingDirectory = "C:\Windows"
            $lnk.Description = "Dossier personnel $targetUser"
            $lnk.IconLocation = "shell32.dll,4"
            $lnk.Save()
            $lnk = $null
            [Runtime.InteropServices.Marshal]::ReleaseComObject($shell) | Out-Null
            Log-File "Raccourci explorer -> $userFolder"
            Done-Step "Raccourci CompteRegion ($targetUser)"
        } else { Skip-Step "Raccourci CompteRegion" }
    } catch { Fail-Step "Raccourci CompteRegion : $($_.Exception.Message)" }
    Inc-Progress

# --- SmartScreen ON ---
    Add-Step "Reactivation SmartScreen"
    try {
        $regPath = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\System"
        Set-ItemProperty -Path $regPath -Name "EnableSmartScreen" -Value 1 -Type DWord
        Done-Step "Reactivation SmartScreen"
    } catch { Fail-Step "Reactivation SmartScreen" }
    Inc-Progress

    $Progress.Value = 100
    if ($online) { $StatusText.Text = "Termine ! Tu peux fermer." }
    else { $StatusText.Text = "Termine (hors-ligne : certaines installations ont echoue)." }
    $StatusText.Foreground = [System.Windows.Media.Brushes]::Green
    $StatusText.FontWeight = [System.Windows.FontWeights]::Bold
    $BtnDone.Visibility = "Visible"
    Log-File "=== Fin ==="
})

$BtnDone.Add_Click({ $Window.Close() })
$null = $Window.ShowDialog()
