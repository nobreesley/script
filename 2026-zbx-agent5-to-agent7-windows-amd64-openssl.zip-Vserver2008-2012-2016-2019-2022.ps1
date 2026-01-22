# ========================================
# Script de Instalação/Atualização do Zabbix Agent
# ========================================

# Definir variáveis customizadas
$ZabbixVersion = "7.0.21"
$ZabbixAgentDir = "C:\Zabbix"

# === Validação do Hostname contendo "BD" ===
Write-Host "Verificando instalação prévia do Zabbix..."
$possiblePaths = @(
    "C:\Zabbix\zabbix_agentd.conf",
    "C:\Zabbix\zabbix_agent2.conf",
    "C:\Zabbix\conf\zabbix_agentd.conf",
    "C:\Zabbix\conf\zabbix_agent2.conf"
)

$existingConfigFound = $false
$currentHostname = $null

foreach ($configPath in $possiblePaths) {
    if (Test-Path $configPath) {
        $existingConfigFound = $true
        Write-Host "Encontrado arquivo de configuração existente: $configPath"
        
        $lines = Get-Content $configPath
        foreach ($line in $lines) {
            if ($line -like "Hostname=*" -and $line -notmatch "^\s*#") {
                $hostnameValue = ($line -replace "^\s*Hostname=", "").Trim()
                
                if ($hostnameValue -match "BD") {
                    Write-Host "❌ EXECUÇÃO CANCELADA!" -ForegroundColor Red
                    Write-Host "Possível HOST da Gestão do Banco de Dados detectado: $hostnameValue" -ForegroundColor Yellow
                    Write-Host "Interrompendo execução por segurança." -ForegroundColor Yellow
                    Start-Sleep -Seconds 120
                    exit 0
                } else {
                    Write-Host "✅ Hostname válido encontrado: $hostnameValue" -ForegroundColor Green
                    $currentHostname = $hostnameValue
                }
                break
            }
        }
        break
    }
}

# Se não encontrou configuração existente, é uma instalação nova
if (-not $existingConfigFound) {
    Write-Host "⚠ Nenhuma instalação prévia detectada. Iniciando instalação limpa..." -ForegroundColor Cyan
    # Usa o hostname da máquina Windows
    $currentHostname = $env:COMPUTERNAME
    Write-Host "✅ Hostname que será usado: $currentHostname" -ForegroundColor Green
} else {
    Write-Host "Atualização de instalação existente." -ForegroundColor Cyan
}

# === Script de Instalação/Atualização ===

# Parar o serviço do Zabbix Agent (se existir)
Write-Host "Parando serviço Zabbix Agent (se existir)..."
Stop-Service -Name "Zabbix Agent" -Force -ErrorAction SilentlyContinue

# Remover o serviço do Zabbix Agent (se existir)
Write-Host "Removendo serviço anterior..."
sc.exe delete "Zabbix Agent" | Out-Null

# Variáveis adicionais
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ZabbixServerIpCloud = "172.20.2.231"
$ZabbixServerIpLocal = "192.168.249.98"
$ZabbixServerDominioCloud = "zabbixcloud.dataunique.com.br"
$ZabbixServerDominioLocal = "monitor-techunique.ddns.com.br"
$PORT = "10053"
$ZabbixTIMEOUT = "30"

# URL do agente
$ZabbixAgentZip = "zabbix_agent-$ZabbixVersion-windows-amd64-openssl.zip"
$ZabbixDownloadURL = "https://cdn.zabbix.com/zabbix/binaries/stable/7.0/$ZabbixVersion/$ZabbixAgentZip"

# Função para extrair ZIP
function Extract-ZipFile {
    param (
        [string]$ZipFile,
        [string]$Destination
    )
    
    if (-not (Test-Path $Destination)) {
        New-Item -ItemType Directory -Path $Destination | Out-Null
    }

    $shell = New-Object -ComObject Shell.Application
    $zip = $shell.NameSpace($ZipFile)
    $target = $shell.NameSpace($Destination)
    $target.CopyHere($zip.Items(), 0x10)
}

# Função para baixar o Zabbix Agent
function Download-ZabbixAgent {
    if (-Not (Test-Path -Path $ZabbixAgentDir)) {
        New-Item -Path $ZabbixAgentDir -ItemType Directory | Out-Null
    }

    Write-Host "Baixando o Zabbix Agent $ZabbixVersion..."
    Invoke-WebRequest -Uri $ZabbixDownloadURL -OutFile "$env:TEMP\$ZabbixAgentZip"
    
    Write-Host "Descompactando o Zabbix Agent..."
    Extract-ZipFile -ZipFile "$env:TEMP\$ZabbixAgentZip" -Destination $ZabbixAgentDir
}

# Função para configurar o Zabbix Agent
function Configure-ZabbixAgent {
    # Procura pelo arquivo de configuração após a extração
    $possibleConfigs = @(
        "$ZabbixAgentDir\zabbix_agentd.conf",
        "$ZabbixAgentDir\zabbix_agent2.conf",
        "$ZabbixAgentDir\conf\zabbix_agentd.conf",
        "$ZabbixAgentDir\conf\zabbix_agent2.conf"
    )

    $ZabbixConfig = $null
    foreach ($config in $possibleConfigs) {
        if (Test-Path $config) {
            $ZabbixConfig = $config
            Write-Host "Configurando arquivo: $ZabbixConfig"
            break
        }
    }

    if (-not $ZabbixConfig) {
        Write-Error "Arquivo de configuração não encontrado após extração!"
        exit 1
    }

    # Configurar Hostname
    (Get-Content $ZabbixConfig) -replace "Hostname=.*", "Hostname=$currentHostname" |
    Set-Content $ZabbixConfig

    # Configurar ServerActive
    (Get-Content $ZabbixConfig) -replace 'ServerActive=127.0.0.1', "ServerActive=${ZabbixServerDominioLocal}:${PORT};${ZabbixServerDominioCloud}" |
    Set-Content $ZabbixConfig

    # Configurar Timeout
    (Get-Content $ZabbixConfig) -replace '#\s*Timeout=3', "Timeout=$ZabbixTIMEOUT" |
    Set-Content $ZabbixConfig

    # Configurar AllowKey e LogRemoteCommands
    (Get-Content $ZabbixConfig) | 
        ForEach-Object { 
            $_ -replace '#\s+1\s-\sAllowKey', 'AllowKey' `
               -replace '#\s+LogRemoteCommands=0', 'LogRemoteCommands=1'
        } | Set-Content $ZabbixConfig

    return $ZabbixConfig
}

# Função para configurar TLS-PSK no Zabbix Agent
function Configure-ZabbixTLS {
    param([string]$ConfigPath)
    
    # Garante diretório e PSK
    $PSKPath = "C:\Zabbix\conf\zabbix_agent.psk"
    if (-not (Test-Path "C:\Zabbix\conf")) {
        New-Item -ItemType Directory -Path "C:\Zabbix\conf" -Force | Out-Null
    }
    
    "9beaa986467489ff743ed2a9b69cc185019e8b86c51cad760537b5b273d85931" | 
        Set-Content -Path $PSKPath -Encoding ASCII -Force

    # Altera ou adiciona diretivas no conf
    (Get-Content $ConfigPath) -replace '^\s*#?\s*TLSConnect=.*', "TLSConnect=psk" |
        Set-Content $ConfigPath
    (Get-Content $ConfigPath) -replace '^\s*#?\s*TLSAccept=.*', "TLSAccept=psk" |
        Set-Content $ConfigPath
    (Get-Content $ConfigPath) -replace '^\s*#?\s*TLSPSKIdentity=.*', "TLSPSKIdentity=ZabbixAgentData" |
        Set-Content $ConfigPath
    (Get-Content $ConfigPath) -replace '^\s*#?\s*TLSPSKFile=.*', "TLSPSKFile=$PSKPath" |
        Set-Content $ConfigPath
}

# Função para instalar o Zabbix Agent como serviço
function Install-ZabbixAgentService {
    param([string]$ConfigPath)
    
    Write-Host "Instalando o Zabbix Agent como serviço..."
    Start-Process -FilePath "$ZabbixAgentDir\bin\zabbix_agentd.exe" -ArgumentList "-c `"$ConfigPath`" -i" -Wait
    Write-Host "Serviço Zabbix Agent instalado."
}

# Função para iniciar o serviço
function Start-ZabbixAgentService {
    Write-Host "Iniciando o serviço Zabbix Agent..."
    Start-Service -Name "Zabbix Agent"
    Set-Service -Name "Zabbix Agent" -StartupType Automatic
    Write-Host "Serviço Zabbix Agent iniciado e configurado para iniciar automaticamente."
}

# === EXECUÇÃO PRINCIPAL ===
try {
    # Liberar Port de Inbound 10050
    Write-Host "Configurando firewall..."
    New-NetFirewallRule -DisplayName "Allow Inbound 10050" -Direction Inbound -LocalPort 10050 -Protocol TCP -Action Allow -Profile Any -ErrorAction SilentlyContinue

    # Baixar e extrair
    Download-ZabbixAgent
    
    # Configurar
    $finalConfigPath = Configure-ZabbixAgent
    Configure-ZabbixTLS -ConfigPath $finalConfigPath
    
    # Instalar e iniciar
    Install-ZabbixAgentService -ConfigPath $finalConfigPath
    Start-ZabbixAgentService

    Write-Host "`n✅ Instalação do Zabbix Agent versão $ZabbixVersion concluída com sucesso!" -ForegroundColor Green
    Write-Host "Hostname configurado: $currentHostname" -ForegroundColor Cyan
}
catch {
    Write-Host "`n❌ ERRO durante a instalação:" -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
}