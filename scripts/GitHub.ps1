<#
.SYNOPSIS
    GitHub from the command line. No dependencies, no Node, no git required.

.DESCRIPTION
    A thin wrapper over the GitHub REST API (v3) written in plain PowerShell.
    Works on Windows PowerShell 5.1 and PowerShell 7+.

.AUTHENTICATION
    Set the GITHUB_TOKEN environment variable, or pass -Token <pat>.
    Fine-grained or classic PAT both work. Suggested scopes: repo, read:org.
    Without a token you are limited to 60 requests/hour and public data.

.EXAMPLES
    .\GitHub.ps1 help
    .\GitHub.ps1 whoami
    .\GitHub.ps1 rate-limit
    .\GitHub.ps1 repo octocat/Hello-World
    .\GitHub.ps1 issues octocat/Hello-World -State all -Limit 5
    .\GitHub.ps1 issue octocat/Hello-World 1
    .\GitHub.ps1 create-issue myuser/myrepo -Title "Bug: thing" -Body "Steps..." -Labels "bug,triage"
    .\GitHub.ps1 comment myuser/myrepo 12 -Body "Fixed in #13"
    .\GitHub.ps1 pulls microsoft/vscode -Limit 5
    .\GitHub.ps1 pr microsoft/vscode 200000
    .\GitHub.ps1 commits octocat/Hello-World -Limit 10
    .\GitHub.ps1 file octocat/Hello-World README -Ref master
    .\GitHub.ps1 branches octocat/Hello-World
    .\GitHub.ps1 releases microsoft/vscode -Limit 3
    .\GitHub.ps1 user octocat
    .\GitHub.ps1 search-repos "mcp server language:typescript" -Limit 5
    .\GitHub.ps1 search-code "class McpServer repo:modelcontextprotocol/typescript-sdk"

    Add -Json to any command for raw API output.

.NOTES
    If the script will not run: powershell -ExecutionPolicy Bypass -File .\GitHub.ps1 help
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string]$Action = 'help',

    [Parameter(Position = 1, ValueFromRemainingArguments = $true)]
    [string[]]$Rest = @(),

    [string]$Token = $env:GITHUB_TOKEN,

    [ValidateSet('open', 'closed', 'all')]
    [string]$State = 'open',

    [int]$Limit = 20,

    [string]$Title,
    [string]$Body,
    [string]$Labels,
    [string]$Ref,
    [switch]$Json
)

$ErrorActionPreference = 'Stop'
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
} catch {
    # Already set on newer runtimes.
}

$script:ApiBase = 'https://api.github.com'
$script:Headers = @{
    'Accept'               = 'application/vnd.github+json'
    'X-GitHub-Api-Version' = '2022-11-28'
}
if (-not [string]::IsNullOrWhiteSpace($Token)) {
    $script:Headers['Authorization'] = "Bearer $Token"
}
$script:LastHeaders = $null
$script:IsAuthed = -not [string]::IsNullOrWhiteSpace($Token)

# ---------------------------------------------------------------- API plumbing

function Invoke-GitHub {
    param(
        [string]$Method = 'GET',
        [Parameter(Mandatory = $true)][string]$Path,
        [hashtable]$Query,
        [object]$Body
    )

    $uri = "$($script:ApiBase)$Path"
    if ($Query -and $Query.Count -gt 0) {
        $pairs = foreach ($k in $Query.Keys) {
            $v = $Query[$k]
            if ($null -ne $v -and "$v" -ne '') {
                '{0}={1}' -f [uri]::EscapeDataString($k), [uri]::EscapeDataString("$v")
            }
        }
        if ($pairs) { $uri = $uri + '?' + ($pairs -join '&') }
    }

    $req = @{
        Uri             = $uri
        Method          = $Method
        Headers         = $script:Headers
        UseBasicParsing = $true
        UserAgent       = 'github-powershell-script/1.0'
        TimeoutSec      = 60
    }
    if ($Body) {
        $req['ContentType'] = 'application/json'
        $req['Body'] = ($Body | ConvertTo-Json -Depth 10)
    }

    try {
        $resp = Invoke-WebRequest @req
    }
    catch {
        $status = $null
        $message = $_.Exception.Message
        $raw = $null
        if ($_.Exception.Response) {
            $r = $_.Exception.Response
            try { $status = [int]$r.StatusCode } catch { }
            try {
                $reader = New-Object System.IO.StreamReader($r.GetResponseStream())
                $raw = $reader.ReadToEnd()
                $reader.Close()
                $parsed = $raw | ConvertFrom-Json
                if ($parsed.message) { $message = $parsed.message }
            } catch { }
        }

        $prefix = 'GitHub API error'
        if ($status) { $prefix = "GitHub API error (HTTP $status)" }

        $hint = ''
        switch ($status) {
            401 { $hint = 'Bad or expired token. Check GITHUB_TOKEN / -Token.' }
            403 {
                if ($message -match 'rate limit') {
                    $hint = 'Rate limited. Authenticate with a token for 5000 req/hour.'
                } else {
                    $hint = 'Forbidden - token may lack the required scope.'
                }
            }
            404 { $hint = 'Not found (or private and the token has no access).' }
            422 { $hint = 'Validation failed - check the owner/repo name and arguments.' }
        }

        $full = "$prefix`: $message"
        if ($hint) { $full = "$full`nHint: $hint" }
        throw $full
    }

    $script:LastHeaders = $resp.Headers
    if ([string]::IsNullOrWhiteSpace($resp.Content)) { return $null }
    return ($resp.Content | ConvertFrom-Json)
}

function Write-Result {
    param($Data, [string]$Raw)
    if ($Json) {
        if ($Raw) { Write-Output $Raw } else { $Data | ConvertTo-Json -Depth 20 }
        return
    }
    if ($null -eq $Data) { Write-Output '(no content)'; return }
    $Data | Format-List
}

function Get-RepoSlug {
    param([string[]]$Values, [int]$Index = 0, [string]$What = 'a repository')

    if ($Values.Count -le $Index -or [string]::IsNullOrWhiteSpace($Values[$Index])) {
        throw "Missing $What. Expected owner/repo, e.g. octocat/Hello-World"
    }
    $slug = $Values[$Index]
    if ($slug -notmatch '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$') {
        throw "Invalid $What '$slug'. Expected owner/repo, e.g. octocat/Hello-World"
    }
    return $slug
}

function Get-NumberArg {
    param([string[]]$Values, [int]$Index, [string]$What)
    if ($Values.Count -le $Index) { throw "Missing $What (number)." }
    $n = 0
    if (-not [int]::TryParse($Values[$Index], [ref]$n)) {
        throw "Invalid $What '$($Values[$Index])' - expected a number."
    }
    return $n
}

function Format-Date {
    param($Value)
    if (-not $Value) { return '' }
    try { return ([datetime]$Value).ToLocalTime().ToString('yyyy-MM-dd HH:mm') } catch { return "$Value" }
}

function Show-RateLimitFooter {
    if ($Json) { return }
    $remaining = $null
    $limitValue = $null
    if ($script:LastHeaders) {
        foreach ($key in $script:LastHeaders.Keys) {
            if ($key -match 'X-RateLimit-Remaining') { $remaining = $script:LastHeaders[$key] }
            if ($key -match 'X-RateLimit-Limit') { $limitValue = $script:LastHeaders[$key] }
        }
    }
    if ($null -ne $remaining) {
        $suffix = ''
        if (-not $script:IsAuthed) { $suffix = ' (anonymous - set GITHUB_TOKEN for 5000/hr)' }
        Write-Host ''
        Write-Host "Rate limit: $remaining/$limitValue remaining$suffix" -ForegroundColor DarkGray
    }
}

function Show-Help {
    Write-Output @'
GitHub.ps1 - GitHub REST API from the command line

  help                                  Show this help
  whoami                                Show the authenticated user
  rate-limit                            Show current API quota
  user <login>                          Show a user profile
  repo <owner/repo>                     Show repository details
  issues <owner/repo> [-State open|closed|all] [-Limit n]
  issue <owner/repo> <number>           Show one issue
  create-issue <owner/repo> -Title t [-Body b] [-Labels "bug,triage"]
  comment <owner/repo> <number> -Body "text"
  pulls <owner/repo> [-State open|closed|all] [-Limit n]
  pr <owner/repo> <number>              Show a pull request + changed files
  commits <owner/repo> [-Limit n]
  file <owner/repo> <path> [-Ref branch]
  branches <owner/repo>
  releases <owner/repo> [-Limit n]
  search-repos <query> [-Limit n]
  search-code <query> [-Limit n]        (requires a token)

  Global: -Json for raw output, -Token <pat> to override GITHUB_TOKEN.
'@
}

# ---------------------------------------------------------------------- actions

$cmd = $Action.ToLowerInvariant()

switch ($cmd) {

    'help' { Show-Help; return }

    { $_ -in 'whoami', 'me' } {
        if (-not $script:IsAuthed) { throw 'Not authenticated. Set GITHUB_TOKEN or pass -Token.' }
        $u = Invoke-GitHub -Path '/user'
        if ($Json) { Write-Result $u; return }
        Write-Output ("{0} ({1})" -f $u.login, $u.name)
        Write-Output ("  id:        {0}" -f $u.id)
        Write-Output ("  email:     {0}" -f $(if ($u.email) { $u.email } else { '(private)' }))
        Write-Output ("  repos:     {0} public / {1} private" -f $u.public_repos, $u.total_private_repos)
        Write-Output ("  url:       {0}" -f $u.html_url)
        Show-RateLimitFooter
        return
    }

    'rate-limit' {
        $r = Invoke-GitHub -Path '/rate_limit'
        if ($Json) { Write-Result $r; return }
        $core = $r.resources.core
        $search = $r.resources.search
        Write-Output ("Core:    {0}/{1} remaining, resets {2}" -f $core.remaining, $core.limit, (Format-Date ([datetimeoffset]::FromUnixTimeSeconds($core.reset).UtcDateTime)))
        Write-Output ("Search:  {0}/{1} remaining" -f $search.remaining, $search.limit)
        Write-Output ("Auth:    {0}" -f $(if ($script:IsAuthed) { 'token' } else { 'anonymous' }))
        return
    }

    'user' {
        if ($Rest.Count -lt 1) { throw 'Missing login. Usage: user <login>' }
        $u = Invoke-GitHub -Path "/users/$($Rest[0])"
        if ($Json) { Write-Result $u; return }
        Write-Output ("{0} ({1})" -f $u.login, $u.name)
        Write-Output ("  {0}" -f $u.bio)
        Write-Output ("  company:   {0}" -f $u.company)
        Write-Output ("  location:  {0}" -f $u.location)
        Write-Output ("  repos:     {0} public" -f $u.public_repos)
        Write-Output ("  followers: {0}  following: {1}" -f $u.followers, $u.following)
        Write-Output ("  url:       {0}" -f $u.html_url)
        Show-RateLimitFooter
        return
    }

    'repo' {
        $slug = Get-RepoSlug $Rest
        $r = Invoke-GitHub -Path "/repos/$slug"
        if ($Json) { Write-Result $r; return }
        Write-Output ("{0}" -f $r.full_name)
        Write-Output ("  {0}" -f $r.description)
        Write-Output ("  stars: {0}   forks: {1}   watchers: {2}" -f $r.stargazers_count, $r.forks_count, $r.subscribers_count)
        Write-Output ("  open issues: {0}   language: {1}" -f $r.open_issues_count, $r.language)
        Write-Output ("  default branch: {0}   license: {1}" -f $r.default_branch, $(if ($r.license) { $r.license.spdx_id } else { 'none' }))
        Write-Output ("  private: {0}   archived: {1}   updated: {2}" -f $r.private, $r.archived, (Format-Date $r.updated_at))
        Write-Output ("  url: {0}" -f $r.html_url)
        Show-RateLimitFooter
        return
    }

    'issues' {
        $slug = Get-RepoSlug $Rest
        $data = Invoke-GitHub -Path "/repos/$slug/issues" -Query @{
            state    = $State
            per_page = [Math]::Min([Math]::Max($Limit, 1), 100)
            sort     = 'updated'
        }
        if ($Json) { Write-Result $data; return }
        $items = @($data) | Where-Object { -not $_.pull_request }
        if ($items.Count -eq 0) { Write-Output "No issues ($State) in $slug."; return }
        foreach ($i in $items) {
            $labels = ($i.labels | ForEach-Object { $_.name }) -join ', '
            $line = "{0,6}  {1,-6}  {2}" -f $i.number, $i.state, $i.title
            if ($labels) { $line = "$line  [$labels]" }
            Write-Output $line
            Write-Output ("        by {0}  {1}" -f $i.user.login, (Format-Date $i.created_at))
        }
        Show-RateLimitFooter
        return
    }

    'issue' {
        $slug = Get-RepoSlug $Rest
        $num = Get-NumberArg $Rest 1 'issue number'
        $i = Invoke-GitHub -Path "/repos/$slug/issues/$num"
        if ($Json) { Write-Result $i; return }
        Write-Output ("#{0} {1} [{2}]" -f $i.number, $i.title, $i.state)
        Write-Output ("by {0} on {1}" -f $i.user.login, (Format-Date $i.created_at))
        Write-Output ("labels: {0}" -f (($i.labels | ForEach-Object { $_.name }) -join ', '))
        Write-Output ("url: {0}" -f $i.html_url)
        Write-Output ''
        Write-Output $i.body
        if ($i.comments -gt 0) {
            Write-Output ''
            Write-Output "--- $($i.comments) comment(s) ---"
            $comments = Invoke-GitHub -Path "/repos/$slug/issues/$num/comments" -Query @{ per_page = 30 }
            foreach ($c in @($comments)) {
                Write-Output ("[{0}] {1} ({2}):" -f (Format-Date $c.created_at), $c.user.login, $c.author_association)
                Write-Output $c.body
                Write-Output ''
            }
        }
        Show-RateLimitFooter
        return
    }

    'create-issue' {
        $slug = Get-RepoSlug $Rest
        if ([string]::IsNullOrWhiteSpace($Title)) { throw 'create-issue requires -Title "..."' }
        $payload = @{ title = $Title }
        if ($Body) { $payload['body'] = $Body }
        if ($Labels) { $payload['labels'] = @($Labels -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
        $created = Invoke-GitHub -Method 'POST' -Path "/repos/$slug/issues" -Body $payload
        if ($Json) { Write-Result $created; return }
        Write-Output ("Created #{0}: {1}" -f $created.number, $created.title)
        Write-Output ("url: {0}" -f $created.html_url)
        Show-RateLimitFooter
        return
    }

    'comment' {
        $slug = Get-RepoSlug $Rest
        $num = Get-NumberArg $Rest 1 'issue/PR number'
        if ([string]::IsNullOrWhiteSpace($Body)) { throw 'comment requires -Body "..."' }
        $created = Invoke-GitHub -Method 'POST' -Path "/repos/$slug/issues/$num/comments" -Body @{ body = $Body }
        if ($Json) { Write-Result $created; return }
        Write-Output ("Comment added to #{0}" -f $num)
        Write-Output ("url: {0}" -f $created.html_url)
        Show-RateLimitFooter
        return
    }

    'pulls' {
        $slug = Get-RepoSlug $Rest
        $data = Invoke-GitHub -Path "/repos/$slug/pulls" -Query @{
            state    = $State
            per_page = [Math]::Min([Math]::Max($Limit, 1), 100)
            sort     = 'updated'
        }
        if ($Json) { Write-Result $data; return }
        $items = @($data)
        if ($items.Count -eq 0) { Write-Output "No pull requests ($State) in $slug."; return }
        foreach ($p in $items) {
            $flag = ''
            if ($p.draft) { $flag = ' [draft]' }
            Write-Output ("#{0}  {1,-6}  {2}{3}" -f $p.number, $p.state, $p.title, $flag)
            Write-Output ("      {0} -> {1}  by {2}  {3}" -f $p.head.ref, $p.base.ref, $p.user.login, (Format-Date $p.created_at))
        }
        Show-RateLimitFooter
        return
    }

    'pr' {
        $slug = Get-RepoSlug $Rest
        $num = Get-NumberArg $Rest 1 'pull request number'
        $p = Invoke-GitHub -Path "/repos/$slug/pulls/$num"
        if ($Json) { Write-Result $p; return }
        $mergeState = 'open'
        if ($p.merged) { $mergeState = 'merged' } elseif ($p.state -eq 'closed') { $mergeState = 'closed' }
        Write-Output ("#{0} {1} [{2}]{3}" -f $p.number, $p.title, $mergeState, $(if ($p.draft) { ' [draft]' } else { '' }))
        Write-Output ("by {0} on {1}" -f $p.user.login, (Format-Date $p.created_at))
        Write-Output ("branch: {0} -> {1}" -f $p.head.ref, $p.base.ref)
        Write-Output ("commits: {0}   files: {1}   +{2} / -{3}" -f $p.commits, $p.changed_files, $p.additions, $p.deletions)
        Write-Output ("mergeable: {0}   url: {1}" -f $p.mergeable, $p.html_url)
        Write-Output ''
        Write-Output $p.body
        if ($p.changed_files -gt 0) {
            Write-Output ''
            Write-Output '--- files ---'
            $files = Invoke-GitHub -Path "/repos/$slug/pulls/$num/files" -Query @{ per_page = 100 }
            foreach ($f in @($files)) {
                Write-Output ("  {0,-9} {1}  (+{2}/-{3})" -f $f.status, $f.filename, $f.additions, $f.deletions)
            }
        }
        Show-RateLimitFooter
        return
    }

    'commits' {
        $slug = Get-RepoSlug $Rest
        $data = Invoke-GitHub -Path "/repos/$slug/commits" -Query @{ per_page = [Math]::Min([Math]::Max($Limit, 1), 100) }
        if ($Json) { Write-Result $data; return }
        foreach ($c in @($data)) {
            $sha = $c.sha.Substring(0, 7)
            $msg = ($c.commit.message -split "`n")[0]
            Write-Output ("{0}  {1}  {2}" -f $sha, (Format-Date $c.commit.author.date), $msg)
            Write-Output ("         {0} <{1}>" -f $c.commit.author.name, $c.commit.author.email)
        }
        Show-RateLimitFooter
        return
    }

    'file' {
        $slug = Get-RepoSlug $Rest
        if ($Rest.Count -lt 2) { throw 'Missing path. Usage: file <owner/repo> <path> [-Ref branch]' }
        $path = $Rest[1]
        $q = @{}
        if ($Ref) { $q['ref'] = $Ref }
        $f = Invoke-GitHub -Path "/repos/$slug/contents/$path" -Query $q
        if ($Json) { Write-Result $f; return }
        if ($f -is [array]) {
            Write-Output "$path is a directory:"
            foreach ($entry in $f) {
                Write-Output ("  {0,-6} {1,8}  {2}" -f $entry.type, $entry.size, $entry.name)
            }
            return
        }
        Write-Output ("# {0} ({1} bytes, sha {2})" -f $f.path, $f.size, $f.sha.Substring(0, 7))
        Write-Output ''
        if ($f.encoding -eq 'base64') {
            $text = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String(($f.content -replace '\s', '')))
            Write-Output $text
        } else {
            Write-Output "(binary or too large to display inline)"
        }
        return
    }

    'branches' {
        $slug = Get-RepoSlug $Rest
        $data = Invoke-GitHub -Path "/repos/$slug/branches" -Query @{ per_page = [Math]::Min([Math]::Max($Limit, 1), 100) }
        if ($Json) { Write-Result $data; return }
        foreach ($b in @($data)) {
            Write-Output ("{0}  {1}" -f $b.name, $b.commit.sha.Substring(0, 7))
        }
        Show-RateLimitFooter
        return
    }

    'releases' {
        $slug = Get-RepoSlug $Rest
        $data = Invoke-GitHub -Path "/repos/$slug/releases" -Query @{ per_page = [Math]::Min([Math]::Max($Limit, 1), 100) }
        if ($Json) { Write-Result $data; return }
        foreach ($r in @($data)) {
            Write-Output ("{0}  {1}  {2}{3}" -f $r.tag_name, (Format-Date $r.published_at), $r.name, $(if ($r.prerelease) { ' [pre]' } else { '' }))
        }
        Show-RateLimitFooter
        return
    }

    'search-repos' {
        if ($Rest.Count -lt 1) { throw 'Missing query. Usage: search-repos "your query"' }
        $q = $Rest -join ' '
        $res = Invoke-GitHub -Path '/search/repositories' -Query @{
            q        = $q
            per_page = [Math]::Min([Math]::Max($Limit, 1), 100)
        }
        if ($Json) { Write-Result $res; return }
        Write-Output ("{0} results for '{1}'" -f $res.total_count, $q)
        foreach ($r in @($res.items)) {
            Write-Output ("  {0}  *{1}  ({2})" -f $r.full_name, $r.stargazers_count, $r.language)
            Write-Output ("    {0}" -f $r.description)
        }
        Show-RateLimitFooter
        return
    }

    'search-code' {
        if (-not $script:IsAuthed) { throw 'search-code requires authentication. Set GITHUB_TOKEN.' }
        if ($Rest.Count -lt 1) { throw 'Missing query. Usage: search-code "your query"' }
        $q = $Rest -join ' '
        $res = Invoke-GitHub -Path '/search/code' -Query @{
            q        = $q
            per_page = [Math]::Min([Math]::Max($Limit, 1), 100)
        }
        if ($Json) { Write-Result $res; return }
        Write-Output ("{0} results for '{1}'" -f $res.total_count, $q)
        foreach ($r in @($res.items)) {
            Write-Output ("  {0}" -f $r.path)
            Write-Output ("    {0}" -f $r.repository.full_name)
        }
        Show-RateLimitFooter
        return
    }

    default {
        Write-Output "Unknown command: $Action"
        Write-Output ''
        Show-Help
        exit 1
    }
}
