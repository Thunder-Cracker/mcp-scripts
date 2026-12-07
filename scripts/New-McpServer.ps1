#Requires -Version 5.1
<#
.SYNOPSIS
    Scaffold a complete TypeScript MCP server (stdio) from the templates in this repo.

.DESCRIPTION
    Creates package.json, tsconfig.json, src/index.ts, src/tools.ts, README.md and .gitignore,
    with one typed, registered tool stub per -Tools entry. The result builds with `npm run build`
    and speaks MCP over stdio.

.PARAMETER Name
    Package and directory name. Lowercase, may contain dashes, e.g. "docs-mcp".

.PARAMETER Tools
    Tool names to pre-register, snake_case. Defaults to example_echo.

.PARAMETER Install
    Run npm install in the new project when npm is available.

.EXAMPLE
    .\New-McpServer.ps1 weather-mcp -Tools "geocode_city,get_forecast" -Install

.EXAMPLE
    .\New-McpServer.ps1 internal-docs -Description "Search the internal handbook." -Path C:\src\docs-mcp
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [ValidatePattern('^[a-z][a-z0-9-]*$')]
    [string]$Name,

    [string]$Description = 'An MCP server built with the official TypeScript SDK.',

    [string]$Path,

    [string[]]$Tools = @('example_echo'),

    [switch]$Install,

    [switch]$Force
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib\McpToolkit.psm1') -Force

$templateRoot = Join-Path (Split-Path -Parent $PSScriptRoot) 'templates'
if (-not (Test-Path -LiteralPath $templateRoot)) {
    throw "Template directory not found: $templateRoot"
}

# Accept both -Tools one,two and -Tools "one,two" (the latter is how -File passes it).
$Tools = @($Tools |
        ForEach-Object { $_ -split ',' } |
        ForEach-Object { $_.Trim() } |
        Where-Object { $_ })

if ($Tools.Count -eq 0) {
    throw 'At least one tool name is required.'
}

foreach ($tool in $Tools) {
    if ($tool -notmatch '^[a-z][a-z0-9_]*$') {
        throw "Invalid tool name '$tool'. Use snake_case, for example: search_docs."
    }
}

if (-not $Path) {
    $Path = Join-Path (Get-Location).Path $Name
}
$target = [System.IO.Path]::GetFullPath($Path)

if (Test-Path -LiteralPath $target) {
    $existing = @(Get-ChildItem -LiteralPath $target -Force)
    if ($existing.Count -gt 0 -and -not $Force) {
        throw "Directory is not empty: $target. Use -Force to write into it anyway."
    }
} else {
    New-Item -ItemType Directory -Path $target -Force | Out-Null
}

$toolBlock = ($Tools | ForEach-Object { New-ToolStub $_ }) -join "`r`n"
$values = @{
    PACKAGE     = $Name
    DESCRIPTION = $Description
    TOOLS       = $toolBlock
}

Expand-McpTemplate -TemplateRoot $templateRoot -TemplateName 'package.json.tpl'    -Destination (Join-Path $target 'package.json')    -Values $values
Expand-McpTemplate -TemplateRoot $templateRoot -TemplateName 'tsconfig.json.tpl'   -Destination (Join-Path $target 'tsconfig.json')   -Values $values
Expand-McpTemplate -TemplateRoot $templateRoot -TemplateName 'src-index.ts.tpl'    -Destination (Join-Path $target 'src\index.ts')    -Values $values
Expand-McpTemplate -TemplateRoot $templateRoot -TemplateName 'src-tools.ts.tpl'    -Destination (Join-Path $target 'src\tools.ts')    -Values $values
Expand-McpTemplate -TemplateRoot $templateRoot -TemplateName 'README.md.tpl'       -Destination (Join-Path $target 'README.md')       -Values $values

$gitignore = @'
node_modules/
dist/
.env
*.log
'@
Write-Utf8File -Path (Join-Path $target '.gitignore') -Content $gitignore

if ($Install) {
    $npm = Get-NpmCommand
    if (-not $npm) {
        throw 'npm was not found on PATH. Install Node.js 20 or newer, then run npm install in the project.'
    }
    Push-Location $target
    try {
        Write-Host "Installing dependencies in $target ..." -ForegroundColor Cyan
        & $npm install --no-audit --no-fund
        if ($LASTEXITCODE -ne 0) {
            throw "npm install failed with exit code $LASTEXITCODE."
        }
    } finally {
        Pop-Location
    }
}

$toolList = ($Tools -join ', ')
Write-Host ''
Write-Host "Created $Name at $target" -ForegroundColor Green
Write-Host "Tools: $toolList"
Write-Host ''
Write-Host 'Next steps:'
if (-not $Install) {
    Write-Host '  npm install'
}
Write-Host '  npm run build'
Write-Host "  node <path-to-this-repo>/scripts/mcp-smoke-test.mjs dist/index.js"
Write-Host '  npm run inspect    # optional visual inspector'
