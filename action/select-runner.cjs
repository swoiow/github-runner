"use strict";
const fs = require("node:fs");
const trustedEvents = new Set([
  "push",
  "workflow_dispatch",
  "schedule",
  "release",
]);

function matches(runner, labels) {
  if (
    !runner ||
    runner.status !== "online" ||
    runner.busy !== false ||
    !Array.isArray(runner.labels)
  )
    return false;
  const available = new Set(
    runner.labels.map((label) => String(label?.name || "").toLowerCase()),
  );
  return labels.every((label) => available.has(label.toLowerCase()));
}

async function select(
  { token, allowed, event, labels, fallback, repository, apiUrl },
  request = fetch,
) {
  if (!/^(ubuntu|windows|macos)-[a-zA-Z0-9][a-zA-Z0-9_.-]*$/.test(fallback)) {
    throw new Error("fallback must be a GitHub-hosted OS label");
  }
  const hosted = (reason) => ({
    "runs-on": JSON.stringify(fallback),
    selected: "github-hosted",
    reason,
  });
  if (!trustedEvents.has(event)) return hosted("untrusted-event");
  if (allowed !== "true") return hosted("not-enabled");
  if (!token) return hosted("missing-token");
  const required = [
    ...new Map(
      [
        "self-hosted",
        ...labels
          .split(",")
          .map((s) => s.trim())
          .filter(Boolean),
      ].map((s) => [s.toLowerCase(), s]),
    ).values(),
  ];
  if (required.length < 2) return hosted("missing-labels");
  if (!/^[\w.-]+\/[\w.-]+$/.test(repository))
    return hosted("invalid-repository");

  // A single deadline covers all pages. This observation does not reserve a runner.
  const signal = AbortSignal.timeout(15000);
  try {
    for (let page = 1; page <= 100; page++) {
      const url = new URL(
        apiUrl.replace(/\/$/, "") + "/repos/" + repository + "/actions/runners",
      );
      url.searchParams.set("per_page", "100");
      url.searchParams.set("page", String(page));
      const response = await request(url, {
        headers: {
          Authorization: "Bearer " + token,
          Accept: "application/vnd.github+json",
          "X-GitHub-Api-Version": "2022-11-28",
        },
        redirect: "error",
        signal,
      });
      if (!response.ok) return hosted("api-error");
      const data = await response.json();
      if (!Array.isArray(data.runners)) return hosted("api-error");
      if (data.runners.some((runner) => matches(runner, required))) {
        return {
          "runs-on": JSON.stringify(required),
          selected: "self-hosted",
          reason: "idle-match",
        };
      }
      if (data.runners.length < 100 || page * 100 >= data.total_count)
        return hosted("no-idle-match");
    }
    return hosted("scan-limit");
  } catch {
    // Do not log response bodies or exception details that could contain credentials.
    return hosted("api-error");
  }
}

async function main() {
  const input = (key) => process.env["INPUT_" + key.toUpperCase()] || "";
  const result = await select({
    token: input("token"),
    allowed: input("allow-self-hosted"),
    event: process.env.GITHUB_EVENT_NAME,
    labels: input("labels"),
    fallback: input("fallback"),
    repository: process.env.GITHUB_REPOSITORY || "",
    apiUrl: process.env.GITHUB_API_URL || "https://api.github.com",
  });
  for (const [key, value] of Object.entries(result)) {
    fs.appendFileSync(process.env.GITHUB_OUTPUT, key + "=" + value + "\n");
  }
  console.log(
    "Runner decision: " + result.selected + " (" + result.reason + ")",
  );
}

if (require.main === module) {
  main().catch(() => {
    console.error("Runner selector configuration or output error");
    process.exitCode = 1;
  });
}
module.exports = { select, matches };
