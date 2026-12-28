import assert from "node:assert/strict";
import { test } from "node:test";
import { chatAction, diagramGroups, initials, prTags, relativeTime, reviewTags, subagentTree } from "../ui/rules.js";

const now = Date.parse("2026-12-28T12:00:00Z");
const pr = (over) => ({
  checksFailed: 0, checksPending: 0, mergeable: "MERGEABLE", reviewDecision: null, unresolvedThreads: 0, isDraft: false, ...over,
});
const tags = (over, state) =>
  prTags({ pr: pr(over), agents: state ? ["a"] : [] }, new Map([["a", { state }]])).map((t) => t.text);

test("the most actionable tags come first", () => {
  assert.deepEqual(
    tags({ checksFailed: 1, checksPending: 3, mergeable: "CONFLICTING", reviewDecision: "CHANGES_REQUESTED", unresolvedThreads: 2 }, "needsYou"),
    ["Agent needs you", "1 failing", "Conflicts", "Changes requested", "2 unresolved", "3 running"]);
});

test("a quiet PR says what it waits for", () => {
  assert.deepEqual(tags({ reviewDecision: "APPROVED" }, "working"), ["Agent working", "Ready to merge"]);
  assert.deepEqual(tags({ reviewDecision: "APPROVED" }, "needsYou"), ["Agent needs you", "Ready to merge"]);
  assert.deepEqual(tags({ reviewDecision: "REVIEW_REQUIRED" }), ["Awaiting review"]);
  assert.deepEqual(tags({ reviewDecision: "APPROVED", checksFailed: 2 }), ["2 failing", "Approved"]);
  assert.deepEqual(tags({ isDraft: true }), []);
});

test("a review request turns orange after a day", () => {
  const review = (hours) => reviewTags({ pr: pr(), requestedAt: new Date(now - hours * 3600e3).toISOString() }, true, now)[0];
  assert.deepEqual(review(3), { text: "Waiting 3h", color: "grey" });
  assert.deepEqual(review(26), { text: "Waiting 1d", color: "orange" });
});

test("times", () => {
  const ago = (s) => relativeTime(new Date(now - s * 1000).toISOString(), now);
  assert.deepEqual([-5, 59, 60, 3600, 86400 * 2].map(ago), ["0s", "59s", "1m", "1h", "2d"]);
});

test("the diagram shows busy agents and the ones that just stopped", () => {
  const agent = (id, state, minutes) => ({ id, state, subagents: [], lastActivity: new Date(now - minutes * 60e3).toISOString() });
  const { trees, idle } = diagramGroups([agent("busy", "working", 0), agent("recent", "idle", 1), agent("old", "idle", 60)], now);
  assert.deepEqual([trees.map((a) => a.id), idle.map((a) => a.id)], [["busy"], ["recent"]]);
});

test("subagents nest under the one that started them, and a missing or circular parent loses none that has a root", () => {
  const sub = (id, parentID, activity = "working") => ({ id, parentID, activity });
  const names = (list) => list.map((s) => (s.children.length ? { [s.id]: names(s.children) } : s.id));
  assert.deepEqual(names(subagentTree({ subagents: [sub("done", undefined, "none"), sub("a"), sub("b", "a"), sub("orphan", "gone")] })),
    [{ a: ["b"] }, "orphan", "done"]);
});

test("only chats that can be opened from here are offered", () => {
  assert.equal(chatAction({ kind: "local", running: true, cwd: "/x" }), null);
  assert.equal(chatAction({ kind: "local", running: false, cwd: "/x" }), "Resumes in a new terminal");
  assert.equal(chatAction({ kind: "t3", url: "t3code://threads/a/b" }), "Opens in T3 Code");
  assert.equal(chatAction({ kind: "antigravity" }), null);
});

test("initials", () => assert.deepEqual(["jane-doe", "bob", "_x"].map(initials), ["JD", "BO", "_X"]));
