#Requires -Version 5.1
<#
.SYNOPSIS
    Create a GitHub repository from a local folder and push it.

.DESCRIPTION
    Initializes git if needed, commits any staged changes, creates the repository with
    the GitHub CLI, adds origin, and pushes. Requires gh, authenticated via `gh auth login`.

.PARAMETER Name
    Repository name. Created under the authenticated account.

.EXAMPLE
    .\New-GitHubRepo.ps1 my-mcp -Description "Tools for my internal API."

.EXAMPLE
    .\New-GitHubRepo.ps1 private-mcp -Visibility private
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$Name,

    [string]$Description = '',

    [ValidateSet('public', 'private')]
    [string]$Visibility = 'public',

    [string]$Path = (Get-Location).Path,

    [switch]$NoPush
)

$ErrorActionPreference = 'Stop'

$gh = Get-Command gh -ErrorAction SilentlyContinue
if (-not $gh) {
    throw 'GitHub CLI (gh) was not found. Install it from https://cli.github.com and run: gh auth login'
}

$target = (Resolve-Path -LiteralPath $Path).Path
Push-Location $target
try {
    & gh auth status *> $null
    if ($LASTEXITCODE -ne 0) {
        throw 'gh is not authenticated. Run: gh auth login'
    }

    if (-not (Test-Path -LiteralPath (Join-Path $target '.git'))) {
        & git init -b main | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'git init failed.' }
    }

    if (-not (git config user.name)) {
        $login = (& gh api user --jq .login).Trim()
        & git config user.name $login
        & git config user.email "$login@users.noreply.github.com"
    }

    & git add -A
    if ($LASTEXITCODE -ne 0) { throw 'git add failed.' }

    & git diff --cached --quiet
    if ($LASTEXITCODE -ne 0) {
        & git commit -m 'Initial commit' | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'git commit failed.' }
    }

    $login = (& gh api user --jq .login).Trim()
    $fullName = "$login/$Name"

    & gh repo view $fullName *> $null
    $exists = ($LASTEXITCODE -eq 0)

    if ($exists) {
        Write-Host "Repository $fullName already exists; pushing to it." -ForegroundColor Yellow
        & git remote get-url origin *> $null
        if ($LASTEXITCODE -ne 0) {
            & git remote add origin "https://github.com/$fullName.git"
        }
        if (-not $NoPush) {
            & git push -u origin main
            if ($LASTEXITCODE -ne 0) { throw 'git push failed.' }
        }
    } else {
        $repoArgs = @('repo', 'create', $Name, "--$Visibility", '--source', '.', '--remote', 'origin')
        if ($Description) { $repoArgs += @('--description', $Description) }
        if (-not $NoPush) { $repoArgs += '--push' }
        & gh @repoArgs
        if ($LASTEXITCODE -ne 0) { throw 'gh repo create failed.' }
    }

    $url = (& gh repo view $fullName --json url --jq .url).Trim()
    Write-Host ''
    Write-Host "Repository ready: $url" -ForegroundColor Green
} finally {
    Pop-Location
}
