import { z } from "zod";
import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";

type ToolResult = {
  content: Array<{ type: "text"; text: string }>;
  isError?: boolean;
};

const MAX_CHARS = 40_000;

/** Serialize a value into an MCP text result, clipped to a sane size. */
function ok(value: unknown): ToolResult {
  const text = typeof value === "string" ? value : JSON.stringify(value, null, 2);
  const clipped =
    text.length > MAX_CHARS ? `${text.slice(0, MAX_CHARS)}\n... (truncated)` : text;
  return { content: [{ type: "text", text: clipped }] };
}

/** Return a structured tool error. The client shows isError results as failures. */
function fail(message: string): ToolResult {
  return { isError: true, content: [{ type: "text", text: message }] };
}

/** Run a handler body and convert thrown errors into tool errors. */
async function run(fn: () => Promise<unknown>): Promise<ToolResult> {
  try {
    return ok(await fn());
  } catch (error) {
    return fail(error instanceof Error ? error.message : String(error));
  }
}

export function registerTools(server: McpServer): void {
{{TOOLS}}
}
