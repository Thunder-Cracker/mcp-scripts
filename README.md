# mcp-scripts

Scaffolding and utilities for building [Model Context Protocol](https://modelcontextprotocol.io) servers
that actually work: typed tools, a real stdio handshake test, and a fully implemented GitHub
server you can point an agent at today.

![ci](https://github.com/Thunder-Cracker/mcp-scripts/actions/workflows/ci.yml/badge.svg)

## Why

Most MCP scaffolds stop at "hello world". These don't:

- Every generated tool is **registered, typed with zod, and wired to error handling**.
- `mcp-smoke-test.mjs` spawns the server, performs `initialize`, lists tools, and optionally
  calls one - so "it builds" is never mistaken for "it works".
- Templates encode the rules that break servers: stdout belongs to the protocol, tool names
  are snake_case, descriptions say when to call the tool.
- CI builds the example on Node 20/22/24 and regenerates a project from the templates.

## Quick start

```powershell
git clone https://github.com/Thunder-Cracker/mcp-scripts.git
cd mcp-scripts

.\scripts\New-McpServer.ps1 my-server -Tools "search_docs,read_doc" -Install
cd my-server
npm run build
node ..\scripts\mcp-smoke-test.mjs dist\index.js
```

Output:

```
OK: my-server 0.1.0 exposes 2 tool(s):
  - search_docs: ...
  - read_doc: ...
```

## Layout

```
scripts/
  New-McpServer.ps1     scaffold a project from templates/
  Add-McpTool.ps1       append a typed tool stub to an existing project
  New-GitHubRepo.ps1    git init + gh repo create + push
  mcp-smoke-test.mjs    initialize handshake, tools/list, optional tools/call
  GitHub.ps1            GitHub REST API from the terminal (no deps)
  lib/McpToolkit.psm1   shared helpers
templates/              package.json, tsconfig, src/index.ts, src/tools.ts, README
examples/github-mcp/    complete reference server: 12 GitHub tools
```

## Scripts

### New-McpServer.ps1

```powershell
.\scripts\New-McpServer.ps1 weather-mcp `
  -Description "Forecasts and geocoding." `
  -Tools "geocode_city,get_forecast" `
  -Path C:\src\weather-mcp `
  -Install
```

Creates the project, registers one tool stub per name, and optionally runs `npm install`.
Without `-Install` you get the files and a reminder to run it.

### Add-McpTool.ps1

```powershell
.\scripts\Add-McpTool.ps1 fetch_page
```

Insertion-safe: checks for duplicates, verifies the file still has the scaffold shape, and
refuses to guess if `src/tools.ts` was heavily restructured.

### mcp-smoke-test.mjs

```powershell
node scripts/mcp-smoke-test.mjs dist/index.js
node scripts/mcp-smoke-test.mjs dist/index.js --call get_repository --args '{"owner":"octocat","repo":"Hello-World"}'
```

Exits non-zero on timeout, protocol error, zero tools, or a tool call that returns `isError`.
Zero dependencies, so it works in CI and in scratch folders.

### New-GitHubRepo.ps1

```powershell
.\scripts\New-GitHubRepo.ps1 my-server -Description "Docs tools for my team."
```

Initializes git, commits, creates the repository under the authenticated `gh` account, adds
`origin`, and pushes `main`. Use `-Visibility private` or `-NoPush` as needed.

## What "complete" means in the templates

| Concern | Handling |
| --- | --- |
| Transport | `StdioServerTransport`, protocol messages only on stdout |
| Tool schema | zod raw shape with `.describe()` on every field |
| Errors | Thrown errors become `isError: true` tool results, not crashes |
| Output size | Text results clipped at 40k chars |
| Build | `tsc` with `strict`, NodeNext ESM, source maps |
| Client config | README template has Claude Desktop and OpenCode snippets |

## Example: `examples/github-mcp`

A working GitHub MCP server built on the REST API with `fetch` (no Octokit):

| Tool | Purpose |
| --- | --- |
| `get_repository` | Repo metadata, stars, language, license |
| `list_issues` | Issues (PRs excluded), filter by state |
| `get_issue` | One issue, optionally with comments |
| `create_issue` | Open an issue |
| `add_issue_comment` | Comment on an issue or PR |
| `list_pull_requests` | PR list with branch info |
| `get_pull_request` | Diff stats and changed files |
| `get_file_contents` | Read a file or list a directory at any ref |
| `list_commits` | Recent commits |
| `search_repositories` | Repo search with qualifiers |
| `search_code` | Code search (requires a token) |
| `get_authenticated_user` | Token identity + remaining quota |

```powershell
cd examples/github-mcp
npm install
npm run build
$env:GITHUB_TOKEN = "ghp_..."   # optional: 60 -> 5000 requests/hour
node ../../scripts/mcp-smoke-test.mjs dist/index.js
```

See [examples/github-mcp/README.md](examples/github-mcp/README.md) for client configuration.

## Requirements

- Windows PowerShell 5.1+ or PowerShell 7 (the scripts), Node.js 20+ (the servers)
- `gh` CLI authenticated with `gh auth login` for `New-GitHubRepo.ps1`

## Verified

Build, handshake, and live API call tested on Node.js 26.14.0, TypeScript 5.9,
`@modelcontextprotocol/sdk` 1.32.2, zod 4.

## License

MIT
