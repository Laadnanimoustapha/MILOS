# Uploads a built APK to GitHub as a new release, shows the latest existing
# release before uploading, and deletes the previous release afterwards.
#
# Requirements:
#   - A GitHub token with "Contents: Read and write" permission on the repo.
#     Set it once in the environment (recommended):
#       setx GITHUB_TOKEN "your_token_here"
#     or the script will ask for it (input is hidden, nothing is saved).
#
# Usage:
#   powershell -NoProfile -ExecutionPolicy Bypass -File scripts\upload_release.ps1

$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$projectRoot = Split-Path -Parent $PSScriptRoot
Set-Location $projectRoot

# ---- Repository (read from git remote origin) ----------
$remote = (git remote get-url origin).Trim()
if ($remote -match 'github\.com[:/]+([^/]+)/([^/.]+?)(\.git)?$') {
    $owner = $Matches[1]
    $repo  = $Matches[2]
} else {
    throw "Could not parse GitHub owner/repo from remote: $remote"
}
Write-Host "Repository: $owner/$repo" -ForegroundColor Cyan

# ---- Token -----------------
$token = $env:GITHUB_TOKEN
if ([string]::IsNullOrWhiteSpace($token)) {
    $secure = Read-Host 'GitHub token (input hidden)' -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    $token = [Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr)
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
}

$headers = @{
    Authorization          = "Bearer $token"
    Accept                 = 'application/vnd.github+json'
    'X-GitHub-Api-Version' = '2022-11-28'
}
$apiBase = "https://api.github.com/repos/$owner/$repo"
$ua = 'MILOS-release-script'

# ---- Show latest existing release ---------------
$oldRelease = $null
try {
    $oldRelease = Invoke-RestMethod -Method Get -Uri "$apiBase/releases/latest" -Headers $headers -UserAgent $ua
} catch {
    if ($_.Exception.Response -and $_.Exception.Response.StatusCode -eq [System.Net.HttpStatusCode]::NotFound) {
        Write-Host "No existing release found." -ForegroundColor Yellow
    } else {
        throw
    }
}

Write-Host ""
Write-Host "===== Latest existing release =====" -ForegroundColor Cyan
if ($oldRelease) {
    Write-Host ("Tag       : {0}" -f $oldRelease.tag_name)
    Write-Host ("Name      : {0}" -f $oldRelease.name)
    Write-Host ("Published : {0}" -f $oldRelease.published_at)
    Write-Host ("URL       : {0}" -f $oldRelease.html_url)
    if ($oldRelease.assets.Count -gt 0) {
        Write-Host "Assets    :"
        foreach ($a in $oldRelease.assets) { Write-Host ("  - {0} ({1:N1} MB)" -f $a.name, ($a.size / 1MB)) }
    } else {
        Write-Host "Assets    : (none)"
    }
} else {
    Write-Host "(none)"
}
Write-Host "=======" -ForegroundColor Cyan
Write-Host ""

# ---- Pick APK --------------
$defaultApk = 'build\app\outputs\flutter-apk\app-release.apk'
$apkInput = Read-Host "APK path [$defaultApk]"
if ([string]::IsNullOrWhiteSpace($apkInput)) { $apkInput = $defaultApk }
$apkPath = Resolve-Path -LiteralPath $apkInput -ErrorAction SilentlyContinue
if (-not $apkPath) { throw "APK not found: $apkInput" }
$apkPath = $apkPath.Path
$apkName = Split-Path -Leaf $apkPath
if ([IO.Path]::GetExtension($apkName).ToLower() -ne '.apk') { throw "File is not an .apk: $apkName" }

# ---- Version / tag ----------------
$pubVersion = ''
$pubLine = Select-String -Path (Join-Path $projectRoot 'pubspec.yaml') -Pattern '^version:\s*(\S+)' | Select-Object -First 1
if ($pubLine) { $pubVersion = $pubLine.Matches[0].Groups[1].Value.Split('+')[0] }
$defaultTag = if ($pubVersion) { "v$pubVersion" } else { 'v1.0.0' }
$tagInput = Read-Host "New tag [$defaultTag]"
if ([string]::IsNullOrWhiteSpace($tagInput)) { $tagInput = $defaultTag }
$tag = $tagInput.Trim()

$defaultName = "MILOS $tag"
$nameInput = Read-Host "Release title [$defaultName]"
if ([string]::IsNullOrWhiteSpace($nameInput)) { $nameInput = $defaultName }

$notes = Read-Host 'Release notes (optional, single line)'

$branch = (git branch --show-current).Trim()
if (-not $branch) { $branch = 'main' }

if ($oldRelease -and $oldRelease.tag_name -eq $tag) {
    throw "Tag $tag already belongs to the latest release. Choose a different tag."
}

# ---- Confirm ---------------
Write-Host ""
Write-Host "About to:" -ForegroundColor Yellow
Write-Host "  1. Create release '$nameInput' with tag '$tag' on branch '$branch'"
Write-Host "  2. Upload '$apkName' to it"
if ($oldRelease) {
    Write-Host "  3. DELETE the old release '$($oldRelease.tag_name)' and its tag"
}
$answer = Read-Host "Type YES to continue"
if ($answer -ne 'YES') { Write-Host "Cancelled."; exit 0 }

# ---- Create new release ------------------
$body = @{
    tag_name         = $tag
    target_commitish = $branch
    name             = $nameInput
    body             = $notes
    draft            = $false
    prerelease       = $false
} | ConvertTo-Json

Write-Host "Creating release..." -ForegroundColor Cyan
$newRelease = Invoke-RestMethod -Method Post -Uri "$apiBase/releases" -Headers $headers -UserAgent $ua -Body $body -ContentType 'application/json'
Write-Host ("Release created: {0}" -f $newRelease.html_url) -ForegroundColor Green

# ---- Upload APK ------------
Write-Host "Uploading $apkName (this can take a while)..." -ForegroundColor Cyan
$uploadUri = "https://uploads.github.com/repos/$owner/$repo/releases/$($newRelease.id)/assets?name=$([uri]::EscapeDataString($apkName))"
$asset = Invoke-RestMethod -Method Post -Uri $uploadUri -Headers $headers -UserAgent $ua -InFile $apkPath -ContentType 'application/vnd.android.package-archive' -TimeoutSec 1800
Write-Host ("Uploaded asset: {0}" -f $asset.browser_download_url) -ForegroundColor Green

# ---- Delete old release -----------
if ($oldRelease) {
    Write-Host "Deleting old release $($oldRelease.tag_name)..." -ForegroundColor Cyan
    Invoke-RestMethod -Method Delete -Uri "$apiBase/releases/$($oldRelease.id)" -Headers $headers -UserAgent $ua | Out-Null
    try {
        Invoke-RestMethod -Method Delete -Uri "$apiBase/git/refs/tags/$($oldRelease.tag_name)" -Headers $headers -UserAgent $ua | Out-Null
    } catch {
        Write-Host "Old tag could not be deleted (it may already be gone): $($_.Exception.Message)" -ForegroundColor Yellow
    }
    Write-Host "Old release deleted." -ForegroundColor Green
}

Write-Host ""
Write-Host "Done." -ForegroundColor Green
