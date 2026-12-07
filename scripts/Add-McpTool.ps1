#Requires -Version 5.1
<#
.SYNOPSIS
    Add a registered tool stub to an existing MCP server project.

.DESCRIPTION
    Appends a typed registerTool block (name, title, description, zod input schema)
    just before the closing brace of registerTools() in src/tools.ts.

.PARAMETER Name
    Tool name in snake_case, e.g. fetch_page.

.PARAMETER Path
    Project root (the folder containing src/tools.ts). Defaults to the current directory.

.EXAMPLE
    .\Add-McpTool.ps1 fetch_page

.EXAMPLE
    .\Add-McpTool.ps1 list_pods -Path C:\src\k8s-mcp
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [ValidatePattern('^[a-z][a-z0-9_]*$')]
    [string]$Name,

    [string]$Path = (Get-Location).Path
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib\McpToolkit.psm1') -Force

$project = (Resolve-Path -LiteralPath $Path).Path
$file = Join-Path $project 'src\tools.ts'
if (-not (Test-Path -LiteralPath $file)) {
    throw "src/tools.ts not found under $project. Run this from an MCP server project root, or pass -Path."
}

$content = [System.IO.File]::ReadAllText($file)
if ($content -notmatch 'export function registerTools') {
    throw "registerTools() was not found in $file. This script expects the scaffold layout."
}
if ($content.Contains('"' + $Name + '"')) {
    throw "Tool '$Name' already exists in $file."
}

$index = $content.LastIndexOf('}')
if ($index -lt 0) {
    throw "Could not locate the final closing brace in $file."
}
$tail = $content.Substring($index + 1)
if ($tail.Trim().Length -gt 0) {
    throw "src/tools.ts has code after the final closing brace; add the tool manually."
}

$stub = New-ToolStub -ToolName $Name
$updated = $content.Substring(0, $index).TrimEnd() + "`r`n`r`n" + $stub.TrimEnd() + "`r`n}" + $tail
Write-Utf8File -Path $file -Content $updated

Write-Host "Added tool '$Name' to $file" -ForegroundColor Green
Write-Host 'Edit the inputSchema and handler, then run: npm run build'
