# PRBar

A macOS menu bar app that shows the open GitHub PRs you work on from this Mac together with the AI agents working on them (Claude Code CLI, Claude Desktop and IDE sessions, Codex, T3 Code and Antigravity), live.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/panel-mine-dark.png">
    <img src="docs/panel-mine-light.png" width="400" alt="The PRBar panel's Mine tab: your PRs ready for review and drafts, each with CI status and tags like Changes requested or Ready to merge, and the agents working on them">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/panel-review-dark.png">
    <img src="docs/panel-review-light.png" width="400" alt="The PRBar panel's Review tab: PRs requesting your review and PRs with new commits since your review">
  </picture>
</p>

The menu bar shows counts with the same icons: PRs ready for review (green), drafts (grey), PRs failing CI or with conflicts (✗), ◐ with how many agents need you, and a robot for running agents and subagents.

**Your turn** heads the Mine tab when agents are waiting on you: stopped for a permission, a question or an approval. Newest first, each with the PR it's on; click one to open its chat. These agents aren't listed again under **Agents**, and the ◐ in the menu bar counts them.

**Only work from this Mac is listed.** One of your PRs shows up when a chat on this Mac is linked to it, when a Claude Code chat here opened or worked on it (also if that chat has moved on to another PR since), or when its branch was made in a git checkout here that a chat has worked in. A branch you only checked out from GitHub, without committing to it, doesn't count. PRs from your other computers and from cloud sessions aren't listed, counted or notified about, and neither are the cloud sessions themselves. Once listed, a PR stays until it's closed or leaves **Recently merged**, even after its chat and branch are gone. The **Review** tab isn't filtered: it holds other people's PRs.

PRs are split into **Ready for review** and **Drafts**. Within each section they're sorted by what needs attention: agents waiting on you, then failing CI or conflicts, then review feedback, then in-progress work, then quiet PRs. 

Under the title, a PR row shows its number and the date it was opened (hover for the time), then what needs attention, most actionable first: an agent on it that needs you, failing checks, conflicts, changes requested, unresolved threads, then checks still running and an agent working on it. When the row is too narrow the last tags are cut short; hover the row to read them all. A PR with nothing in the way says **Ready to merge** (or **Awaiting review** while a required review is missing). Below them, **Recently merged** lists your PRs merged in the last 3 days, newest first, with a purple merge icon and how long ago each merged, plus the Chat button for its latest chat. Click a section heading to fold it; PRBar remembers which ones you folded.

The **Review** tab lists other people's open PRs: **Requested from you** (with how long the request has waited, orange after a day) and **Updated since your review** (PRs you reviewed that got new commits since, tagged with your review). Each row shows CI, the date it was opened and the author's initials. The badge on the tab counts pending review requests.

The **Agents** section lists the other running agents (Claude Code CLI, Claude Desktop, IDE and Codex), local T3 Code chats that aren't settled or archived, and Antigravity conversations from the last 12 hours while Antigravity is open. Each entry shows the PR it's on and, for one working in a git worktree, "worktree" and the worktree's folder name after a branch icon (an agent in the main checkout shows none). A Claude Code session with work that's only on your Mac gets a purple **Code changes** tag: a file it edited has uncommitted changes, or it works in a worktree whose branch has commits that aren't pushed. Hover one to see its last prompt or recap and the folder it runs in. The chat in the iTerm2 or Terminal tab you were just in is tinted, together with its PR, and gets an eye icon. PRBar asks the terminal which tab is current when you open the panel, and every second while **Keep Panel on Top** leaves the panel open over the terminal. It only asks a terminal it already has permission to control: the Chat button asks for that the first time you use it. Chats in other apps (Cursor, VS Code, Claude Desktop, Codex, T3 Code, Antigravity) aren't marked, since those apps don't say which chat is open. The menu bar counts PRs ready for review (green pull-request icon) and drafts (grey pull-request icon), the same icons as the panel's section headers, plus PRs failing CI or with merge conflicts (✗), ◐ with how many agents are waiting on you (the **Your turn** section), and a blue-to-violet robot with how many agents are running: main agents that are working or watching, plus every running subagent. Hover it for a legend, which splits the robot's count into agents and subagents.

The **Chat** button on a PR opens the most recent agent chat that worked on it, running or finished, in the app it was started in:

| Latest chat | Opens |
| --- | --- |
| Claude Code, running in iTerm2 or Terminal | Switches to its tab (first use asks for Automation permission) |
| Claude Code, running in another app (Cursor, VS Code…) | Brings that app forward |
| Claude Code, finished, started in a terminal | `claude --resume <id>` in a new tab of the current iTerm2 window (a new window if none is open; a Terminal window if iTerm2 isn't installed), in the session's folder |
| Claude Code, finished, started in Claude Desktop | Claude Desktop, via `claude://resume?session=<id>` |
| Claude Desktop session, running | Claude Desktop |
| Codex | That thread in Codex (`codex://threads/<id>`) |
| T3 Code | That thread in the T3 Code desktop app (`t3code://threads/<environment>/<thread>`), or on T3's hosted app if nothing on the Mac opens `t3code:` links. Claude Code and Codex sessions that T3 Code runs, including the subagent threads it delegates work to, open at their T3 thread too and are labelled T3 Code. |
| Antigravity | That conversation in Antigravity. Antigravity has no link to a single conversation, so PRBar brings it forward and picks the conversation in its own search: it presses ⌘P and types `conversations:` and the conversation's title, then Return. Typing needs Accessibility permission, which macOS asks for the first time; until it's granted, or for a conversation without a title, Antigravity just comes forward as you left it, and from the second try PRBar opens the Accessibility settings. PRBar isn't signed with a developer certificate, so macOS ties the permission to the exact build: after each update, remove PRBar from the Accessibility list with − and allow it again when asked. |

Finished chats come from Claude Code transcripts, Codex threads, settled T3 Code chats, and Antigravity conversations of the last 14 days. They're linked to a PR by the PR the session opened or linked, or by the ticket id in its worktree folder or title. For T3 Code, PRBar can also use the branch recorded on the thread. An Antigravity conversation is linked to the PR it, or one of its sub-conversations, opened with `gh pr create`. Other finished chats don't use the checked-out branch, because in a shared checkout it only says what happened to be checked out.

The **Agents** button (⌘3) opens a window with what your agents are working on, and the CEO: an agent that runs the others for you.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/agents-dark.png">
    <img src="docs/agents-light.png" width="800" alt="PRBar's Agents window: the chat with the CEO on the left, and on the right a card per agent with its latest screenshot, or its last message when it has none">
  </picture>
</p>

**Work:** each agent in T3 Code is a card with the latest screenshot it took or looked at (from a simulator, a browser, a preview…), or its last message when it has none: the first two lines while it works, more once it has stopped. Above it are its name and project, and below those only what the list it's in doesn't say already: its PR, what it waits for, how many subagents it has running, or how it ended. Agents that need you come first, with the question they're asking, and cards with a picture come before those with only words. Click a card to see it large, together with the last 12 screenshots; ← and → go through them, and Esc closes it. Click an image, there or in the chat, to see it over the whole window: pinch or turn the mouse wheel to zoom, double-click to get closer, and right-click to copy it or open it in Preview. Messages are shown with their headings, lists, tables and code. Screenshots are read from where the agent saved them, so one that was deleted is gone here too. Agents outside T3 Code are listed without their work, and Claude Code sessions that a script started through the SDK are only counted, in the top right corner. An agent whose turn is over but that goes on by itself later gets a blue dot and says what it waits for, such as **Waiting for #4145** for another pull request or **Watching #4147** for its own; its large view lists them all, with links. Otherwise it says **Done**, **Failed** or **Stopped**, and when.

At normal size, the window hides when you click outside it or go to another app, and comes back with your text and place in the chat kept; the CEO keeps working meanwhile. It opens on top of an app that's in fullscreen. ⌃⌘F or the green button makes it fullscreen itself. It then stays open in a Space of its own until you take it out of fullscreen or close it, also while you work in other apps or on another screen. Go back to it by swiping, with Mission Control, ⌘-Tab, the Dock icon PRBar has for as long as that lasts, or a click on the menu bar icon; once you're there, the icon opens the panel as usual. The menu bar appears when you move the mouse to the top. A message from the CEO only counts as read once you've been in the window.

**Working and Idle:** the switch at the top (⌘1 and ⌘2) shows the agents at work, or the ones that aren't, each with how many there are. Agents that need you are on top either way. PRBar remembers your choice. While your mouse moves over the cards they keep their places, also when an agent stops, so nothing slides away from under a click.

**Settle** in the top right corner of a card settles the thread in T3 Code. It's always there on idle agents, and on working ones when you point at the card; the large view has it too. T3 Code does the settling, through the CEO's connection, which takes a few seconds; the card stays until PRBar has seen that it's done, with **Undo** for a moment after that. When T3 Code won't, such as for a thread that's running, the card stays and says why. Settling a thread that waits for a background job stops the job, and Undo doesn't start it again. The CEO is no longer in charge of a settled thread; its decisions are kept.

**CEO:** tell the CEO what you want done, and it reads, messages, starts and stops your threads in T3 Code. It's the only agent you talk to in PRBar. What it does to your agents is listed in the chat. It decides whether something you ask for goes to an agent that's already on it or to a new one, brings the agents' questions to you, and passes on your answers. It can't approve permission requests, and it can't reach agents outside T3 Code.

Paste an image with ⌘V, drag one onto the chat, or pick one with the button next to the text field, and the CEO sees it. When you want an agent to see it too, the CEO gives the agent the file's path; the images are kept in the folder below. Select part of something the CEO wrote and press **Quote** to answer that part. The CEO also knows which chat you have open: the agent you're viewing large in the window, or else the thread you looked at last in T3 Code (but not an agent you just closed), so you can write "tell this one to merge". A label above the text field shows which one goes along; its ✕ leaves it out. The names of threads are badges with a dot for how the thread is doing; click one to see that agent's work. The numbers of pull requests are badges too, with GitHub's icon for whether they're open, a draft, merged or closed, and with what they change the first time a message names them; click one to open it on GitHub.

**The CEO writes first** when you acting now gets work moving again: an agent asks something, waits for a permission, has work ready for you to review, or got stuck. PRBar notices when agents stop, collects them for a minute (a question or permission request doesn't wait), and asks the CEO whether you should hear about it. In those moments it can only read, not act, except in threads you put it in charge of. The menu bar then shows a colored chat bubble with the number of new messages, and the panel shows the latest one at the top, until you open the chat. When an agent asks you something, you answer right there: PRBar shows its questions one at a time, with their options and room for your own words. A single question is answered with a click; several are sent together, after you have looked them over. The same questions are on the agent's card. The CEO passes your answers on word for word, and PRBar checks what arrived. Agents outside T3 Code, and permission requests, are answered where they are. When you deal with it, in the chat or in T3 Code itself, the message is marked **Approved**, **Denied**, **Answered**, **Merged** or **Handled** and toned down, and its unread mark goes away. Once you've left the window it's a single line with the agent's name and how it ended; click the line to read the message again. Of several in a row only the newest three have a line, until you click **earlier, all handled**. It holds back while you're writing. The chat goes to the end when you send something, and follows the answer unless you scroll up; a **Jump to latest** button then shows when something new comes in. Each look uses some of your plan; turn it off with **Let the CEO Write to Me First** in the chat's menu.

**Before and after:** once an agent stops working, its card shows what its work changes instead of the latest screenshot: one sentence, how it was before and how it is now (two pictures, two answers of an AI, or a number), and how sure you can be. What the agent says is kept apart from what PRBar has checked itself, and what wasn't tested is in orange. A thread with several pull requests has one for each. The same is above the CEO's question about merging, and the large view has all of it, with the agent's screenshots one click away. When the work's own code changes afterwards, the after is marked **Out of date**, and **Get Latest Version** asks the agent to make the comparison again. The button waits while the agent is still working, unless there was no sign of it for an hour. New work from others that's merged into the branch doesn't make it out of date, and neither do tests. A pull request without one says **No before/after yet**, with a button that asks the agent for it. The CEO asks for a missing one itself, once for each pull request, before it asks you to merge.

Agents hand it over as pictures and a small `proof.json` in `~/.prbar/proof`, in the form PRBar describes in the `README.md` there, and PRBar tells them in `check.txt` what's wrong with it. For them to do that without being asked, add a line to the instructions they all read, such as "Before you ask me to approve a commit, pull request or merge, follow `~/.prbar/proof/README.md` if it exists". When an agent didn't, PRBar looks in its last message for pictures or a table that say before and after, and copies the pictures. Everything stays on this Mac, and is removed 3 days after the pull request is merged or closed, or the thread when there never was one.

**Hand a thread over** by writing "take charge of …" to the CEO. When it's clear which thread you mean, it starts at once; otherwise you get a **Hand Over** button. From then on the CEO answers that agent's questions itself, also when you're away, and the chat shows each answer: what was asked, what it said and why. It still brings you everything about production, customers, private data and new product behaviour, and it can't give permissions. PRBar itself holds back any answer about merging or production, lets the CEO answer at most 3 times in a row until you write about the thread again, and only lets the exact answer through, to that thread and nowhere else. If you answer first, the CEO's answer isn't sent. The thread's card says **CEO in charge**; **Take Back** in its large view or in the chat ends it, and so does closing the thread. What agents write can never put the CEO in charge.

**Decisions** made in a thread are listed when you click it in the window: what was decided, the question, the reason, who decided (you, or the CEO for you), when, and a link to the message in the chat. They come from what you tell the CEO, what you answer with PRBar's buttons, what you answer agents in T3 Code, and what the CEO answers for you. A decision only counts as yours when PRBar finds your own words for it. A later one replaces an earlier one, which stays in the list, crossed out; the CEO can't replace yours. Correct or remove one in its ••• menu. Clicking the name of a closed thread in the chat shows its decisions too. They stay on this Mac, in `decisions.json` next to the chat, and a new chat keeps them.

The CEO runs on **Claude Code** (Claude Opus 5.6) or **Codex** (GPT-6.3 Astra), in sessions of PRBar's own (`claude -p` or `codex exec`), so it isn't a thread in T3 Code, and it uses your plan there like any other session. PRBar starts with the one you have installed, Claude Code first. Change it, and the model, under **Runs On** and **Model** in the chat's menu; the chat stays, and the new one is told the latest of it. If the one you chose is missing, signed out or out of quota, the chat says so and nothing is switched for you. It has no tools except T3 Code's thread tools. The first time, the window shows a **Connect** button. It opens a page where T3 Code asks you to let Claude Code or Codex in, once for each, and with how much access. T3 Code doesn't let it message a thread that has more access than you give it here, so choose **Full access** if your agents run with full access. You can change this in the chat's menu. With **Instructions…** in the same menu you add your own instructions on top of PRBar's; they count from your next message, and updates to PRBar leave them alone. The chat, your images and your instructions are in `~/Library/Application Support/PRBar/CEO`.

Subagents come from the session's transcript folder (`~/.claude/projects/<project>/<session>/subagents/`): `agent-<id>.meta.json` names it and says which subagent started it, and the end of `agent-<id>.jsonl` says whether its turn ended, or whether it is waiting on a `Bash` command (nothing is written while one runs). Claude Code doesn't mark a subagent that was stopped, so one that has written nothing for 3 minutes (10 while a tool runs) counts as finished, unless one of its own subagents is still running. The agents an Antigravity conversation starts (its sub-conversations) count as its subagents too. Codex and T3 Code sub-agents aren't counted.

Clicking the icon opens a panel. Clicking a PR opens it on GitHub in the background, so the panel stays open and you can open several in a row. If a tab already shows that PR (or one of its pages, like Files changed), PRBar switches to that tab instead of opening another. This works in Chrome, Safari, Brave, Edge, Vivaldi and Arc (tabs in Arc's current space), and the first time macOS asks whether PRBar may control the browser. Other browsers, or a refused permission, get a new tab as before. Clicking an agent in the Agents section opens its chat the same way as the **Chat** button (see the table above). The panel closes on Esc or a click outside. To keep it open above other apps while you work, turn on **Keep Panel on Top** in the gear menu; it then closes only from the menu bar icon or Esc. Drag the panel by its header (the grab bar and title) to move it; it stays there until it closes, then opens under the menu bar icon again.

**Keyboard and VoiceOver:** ⌘1 and ⌘2 switch between Mine and Review, ⌘3 opens the Agents window, ↑ and ↓ select a row (it gets an outline), Return opens it like a click, and Esc closes the panel. With VoiceOver each row reads as one button with its tags, and a PR's latest chat is offered as the "Open latest chat" action.

**Notifications:** PRBar posts a macOS notification when an agent starts waiting on you, one of your PRs starts failing CI or gets merge conflicts, a review approves or requests changes on your PR, or someone requests your review. Only changes notify; whatever is already true when PRBar starts, or when a PR or agent first shows up, stays quiet. Clicking a notification opens the agent's chat (like its row in the panel) or the PR in your browser. Turn them all off with **Notifications** in the gear menu, or pick which ones you get under **Notify Me When**. **Agent Finished** (an agent ended its turn) is off by default. macOS asks for permission the first time PRBar starts with this; banner style and sounds are in System Settings → Notifications → PRBar.

## Data sources

| What | Where it comes from | Refresh |
| --- | --- | --- |
| Open and recently merged PRs, CI checks, review state, unresolved threads | `gh api graphql` (`viewer.pullRequests`, all repos), then filtered to the ones from this Mac | 45s, and right after a Claude Code, T3 Code or Antigravity agent finishes a turn. After a failure (often no network yet at login) it retries after 5s, 10s, 20s and 40s, and keeps showing the last PRs; the footer's "Updated" time turns orange when they're over 3 minutes old. |
| Review tab | `gh api graphql` searches: `review-requested:@me` and `reviewed-by:@me -author:@me` (open, non-draft). A PR counts as updated when your latest review was on another commit than the branch's head (by commit date when GitHub doesn't say). Requests are sorted longest waiting first, updated PRs newest commit first. | Same as above |
| Local Claude Code sessions (CLI, Desktop, IDE) | `~/.claude/sessions/<pid>.json` (live status) plus incremental tail of each session's transcript (`pr-link`, `ai-title`, `last-prompt`, recaps), and its subagents | 1s |
| Codex threads (CLI and desktop app) | `~/.codex/state_*.sqlite` `threads` table, plus the task events at the end of each rollout log. Claude Code sessions Codex imported (listed in `external_agent_session_imports.json`) and Codex sub-agents are skipped. Idle threads are shown only while Codex is running. | 2s |
| T3 Code chats | Local T3 Code state in `~/.t3/userdata/statev2.sqlite` (or under `T3CODE_HOME`), read-only. A thread counts as working by the same rule as T3 Code's own Working list, so also while it waits for a background job of its own (shown as **Watching**); archived chats, subagents, side chats, and chats on other machines aren't listed. The Claude Code or Codex session id of every thread on this Mac, subagents included, tells PRBar which local sessions T3 runs. | 2s |
| Titles of pull requests that messages name, when they aren't in the panel | GitHub through `gh` | When a message names one, then at most every 10 minutes until it's merged |
| The before and after of agents' work | `~/.prbar/proof`, the threads' last messages and pull requests in T3 Code, and `git diff` in the agents' folders | 5s; the code after a new commit, or every minute while there's no pull request |
| Agents' screenshots, last messages and questions | The same T3 Code state, and the image files it names | 1.5s, while the Agents window can be seen |
| Antigravity conversations | `~/.gemini/antigravity/conversation_summaries.db` (title, folder, run status), read-only. A conversation needs you when one of its steps, or a sub-conversation's, waits on you (a permission or a review), read from `conversations/<id>.db`. The folder is the conversation's workspace, else its project's first folder. The PR it opened is read from the output of its `gh pr create` step in `brain/<id>/.system_generated/steps/<n>/output.txt`. Shown only while Antigravity's language server runs; killed conversations are skipped. | 2s |
| Branches made on this Mac | The `.git` folders of the checkouts chats worked in: `refs/heads`, `packed-refs` and the branch's log, read-only | With your PRs, for the ones not known to be from this Mac yet |
| Finished chats, for the Chat button and for which PRs are from this Mac | Claude Code transcripts in `~/.claude/projects` modified in the last 14 days (re-read only when they change), and Codex threads and Antigravity conversations from the same period | 60s |

Agents are linked to PRs in this order: the PR the session itself linked (`pr-link`), then the git branch of the session's working directory, then the ticket id (`bli-1637`) in the worktree name or branch. Each step only links when it points at exactly one of your PRs: a PR number without its repo, or a ticket with several PRs (a stack), isn't guessed, except that the worktree's name can pick one PR of a stack. Words that only look like ticket ids, such as `utf-8`, `sha-256` or `iso-8601`, aren't used.

## Install

```sh
brew install emilskovmand/tap/prbar
brew services start prbar   # start now and at every login
```

The formula lives in [emilskovmand/homebrew-tap](https://github.com/emilskovmand/homebrew-tap). It:

- builds the app from source (under a minute), so you need macOS 15+ and Xcode 16+ or its command line tools (`xcode-select --install`). The app isn't signed with an Apple developer certificate, so a downloaded copy would be blocked by Gatekeeper; a locally built one isn't.
- installs `gh` if it's missing. Log it in with `gh auth login`; PRBar reads your PRs through it.
- adds a `prbar` command, so `prbar --dump` works from any terminal.
- adds PRBar to Spotlight (see below).
- sets up `brew services`, which starts PRBar at login. In a Homebrew install the gear menu's **Open at Login** is replaced by a button that copies `brew services start prbar`, because a login item would point at the versioned Cellar folder and break on upgrade.

| Task | Command |
| --- | --- |
| Open it after quitting | Search for **PRBar** in Spotlight, or `brew services restart prbar` |
| Run once without the service | `open $(brew --prefix)/opt/prbar/PRBar.app` |
| Upgrade | Click **Update** in the panel, or `brew upgrade prbar && brew services restart prbar` |
| Stop and remove | `brew services stop prbar && brew uninstall prbar && rm -rf ~/Applications/PRBar.app` |

**Updates:** Homebrew doesn't upgrade packages on its own. Instead, PRBar checks GitHub at launch and every 6 hours (and when you press refresh): a Homebrew install reads the version in the tap's formula, because a release is tagged before the formula points at it and until then `brew upgrade` has nothing new; a source build looks for a newer release tag. It asks through `gh` when that's installed and logged in, because unauthenticated requests share a limit of 60 an hour with everything else on your network, and falls back to a plain request otherwise. When there is one, the panel footer shows **Update available**. Clicking **Update** runs `brew update` and `brew upgrade emilskovmand/tap/prbar`, then restarts PRBar if Homebrew installed a newer version (otherwise the footer says it has none yet, instead of restarting into the same version): through launchd when it runs under `brew services`, otherwise by opening the new version before quitting. Source builds show a **View** button that links to these instructions instead.

**Spotlight:** Spotlight doesn't index Homebrew's folders, so the Homebrew copy adds a small launcher app at `~/Applications/PRBar.app` when it starts. Opening it from Spotlight or Finder starts PRBar through `brew services` if it isn't running, so it stays the background service, or runs PRBar directly if the service was never set up. If PRBar is already running, it shows the panel instead. The launcher only points at `$(brew --prefix)/opt/prbar`, which follows upgrades, so it never needs updating by hand. PRBar rewrites it only when the launcher itself changes.

**Switching from a source build:** quit the copy in `~/Applications` (gear menu → Quit PRBar) and turn off its **Open at Login** first if you enabled it. When the Homebrew copy starts, it moves the old `~/Applications/PRBar.app` to the Trash and puts its launcher there. Anything else at that path that isn't PRBar is left alone.

## Build from source

Requires macOS 15+, Xcode command line tools, and an authenticated `gh` CLI.

```sh
./scripts/build-app.sh            # builds build/PRBar.app
./scripts/build-app.sh --install  # copies to ~/Applications and launches it
```

When built this way, enable **Open at Login** from the gear menu in the panel to start it automatically. Don't mix this with a Homebrew install: whenever the Homebrew copy starts, it moves a source build in `~/Applications` to the Trash and replaces it with its Spotlight launcher.

## Linux and Windows

An early version of PRBar for the system tray. Its panel has the Mac app's Mine and Review tabs, for the PRs worked on from that machine and the agents there, and a Diagram tab that draws each working agent with its subagents. The icon gets an orange dot when an agent needs you and a red one when a PR fails CI or has conflicts; hover it for the counts.

**On Windows it shows the agents that run inside WSL**, since that is where it reads everything, not ones that run directly on Windows. You need:

- WSL with Ubuntu 22.04, Debian 12 or newer
- `gh` installed inside WSL and logged in there (`gh auth login`)

There are no releases yet. Every run of the [Linux and Windows workflow](https://github.com/emilskovmand/prbar/actions/workflows/linux-windows.yml) has the installers at the bottom of its page: `PRBar-windows` and `PRBar-linux-amd64` (a `.deb`). Neither is signed, so Windows warns before it runs the installer: choose **More info**, then **Run anyway**.

Right-click the icon for its menu, with notifications, **Keep Panel on Top**, **Open at Login** and, with several WSL distributions, which one to read. On Linux the panel opens from that menu too, and GNOME only shows tray icons with an extension such as AppIndicator.

What it doesn't do that the Mac app does:

- There is no Agents window, so no screenshots of the agents' work and no CEO.
- Clicking a running Claude Code session doesn't switch to its terminal, and the chat you're looking at isn't marked. A finished one resumes in a new terminal; Codex and T3 Code chats open through their links. Antigravity conversations can't be opened.
- A PR always opens in a new browser tab.
- Clicking a notification does nothing, and there is one switch for all of them. Finished agents don't notify.
- It doesn't update itself.

### The prbar command

The tray app runs `prbar`, which also works by itself on Linux, in WSL and on Windows:

| Command | What |
| --- | --- |
| `prbar --dump` | Prints your PRs, review queue and agents once, to read yourself. |
| `prbar --watch` | Keeps running and prints a line of JSON whenever something changes: the whole state, or something to notify about. Writing `refresh` to its input reads everything again. It stops when its input closes. |
| `prbar --demo` | Prints one such line with made-up PRs and agents. |

The PRs it knows to be from this machine are saved in `~/.local/share/prbar` on Linux and in `%LOCALAPPDATA%\prbar` on Windows.

**Linux and WSL:** `./scripts/build-linux.sh` builds it with Docker, on a Mac too, into `build/linux-amd64/prbar` (pass `arm64` for ARM machines). Nothing has to be installed where it runs, only glibc 2.35 or newer. To build it without Docker, install Swift 6 or newer and SQLite's headers (`libsqlite3-dev` on Debian and Ubuntu, `sqlite-devel` on Fedora) and run `swift build -c release`.

**Windows:** install Swift 6 or newer and run `swift build -c release`, then `.build\release\prbar.exe --dump`. This one reads the agents that run directly on Windows, not the ones in WSL.

### Building the tray app

It's a [Tauri](https://tauri.app) app in `tray`, and needs Rust and Node. Put the Linux `prbar` in `tray/src-tauri/engine/prbar` first, on Windows too, then run `npm ci` and `npm run build` in `tray`. On Linux it also needs `libwebkit2gtk-4.1-dev`, `libayatana-appindicator3-dev` and `librsvg2-dev`.

## Code layout

| Folder | What |
| --- | --- |
| `Sources/PRBarCore` | Reads GitHub and the agents' files, links them, and holds what the panel shows. Also built for Linux and Windows, so nothing here may need AppKit or SwiftUI outside `#if os(macOS)`. |
| `Sources/PRBar` | The macOS menu bar app. Built only on macOS. |
| `Sources/PRBarCLI` | The `prbar` command for the other systems. Not built on macOS, where the app takes `--dump` itself. |
| `tray` | The tray app for Linux and Windows. `ui` is the panel, and `ui/rules.js` holds what its rows say, which has to stay like the Mac app's `PanelView.swift`. |
| `Tests/PRBarTests` | The tests. Those in `Mac` need the app and run only on macOS. |

GitHub builds and tests every push on Linux and Windows, including the installed Windows app with WSL (`.github/workflows/linux-windows.yml`). To run the tests on Linux from a Mac with Docker:

```sh
docker run --rm -v "$PWD":/src:ro swift:6.3-jammy bash -c '
  apt-get update -qq && apt-get install -y -qq libsqlite3-dev rsync >/dev/null &&
  rsync -a --exclude .build --exclude .git /src/ /work/ && cd /work && swift test'
```

## Releasing

Homebrew installs a tagged release, so changes on `main` reach brew users only after a new tag and a formula update:

1. Tag and push: `git tag v0.1.2 && git push origin v0.1.2`
2. Get the checksum of the tag's archive:
   ```sh
   curl -sL https://github.com/emilskovmand/prbar/archive/refs/tags/v0.1.2.tar.gz | shasum -a 256
   ```
3. In [homebrew-tap](https://github.com/emilskovmand/homebrew-tap), update `url` and `sha256` in `Formula/prbar.rb`, then commit and push.
4. Within 6 hours, running copies show **Update available**. Users can also run `brew upgrade prbar && brew services restart prbar`.

The formula stamps the release version into the app's `Info.plist`, and the update check compares the formula's version against it. `scripts/build-app.sh` stamps `git describe --tags` instead.

Always use a new tag; don't move an existing one. GitHub caches tag archives, so a moved tag keeps serving the old code and its old checksum.

`brew install --HEAD emilskovmand/tap/prbar` builds the latest `main` without a release.

## Debugging

```sh
swift test                                              # the unit tests
swift build -c release && .build/release/PRBar --dump
```

This polls every source once and prints what the panel would show. `PRBar --snapshot out.png` renders the panel to an image. `PRBar --demo-screenshots docs -AppleLocale en_US` renders the README screenshots (both tabs and the Agents window, dark and light, with English dates) from the made-up PRs in `Sources/PRBarCore/Demo.swift`.
