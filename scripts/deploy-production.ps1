# Run from the repository root after configuring .env.production.

$runtimeEnv = if ($env:DENFIT_RUNTIME_ENV_FILE) { $env:DENFIT_RUNTIME_ENV_FILE } else { '.env.production' }
if (-not (Test-Path -LiteralPath $runtimeEnv -PathType Leaf)) {
    Write-Error 'Set up .env.production from .env.production.example before deploying.'
    exit 1
}
$env:DENFIT_RUNTIME_ENV_FILE = (Resolve-Path -LiteralPath $runtimeEnv).Path
$composeArgs = @('--env-file', $env:DENFIT_RUNTIME_ENV_FILE, '-f', 'docker-compose.yml', '-f', 'docker-compose.prod.yml')

if (Select-String -LiteralPath $runtimeEnv -Pattern 'CHANGE_ME|^[A-Za-z0-9_]+=your-|^JWT_SECRET=replace_with_' -Quiet) {
    Write-Error 'Replace the placeholders in the production environment file.'
    exit 1
}

Write-Host 'Validating the production Compose configuration.'
docker compose @composeArgs config --quiet
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host 'Building and starting the production services.'
docker compose @composeArgs up -d --build --wait --wait-timeout 120
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

docker compose @composeArgs ps
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

try {
    $response = Invoke-WebRequest -Uri 'http://localhost/api/v1/health' -UseBasicParsing -TimeoutSec 10
    if ($response.StatusCode -ne 200) {
        throw "Health check returned HTTP $($response.StatusCode)."
    }
    Write-Host 'The storefront proxy reached the API.'
} catch {
    Write-Error 'The storefront proxy did not reach a healthy API.'
    docker compose @composeArgs logs backend --tail=30
    exit 1
}

docker compose @composeArgs exec -T mongo mongosh --eval 'if (!db.hello().isWritablePrimary) quit(1)' --quiet
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

docker compose @composeArgs logs --tail=10 email-worker notification-worker
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host 'Verify the target TLS ingress and release checks before routing public traffic.'
