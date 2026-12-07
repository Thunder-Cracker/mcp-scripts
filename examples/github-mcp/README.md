# github-mcp

An MCP server for the GitHub REST API. Twelve tools, no SDK dependency beyond the
official MCP TypeScript SDK and zod. Uses the global `fetch` available in Node 20+.

## Tools

| Tool | Writes | Description |
| --- | --- | --- |
| `get_repository` | no | Description, stars, forks, language, license, default branch |
| `list_issues` | no | Issues sorted by recent activity; pull requests excluded |
| `get_issue` | no | One issue, optionally with its comment thread |
| `create_issue` | yes | Open an issue with body and labels |
| `add_issue_comment` | yes | Comment on an issue or pull request |
| `list_pull_requests` | no | PRs with state, draft flag, and branch pair |
| `get_pull_request` | no | Diff stats plus the changed-file list |
| `get_file_contents` | no | Read a file or list a directory at any ref |
| `list_commits` | no | Recent commits on a branch or SHA |
| `search_repositories` | no | Repository search with GitHub qualifiers |
| `search_code` | no | Code search; requires a token |
| `get_authenticated_user` | no | Token identity and remaining quota |

Write tools only work when `GITHUB_TOKEN` has write scope for the target repository.

## Setup

```powershell
npm install
npm run build
```

`GITHUB_TOKEN` is optional for public data. Without it you get 60 requests/hour;
with a fine-grained or classic PAT you get 5000. Suggested scopes: `repo`,
`read:org` (plus `workflow` if you touch Actions files).

```powershell
$env:GITHUB_TOKEN = "ghp_..."
node dist/index.js
```

The server speaks MCP on stdio. Anything it prints to stdout that is not a protocol
message will break the client, so diagnostics go to stderr.

## Client configuration

Claude Desktop (`claude_desktop_config.json`):

```json
{
  "mcpServers": {
    "github": {
      "command": "node",
      "args": ["C:\\src\\mcp-scripts\\examples\\github-mcp\\dist\\index.js"],
      "env": {
        "GITHUB_TOKEN": "ghp_your_token_here"
      }
    }
  }
}
```

OpenCode (`opencode.json`):

```json
{
  "mcp": {
    "github": {
      "type": "local",
      "command": ["node", "C:\\src\\mcp-scripts\\examples\\github-mcp\\dist\\index.js"],
      "environment": {
        "GITHUB_TOKEN": "ghp_your_token_here"
      },
      "enabled": true
    }
  }
}
```

## Verify

```powershell
node ../../scripts/mcp-smoke-test.mjs dist/index.js
node ../../scripts/mcp-smoke-test.mjs dist/index.js --call get_repository --args '{"owner":"octocat","repo":"Hello-World"}'
```

Expected: the server reports 12 tools, and the second command returns repository
metadata from the live API.

## Notes

- Anonymous calls are fine for `get_repository`, `list_issues`, and searches; `search_code`
  and `get_authenticated_user` require a token and return a clear tool error otherwise.
- Rate-limit failures include a hint about setting `GITHUB_TOKEN`.
- Tool results are JSON text clipped at 40,000 characters.
