$ErrorActionPreference = "Stop"
$backend = Join-Path $PSScriptRoot "..\soccer_analytics\soccer_analytics\backend"
Set-Location $backend

if (-not (Test-Path ".venv")) {
  python -m venv .venv
}
& .\.venv\Scripts\Activate.ps1
pip install -q -r requirements.txt
Write-Host "Starting API on http://localhost:8000"
uvicorn server:app --host 0.0.0.0 --port 8000 --reload
