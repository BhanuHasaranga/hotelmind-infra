<#
.SYNOPSIS
  Bring up the whole HotelMind stack locally: Ollama (host) + Docker compose + frontend.

.DESCRIPTION
  Ollama deliberately runs natively on the host rather than as a compose
  service so it can reach the GPU; ml-backend talks to it over Docker
  Desktop's host.docker.internal gateway. This script starts it, waits for
  it, pulls the model named in .env, then brings up compose.

.PARAMETER NoOllama
  Skip Ollama entirely. ml-backend falls back to canned (non-generated) answers.

.PARAMETER NoFrontend
  Skip starting the Next.js dev server.

.PARAMETER Build
  Force a rebuild of the locally-built images.
#>
[CmdletBinding()]
param(
    [switch]$NoOllama,
    [switch]$NoFrontend,
    [switch]$Build
)

$ErrorActionPreference = 'Stop'

$InfraDir    = Split-Path -Parent $PSScriptRoot
$RepoRoot    = Split-Path -Parent $InfraDir
$FrontendDir = Join-Path $RepoRoot 'hotelmind-frontend'
$EnvFile     = Join-Path $InfraDir '.env'

function Write-Step($msg) { Write-Host "`n==> $msg" -ForegroundColor Cyan }
function Write-Ok($msg)   { Write-Host "    $msg" -ForegroundColor Green }
function Write-Warn($msg) { Write-Host "    $msg" -ForegroundColor Yellow }

# ── Read a key out of infra/.env ─────────────────────────────────────────────
function Get-EnvValue($key, $default) {
    if (-not (Test-Path $EnvFile)) { return $default }
    foreach ($line in Get-Content $EnvFile) {
        if ($line -match "^\s*$([regex]::Escape($key))\s*=\s*(.*)$") {
            $val = $matches[1].Trim().Trim('"').Trim("'")
            if ($val) { return $val }
        }
    }
    return $default
}

# ── Preflight ────────────────────────────────────────────────────────────────
Write-Step 'Checking prerequisites'

try { docker info *>$null } catch { }
if (-not $?) {
    throw 'Docker is not running. Start Docker Desktop and re-run.'
}
Write-Ok 'Docker is running.'

if (-not (Test-Path $EnvFile)) {
    throw "Missing $EnvFile. Copy .env.example to .env and fill it in."
}
Write-Ok '.env found.'

# ── Ollama (host-native, needs the GPU) ──────────────────────────────────────
if (-not $NoOllama) {
    Write-Step 'Starting Ollama on the host'

    $model = Get-EnvValue 'OLLAMA_MODEL' 'llama3.1'

    $ollama = (Get-Command ollama -ErrorAction SilentlyContinue).Source
    if (-not $ollama) {
        Write-Warn 'ollama not found on PATH - skipping. ml-backend will use fallback answers.'
    }
    else {
        $alreadyUp = $false
        try {
            Invoke-RestMethod -Uri 'http://localhost:11434/api/tags' -TimeoutSec 3 | Out-Null
            $alreadyUp = $true
        } catch { }

        if ($alreadyUp) {
            Write-Ok 'Ollama already serving on :11434.'
        }
        else {
            Start-Process -FilePath $ollama -ArgumentList 'serve' -WindowStyle Hidden
            Write-Ok 'Launched `ollama serve`; waiting for it to accept connections...'

            $ready = $false
            foreach ($i in 1..30) {
                Start-Sleep -Seconds 1
                try {
                    Invoke-RestMethod -Uri 'http://localhost:11434/api/tags' -TimeoutSec 2 | Out-Null
                    $ready = $true
                    break
                } catch { }
            }
            if ($ready) { Write-Ok 'Ollama is up.' }
            else { Write-Warn 'Ollama did not respond in 30s; continuing anyway.' }
        }

        # Pull the model only if it is not already present.
        $havePulled = $false
        try {
            $tags = Invoke-RestMethod -Uri 'http://localhost:11434/api/tags' -TimeoutSec 5
            foreach ($m in $tags.models) {
                if ($m.name -eq $model -or $m.name -eq "${model}:latest") { $havePulled = $true }
            }
        } catch { }

        if ($havePulled) {
            Write-Ok "Model '$model' already pulled."
        }
        else {
            Write-Ok "Pulling model '$model' (first run downloads several GB)..."
            & $ollama pull $model
        }
    }
}
else {
    Write-Step 'Skipping Ollama (-NoOllama); ml-backend will use fallback answers.'
}

# ── Docker compose ───────────────────────────────────────────────────────────
Write-Step 'Bringing up the Docker stack'

Push-Location $InfraDir
try {
    $composeArgs = @('compose', 'up', '-d')
    if ($Build) { $composeArgs += '--build' }
    & docker @composeArgs
    if ($LASTEXITCODE -ne 0) { throw "docker compose up failed (exit $LASTEXITCODE)." }
}
finally {
    Pop-Location
}

# ── Wait for the two services the UI actually needs ──────────────────────────
Write-Step 'Waiting for backend and ml-backend to become healthy'

function Wait-Http($name, $url, $timeoutSec) {
    $deadline = (Get-Date).AddSeconds($timeoutSec)
    while ((Get-Date) -lt $deadline) {
        try {
            $r = Invoke-WebRequest -Uri $url -TimeoutSec 3 -UseBasicParsing
            if ($r.StatusCode -eq 200) { Write-Ok "$name is up."; return $true }
        } catch { }
        Start-Sleep -Seconds 3
    }
    Write-Warn "$name did not respond within ${timeoutSec}s. Check: docker compose logs $name"
    return $false
}

# backend runs `alembic upgrade head` before uvicorn, so give it room.
Wait-Http 'ml-backend' 'http://localhost:8110/health' 180 | Out-Null
Wait-Http 'backend'    'http://localhost:8000/docs'   240 | Out-Null

# ── Frontend ─────────────────────────────────────────────────────────────────
if (-not $NoFrontend) {
    Write-Step 'Starting the frontend dev server'

    if (-not (Test-Path (Join-Path $FrontendDir 'node_modules'))) {
        Write-Ok 'node_modules missing; running npm install...'
        Push-Location $FrontendDir
        try { & npm install } finally { Pop-Location }
    }

    # New window so this script can finish and print the summary.
    Start-Process -FilePath 'powershell' `
        -ArgumentList '-NoExit', '-Command', "Set-Location '$FrontendDir'; npm run dev"
    Write-Ok 'Frontend starting in a new window -> http://localhost:3000'
}
else {
    Write-Step 'Skipping frontend (-NoFrontend).'
}

# ── Summary ──────────────────────────────────────────────────────────────────
Write-Host @"

==> HotelMind is up

    Frontend      http://localhost:3000
    Backend API   http://localhost:8000/docs
    ML backend    http://localhost:8110/health
    Airflow       http://localhost:8180
    MLflow        http://localhost:5500
    Grafana       http://localhost:3300
    Prometheus    http://localhost:9190
    Kafka UI      http://localhost:8081
    MinIO console http://localhost:9001

    Logs:      docker compose -f "$InfraDir\docker-compose.yml" logs -f backend
    Teardown:  docker compose -f "$InfraDir\docker-compose.yml" down

"@ -ForegroundColor Cyan
