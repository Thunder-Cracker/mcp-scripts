# {{PACKAGE}}

{{DESCRIPTION}}

## Requirements

- Node.js 20 or newer

## Develop

```powershell
npm install
npm run build
npm run dev       # run from source with tsx
npm run inspect   # open the MCP Inspector against the built server
```

## Test the handshake

From a checkout of `mcp-scripts`:

```powershell
node scripts/mcp-smoke-test.mjs <path-to-project>/dist/index.js
```

## Register it

Claude Desktop (`claude_desktop_config.json`) or any client using the same shape:

```json
{
  "mcpServers": {
    "{{PACKAGE}}": {
      "command": "node",
      "args": ["<absolute-path>/dist/index.js"],
      "env": {}
    }
  }
}
```

OpenCode (`opencode.json`):

```json
{
  "mcp": {
    "{{PACKAGE}}": {
      "type": "local",
      "command": ["node", "<absolute-path>/dist/index.js"],
      "enabled": true
    }
  }
}
```

## Layout

- `src/index.ts` - server bootstrap and stdio transport
- `src/tools.ts` - tool registrations with zod input schemas
- `dist/` - build output (`npm run build`)

Tool names are snake_case. Keep stdout clean: the MCP transport owns it, so log with
`console.error` only.
