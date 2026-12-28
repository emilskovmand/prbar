import {
  chatAction, diagramGroups, hue, initials, prTags, relativeTime, reviewTags, runningSubagents, shortDate, subagentTree,
} from "./rules.js";

const { invoke } = window.__TAURI__.core;
const { listen } = window.__TAURI__.event;

const TABS = ["mine", "review", "diagram"];
let state = null;
let engineError = null;
let tab = TABS.includes(localStorage.tab) ? localStorage.tab : "mine";
const folded = new Set((localStorage.folded ?? "").split(",").filter(Boolean));

// MARK: Drawing helpers

/** An element. Text is always set as text, since titles and names are written by other people. */
function h(tag, props = {}, ...children) {
  const node = document.createElement(tag);
  for (const [key, value] of Object.entries(props)) {
    if (value === undefined || value === null || value === false) continue;
    if (key === "class") node.className = value;
    else if (key.startsWith("on")) node.addEventListener(key.slice(2), value);
    else node.setAttribute(key, value === true ? "" : value);
  }
  node.append(...children.flat().filter((c) => c !== null && c !== undefined && c !== false));
  return node;
}

function icon(name) {
  const paths = {
    passing: ["fill", "M8 1a7 7 0 1 0 0 14A7 7 0 0 0 8 1Z", "M5 8.2l2.1 2.1L11 6"],
    failing: ["fill", "M8 1a7 7 0 1 0 0 14A7 7 0 0 0 8 1Z", "M5.7 5.7l4.6 4.6M10.3 5.7l-4.6 4.6"],
    pending: ["fill", "M8 1a7 7 0 1 0 0 14A7 7 0 0 0 8 1Z", "M8 4.5V8H5.2"],
    none: ["dashed", "M8 1.8a6.2 6.2 0 1 0 0 12.4A6.2 6.2 0 0 0 8 1.8Z"],
    merged: ["line", "M4.5 3v10M4.5 3c0 4.5 2 6.5 7.5 6.5", "M4.5 3h.01M4.5 13h.01M12 9.5h.01"],
    speech: ["line", "M2.5 3.5h11v7.5H7l-2.8 2.4V11H2.5Z"],
    branch: ["line", "M8 14V9M8 9C8 6 4 7 4 3M8 9c0-3 4-2 4-6"],
    agents: ["line", "M3 4h10L8 12ZM3 4h.01M13 4h.01M8 12h.01"],
    chevron: ["line", "M4 6l4 4 4-4"],
  };
  const [style, ...lines] = paths[name];
  const ns = "http://www.w3.org/2000/svg";
  const svg = document.createElementNS(ns, "svg");
  svg.setAttribute("viewBox", "0 0 16 16");
  svg.setAttribute("class", `icon ${name} ${style}`);
  svg.setAttribute("aria-hidden", "true");
  for (const d of lines) {
    const path = document.createElementNS(ns, "path");
    path.setAttribute("d", d);
    svg.append(path);
  }
  return svg;
}

const ciLabels = { passing: "Checks passing", failing: "Checks failing", pending: "Checks running", none: "No checks" };

/** Something to click or pick with the arrow keys. Without an action it's only shown. */
function row(id, action, title, ...children) {
  return h("div", {
    class: action ? "row" : "row still", "data-row": id, title, tabindex: action ? "-1" : null, role: action ? "button" : null,
    onclick: action,
    onkeydown: (e) => { if (e.key === "Enter" && e.target === e.currentTarget) action?.(); },
  }, ...children);
}

const tagLabel = (tag) => h("span", { class: `tag ${tag.color ?? "plain"}` }, tag.text);

function prLines(pr, tags) {
  return h("div", { class: "lines" },
    h("div", { class: "title" }, pr.tickets && h("span", { class: "tickets" }, `${pr.tickets} `), pr.description),
    h("div", { class: "sub" },
      h("span", { class: "number" }, `#${pr.number}`),
      pr.createdAt && h("span", { class: "date", title: `Opened ${new Date(pr.createdAt).toLocaleString()}` }, shortDate(pr.createdAt)),
      tags.map(tagLabel)));
}

const lines = (...parts) => parts.filter(Boolean).join("\n");

// MARK: Opening things

const openLink = (url) => invoke("open_link", { url }).catch(showError);

function openChat(agent) {
  if (agent.kind === "local") invoke("resume", { session: agent.id, folder: agent.cwd }).catch(showError);
  else openLink(agent.url);
}

function chatButton(agent) {
  const how = agent && chatAction(agent);
  if (!how) return null;
  return h("button", {
    class: "chat", title: lines(`Open latest chat: ${agent.name}`, `${agent.source} · ${relativeTime(agent.lastActivity)} ago`, how),
    onclick: (e) => { e.stopPropagation(); openChat(agent); },
  }, icon("speech"), "Chat");
}

// MARK: Rows

function prRow(item, agents) {
  const { pr } = item;
  const tags = prTags(item, agents);
  const on = item.agents.map((id) => agents.get(id)).filter(Boolean).map((a) => `${a.source} agent: ${a.name}`);
  return row(`pr:${pr.key}`, () => openLink(pr.url),
    lines(`${pr.repo} · ${pr.headRef}`, pr.title, tags.map((t) => t.text).join(" · "), ...on),
    h("span", { class: "lead", role: "img", "aria-label": ciLabels[pr.ci] }, icon(pr.ci)),
    prLines(pr, tags), chatButton(item.latestChat));
}

function mergedRow(item) {
  const { pr } = item;
  return row(`pr:${pr.key}`, () => openLink(pr.url), lines(`${pr.repo} · ${pr.headRef}`, pr.title),
    h("span", { class: "lead", role: "img", "aria-label": "Merged" }, icon("merged")),
    prLines(pr, [{ text: `Merged ${relativeTime(pr.mergedAt)} ago` }]), chatButton(item.latestChat));
}

function reviewRow(review, requested) {
  const { pr } = review;
  const tags = reviewTags(review, requested);
  return row(`review:${pr.key}`, () => openLink(pr.url),
    lines(`${pr.repo} · @${pr.author} · opened ${relativeTime(pr.createdAt)} ago`, pr.title, tags.map((t) => t.text).join(" · ")),
    h("span", { class: "lead", role: "img", "aria-label": ciLabels[pr.ci] }, icon(pr.ci)),
    prLines(pr, tags),
    h("span", { class: "avatar", style: `background: hsl(${hue(pr.author)} 30% 45%)`, title: `@${pr.author}` }, initials(pr.author)));
}

const stateLabels = { needsYou: "Needs you", working: "Working", watching: "Watching" };

function agentRow(agent, countsSubagents = true) {
  const how = chatAction(agent);
  const idle = agent.state === "idle";
  const time = relativeTime(agent.lastActivity);
  const count = countsSubagents ? runningSubagents(agent) : 0;
  const about = [agent.pr && `#${agent.pr.split("#").pop()}`, agent.source, !idle && time].filter(Boolean).join(" · ");
  return row(`agent:${agent.id}`, how && (() => openChat(agent)),
    lines(agent.name, agent.detail, agent.cwd && `${agent.worktree ? "In worktree" : "In"} ${agent.cwd}`,
      how ?? (agent.kind === "local" ? "Running in a terminal" : null)),
    h("span", { class: `lead dot ${agent.state}` }),
    h("div", { class: "lines" },
      h("div", { class: idle ? "title quiet" : "title" }, agent.name),
      h("div", { class: "sub" },
        h("span", { class: "about" }, about, agent.worktree && [" · ", icon("branch"), ` worktree ${agent.worktree}`]),
        count > 0 && h("span", { class: "count green", title: `${count} subagent${count === 1 ? "" : "s"} running; see Diagram` }, icon("agents"), `${count}`),
        agent.hasCodeChanges && tagLabel({ text: "Code changes", color: "purple" }))),
    h("span", { class: `state ${agent.state}` }, stateLabels[agent.state] ?? time));
}

// MARK: Tabs

function section(id, title, items, draw, tint) {
  if (items.length === 0) return null;
  const toggle = () => {
    if (!folded.delete(id)) folded.add(id);
    localStorage.folded = [...folded].join(",");
    draw_();
  };
  return h("section", {},
    h("button", { class: `heading ${tint ?? ""}`, "aria-expanded": String(!folded.has(id)), onclick: toggle },
      icon("chevron"), h("span", {}, title), h("span", { class: "badge" }, `${items.length}`)),
    folded.has(id) ? null : items.map(draw));
}

const empty = (text) => h("p", { class: "empty" }, text);

/** Until GitHub has answered once, an empty tab is loading, or couldn't load (the footer says why). */
function emptyText(loaded) {
  if (state.githubUpdated) return loaded;
  return state.githubError ? "Couldn't load from GitHub" : "Loading…";
}

function mine() {
  const agents = new Map(state.agents.map((a) => [a.id, a]));
  const none = state.ready.length + state.drafts.length + state.merged.length === 0;
  return [
    section("yourTurn", "Your turn", state.yourTurn.map((id) => agents.get(id)).filter(Boolean), (a) => agentRow(a), "orange"),
    none && empty(state.historyLoaded ? emptyText("No open pull requests from this machine") : "Loading…"),
    section("ready", "Ready for review", state.ready, (r) => prRow(r, agents)),
    section("drafts", "Drafts", state.drafts, (r) => prRow(r, agents)),
    section("merged", "Recently merged", state.merged, mergedRow),
    section("agents", "Agents", state.agents.filter((a) => a.state !== "needsYou"), (a) => agentRow(a)),
  ];
}

function review() {
  if (state.reviewRequested.length + state.reviewUpdated.length === 0) return [empty(emptyText("Nothing waiting for your review"))];
  return [
    section("requested", "Requested from you", state.reviewRequested, (r) => reviewRow(r, true)),
    section("updated", "Updated since your review", state.reviewUpdated, (r) => reviewRow(r, false)),
  ];
}

function subagent(s) {
  const time = s.activity === "none" ? `✓ ${relativeTime(s.lastActivity)}` : relativeTime(s.startedAt);
  return h("li", { class: s.activity },
    h("div", { class: "subagent", title: lines(s.name, s.type) },
      h("span", { class: "name" }, s.name), s.type && h("span", { class: "type" }, s.type),
      h("span", { class: "time" }, s.activity === "watching" ? `Watching ${time}` : time)),
    s.children.length > 0 && h("ul", {}, s.children.map(subagent)));
}

function diagram() {
  const { trees, idle } = diagramGroups(state.agents);
  return [
    trees.length === 0 && empty(idle.length === 0 ? "No agents running" : "No agents working right now"),
    trees.map((agent) => {
      const subagents = subagentTree(agent);
      const n = agent.finishedSubagents;
      return h("div", { class: "card" }, agentRow(agent, false),
        (subagents.length > 0 || n > 0) && h("ul", {}, subagents.map(subagent),
          n > 0 && h("li", { class: "none" }, h("div", { class: "subagent finished" }, `${n} finished subagent${n === 1 ? "" : "s"}`))));
    }),
    idle.length > 0 && h("section", {}, h("h2", {}, "Idle"), idle.map((a) => agentRow(a))),
  ];
}

// MARK: The whole panel

function tabButton(id, label, badge, color) {
  return h("button", { role: "tab", "aria-selected": String(tab === id), onclick: () => select(id) },
    label, badge > 0 && h("span", { class: `bubble ${color}` }, `${badge}`));
}

function select(id) {
  tab = id;
  localStorage.tab = id;
  document.getElementById("content").scrollTop = 0;
  draw_();
}

function errorLine(source, message) {
  return h("p", { class: "error" }, `${source}: ${message}`);
}

let shownError = null;
let shownErrorTimer;

/** An error about something you clicked, for a few seconds. */
function showError(message) {
  shownError = String(message);
  clearTimeout(shownErrorTimer);
  shownErrorTimer = setTimeout(() => { shownError = null; draw_(); }, 8000);
  draw_();
}

function draw_() {
  const subagents = state?.agents.reduce((n, a) => n + runningSubagents(a), 0) ?? 0;
  document.getElementById("tabs").replaceChildren(
    tabButton("mine", "Mine"),
    tabButton("review", "Review", state?.reviewRequested.length, "blue"),
    tabButton("diagram", "Diagram", subagents, "green"));

  const content = document.getElementById("content");
  const { scrollTop } = content;
  const selected = document.activeElement?.dataset?.row;
  const drawn = !state ? [empty(engineError ? "Not running" : "Loading…")] : { mine, review, diagram }[tab]();
  content.replaceChildren(...drawn.flat().filter(Boolean));
  content.scrollTop = scrollTop;
  if (selected) rows().find((r) => r.dataset.row === selected)?.focus({ preventScroll: true });

  document.getElementById("errors").replaceChildren(...[
    engineError && errorLine("PRBar", engineError),
    state?.githubError && errorLine("GitHub", state.githubError),
    tab === "review" && state?.reviewError && errorLine("Reviews", state.reviewError),
    shownError && errorLine("PRBar", shownError),
  ].filter(Boolean));

  const updated = document.getElementById("updated");
  const at = state?.githubUpdated;
  updated.textContent = `Updated ${at ? `${relativeTime(at)} ago` : "—"}`;
  // GitHub is asked every 45 seconds, so older PRs mean it hasn't answered for a while.
  updated.className = at && Date.now() - Date.parse(at) > 180_000 ? "stale" : "";
  document.getElementById("refresh").classList.toggle("spinning", state?.refreshing ?? false);
  fit();
}

let fitted = 0;

/** Makes the window as tall as what's in it; the content scrolls once the window is at its tallest. */
function fit() {
  const content = document.getElementById("content");
  const chrome = document.querySelector("header").offsetHeight + document.querySelector("footer").offsetHeight;
  // Measured from the top of the content, which its children are positioned in.
  const inner = [...content.children].reduce((bottom, c) => Math.max(bottom, c.offsetTop + c.offsetHeight), 0) + 8;
  const height = Math.ceil(chrome + inner);
  if (height === fitted) return;
  fitted = height;
  invoke("fit", { height }).catch(() => {});
}

const rows = () => [...document.querySelectorAll("[data-row]:not(.still)")];

function move(by) {
  const all = rows();
  const at = all.indexOf(document.activeElement);
  const next = at < 0 ? (by > 0 ? 0 : all.length - 1) : Math.min(all.length - 1, Math.max(0, at + by));
  all[next]?.focus();
}

const refresh = () => invoke("refresh").catch(showError);

document.addEventListener("keydown", (e) => {
  const command = e.ctrlKey || e.metaKey;
  if (command && ["1", "2", "3"].includes(e.key)) select(TABS[e.key - 1]);
  else if (command && e.key === "r") refresh();
  else if (e.key === "ArrowDown") move(1);
  else if (e.key === "ArrowUp") move(-1);
  else if (e.key === "Escape") invoke("hide");
  else return;
  e.preventDefault();
});
document.addEventListener("contextmenu", (e) => e.preventDefault());
document.getElementById("refresh").addEventListener("click", refresh);

function receive(report) {
  if (report.state) state = report.state;
  engineError = report.error ?? null;
  draw_();
}

draw_();
await listen("report", (e) => receive(e.payload));
receive(await invoke("latest"));
// Rows say "3m ago", which only moves on when they're drawn again.
setInterval(() => { if (!document.hidden) draw_(); }, 10_000);
