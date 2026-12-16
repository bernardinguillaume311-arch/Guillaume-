<# :
@echo off
title Installation de Fabric pour Minecraft
powershell -NoProfile -ExecutionPolicy Bypass -Command "iex ([IO.File]::ReadAllText('%~f0'))"
echo.
pause
exit /b
#>

# Installe Fabric (meme version que ton serveur) + Fabric API sur le Minecraft Java de ce PC.
# Il suffit de double-cliquer sur ce fichier.

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch {}

$UA = 'fabric-client-setup/1.0'
$Utf8 = New-Object System.Text.UTF8Encoding $false
$mc = Join-Path $env:APPDATA '.minecraft'

function Say($msg, $color = 'Gray') { Write-Host $msg -ForegroundColor $color }

function Write-VarInt($buf, [int]$value) {
    do {
        $b = $value -band 0x7F
        $value = $value -shr 7
        if ($value -ne 0) { $b = $b -bor 0x80 }
        $buf.Add([byte]$b)
    } while ($value -ne 0)
}

function Read-VarInt($stream) {
    $num = 0; $shift = 0
    while ($true) {
        $b = $stream.ReadByte()
        if ($b -lt 0) { throw 'le serveur a coupe la connexion' }
        $num = $num -bor (($b -band 0x7F) -shl $shift)
        if (($b -band 0x80) -eq 0) { return $num }
        $shift += 7
        if ($shift -gt 28) { throw 'reponse illisible' }
    }
}

# Demande sa version au serveur, comme le fait la liste Multijoueur du jeu.
function Get-ServerVersion([string]$hostName, [int]$port) {
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $iar = $client.BeginConnect($hostName, $port, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne(6000)) { throw 'pas de reponse' }
        $client.EndConnect($iar)
        $client.ReceiveTimeout = 6000
        $s = $client.GetStream()

        $data = New-Object 'System.Collections.Generic.List[byte]'
        Write-VarInt $data 0
        Write-VarInt $data 767
        $hb = [Text.Encoding]::UTF8.GetBytes($hostName)
        Write-VarInt $data $hb.Length
        $data.AddRange($hb)
        $data.Add([byte](($port -shr 8) -band 0xFF))
        $data.Add([byte]($port -band 0xFF))
        Write-VarInt $data 1

        $pkt = New-Object 'System.Collections.Generic.List[byte]'
        Write-VarInt $pkt $data.Count
        $pkt.AddRange($data)
        $pkt.Add([byte]1); $pkt.Add([byte]0)
        $arr = $pkt.ToArray()
        $s.Write($arr, 0, $arr.Length)

        [void](Read-VarInt $s)
        [void](Read-VarInt $s)
        $len = Read-VarInt $s
        $buf = New-Object byte[] $len
        $read = 0
        while ($read -lt $len) {
            $n = $s.Read($buf, $read, $len - $read)
            if ($n -le 0) { throw 'reponse coupee' }
            $read += $n
        }
        $status = [Text.Encoding]::UTF8.GetString($buf) | ConvertFrom-Json
        return [string]$status.version.name
    } finally {
        $client.Close()
    }
}

# Lit la liste des serveurs enregistres dans Minecraft (servers.dat).
function Get-SavedServers($path) {
    $bytes = [IO.File]::ReadAllBytes($path)
    $latin = [Text.Encoding]::GetEncoding(28591).GetString($bytes)
    $names = @(); $ips = @()
    foreach ($m in [regex]::Matches($latin, '\x08\x00(\x02ip|\x04name)')) {
        $p = $m.Index + $m.Length
        if ($p + 2 -gt $bytes.Length) { continue }
        $len = [int]$bytes[$p] * 256 + [int]$bytes[$p + 1]
        if ($p + 2 + $len -gt $bytes.Length) { continue }
        $val = [Text.Encoding]::UTF8.GetString($bytes, $p + 2, $len)
        if ($m.Groups[1].Value.EndsWith('ip')) { $ips += $val } else { $names += $val }
    }
    $list = @()
    for ($i = 0; $i -lt $ips.Count; $i++) {
        $n = $ips[$i]
        if ($names.Count -eq $ips.Count) { $n = $names[$i] }
        $list += [pscustomobject]@{ Name = $n; Ip = $ips[$i] }
    }
    return $list
}

try {
    Say '=== Installation de Fabric pour Minecraft ===' 'Cyan'
    Say ''

    $lp = Join-Path $mc 'launcher_profiles.json'
    if (-not (Test-Path $lp)) {
        throw "Je ne trouve pas Minecraft dans $mc. Ouvre le launcher Minecraft une fois, ferme-le, puis relance ce fichier."
    }

    # Le launcher reecrit ses profils en quittant : il doit etre ferme.
    $procs = @(Get-Process -Name 'MinecraftLauncher', 'Minecraft' -ErrorAction SilentlyContinue)
    if ($procs.Count -gt 0) {
        Say 'Je ferme le launcher Minecraft...' 'Yellow'
        $procs | Stop-Process -Force
        Start-Sleep -Seconds 2
    }

    # 1. Quel serveur ?
    $servers = @()
    $dat = Join-Path $mc 'servers.dat'
    if (Test-Path $dat) { try { $servers = @(Get-SavedServers $dat) } catch { $servers = @() } }

    $target = ''
    if ($servers.Count -gt 0) {
        Say 'Serveurs enregistres dans ton Minecraft :' 'Cyan'
        for ($i = 0; $i -lt $servers.Count; $i++) {
            Say ('  {0}) {1}   ({2})' -f ($i + 1), $servers[$i].Name, $servers[$i].Ip)
        }
        $ans = ([string](Read-Host 'Tape le numero de ton serveur Google, ou colle son adresse IP')).Trim()
        if ($ans -match '^\d+$' -and [int]$ans -ge 1 -and [int]$ans -le $servers.Count) {
            $target = $servers[[int]$ans - 1].Ip
        } else {
            $target = $ans
        }
    }
    if (-not $target) {
        Say "L'adresse se trouve sur console.cloud.google.com > Compute Engine > Instances de VM > colonne IP externe." 'Yellow'
        $target = ([string](Read-Host "Colle l'adresse IP de ton serveur")).Trim()
    }
    if (-not $target) { throw "Pas d'adresse de serveur." }

    $hostName = $target; $port = 25565
    if ($target -match '^([^:]+):(\d+)$') { $hostName = $Matches[1]; $port = [int]$Matches[2] }

    # 2. Quelle version ?
    $game = ''
    Say ''
    Say "Je demande sa version au serveur $hostName..." 'Cyan'
    try {
        $raw = Get-ServerVersion $hostName $port
        Say "Le serveur repond. Version : $raw" 'Green'
        $m = [regex]::Match($raw, '\d+\.\d+(\.\d+)?')
        if ($m.Success) { $game = $m.Value }
    } catch {
        Say "Je n'arrive pas a joindre le serveur ($($_.Exception.Message))." 'Yellow'
        Say 'Verifie que la VM est demarree sur Google Cloud et que le serveur Minecraft tourne.' 'Yellow'
    }
    if (-not $game) {
        $game = ([string](Read-Host 'Tape la version Minecraft du serveur (exemple : 1.21.4 ou 26.4)')).Trim()
    }
    if (-not $game) { throw 'Pas de version Minecraft.' }

    # 3. Fabric Loader pour cette version
    Say ''
    Say "Je cherche Fabric pour Minecraft $game..." 'Cyan'
    try { $r = Invoke-RestMethod -Uri "https://meta.fabricmc.net/v2/versions/loader/$game" -UserAgent $UA } catch { $r = @() }
    $loaders = @($r | ForEach-Object { $_ })
    if ($loaders.Count -eq 0) { throw "Fabric n'existe pas pour la version '$game'. Verifie la version du serveur." }
    $pick = @($loaders | Where-Object { $_.loader.stable })
    if ($pick.Count -eq 0) { $pick = $loaders }
    $loader = [string]$pick[0].loader.version

    $profileText = (Invoke-WebRequest -Uri "https://meta.fabricmc.net/v2/versions/loader/$game/$loader/profile/json" -UserAgent $UA -UseBasicParsing).Content
    if ($profileText -is [byte[]]) { $profileText = $Utf8.GetString($profileText) }
    $id = [string]($profileText | ConvertFrom-Json).id
    if (-not $id) { throw 'Reponse bizarre de Fabric.' }

    $vdir = Join-Path (Join-Path $mc 'versions') $id
    New-Item -ItemType Directory -Force -Path $vdir | Out-Null
    [IO.File]::WriteAllText((Join-Path $vdir "$id.json"), $profileText, $Utf8)
    $jar = Join-Path $vdir "$id.jar"
    if (-not (Test-Path $jar)) { [IO.File]::WriteAllBytes($jar, [byte[]]@()) }
    Say "Fabric Loader $loader installe." 'Green'

    # 4. Profil dans le launcher
    Copy-Item $lp "$lp.avant-fabric" -Force
    $cfg = [IO.File]::ReadAllText($lp) | ConvertFrom-Json
    if (-not $cfg.PSObject.Properties['profiles']) {
        $cfg | Add-Member -NotePropertyName 'profiles' -NotePropertyValue ([pscustomobject]@{})
    }
    $now = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ')
    $key = "fabric-loader-$game"
    $entry = [pscustomobject]@{
        name          = "Fabric $game"
        type          = 'custom'
        created       = $now
        lastUsed      = $now
        lastVersionId = $id
        icon          = 'Furnace'
    }
    if ($cfg.profiles.PSObject.Properties[$key]) {
        $cfg.profiles.$key = $entry
    } else {
        $cfg.profiles | Add-Member -NotePropertyName $key -NotePropertyValue $entry
    }
    [IO.File]::WriteAllText($lp, ($cfg | ConvertTo-Json -Depth 32), $Utf8)
    Say "Profil 'Fabric $game' ajoute au launcher." 'Green'

    # 5. Fabric API dans le dossier mods
    $mods = Join-Path $mc 'mods'
    New-Item -ItemType Directory -Force -Path $mods | Out-Null
    try {
        $q = 'loaders=' + [uri]::EscapeDataString('["fabric"]') + '&game_versions=' + [uri]::EscapeDataString('["' + $game + '"]')
        $r = Invoke-RestMethod -Uri "https://api.modrinth.com/v2/project/fabric-api/version?$q" -UserAgent $UA
        $versions = @($r | ForEach-Object { $_ })
        if ($versions.Count -eq 0) { throw "pas de Fabric API pour $game" }
        $file = @($versions[0].files | Where-Object { $_.primary })
        if ($file.Count -eq 0) { $file = @($versions[0].files) }
        $file = $file[0]
        Get-ChildItem -Path $mods -Filter 'fabric-api*.jar' | Remove-Item -Force
        Invoke-WebRequest -Uri $file.url -OutFile (Join-Path $mods $file.filename) -UserAgent $UA -UseBasicParsing
        Say "Fabric API ($($file.filename)) installe dans le dossier mods." 'Green'
    } catch {
        Say "Fabric API n'a pas pu etre telecharge ($($_.Exception.Message))." 'Yellow'
        Say "Prends-le a la main sur modrinth.com/mod/fabric-api (version $game) et mets-le dans $mods" 'Yellow'
    }

    $others = @(Get-ChildItem -Path $mods -Filter '*.jar' | Where-Object { $_.Name -notlike 'fabric-api*' })
    if ($others.Count -gt 0) {
        Say ''
        Say 'Il y avait deja ces mods dans ton dossier mods :' 'Yellow'
        $others | ForEach-Object { Say "  - $($_.Name)" 'Yellow' }
        Say "Si le jeu plante au lancement, sors-les de $mods" 'Yellow'
    }

    Say ''
    Say "C'EST BON." 'Green'
    Say "1. Ouvre le launcher Minecraft."
    Say "2. En bas a gauche du bouton JOUER, choisis 'Fabric $game'."
    Say "3. JOUER, puis Multijoueur, puis ton serveur."
    Say "Si le serveur refuse la connexion a cause de mods manquants, envoie une capture a Claude."
} catch {
    Say ''
    Say "PROBLEME : $($_.Exception.Message)" 'Red'
    Say 'Envoie une capture de cette fenetre a Claude.' 'Yellow'
}
