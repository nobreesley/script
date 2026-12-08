# ========================================
# Script de Instalação/Atualização do Zabbix Agent 2
# ========================================
# Uso manual:  powershell -ExecutionPolicy Bypass -File .\Instalar-ZabbixAgent2.ps1
# A chave PSK padrão está abaixo. Ela só é gravada se o host ainda não tiver o arquivo .psk
# (arquivo .psk existente é mantido como está).

param(
    [string]$PSK = "9beaa986467489ff743ed2a9b69cc185019e8b86c51cad760537b5b273d85931"
)

# Definir variáveis customizadas
$ZabbixVersion = "7.0.32"
$ZabbixAgentDir = "C:\Zabbix"
$ZabbixConfig = "C:\Zabbix\conf\zabbix_agent2.conf"
$PSKPath = "C:\Zabbix\conf\zabbix_agent.psk"
$Data = Get-Date -Format "yyyyMMdd_HHmmss"

if (-not (Test-Path $ZabbixAgentDir)) { New-Item -ItemType Directory -Path $ZabbixAgentDir -Force | Out-Null }
Start-Transcript -Path "$ZabbixAgentDir\instalacao_agent2.log" -Append | Out-Null

# === Validação do Hostname contendo "BD" ===
Write-Host "Verificando instalação prévia do Zabbix..."
$possiblePaths = @(
    "C:\Zabbix\zabbix_agentd.conf",
    "C:\Zabbix\zabbix_agent2.conf",
    "C:\Zabbix\conf\zabbix_agentd.conf",
    "C:\Zabbix\conf\zabbix_agent2.conf"
)

$existingConfigFound = $false
$existingConfigPath = $null
$currentHostname = $null

foreach ($configPath in $possiblePaths) {
    if (Test-Path $configPath) {
        $existingConfigFound = $true
        $existingConfigPath = $configPath
        Write-Host "Encontrado arquivo de configuração existente: $configPath"

        $lines = Get-Content $configPath
        foreach ($line in $lines) {
            if ($line -like "Hostname=*" -and $line -notmatch "^\s*#") {
                $hostnameValue = ($line -replace "^\s*Hostname=", "").Trim()

                if ($hostnameValue -match "BD") {
                    Write-Host "❌ EXECUÇÃO CANCELADA!" -ForegroundColor Red
                    Write-Host "Possível HOST da Gestão do Banco de Dados detectado: $hostnameValue" -ForegroundColor Yellow
                    Write-Host "Interrompendo execução por segurança." -ForegroundColor Yellow
                    Stop-Transcript | Out-Null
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
#$ZabbixServerIpCloud = "172.20.2.231"
#$ZabbixServerIpLocal = "192.168.249.98"
$ZabbixServerDominioCloud = "zabbixcloud.dataunique.com.br"
$ZabbixServerDominioLocal = "monitor-techunique.ddns.com.br"
$ZabbixServerDominioOci = "zabbixoci.dataunique.com.br"
$PORT = "10053"
$ZabbixTIMEOUT = "30"

# UserParameters do agente antigo (se houver) são levados para o Agent 2
$oldUserParameters = @()
if ($existingConfigPath) {
    foreach ($line in Get-Content $existingConfigPath) {
        if ($line -match "^\s*UserParameter=") { $oldUserParameters += $line.Trim() }
    }
}

# URL do agente
$ZabbixAgentZip = "zabbix_agent2-$ZabbixVersion-windows-amd64-openssl-static.zip"
$ZabbixDownloadURL = "https://cdn.zabbix.com/zabbix/binaries/stable/7.0/$ZabbixVersion/$ZabbixAgentZip"

# Função para extrair ZIP
# Extrai numa pasta temporária e procura os arquivos pelo NOME (não depende da estrutura do pacote):
#  - zabbix_agent2.exe             -> C:\Zabbix\bin\zabbix_agent2.exe
#  - zabbix_agent2*.conf (nativo)  -> C:\Zabbix\conf\zabbix_agent2.conf (o anterior, se existir, vira .bak)
#  - pasta zabbix_agent2.d         -> C:\Zabbix\conf\zabbix_agent2.d (só copia o que não existir)
#  - zabbix_agentd.conf e zabbix_agent.psk nunca são tocados
function Extract-ZipFile {
    param (
        [string]$ZipFile,
        [string]$Destination
    )

    $tmp = "$env:TEMP\zabbix_agent2_extract"
    if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::ExtractToDirectory($ZipFile, $tmp)

    Write-Host "Conteúdo do pacote:"
    Get-ChildItem $tmp -Recurse | Where-Object { -not $_.PSIsContainer } | ForEach-Object {
        Write-Host ("   " + $_.FullName.Substring($tmp.Length))
    }

    $exe = Get-ChildItem $tmp -Recurse -Filter "zabbix_agent2.exe" | Select-Object -First 1
    $conf = Get-ChildItem $tmp -Recurse -Filter "zabbix_agent2*.conf" |
        Where-Object { -not $_.PSIsContainer -and $_.FullName -notmatch "\\zabbix_agent2\.d\\" } |
        Select-Object -First 1
    $plugins = Get-ChildItem $tmp -Recurse | Where-Object { $_.PSIsContainer -and $_.Name -eq "zabbix_agent2.d" } |
        Select-Object -First 1

    if (-not $exe)  { throw "zabbix_agent2.exe não encontrado no pacote baixado." }
    if (-not $conf) { throw "Arquivo .conf do Agent 2 não encontrado no pacote baixado." }

    # Executável
    if (-not (Test-Path "$Destination\bin")) { New-Item -ItemType Directory -Path "$Destination\bin" -Force | Out-Null }
    Copy-Item $exe.FullName "$Destination\bin\zabbix_agent2.exe" -Force
    Write-Host "Copiado: $($exe.Name) -> $Destination\bin\zabbix_agent2.exe"

    # Conf nativo
    if (-not (Test-Path "$Destination\conf")) { New-Item -ItemType Directory -Path "$Destination\conf" -Force | Out-Null }
    if (Test-Path $ZabbixConfig) {
        $script:BackupAgent2Conf = "$ZabbixConfig.bak_$Data"
        Copy-Item $ZabbixConfig $script:BackupAgent2Conf -Force
        Write-Host "zabbix_agent2.conf anterior salvo em $script:BackupAgent2Conf"
    }
    Copy-Item $conf.FullName $ZabbixConfig -Force
    Write-Host "Copiado: $($conf.Name) -> $ZabbixConfig"

    # Pasta de plugins (usada pelo Include do conf nativo)
    if ($plugins) {
        Get-ChildItem $plugins.FullName -Recurse | Where-Object { -not $_.PSIsContainer } | ForEach-Object {
            $relativo = $_.FullName.Substring($plugins.FullName.Length).TrimStart('\')
            $destino = Join-Path "$Destination\conf\zabbix_agent2.d" $relativo
            $pasta = Split-Path $destino -Parent
            if (-not (Test-Path $pasta)) { New-Item -ItemType Directory -Path $pasta -Force | Out-Null }
            if (-not (Test-Path $destino)) { Copy-Item $_.FullName $destino -Force }
        }
        Write-Host "Plugins copiados para $Destination\conf\zabbix_agent2.d"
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

# Função que ajusta um parâmetro NA LINHA NATIVA do conf:
#  1) se já existe a linha ativa (ex.: "ServerActive=127.0.0.1") -> troca o valor nela
#  2) senão, troca a linha padrão comentada do bloco "### Option: <nome>" (ex.: "# Timeout=3")
#  3) se o bloco não tem linha padrão (ex.: AllowKey) -> grava logo abaixo dos comentários do bloco
function Set-ZabbixParam {
    param([string]$ConfigPath, [string]$Name, [string]$Value)

    $lines = New-Object System.Collections.ArrayList
    foreach ($l in (Get-Content $ConfigPath)) { [void]$lines.Add($l) }
    $n = [regex]::Escape($Name)
    $novaLinha = "$Name=$Value"

    $ativa = -1
    for ($i = 0; $i -lt $lines.Count; $i++) {
        if ($lines[$i] -match "^\s*$n\s*=") { $ativa = $i; break }
    }

    if ($ativa -ge 0) {
        $lines[$ativa] = $novaLinha
    } else {
        $bloco = -1
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match "^###\s*Option:\s*$n\s*$") { $bloco = $i; break }
        }
        if ($bloco -ge 0) {
            $fim = $bloco + 1
            while ($fim -lt $lines.Count -and $lines[$fim] -match "^\s*#") { $fim++ }
            $padrao = -1
            for ($i = $bloco + 1; $i -lt $fim; $i++) {
                if ($lines[$i] -match "^#\s*$n=" -and $lines[$i - 1] -match "^#\s*Default") { $padrao = $i }
            }
            if ($padrao -ge 0) { $lines[$padrao] = $novaLinha } else { $lines.Insert($fim, $novaLinha) }
        } else {
            [void]$lines.Add($novaLinha)
        }
    }

    $lines | Set-Content $ConfigPath
}

# Função para configurar o Zabbix Agent 2
function Configure-ZabbixAgent {
    if (-not (Test-Path $ZabbixConfig)) {
        Write-Error "Arquivo de configuração não encontrado após extração!"
        exit 1
    }
    Write-Host "Configurando arquivo: $ZabbixConfig"

    # Configurar Hostname
    Set-ZabbixParam $ZabbixConfig "Hostname" $currentHostname

    # Configurar ServerActive (Server fica o nativo do pacote)
    Set-ZabbixParam $ZabbixConfig "ServerActive" "${ZabbixServerDominioLocal}:${PORT};${ZabbixServerDominioCloud};${ZabbixServerDominioOci}"

    # Configurar Timeout
    Set-ZabbixParam $ZabbixConfig "Timeout" $ZabbixTIMEOUT

    # Configurar AllowKey e LogRemoteCommands (no Agent 2: Plugins.SystemRun.LogRemoteCommands)
    Set-ZabbixParam $ZabbixConfig "AllowKey" "system.run[*]"
    Set-ZabbixParam $ZabbixConfig "Plugins.SystemRun.LogRemoteCommands" "1"

    # Include apontando para pasta inexistente impede o Agent 2 de subir: comenta a linha
    $confDir = Split-Path $ZabbixConfig -Parent
    $linhasConf = @(Get-Content $ZabbixConfig)
    $alterou = $false
    for ($i = 0; $i -lt $linhasConf.Count; $i++) {
        if ($linhasConf[$i] -match "^\s*Include\s*=\s*(.+)$") {
            $inc = $Matches[1].Trim()
            if (-not [System.IO.Path]::IsPathRooted($inc)) { $inc = Join-Path $confDir $inc }
            $pastaInc = if ($inc -match "\*") { Split-Path $inc -Parent } else { $inc }
            if (-not (Test-Path $pastaInc)) {
                Write-Host "Include sem pasta correspondente, comentado: $($linhasConf[$i])" -ForegroundColor Yellow
                $linhasConf[$i] = "# " + $linhasConf[$i]
                $alterou = $true
            }
        }
    }
    if ($alterou) { $linhasConf | Set-Content $ZabbixConfig }

    # UserParameters do agente antigo (se houver), no bloco UserParameter
    if ($oldUserParameters.Count -gt 0) {
        $lines = New-Object System.Collections.ArrayList
        foreach ($l in (Get-Content $ZabbixConfig)) { [void]$lines.Add($l) }
        $bloco = -1
        for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match "^###\s*Option:\s*UserParameter\s*$") { $bloco = $i; break } }
        $pos = $lines.Count
        if ($bloco -ge 0) { $pos = $bloco + 1; while ($pos -lt $lines.Count -and $lines[$pos] -match "^\s*#") { $pos++ } }
        foreach ($up in $oldUserParameters) {
            if ($lines -notcontains $up) { $lines.Insert($pos, $up); $pos++ }
        }
        $lines | Set-Content $ZabbixConfig
        Write-Host "UserParameters copiados do agente antigo: $($oldUserParameters.Count)"
    }

    return $ZabbixConfig
}

# Função para configurar TLS-PSK no Zabbix Agent 2
function Configure-ZabbixTLS {
    param([string]$ConfigPath)

    # Garante diretório e PSK (arquivo existente é mantido como está)
    if (-not (Test-Path "C:\Zabbix\conf")) {
        New-Item -ItemType Directory -Path "C:\Zabbix\conf" -Force | Out-Null
    }
    if (Test-Path $PSKPath) {
        Write-Host "Arquivo PSK existente mantido: $PSKPath"
    } elseif ($PSK) {
        $PSK | Set-Content -Path $PSKPath -Encoding ASCII -Force
        Write-Host "Arquivo PSK criado: $PSKPath"
    } else {
        throw "Host sem arquivo PSK e nenhuma chave informada. Execute com -PSK <chave>."
    }

    # Altera as diretivas na linha nativa do conf
    Set-ZabbixParam $ConfigPath "TLSConnect" "psk"
    Set-ZabbixParam $ConfigPath "TLSAccept" "psk"
    Set-ZabbixParam $ConfigPath "TLSPSKIdentity" "ZabbixAgentData"
    Set-ZabbixParam $ConfigPath "TLSPSKFile" $PSKPath
}

# Função auxiliar: executa o zabbix_agent2.exe e devolve tudo o que ele escreveu na tela
function Invoke-ZabbixAgent2 {
    param([string[]]$Argumentos)
    $anterior = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    $saida = & "$ZabbixAgentDir\bin\zabbix_agent2.exe" @Argumentos 2>&1 | ForEach-Object { "$_" }
    $ErrorActionPreference = $anterior
    return @($saida)
}

# Função para remover o serviço Zabbix Agent 2 por completo
# (o "sc delete" sozinho deixa para trás a chave do log de eventos, e aí o "-i" falha com
#  "...EventLog\Application\Zabbix Agent 2 registry key already exists")
function Remove-ZabbixAgent2Service {
    if (Get-Service -Name "Zabbix Agent 2" -ErrorAction SilentlyContinue) {
        Stop-Service -Name "Zabbix Agent 2" -Force -ErrorAction SilentlyContinue
        Invoke-ZabbixAgent2 @("-c", $ZabbixConfig, "-d") | ForEach-Object { Write-Host "   $_" }
        if (Get-Service -Name "Zabbix Agent 2" -ErrorAction SilentlyContinue) {
            sc.exe delete "Zabbix Agent 2" | Out-Null
        }
        Start-Sleep -Seconds 2
    }
    $chaveEventLog = "HKLM:\SYSTEM\CurrentControlSet\Services\EventLog\Application\Zabbix Agent 2"
    if (Test-Path $chaveEventLog) {
        Remove-Item $chaveEventLog -Recurse -Force
        Write-Host "Removida chave antiga do log de eventos: Zabbix Agent 2"
    }
}

# Função para instalar o Zabbix Agent 2 como serviço
function Install-ZabbixAgentService {
    param([string]$ConfigPath)

    # Valida o conf ANTES de parar o agente antigo (se tiver erro, o Zabbix Agent continua rodando)
    Write-Host "Validando a configuração do Agent 2..."
    $teste = Invoke-ZabbixAgent2 @("-c", $ConfigPath, "-t", "agent.ping")
    $teste | ForEach-Object { Write-Host "   $_" }
    if (-not ($teste -match "\[s\|1\]")) {
        throw "O Agent 2 recusou o arquivo $ConfigPath (mensagem acima). Zabbix Agent antigo não foi alterado."
    }

    # Parar o serviço do Zabbix Agent antigo (só é removido depois que o Agent 2 subir)
    Write-Host "Parando serviço Zabbix Agent (se existir)..."
    Stop-Service -Name "Zabbix Agent" -Force -ErrorAction SilentlyContinue

    # Remove um Agent 2 de execução anterior (serviço + registro do log de eventos), se existir
    Remove-ZabbixAgent2Service

    Write-Host "Instalando o Zabbix Agent 2 como serviço..."
    $instalacao = Invoke-ZabbixAgent2 @("-c", $ConfigPath, "-i")
    $instalacao | ForEach-Object { Write-Host "   $_" }

    if (-not (Get-Service -Name "Zabbix Agent 2" -ErrorAction SilentlyContinue)) {
        Write-Host "Serviço não foi criado. Religando o Zabbix Agent antigo..." -ForegroundColor Yellow
        Start-Service -Name "Zabbix Agent" -ErrorAction SilentlyContinue
        throw "Falha ao instalar o serviço Zabbix Agent 2 (mensagem acima). Zabbix Agent antigo religado."
    }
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
        if (Get-Service -Name "Zabbix Agent" -ErrorAction SilentlyContinue) {
            Write-Host "Removendo serviço Zabbix Agent antigo..."
            sc.exe delete "Zabbix Agent" | Out-Null
        }
        Write-Host "Serviço Zabbix Agent 2 iniciado e configurado para iniciar automaticamente."
        return
    }

    # Deu errado: mostra o final do log do Agent 2 e desfaz
    Write-Host "Agent 2 não subiu. Desfazendo..." -ForegroundColor Yellow
    $logLinha = Get-Content $ZabbixConfig | Where-Object { $_ -match "^\s*LogFile\s*=" } | Select-Object -First 1
    if ($logLinha) {
        $logAgent2 = ($logLinha -split "=", 2)[1].Trim()
        if (Test-Path $logAgent2) {
            Write-Host "Últimas linhas de ${logAgent2}:" -ForegroundColor Yellow
            Get-Content $logAgent2 -Tail 20 | ForEach-Object { Write-Host "   $_" }
        }
    }
    Stop-Service -Name "Zabbix Agent 2" -Force -ErrorAction SilentlyContinue
    if (Get-Service -Name "Zabbix Agent" -ErrorAction SilentlyContinue) {
        # Volta o agente antigo
        Remove-ZabbixAgent2Service
        Start-Service -Name "Zabbix Agent" -ErrorAction SilentlyContinue
        throw "Zabbix Agent 2 não iniciou. Veja o log do Agent 2. Zabbix Agent antigo religado."
    } elseif ($script:BackupAgent2Conf) {
        # Reexecução em host que já era Agent 2: volta o conf anterior
        Copy-Item $script:BackupAgent2Conf $ZabbixConfig -Force
        Start-Service -Name "Zabbix Agent 2" -ErrorAction SilentlyContinue
        throw "Zabbix Agent 2 não iniciou com o conf novo. Conf anterior restaurado."
    }
    throw "Zabbix Agent 2 não iniciou. Veja o log do Agent 2."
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
