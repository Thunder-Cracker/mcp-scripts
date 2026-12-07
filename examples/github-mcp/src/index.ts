#!/usr/bin/env node
import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { registerTools } from "./tools.js";

const server = new McpServer({
  name: "github-mcp",
  version: "0.1.0",
});

registerTools(server);

async function main(): Promise<void> {
  const transport = new StdioServerTransport();
  await server.connect(transport);

  // stdout is reserved for protocol messages. Log to stderr only.
  if (process.env.GITHUB_TOKEN) {
    console.error("github-mcp: listening on stdio (authenticated).");
  } else {
    console.error(
      "github-mcp: listening on stdio (no GITHUB_TOKEN: public data, 60 requests/hour).",
    );
  }
}

main().catch((error: unknown) => {
  console.error("github-mcp: fatal error", error);
  process.exit(1);
});
