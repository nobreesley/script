# ========================================
# Script de Instalação/Atualização do Zabbix Agent 2
# ========================================
# Uso manual:  powershell -ExecutionPolicy Bypass -File .\Instalar-ZabbixAgent2.ps1 -PSK <chave>
# A chave PSK NÃO fica gravada neste arquivo (ele fica num repositório público no GitHub).
# Ela é passada pelo comando da ação do Zabbix ou digitada na execução manual.

param(
    [string]$PSK = ""
)

# Definir variáveis customizadas
$ZabbixVersion = "7.0.30"
$ZabbixAgentDir = "C:\Zabbix"
$ZabbixConfig = "C:\Zabbix\conf\zabbix_agent2.conf"
$PSKPath = "C:\Zabbix\conf\zabbix_agent.psk"
$PSKIdentity = "ZabbixAgentData"

if (-not (Test-Path $ZabbixAgentDir)) { New-Item -ItemType Directory -Path $ZabbixAgentDir -Force | Out-Null }
Start-Transcript -Path "$ZabbixAgentDir\instalacao_agent2.log" -Append | Out-Null

# === Validação do Hostname contendo "BD" ===
Write-Host "Verificando instalação prévia do Zabbix..."
$possiblePaths = @(
    "C:\Zabbix\zabbix_agentd.conf",
    "C:\Zabbix\conf\zabbix_agentd.conf",
    "C:\Zabbix\zabbix_agent2.conf",
    "C:\Zabbix\conf\zabbix_agent2.conf"
)

$existingConfigFound = $false
$currentHostname = $null
$currentServer = $null
$currentServerActive = $null
$currentTLSAccept = $null
$currentUserParameters = @()

foreach ($configPath in $possiblePaths) {
    if (Test-Path $configPath) {
        $existingConfigFound = $true
        Write-Host "Encontrado arquivo de configuração existente: $configPath"

        $lines = Get-Content $configPath
        foreach ($line in $lines) {
            if ($line -match "^\s*#") { continue }
            if ($line -match "^\s*Hostname=(.*)")      { $currentHostname = $Matches[1].Trim() }
            if ($line -match "^\s*Server=(.*)")        { $currentServer = $Matches[1].Trim() }
            if ($line -match "^\s*ServerActive=(.*)")  { $currentServerActive = $Matches[1].Trim() }
            if ($line -match "^\s*TLSAccept=(.*)")     { $currentTLSAccept = $Matches[1].Trim() }
            if ($line -match "^\s*UserParameter=")     { $currentUserParameters += $line.Trim() }
        }

        if ($currentHostname -match "BD") {
            Write-Host "❌ EXECUÇÃO CANCELADA!" -ForegroundColor Red
            Write-Host "Possível HOST da Gestão do Banco de Dados detectado: $currentHostname" -ForegroundColor Yellow
            Write-Host "Interrompendo execução por segurança." -ForegroundColor Yellow
            Stop-Transcript | Out-Null
            Start-Sleep -Seconds 120
            exit 0
        }
        if ($currentHostname) {
            Write-Host "✅ Hostname válido encontrado: $currentHostname" -ForegroundColor Green
        }
        break
    }
}

# Se não encontrou configuração existente, é uma instalação nova
if (-not $existingConfigFound -or -not $currentHostname) {
    Write-Host "⚠ Nenhuma instalação prévia detectada. Iniciando instalação limpa..." -ForegroundColor Cyan
    # Usa o hostname da máquina Windows
    $currentHostname = $env:COMPUTERNAME
    Write-Host "✅ Hostname que será usado: $currentHostname" -ForegroundColor Green
} else {
    Write-Host "Atualização de instalação existente." -ForegroundColor Cyan
}

# Variáveis adicionais
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ZabbixServerIpCloud = "172.20.2.231"
$ZabbixServerIpLocal = "192.168.249.98"
$ZabbixTIMEOUT = "30"

# Server: mantém o do host; instalação nova usa os IPs padrão
if (-not $currentServer) { $currentServer = "$ZabbixServerIpLocal,$ZabbixServerIpCloud" }

# ServerActive: padrão 127.0.0.1 (não usamos checks ativos).
# Exceção de segurança: se o host tem Server=127.0.0.1 ele só conversa pelo ServerActive;
# nesse caso o ServerActive atual é mantido para o host não ficar sem comunicação.
$ServerActive = "127.0.0.1"
if ($currentServer -eq "127.0.0.1" -and $currentServerActive -and $currentServerActive -ne "127.0.0.1") {
    $ServerActive = $currentServerActive
    Write-Host "⚠ Host com Server=127.0.0.1 usa ServerActive=$currentServerActive. Mantido para não perder comunicação." -ForegroundColor Yellow
}

# TLSAccept: quem já usa PSK continua só PSK; quem não usa aceita os dois até a PSK ser ativada no frontend
if ($currentTLSAccept -eq "psk") { $TLSAccept = "psk" } else { $TLSAccept = "unencrypted,psk" }

# URL do agente
$ZabbixAgentZip = "zabbix_agent2-$ZabbixVersion-windows-amd64-openssl-static.zip"
$ZabbixDownloadURL = "https://cdn.zabbix.com/zabbix/binaries/stable/7.0/$ZabbixVersion/$ZabbixAgentZip"

# Função para extrair ZIP
# Extrai numa pasta temporária e copia para C:\Zabbix:
#  - bin: sobrescreve (só o zabbix_agent2.exe; o zabbix_agentd.exe antigo fica)
#  - conf: só copia o que NÃO existe (zabbix_agentd.conf e .psk nunca são tocados)
function Extract-ZipFile {
    param (
        [string]$ZipFile,
        [string]$Destination
    )

    $tmp = "$env:TEMP\zabbix_agent2_extract"
    if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::ExtractToDirectory($ZipFile, $tmp)

    Get-ChildItem $tmp -Recurse | Where-Object { -not $_.PSIsContainer } | ForEach-Object {
        $relativo = $_.FullName.Substring($tmp.Length).TrimStart('\')
        $destino = Join-Path $Destination $relativo
        $pasta = Split-Path $destino -Parent
        if (-not (Test-Path $pasta)) { New-Item -ItemType Directory -Path $pasta -Force | Out-Null }
        if ($relativo -like "bin\*" -or -not (Test-Path $destino)) {
            Copy-Item $_.FullName $destino -Force
        }
    }
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

# Função para baixar o Zabbix Agent 2
function Download-ZabbixAgent {
    if (-Not (Test-Path -Path $ZabbixAgentDir)) {
        New-Item -Path $ZabbixAgentDir -ItemType Directory | Out-Null
    }

    # Se o Agent 2 já existir (reexecução), para antes de trocar o executável
    Stop-Service -Name "Zabbix Agent 2" -Force -ErrorAction SilentlyContinue

    Write-Host "Baixando o Zabbix Agent 2 $ZabbixVersion..."
    Invoke-WebRequest -Uri $ZabbixDownloadURL -OutFile "$env:TEMP\$ZabbixAgentZip" -UseBasicParsing

    Write-Host "Descompactando o Zabbix Agent 2..."
    Extract-ZipFile -ZipFile "$env:TEMP\$ZabbixAgentZip" -Destination $ZabbixAgentDir
    Remove-Item "$env:TEMP\$ZabbixAgentZip" -Force -ErrorAction SilentlyContinue
}

# Função auxiliar: define um parâmetro no conf (remove a linha ativa antiga e grava a nova no final)
function Set-ZabbixParam {
    param([string]$Name, [string]$Value)
    $linhas = @(Get-Content $ZabbixConfig | Where-Object { $_ -notmatch "^\s*$([regex]::Escape($Name))\s*=" })
    $linhas += "$Name=$Value"
    [System.IO.File]::WriteAllLines($ZabbixConfig, [string[]]$linhas)   # UTF-8 sem BOM
}

# Função para configurar o Zabbix Agent 2
function Configure-ZabbixAgent {
    if (-not (Test-Path $ZabbixConfig)) {
        Write-Error "Arquivo de configuração não encontrado após extração!"
        exit 1
    }
    Write-Host "Configurando arquivo: $ZabbixConfig"

    Set-ZabbixParam "LogFile" "$ZabbixAgentDir\zabbix_agent2.log"
    Set-ZabbixParam "Hostname" $currentHostname
    Set-ZabbixParam "Server" $currentServer
    Set-ZabbixParam "ServerActive" $ServerActive
    Set-ZabbixParam "Timeout" $ZabbixTIMEOUT

    # AllowKey e LogRemoteCommands (no Agent 2 o nome mudou para Plugins.SystemRun.LogRemoteCommands)
    Set-ZabbixParam "AllowKey" "system.run[*]"
    Set-ZabbixParam "Plugins.SystemRun.LogRemoteCommands" "1"

    # UserParameters que existiam no agente antigo
    if ($currentUserParameters.Count -gt 0) {
        $atuais = Get-Content $ZabbixConfig
        $novos = @($currentUserParameters | Where-Object { $atuais -notcontains $_ })
        if ($novos.Count -gt 0) {
            [System.IO.File]::WriteAllLines($ZabbixConfig, [string[]](@($atuais) + $novos))
            Write-Host "UserParameters copiados: $($novos.Count)"
        }
    }

    return $ZabbixConfig
}

# Função para configurar TLS-PSK no Zabbix Agent 2
function Configure-ZabbixTLS {
    param([string]$ConfigPath)

    # PSK: se o arquivo já existe, é mantido como está. Se não existe, cria com a chave informada.
    if (Test-Path $PSKPath) {
        Write-Host "Arquivo PSK existente mantido: $PSKPath"
    } elseif ($PSK) {
        $PSK | Set-Content -Path $PSKPath -Encoding ASCII -Force
        Write-Host "Arquivo PSK criado: $PSKPath"
    } else {
        throw "Host sem arquivo PSK e nenhuma chave informada. Execute com -PSK <chave>."
    }

    Set-ZabbixParam "TLSConnect" "psk"
    Set-ZabbixParam "TLSAccept" $TLSAccept
    Set-ZabbixParam "TLSPSKIdentity" $PSKIdentity
    Set-ZabbixParam "TLSPSKFile" $PSKPath
}

# Função para instalar o Zabbix Agent 2 como serviço
function Install-ZabbixAgentService {
    param([string]$ConfigPath)

    # Parar o serviço do Zabbix Agent antigo (o serviço só é removido depois que o Agent 2 subir)
    Write-Host "Parando serviço Zabbix Agent (se existir)..."
    Stop-Service -Name "Zabbix Agent" -Force -ErrorAction SilentlyContinue

    # Remove um Agent 2 de execução anterior, se existir
    if (Get-Service -Name "Zabbix Agent 2" -ErrorAction SilentlyContinue) {
        sc.exe delete "Zabbix Agent 2" | Out-Null
        Start-Sleep -Seconds 2
    }

    Write-Host "Instalando o Zabbix Agent 2 como serviço..."
    Start-Process -FilePath "$ZabbixAgentDir\bin\zabbix_agent2.exe" -ArgumentList "-c `"$ConfigPath`" -i" -Wait -NoNewWindow
    Write-Host "Serviço Zabbix Agent 2 instalado."
}

# Função para iniciar o serviço
function Start-ZabbixAgentService {
    Write-Host "Iniciando o serviço Zabbix Agent 2..."
    Set-Service -Name "Zabbix Agent 2" -StartupType Automatic
    Start-Service -Name "Zabbix Agent 2" -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 15

    if ((Get-Service -Name "Zabbix Agent 2" -ErrorAction SilentlyContinue).Status -eq "Running") {
        # Deu certo: remove só o SERVIÇO antigo (arquivos antigos continuam em C:\Zabbix)
        Write-Host "Removendo serviço Zabbix Agent antigo..."
        sc.exe delete "Zabbix Agent" | Out-Null
        Write-Host "Serviço Zabbix Agent 2 iniciado e configurado para iniciar automaticamente."
    } else {
        # Deu errado: volta o agente antigo
        Write-Host "Agent 2 não subiu. Voltando o Zabbix Agent antigo..." -ForegroundColor Yellow
        Stop-Service -Name "Zabbix Agent 2" -Force -ErrorAction SilentlyContinue
        sc.exe delete "Zabbix Agent 2" | Out-Null
        Start-Service -Name "Zabbix Agent" -ErrorAction SilentlyContinue
        throw "Zabbix Agent 2 não iniciou. Veja $ZabbixAgentDir\zabbix_agent2.log. Agente antigo religado."
    }
}

# === EXECUÇÃO PRINCIPAL ===
try {
    # Liberar Port de Inbound 10050
    Write-Host "Configurando firewall..."
    try {
        New-NetFirewallRule -DisplayName "Allow Inbound 10050" -Direction Inbound -LocalPort 10050 -Protocol TCP -Action Allow -Profile Any -ErrorAction Stop | Out-Null
    } catch {
        netsh advfirewall firewall add rule name="Allow Inbound 10050" dir=in action=allow protocol=TCP localport=10050 | Out-Null
    }

    # Baixar e extrair
    Download-ZabbixAgent

    # Configurar
    $finalConfigPath = Configure-ZabbixAgent
    Configure-ZabbixTLS -ConfigPath $finalConfigPath

    # Instalar e iniciar
    Install-ZabbixAgentService -ConfigPath $finalConfigPath
    Start-ZabbixAgentService

    Write-Host "`n✅ Instalação do Zabbix Agent 2 versão $ZabbixVersion concluída com sucesso!" -ForegroundColor Green
    Write-Host "Hostname configurado: $currentHostname" -ForegroundColor Cyan
    Stop-Transcript | Out-Null
}
catch {
    Write-Host "`n❌ ERRO durante a instalação:" -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    Stop-Transcript | Out-Null
    exit 1
}
