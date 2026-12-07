import { z } from "zod";
import type { McpServer } from "@modelcontextprotocol/sdk/server/mcp.js";
import { GitHubError, gh, hasToken } from "./github.js";

type ToolResult = {
  content: Array<{ type: "text"; text: string }>;
  isError?: boolean;
};

const MAX_CHARS = 40_000;

function ok(value: unknown): ToolResult {
  const text = typeof value === "string" ? value : JSON.stringify(value, null, 2);
  const clipped =
    text.length > MAX_CHARS ? `${text.slice(0, MAX_CHARS)}\n... (truncated)` : text;
  return { content: [{ type: "text", text: clipped }] };
}

function fail(message: string): ToolResult {
  return { isError: true, content: [{ type: "text", text: message }] };
}

async function run(fn: () => Promise<unknown>): Promise<ToolResult> {
  try {
    return ok(await fn());
  } catch (error) {
    if (error instanceof GitHubError) {
      return fail(`GitHub API error (${error.status}): ${error.message}`);
    }
    return fail(error instanceof Error ? error.message : String(error));
  }
}

const owner = z.string().min(1).describe("Repository owner (user or organization)");
const repo = z.string().min(1).describe("Repository name");
const state = z
  .enum(["open", "closed", "all"])
  .default("open")
  .describe("State filter");
const limit = z
  .number()
  .int()
  .min(1)
  .max(100)
  .default(10)
  .describe("Maximum number of results (1-100)");

interface Issue {
  number: number;
  title: string;
  state: string;
  html_url: string;
  user: { login: string } | null;
  labels: Array<{ name?: string } | string>;
  comments: number;
  created_at: string;
  body: string | null;
  pull_request?: unknown;
}

interface PullRequest {
  number: number;
  title: string;
  state: string;
  draft?: boolean;
  merged_at: string | null;
  html_url: string;
  user: { login: string } | null;
  head: { ref: string };
  base: { ref: string };
  commits: number;
  changed_files: number;
  additions: number;
  deletions: number;
  created_at: string;
  body: string | null;
}

function labelNames(labels: Issue["labels"]): string[] {
  return labels.map((label) => (typeof label === "string" ? label : label.name ?? "")).filter(Boolean);
}

export function registerTools(server: McpServer): void {
  server.registerTool(
    "get_repository",
    {
      title: "Get repository",
      description:
        "Get metadata for a GitHub repository: description, stars, forks, open issues, language, default branch, license, and URL.",
      inputSchema: { owner, repo },
      annotations: { readOnlyHint: true },
    },
    async ({ owner, repo }) =>
      run(async () => {
        const r = await gh<Record<string, any>>(`/repos/${owner}/${repo}`);
        return {
          full_name: r.full_name,
          description: r.description,
          private: r.private,
          archived: r.archived,
          stars: r.stargazers_count,
          forks: r.forks_count,
          watchers: r.subscribers_count,
          open_issues: r.open_issues_count,
          language: r.language,
          default_branch: r.default_branch,
          license: r.license?.spdx_id ?? null,
          updated_at: r.updated_at,
          url: r.html_url,
        };
      }),
  );

  server.registerTool(
    "list_issues",
    {
      title: "List issues",
      description: "List issues in a repository, most recently updated first. Pull requests are excluded.",
      inputSchema: { owner, repo, state, limit },
      annotations: { readOnlyHint: true },
    },
    async ({ owner, repo, state, limit }) =>
      run(async () => {
        const issues = await gh<Issue[]>(`/repos/${owner}/${repo}/issues`, {
          query: { state, per_page: limit, sort: "updated" },
        });
        return issues
          .filter((issue) => !issue.pull_request)
          .map((issue) => ({
            number: issue.number,
            title: issue.title,
            state: issue.state,
            labels: labelNames(issue.labels),
            comments: issue.comments,
            author: issue.user?.login ?? null,
            created_at: issue.created_at,
            url: issue.html_url,
          }));
      }),
  );

  server.registerTool(
    "get_issue",
    {
      title: "Get issue",
      description: "Get a single issue with its body and, optionally, its comments.",
      inputSchema: {
        owner,
        repo,
        number: z.number().int().positive().describe("Issue number"),
        include_comments: z.boolean().default(false).describe("Also fetch the comment thread"),
      },
      annotations: { readOnlyHint: true },
    },
    async ({ owner, repo, number, include_comments }) =>
      run(async () => {
        const issue = await gh<Issue>(`/repos/${owner}/${repo}/issues/${number}`);
        const comments = include_comments
          ? await gh<Array<Record<string, any>>>(`/repos/${owner}/${repo}/issues/${number}/comments`, {
              query: { per_page: 50 },
            })
          : [];
        return {
          number: issue.number,
          title: issue.title,
          state: issue.state,
          labels: labelNames(issue.labels),
          author: issue.user?.login ?? null,
          created_at: issue.created_at,
          url: issue.html_url,
          body: issue.body,
          comments: comments.map((c) => ({
            author: c.user?.login,
            created_at: c.created_at,
            body: c.body,
          })),
        };
      }),
  );

  server.registerTool(
    "create_issue",
    {
      title: "Create issue",
      description: "Open a new issue in a repository. Requires a token with issue write access.",
      inputSchema: {
        owner,
        repo,
        title: z.string().min(1).describe("Issue title"),
        body: z.string().optional().describe("Issue body in GitHub-flavored Markdown"),
        labels: z.array(z.string()).optional().describe("Label names to apply"),
      },
      annotations: { readOnlyHint: false, destructiveHint: false },
    },
    async ({ owner, repo, title, body, labels }) =>
      run(async () => {
        const created = await gh<Issue>(`/repos/${owner}/${repo}/issues`, {
          method: "POST",
          body: { title, body, labels },
        });
        return { number: created.number, title: created.title, url: created.html_url };
      }),
  );

  server.registerTool(
    "add_issue_comment",
    {
      title: "Comment on issue or pull request",
      description: "Add a comment to an issue or pull request. Requires a token with write access.",
      inputSchema: {
        owner,
        repo,
        number: z.number().int().positive().describe("Issue or pull request number"),
        body: z.string().min(1).describe("Comment text in GitHub-flavored Markdown"),
      },
      annotations: { readOnlyHint: false, destructiveHint: false },
    },
    async ({ owner, repo, number, body }) =>
      run(async () => {
        const created = await gh<Record<string, any>>(`/repos/${owner}/${repo}/issues/${number}/comments`, {
          method: "POST",
          body: { body },
        });
        return { url: created.html_url };
      }),
  );

  server.registerTool(
    "list_pull_requests",
    {
      title: "List pull requests",
      description: "List pull requests in a repository, most recently updated first.",
      inputSchema: { owner, repo, state, limit },
      annotations: { readOnlyHint: true },
    },
    async ({ owner, repo, state, limit }) =>
      run(async () => {
        const pulls = await gh<PullRequest[]>(`/repos/${owner}/${repo}/pulls`, {
          query: { state, per_page: limit, sort: "updated" },
        });
        return pulls.map((p) => ({
          number: p.number,
          title: p.title,
          state: p.merged_at ? "merged" : p.state,
          draft: Boolean(p.draft),
          branch: `${p.head.ref} -> ${p.base.ref}`,
          author: p.user?.login ?? null,
          created_at: p.created_at,
          url: p.html_url,
        }));
      }),
  );

  server.registerTool(
    "get_pull_request",
    {
      title: "Get pull request",
      description: "Get a pull request with diff stats and the list of changed files.",
      inputSchema: {
        owner,
        repo,
        number: z.number().int().positive().describe("Pull request number"),
      },
      annotations: { readOnlyHint: true },
    },
    async ({ owner, repo, number }) =>
      run(async () => {
        const pr = await gh<PullRequest>(`/repos/${owner}/${repo}/pulls/${number}`);
        const files = await gh<Array<Record<string, any>>>(
          `/repos/${owner}/${repo}/pulls/${number}/files`,
          { query: { per_page: 100 } },
        );
        return {
          number: pr.number,
          title: pr.title,
          state: pr.merged_at ? "merged" : pr.state,
          draft: Boolean(pr.draft),
          branch: `${pr.head.ref} -> ${pr.base.ref}`,
          commits: pr.commits,
          changed_files: pr.changed_files,
          additions: pr.additions,
          deletions: pr.deletions,
          body: pr.body,
          url: pr.html_url,
          files: files.map((f) => ({
            filename: f.filename,
            status: f.status,
            additions: f.additions,
            deletions: f.deletions,
          })),
        };
      }),
  );

  server.registerTool(
    "get_file_contents",
    {
      title: "Get file contents",
      description:
        "Read a file from a repository at an optional ref (branch, tag, or commit SHA). Directories return their entries.",
      inputSchema: {
        owner,
        repo,
        path: z.string().min(1).describe("Path relative to the repository root"),
        ref: z.string().optional().describe("Branch, tag, or commit SHA (defaults to the default branch)"),
      },
      annotations: { readOnlyHint: true },
    },
    async ({ owner, repo, path, ref }) =>
      run(async () => {
        const data = await gh<any>(`/repos/${owner}/${repo}/contents/${path}`, { query: { ref } });
        if (Array.isArray(data)) {
          return data.map((entry) => ({ name: entry.name, type: entry.type, size: entry.size }));
        }
        const isText = data.encoding === "base64" && data.size < 200_000;
        const content = isText
          ? Buffer.from(String(data.content).replace(/\s/g, ""), "base64").toString("utf8")
          : null;
        return {
          path: data.path,
          sha: data.sha,
          size: data.size,
          truncated: !isText,
          content: content ?? "(binary or too large to inline)",
        };
      }),
  );

  server.registerTool(
    "list_commits",
    {
      title: "List commits",
      description: "List recent commits on the default branch (or a given branch or SHA).",
      inputSchema: {
        owner,
        repo,
        limit,
        branch: z.string().optional().describe("Branch name or commit SHA"),
      },
      annotations: { readOnlyHint: true },
    },
    async ({ owner, repo, limit, branch }) =>
      run(async () => {
        const commits = await gh<Array<Record<string, any>>>(`/repos/${owner}/${repo}/commits`, {
          query: { per_page: limit, sha: branch },
        });
        return commits.map((c) => ({
          sha: c.sha.slice(0, 7),
          message: String(c.commit.message).split("\n")[0],
          author: c.commit.author?.name,
          date: c.commit.author?.date,
        }));
      }),
  );

  server.registerTool(
    "search_repositories",
    {
      title: "Search repositories",
      description:
        "Search GitHub repositories. Supports qualifiers such as language:typescript, stars:>100, org:name.",
      inputSchema: {
        query: z.string().min(1).describe("GitHub search query"),
        limit,
      },
      annotations: { readOnlyHint: true },
    },
    async ({ query, limit }) =>
      run(async () => {
        const result = await gh<Record<string, any>>("/search/repositories", {
          query: { q: query, per_page: limit },
        });
        return {
          total_count: result.total_count,
          items: (result.items ?? []).map((r: Record<string, any>) => ({
            full_name: r.full_name,
            description: r.description,
            stars: r.stargazers_count,
            language: r.language,
            url: r.html_url,
          })),
        };
      }),
  );

  server.registerTool(
    "search_code",
    {
      title: "Search code",
      description:
        "Search code across GitHub. Requires GITHUB_TOKEN. Supports qualifiers such as repo:owner/name, language:ts.",
      inputSchema: {
        query: z.string().min(1).describe("GitHub code search query"),
        limit,
      },
      annotations: { readOnlyHint: true },
    },
    async ({ query, limit }) =>
      run(async () => {
        if (!hasToken()) {
          return "search_code requires authentication: set GITHUB_TOKEN.";
        }
        const result = await gh<Record<string, any>>("/search/code", {
          query: { q: query, per_page: limit },
        });
        return {
          total_count: result.total_count,
          items: (result.items ?? []).map((item: Record<string, any>) => ({
            path: item.path,
            repository: item.repository?.full_name,
            url: item.html_url,
          })),
        };
      }),
  );

  server.registerTool(
    "get_authenticated_user",
    {
      title: "Get authenticated user",
      description: "Return the account associated with GITHUB_TOKEN, plus remaining API quota.",
      inputSchema: {},
      annotations: { readOnlyHint: true },
    },
    async () =>
      run(async () => {
        if (!hasToken()) {
          throw new GitHubError("not authenticated: set GITHUB_TOKEN", 401);
        }
        const [user, rate] = await Promise.all([
          gh<Record<string, any>>("/user"),
          gh<Record<string, any>>("/rate_limit"),
        ]);
        return {
          login: user.login,
          name: user.name,
          public_repos: user.public_repos,
          followers: user.followers,
          url: user.html_url,
          rate_limit: {
            remaining: rate.resources?.core?.remaining,
            limit: rate.resources?.core?.limit,
          },
        };
      }),
  );
}
