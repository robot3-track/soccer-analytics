$ErrorActionPreference = "Stop"
$web = Join-Path $PSScriptRoot "..\web"
Set-Location $web
if (-not (Test-Path "node_modules")) { npm install }
if (-not (Test-Path ".env.local")) {
  Copy-Item ".env.example" ".env.local"
}
Write-Host "Web app: http://localhost:3000 (API: http://localhost:8000)"
npm run dev
