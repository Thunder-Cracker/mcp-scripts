const API_BASE = "https://api.github.com";

export class GitHubError extends Error {
  constructor(
    message: string,
    public readonly status: number,
  ) {
    super(message);
    this.name = "GitHubError";
  }
}

export interface RequestOptions {
  method?: "GET" | "POST" | "PATCH" | "PUT" | "DELETE";
  query?: Record<string, string | number | boolean | undefined>;
  body?: unknown;
}

export function hasToken(): boolean {
  return Boolean(process.env.GITHUB_TOKEN);
}

/**
 * Minimal GitHub REST client built on the global fetch (Node 20+).
 * Throws GitHubError with the API message and HTTP status on failure.
 */
export async function gh<T>(path: string, options: RequestOptions = {}): Promise<T> {
  const url = new URL(API_BASE + path);
  for (const [key, value] of Object.entries(options.query ?? {})) {
    if (value !== undefined) {
      url.searchParams.set(key, String(value));
    }
  }

  const headers: Record<string, string> = {
    Accept: "application/vnd.github+json",
    "X-GitHub-Api-Version": "2022-11-28",
    "User-Agent": "github-mcp",
  };

  const token = process.env.GITHUB_TOKEN;
  if (token) {
    headers.Authorization = `Bearer ${token}`;
  }
  if (options.body !== undefined) {
    headers["Content-Type"] = "application/json";
  }

  const response = await fetch(url, {
    method: options.method ?? "GET",
    headers,
    body: options.body === undefined ? undefined : JSON.stringify(options.body),
  });

  if (!response.ok) {
    let detail = response.statusText;
    try {
      const payload = (await response.json()) as { message?: string };
      if (payload?.message) {
        detail = payload.message;
      }
    } catch {
      // The error body was not JSON.
    }
    if (response.status === 403 && detail.toLowerCase().includes("rate limit")) {
      detail += hasToken()
        ? " (token quota exhausted; it resets hourly)"
        : " (set GITHUB_TOKEN to raise the limit from 60 to 5000 requests/hour)";
    }
    throw new GitHubError(detail, response.status);
  }

  if (response.status === 204) {
    return undefined as T;
  }
  return (await response.json()) as T;
}
