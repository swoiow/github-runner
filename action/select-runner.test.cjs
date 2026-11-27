"use strict";
const { test } = require("node:test");
const assert = require("node:assert/strict");
const { select } = require("./select-runner.cjs");
const config = {
  token: "test",
  allowed: "true",
  event: "push",
  labels: "Linux,X64,docker-local",
  fallback: "ubuntu-latest",
  repository: "owner/repo",
  apiUrl: "https://api.github.com",
};
const runner = {
  status: "online",
  busy: false,
  labels: ["SELF-HOSTED", "linux", "x64", "Docker-Local"].map((name) => ({
    name,
  })),
};
const response = (runners, total_count = runners.length) => ({
  ok: true,
  json: async () => ({ runners, total_count }),
});
test("idle matching runner", async () => {
  const r = await select(config, async () => response([runner]));
  assert.equal(r.selected, "self-hosted");
  assert.deepEqual(JSON.parse(r["runs-on"]), [
    "self-hosted",
    "Linux",
    "X64",
    "docker-local",
  ]);
});
test("busy, offline, absent or wrong labels use hosted", async () => {
  for (const runners of [
    [],
    [{ ...runner, busy: true }],
    [{ ...runner, status: "offline" }],
    [{ ...runner, labels: [] }],
    [{ ...runner, busy: undefined }],
  ]) {
    const r = await select(config, async () => response(runners));
    assert.equal(JSON.parse(r["runs-on"]), "ubuntu-latest");
    assert.equal(r.reason, "no-idle-match");
  }
});
test("untrusted events, disabled and missing token do not query API", async () => {
  let calls = 0;
  for (const [change, reason] of [
    [{ event: "pull_request" }, "untrusted-event"],
    [{ event: "pull_request_target" }, "untrusted-event"],
    [{ event: "workflow_run" }, "untrusted-event"],
    [{ allowed: "false" }, "not-enabled"],
    [{ token: "" }, "missing-token"],
  ]) {
    const r = await select({ ...config, ...change }, () => {
      calls++;
      throw Error("unexpected request");
    });
    assert.equal(r.reason, reason);
  }
  assert.equal(calls, 0);
});
test("permission, network and malformed-response failures fall back", async () => {
  for (const request of [
    async () => ({ ok: false }),
    async () => {
      throw Error("secret");
    },
    async () => ({ ok: true, json: async () => ({}) }),
  ]) {
    const r = await select(config, request);
    assert.equal(r.reason, "api-error");
    assert.equal(r.selected, "github-hosted");
  }
});
test("pagination finds a later runner", async () => {
  const pages = [];
  const r = await select(config, async (url) => {
    pages.push(url.searchParams.get("page"));
    return pages.length === 1
      ? response(Array(100).fill({ ...runner, busy: true }), 101)
      : response([runner], 101);
  });
  assert.deepEqual(pages, ["1", "2"]);
  assert.equal(r.selected, "self-hosted");
});
test("custom fallback and mandatory self-hosted label", async () => {
  const r = await select(
    { ...config, labels: "docker-local", fallback: "ubuntu-24.04" },
    async () => response([{ ...runner, labels: [{ name: "docker-local" }] }]),
  );
  assert.equal(JSON.parse(r["runs-on"]), "ubuntu-24.04");
});
test("invalid fallback fails rather than emit unsafe scheduling value", async () => {
  await assert.rejects(
    select({ ...config, fallback: "self-hosted" }),
    /fallback/,
  );
});
