#Requires -Version 5.1
Set-StrictMode -Version Latest

function Write-Utf8File {
    <#
    .SYNOPSIS
        Write a file as UTF-8 without a BOM, creating parent directories.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Content
    )

    $directory = Split-Path -Parent $Path
    if ($directory -and -not (Test-Path -LiteralPath $directory)) {
        New-Item -ItemType Directory -Path $directory -Force | Out-Null
    }
    $encoding = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $Content, $encoding)
}

function Get-ToolTitle {
    <#
    .SYNOPSIS
        Turn search_docs into "Search Docs".
    #>
    param([Parameter(Mandatory = $true)][string]$ToolName)

    $words = $ToolName -split '[_\-]' | Where-Object { $_ }
    return (($words | ForEach-Object {
                $_.Substring(0, 1).ToUpperInvariant() + $_.Substring(1)
            }) -join ' ')
}

function New-ToolStub {
    <#
    .SYNOPSIS
        Generate the TypeScript registration block for a new tool.
    #>
    param([Parameter(Mandatory = $true)][string]$ToolName)

    $stub = @'
  server.registerTool(
    "__TOOL__",
    {
      title: "__TITLE__",
      description: "TODO: describe what __TOOL__ does and when a model should call it.",
      inputSchema: {
        input: z.string().describe("TODO: describe this input"),
      },
    },
    async ({ input }) => {
      // TODO: replace this placeholder with the real implementation.
      return ok({ todo: "implement __TOOL__", received: input });
    },
  );

'@

    $title = Get-ToolTitle $ToolName
    return $stub.Replace('__TOOL__', $ToolName).Replace('__TITLE__', $title)
}

function Expand-McpTemplate {
    <#
    .SYNOPSIS
        Copy a .tpl file to a destination, substituting {{TOKENS}}.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$TemplateRoot,
        [Parameter(Mandatory = $true)][string]$TemplateName,
        [Parameter(Mandatory = $true)][string]$Destination,
        [hashtable]$Values = @{}
    )

    $source = Join-Path $TemplateRoot $TemplateName
    if (-not (Test-Path -LiteralPath $source)) {
        throw "Template not found: $source"
    }

    $content = [System.IO.File]::ReadAllText($source)
    foreach ($key in $Values.Keys) {
        $content = $content.Replace("{{$key}}", [string]$Values[$key])
    }

    Write-Utf8File -Path $Destination -Content $content
}

function Get-NpmCommand {
    <#
    .SYNOPSIS
        Locate npm.cmd (avoids the npm.ps1 execution-policy trap on Windows).
    #>
    foreach ($candidate in @('npm.cmd', 'npm.exe', 'npm')) {
        $command = Get-Command $candidate -ErrorAction SilentlyContinue
        if ($command) {
            return $command.Source
        }
    }
    return $null
}

Export-ModuleMember -Function Write-Utf8File, Get-ToolTitle, New-ToolStub, Expand-McpTemplate, Get-NpmCommand
