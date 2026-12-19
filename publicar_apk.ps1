param(
    [string]$Notas = "Mejoras y correcciones",
    [string]$ApiUrl = "https://cobros-app-backend-c0c9.onrender.com",
    [string]$Clave = "cobros_deploy_2026"
)

$ErrorActionPreference = "Stop"
$pubspecPath = "frontend_cobros\app_cobros\pubspec.yaml"

# 1. Leer y aumentar buildNumber en pubspec.yaml
$contenido = Get-Content $pubspecPath -Raw
if ($contenido -match "version:\s*(\d+\.\d+\.\d+)\+(\d+)") {
    $versionName = $matches[1]
    $newCode = [int]$matches[2] + 1
    $contenido = $contenido -replace "version:\s*\d+\.\d+\.\d+\+\d+", "version: $versionName+$newCode"
    Set-Content -Path $pubspecPath -Value $contenido -NoNewline
    Write-Host "Version actualizada a $versionName+$newCode" -ForegroundColor Cyan
} else {
    throw "No se encontro el campo version en $pubspecPath"
}

# 2. Compilar APK release
Push-Location "frontend_cobros\app_cobros"
try {
    flutter build apk --release
    if ($LASTEXITCODE -ne 0) { throw "Fallo flutter build apk --release" }
} finally {
    Pop-Location
}

$apkPath = Resolve-Path "frontend_cobros\app_cobros\build\app\outputs\flutter-apk\app-release.apk"

# 3. Subir APK al servidor
Write-Host "Subiendo APK a $ApiUrl/api/app/subir-apk ..." -ForegroundColor Cyan
curl.exe -f -X POST "$ApiUrl/api/app/subir-apk" `
    -F "version_code=$newCode" `
    -F "version_name=$versionName" `
    -F "notas=$Notas" `
    -F "clave=$Clave" `
    -F "archivo=@$apkPath"

Write-Host "`nAPK v$versionName+$newCode publicado correctamente." -ForegroundColor Green
