# ========================================
# Script de Instalação/Atualização do Zabbix Agent 2
# (baseado no script original do Zabbix Agent)
# ========================================

# Definir variáveis customizadas
$ZabbixVersion  = "7.0.22"
$ZabbixAgentDir = "C:\Zabbix"
$ConfDir        = "C:\Zabbix\conf"
$Agent2Conf     = "C:\Zabbix\conf\zabbix_agent2.conf"
$PSKPath        = "C:\Zabbix\conf\zabbix_agent.psk"
$PSKIdentity    = "ZabbixAgentData"
$PSKValue       = "9beaa986467489ff743ed2a9b69cc185019e8b86c51cad760537b5b273d85931"
$LogExecucao    = "C:\Zabbix\instalacao_agent2.log"

# Usados só se a máquina não tiver Zabbix instalado
$ZabbixServerPadrao       = "192.168.249.98,172.20.2.231"
$ZabbixServerActivePadrao = "monitor-techunique.ddns.com.br:10053;zabbixcloud.dataunique.com.br"

Start-Transcript -Path $LogExecucao -Append | Out-Null

# === 1. Ler a configuração atual do zabbix_agentd ===
$ConfAntigo = $null
foreach ($c in @("C:\Zabbix\conf\zabbix_agentd.conf", "C:\Zabbix\zabbix_agentd.conf")) {
    if (Test-Path $c) { $ConfAntigo = $c; break }
}

$Hostname     = $env:COMPUTERNAME
$Server       = $ZabbixServerPadrao
$ServerActive = $ZabbixServerActivePadrao
$TLSAccept    = "unencrypted,psk"
$Extras       = @()   # UserParameter / AllowKey / DenyKey existentes

if ($ConfAntigo) {
    Write-Host "Configuração existente encontrada: $ConfAntigo"
    foreach ($line in Get-Content $ConfAntigo) {
        if ($line -match "^\s*#" -or $line -notmatch "=") { continue }
        $chave = ($line -split "=", 2)[0].Trim()
        $valor = ($line -split "=", 2)[1].Trim()
        switch ($chave) {
            "Hostname"      { $Hostname = $valor }
            "Server"        { $Server = $valor }
            "ServerActive"  { $ServerActive = $valor }
            "TLSAccept"     { if ($valor -eq "psk") { $TLSAccept = "psk" } }
            "UserParameter" { $Extras += "UserParameter=$valor" }
            "AllowKey"      { $Extras += "AllowKey=$valor" }
            "DenyKey"       { $Extras += "DenyKey=$valor" }
        }
    }
} else {
    Write-Host "Nenhuma instalação prévia. Instalação limpa."
}

# === 2. Validação do Hostname contendo "BD" (igual ao script original) ===
if ($Hostname -match "BD") {
    Write-Host "❌ EXECUÇÃO CANCELADA! Possível HOST da Gestão do Banco de Dados: $Hostname" -ForegroundColor Red
    Stop-Transcript | Out-Null
    exit 0
}
Write-Host "✅ Hostname: $Hostname" -ForegroundColor Green

# === 3. Backup da pasta conf (nada é apagado) ===
if (Test-Path $ConfDir) {
    $Backup = "C:\Zabbix\conf_backup_" + (Get-Date -Format "yyyyMMdd_HHmmss")
    Copy-Item $ConfDir $Backup -Recurse -Force
    Write-Host "Backup de $ConfDir feito em $Backup"
} else {
    New-Item -ItemType Directory -Path $ConfDir -Force | Out-Null
}

# === 4. PSK: usa a existente; se não existir, cria a padrão ===
if (Test-Path $PSKPath) {
    Write-Host "PSK existente mantida: $PSKPath"
} else {
    $PSKValue | Set-Content -Path $PSKPath -Encoding ASCII -Force
    Write-Host "PSK padrão criada: $PSKPath"
}

# === 5. Baixar e extrair o Zabbix Agent 2 ===
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$Zip    = "zabbix_agent2-$ZabbixVersion-windows-amd64-openssl-static.zip"
$Url    = "https://cdn.zabbix.com/zabbix/binaries/stable/7.0/$ZabbixVersion/$Zip"
$ZipTmp = "$env:TEMP\$Zip"
$Tmp    = "$env:TEMP\zabbix_agent2_extract"

Write-Host "Baixando $Url ..."
Invoke-WebRequest -Uri $Url -OutFile $ZipTmp -UseBasicParsing
if (Test-Path $Tmp) { Remove-Item $Tmp -Recurse -Force }
Add-Type -AssemblyName System.IO.Compression.FileSystem
[System.IO.Compression.ZipFile]::ExtractToDirectory($ZipTmp, $Tmp)

$Exe = Get-ChildItem $Tmp -Recurse -Filter "zabbix_agent2.exe" | Select-Object -First 1
if (-not $Exe) { Write-Host "❌ zabbix_agent2.exe não encontrado no pacote" -ForegroundColor Red; exit 1 }

# === 6. Criar o zabbix_agent2.conf (o zabbix_agentd.conf antigo NÃO é alterado) ===
$Conf = @(
    "LogType=file"
    "LogFile=C:\Zabbix\zabbix_agent2.log"
    "LogFileSize=10"
    "Server=$Server"
    "ServerActive=$ServerActive"
    "Hostname=$Hostname"
    "Timeout=30"
    "Plugins.SystemRun.LogRemoteCommands=1"
    "TLSConnect=psk"
    "TLSAccept=$TLSAccept"
    "TLSPSKIdentity=$PSKIdentity"
    "TLSPSKFile=$PSKPath"
)
if (-not ($Extras -match "system.run")) { $Conf += "AllowKey=system.run[*]" }
$Conf += $Extras
[System.IO.File]::WriteAllLines($Agent2Conf, $Conf)   # UTF-8 sem BOM
Write-Host "Criado: $Agent2Conf"

# === 7. Trocar o serviço: para o antigo, instala e sobe o Agent 2 ===
Write-Host "Parando o serviço Zabbix Agent antigo..."
Stop-Service -Name "Zabbix Agent" -Force -ErrorAction SilentlyContinue

if (Get-Service "Zabbix Agent 2" -ErrorAction SilentlyContinue) {
    Stop-Service "Zabbix Agent 2" -Force -ErrorAction SilentlyContinue
    sc.exe delete "Zabbix Agent 2" | Out-Null
    Start-Sleep -Seconds 2
}
New-Item -ItemType Directory -Path "C:\Zabbix\bin" -Force | Out-Null
Copy-Item $Exe.FullName "C:\Zabbix\bin\zabbix_agent2.exe" -Force

& "C:\Zabbix\bin\zabbix_agent2.exe" -c $Agent2Conf -i
Set-Service -Name "Zabbix Agent 2" -StartupType Automatic -ErrorAction SilentlyContinue
Start-Service -Name "Zabbix Agent 2" -ErrorAction SilentlyContinue
Start-Sleep -Seconds 15

if ((Get-Service "Zabbix Agent 2" -ErrorAction SilentlyContinue).Status -eq "Running") {
    # Deu certo: remove só o SERVIÇO antigo (arquivos antigos continuam em C:\Zabbix)
    sc.exe delete "Zabbix Agent" | Out-Null
    New-NetFirewallRule -DisplayName "Allow Inbound 10050" -Direction Inbound -LocalPort 10050 -Protocol TCP -Action Allow -Profile Any -ErrorAction SilentlyContinue | Out-Null
    Write-Host "✅ Zabbix Agent 2 $ZabbixVersion instalado e rodando. Hostname: $Hostname" -ForegroundColor Green
    $resultado = 0
} else {
    # Deu errado: volta o agente antigo
    Write-Host "❌ Agent 2 não subiu (veja C:\Zabbix\zabbix_agent2.log). Voltando o Zabbix Agent antigo..." -ForegroundColor Red
    sc.exe delete "Zabbix Agent 2" | Out-Null
    Start-Service -Name "Zabbix Agent" -ErrorAction SilentlyContinue
    $resultado = 1
}

Remove-Item $ZipTmp, $Tmp -Recurse -Force -ErrorAction SilentlyContinue
Stop-Transcript | Out-Null
exit $resultado
