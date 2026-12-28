// What the panel says about a PR or an agent, without any drawing. The Mac app's PanelView.swift has
// the same rules for the rows; keep them alike. The diagram is only here.

const seconds = (date, now) => (now - Date.parse(date)) / 1000;

/** "12s", "3m", "5h", "2d". */
export function relativeTime(date, now = Date.now()) {
  if (!date) return "";
  const s = Math.max(0, Math.floor(seconds(date, now)));
  if (s < 60) return `${s}s`;
  if (s < 3600) return `${Math.floor(s / 60)}m`;
  if (s < 86400) return `${Math.floor(s / 3600)}h`;
  return `${Math.floor(s / 86400)}d`;
}

/** "Oct 24", with the year when it isn't this year. */
export function shortDate(date, now = Date.now()) {
  if (!date) return "";
  const thisYear = new Date(date).getFullYear() === new Date(now).getFullYear();
  return new Date(date).toLocaleDateString("en-US", {
    month: "short",
    day: "numeric",
    ...(thisYear ? {} : { year: "numeric" }),
  });
}

const stateOrder = ["needsYou", "working", "watching", "idle"];

function problems(pr) {
  const tags = [];
  if (pr.checksFailed > 0) tags.push({ text: `${pr.checksFailed} failing`, color: "red" });
  if (pr.mergeable === "CONFLICTING") tags.push({ text: "Conflicts", color: "red" });
  return tags;
}

const running = (pr) => (pr.checksPending > 0 ? [{ text: `${pr.checksPending} running`, color: "yellow" }] : []);

/** One of your PRs' tags, most actionable first, since the last ones are cut short when space runs out. */
export function prTags(row, agentsByID) {
  const { pr } = row;
  const states = row.agents.map((id) => agentsByID.get(id)?.state).filter(Boolean);
  const state = stateOrder.find((s) => states.includes(s));
  const tags = [];
  if (state === "needsYou") tags.push({ text: "Agent needs you", color: "orange" });
  tags.push(...problems(pr));
  if (pr.reviewDecision === "CHANGES_REQUESTED") tags.push({ text: "Changes requested", color: "orange" });
  if (pr.unresolvedThreads > 0) tags.push({ text: `${pr.unresolvedThreads} unresolved`, color: "orange" });
  tags.push(...running(pr));

  const blocked = tags.length > (state === "needsYou" ? 1 : 0);
  if (pr.reviewDecision === "APPROVED" && blocked) tags.push({ text: "Approved", color: "green" });
  if (state === "working") tags.push({ text: "Agent working", color: "green" });
  if (state === "watching") tags.push({ text: "Agent watching", color: "blue" });

  if (!blocked && !pr.isDraft) {
    if (pr.reviewDecision === "REVIEW_REQUIRED") tags.push({ text: "Awaiting review" });
    else if (pr.mergeable === "MERGEABLE") tags.push({ text: "Ready to merge" });
  }
  return tags;
}

/** The tags of someone else's PR, either waiting for your review or changed since it. */
export function reviewTags(review, requested, now = Date.now()) {
  const tags = [];
  if (requested) {
    if (review.requestedAt) {
      // Over a day without a review is worth a nudge.
      const late = seconds(review.requestedAt, now) > 86400;
      tags.push({ text: `Waiting ${relativeTime(review.requestedAt, now)}`, color: late ? "orange" : "grey" });
    }
  } else {
    tags.push({ text: "New commits", color: "blue" });
    if (review.myReview === "APPROVED") tags.push({ text: "Approved by you", color: "green" });
    if (review.myReview === "CHANGES_REQUESTED") tags.push({ text: "You requested changes", color: "orange" });
  }
  return [...tags, ...problems(review.pr), ...running(review.pr)];
}

export const runningSubagents = (agent) => agent.subagents.filter((s) => s.activity !== "none").length;

/** The agents drawn as trees (busy, or with a subagent running), and the ones idle for under 10 minutes. */
export function diagramGroups(agents, now = Date.now()) {
  const busy = (a) => a.state !== "idle" || runningSubagents(a) > 0;
  return {
    trees: agents.filter(busy),
    idle: agents.filter((a) => !busy(a) && a.lastActivity && seconds(a.lastActivity, now) < 600),
  };
}

/** An agent's subagents nested under the ones that started them, running ones first, then newest. */
export function subagentTree(agent) {
  const ids = new Set(agent.subagents.map((s) => s.id));
  const seen = new Set();
  const under = (parent) =>
    agent.subagents
      .filter((s) => (ids.has(s.parentID) ? s.parentID : undefined) === parent && !seen.has(s.id))
      .sort((a, b) => (b.activity !== "none") - (a.activity !== "none") || (b.startedAt ?? "").localeCompare(a.startedAt ?? ""))
      .map((s) => {
        seen.add(s.id);
        return { ...s, children: under(s.id) };
      });
  return under(undefined);
}

export function initials(login) {
  const parts = login.split(/[-_.]/).filter(Boolean);
  return (parts.length > 1 ? parts[0][0] + parts[1][0] : login.slice(0, 2)).toUpperCase();
}

/** The same person keeps the same color. */
export const hue = (login) => [...login].reduce((h, c) => (h * 31 + c.codePointAt(0)) & 0xffff, 0) % 360;

/** How opening an agent's chat works from here, or null when it can't be opened. */
export function chatAction(agent) {
  if (agent.kind === "codex" && agent.url) return "Opens in Codex";
  if (agent.kind === "t3" && agent.url) return "Opens in T3 Code";
  if (agent.kind === "local" && !agent.running && agent.cwd) return "Resumes in a new terminal";
  return null;
}
