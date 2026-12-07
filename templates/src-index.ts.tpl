#!/usr/bin/env node
import { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { StdioServerTransport } from "@modelcontextprotocol/sdk/server/stdio.js";
import { registerTools } from "./tools.js";

const server = new McpServer({
  name: "{{PACKAGE}}",
  version: "0.1.0",
});

registerTools(server);

async function main(): Promise<void> {
  const transport = new StdioServerTransport();
  await server.connect(transport);

  // stdout is reserved for protocol messages. Log to stderr only.
  console.error("{{PACKAGE}}: listening on stdio.");
}

main().catch((error: unknown) => {
  console.error("{{PACKAGE}}: fatal error", error);
  process.exit(1);
});
