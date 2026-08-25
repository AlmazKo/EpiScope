# EpiScope competitive feature analysis

Checked on **2026-08-09** against public product pages, documentation, and
repositories. This is a product-positioning document, not a hands-on benchmark.
Products in this category ship quickly, so pricing and individual capabilities
should be rechecked before using the matrix externally.

## Legend and scope

| Mark | Meaning |
|---|---|
| ✅ | Explicitly supported and shipped according to the public documentation |
| ◐ | Partial, narrower than EpiScope, or available through a different workflow |
| — | Not advertised in the reviewed public documentation; this does not prove the feature is absent |
| Planned | Announced but not presented as a shipped feature |

The **direct competitors** table covers products that observe AI coding sessions
already running on a developer's machine. Products that primarily launch agents
inside their own terminal, worktree, or sandbox are listed separately under
[Session managers and orchestrators](#session-managers-and-orchestrators).

## Direct competitors: session workflow

| Product | Agents / sources | Surface | Live fleet | Attention alerts | Approve or reply in app | Return to session | Conversation history / search |
|---|---|---|---:|---:|---:|---|---|
| **[EpiScope](https://github.com/AlmazKo/EpiScope)** | Claude Code, Claude Desktop, Codex | Native macOS menu bar + window | ✅ | ✅ macOS, sound, menu bar | — Opens the owning session | ✅ Exact terminal tab or desktop thread | ✅ Cross-provider SQLite FTS5; opens at the matching message |
| **[Vibe Island](https://vibeisland.app/)** | 26 CLI and IDE agents | Native macOS notch / floating island | ✅ | ✅ | ✅ Permission decisions and questions | ✅ Exact tab, split, tmux, or supported IDE | — |
| **[AgentCue](https://agentcue.app/)** | Public page is currently Claude Code-centric | macOS menu bar + notch | ✅ | ✅ | ✅ Permission decisions and chat | ◐ Click-to-switch is advertised; exact routing depth is not documented | ✅ BM25 across conversations, tool calls, and output |
| **[Agent Sessions](https://github.com/jazzyalex/agent-sessions)** | Claude, Codex, OpenCode, Cursor, Copilot CLI, Pi, Hermes, OpenClaw, Antigravity, Kimi | Native macOS app | ◐ Live quota runway rather than an attention-oriented fleet monitor | — | — | ◐ Resume commands and saved-session recovery | ✅ Searchable multi-provider transcripts and image history |
| **[lazyagent](https://lazyagent.dev/docs/)** | Claude Code/Desktop, Cursor, Codex, Amp, Pi, OpenCode | TUI + macOS menu bar + HTTP API | ✅ | — | — | ◐ Editor-oriented open actions; not exact terminal routing | ✅ Incremental SQLite transcript search with highlighted snippets |
| **[Agents Observe](https://github.com/simple10/agents-observe)** | Claude Code, Codex | Local web dashboard via Claude plugin and MCP server | ✅ | ◐ Live dashboard state; no native macOS alert surface advertised | — | — | ✅ Filtering, search, visualization, and full replay |
| **[so-agentbar](https://github.com/sotthang/so-agentbar)** | Claude CLI/Xcode/Desktop/Cowork, Codex CLI/VS Code; Cursor usage | Native macOS menu bar + floating pixel window | ✅ | ✅ Completion, approval, error, quota | — Detects approval requests | ◐ Opens the project or desktop app; exact terminal tab is not advertised | — |
| **[Agent Island](https://github.com/tristan666666/agent-island)** | Claude, Codex, Grok, Gemini live state; Cursor usage | macOS and Windows top/menu bar | ✅ | ✅ Your-turn queue and sound | — | ◐ Return-to-session workflow is advertised without a terminal support matrix | — |
| **[Claux](https://www.claux.app/)** | Claude Code | Native macOS menu bar + CLI/TUI | ✅ | ◐ Budget and context-health alerts | — | ◐ Open latest session | ◐ Search and filter over session history; transcript-wide FTS is not advertised |
| **[Silicon Workers](https://siliconworkers.com/)** | Claude Code, Codex | Native macOS menu bar | ✅ | ✅ Approval, completion, quiet-session triage | — | — | — |
| **[AgentManager](https://agentmgr.app/)** | Claude Code | macOS menu bar + floating window | ✅ | ✅ Menu state and optional sound | — | ✅ Exact iTerm2, Terminal, or Ghostty surface; IDE window for supported IDEs | — |
| **[Standby](https://claudenotifications.com/)** | Claude Code CLI and Claude Desktop Code | Native macOS menu bar | ✅ | ✅ macOS and sound | — | ✅ Exact terminal or Claude Desktop session | — By design: it reads event metadata, not prompts or output |
| **[AgentNotch](https://www.agentnotch.app/)** | Claude Code, Cursor, Codex, Kimi | Native macOS notch | ✅ | ✅ | ✅ Inline approvals | ✅ Click to jump | — |
| **[Vibe Lane](https://vibelane.app/)** | Claude Code | Native macOS notch; menu bar planned | ✅ | ✅ | — | ✅ iTerm2, Terminal.app, or VS Code window | — |

## Direct competitors: analytics, privacy, and business model

| Product | Tokens / cost | Rate limits | Aggregated analytics | AI-generated insights | Data model | Price | Source |
|---|---|---|---|---|---|---|---|
| **EpiScope** | ✅ Per session, model, project, and timeline | ✅ Claude 5h/weekly and Codex weekly estimates | ✅ Turns, changes, permission wait, projects, costs, token timelines | ✅ Automatic daily and weekly fleet reports | App has no networking, account, telemetry, or Keychain access; optional Insights use the user's `claude` CLI | Free | MIT |
| **Vibe Island** | ◐ Live quota / usage surface | ✅ Multiple providers | — | — | Fully local according to the product page; no account or telemetry | **$19.99 one-time**, one year of updates | Closed source |
| **AgentCue** | ◐ Context usage and per-conversation diffs | — | — | — | Local behavior is implied by the product, but its public landing page does not provide the same explicit no-network boundary as EpiScope | Free license, email delivery | Closed source / not published |
| **Agent Sessions** | ✅ Per-session token burn and model-aware cost | ✅ Claude and Codex windows | ◐ Historical attribution and quota runway | — | Local-only, no telemetry | Free | MIT |
| **lazyagent** | ◐ Session information and maintenance-oriented reporting | ✅ On-demand Claude/Codex snapshot with pace | — | — | Purely observational; reads local agent files | Free | MIT |
| **Agents Observe** | ✅ Token usage and cost breakdown | — | ✅ Search, replay, filters, and visualizations | — | Local plugin/MCP server architecture | Free | MIT |
| **so-agentbar** | ✅ Per-session tokens and estimated cost | ✅ Claude API quota; Codex local estimate; Cursor usage endpoint | ✅ Daily summary, 7-day chart, top projects | — | Session logs are local, but quota monitoring calls provider endpoints and may use local credentials | Free | MIT |
| **Agent Island** | ✅ Usage, cost, resets | ✅ Five-provider usage surface | ✅ Weekly/monthly report cards and ranks | — | Session data stays local; usage calls go directly to provider endpoints; no product telemetry | Free | MIT |
| **Claux** | ✅ Live cost, burn rate, model and project spend | ✅ Claude plan windows | ✅ Context health, cache behavior, budgets, exports, session-quality metrics | Planned for Pro: `CLAUDE.md` generation and AI-assisted optimization | Local-only; reads Claude logs | Free; **Pro announced at $8/month** | Public repository; license not clearly stated on reviewed pages |
| **Silicon Workers** | — | — | — | — | Local-first, no server, account, or telemetry | Free beta | Closed / not advertised |
| **AgentManager** | — | — | — | — | Prompts and paths stay local; anonymized crash reports and usage statistics are sent | **$4.99/month** or **$48/year** | Closed source |
| **Standby** | — | — | — | — | Reads event metadata only, not source, prompts, or responses | **$9 one-time** | Closed source |
| **AgentNotch** | ◐ Context and plan usage | ✅ Advertised plan-usage surface | — | — | Advertised as 100% local | **$9.99 one-time** | Closed source |
| **Vibe Lane** | — | — | — | — | Hook-driven local status; current build is not code-signed | Early access free; **$4.99 App Store price planned** | Closed app; bridge script open |

## Session managers and orchestrators

These products overlap with EpiScope at the session-list level, but they own the
execution environment. They are more likely to compete with terminals,
worktree managers, or the official agent apps than with a passive observability
layer.

| Product | Main model | Providers | Worktrees / isolation | Diff and review | Remote control | History / memory | Usage analytics |
|---|---|---|---|---|---|---|---|
| **[Quiver](https://quiveride.github.io/)** | Native desktop home for agent terminals | Claude, Codex | ◐ Follows agent worktrees rather than centering on automatic isolation | ✅ File tree, diff, per-hunk stage/discard | ✅ SSH hosts and phone control | ◐ Recent sessions and one-click resume | — |
| **[agmux](https://agmux.dev/)** | Native multi-agent chat, terminal, and editor | Claude, Codex, Droid, OpenCode, Grok, Cursor, local MLX | ✅ Parallel task attempts | ✅ Inline diffs and approvals | ✅ Phone pairing; no account | ✅ Shared cross-provider project memory and session timeline | — |
| **[SuperHQ](https://superhq.ai/)** | Sandboxed desktop workspaces | Claude, Codex, Pi | ✅ One microVM per workspace | ✅ Review and merge changes | ✅ Phone interface | ◐ Workspace history | — |
| **[Agent Deck](https://github.com/asheshgoplani/agent-deck)** | tmux-based terminal mission control | Any terminal agent; documented Claude, Gemini, OpenCode, Codex | ◐ tmux sessions; project workflows configurable | ◐ Terminal-native workflow | ✅ Remote SSH sessions; optional Telegram/Slack channels | ✅ Persistent session database and grouping | — |
| **[Claude Squad](https://github.com/smtg-ai/claude-squad)** | TUI for parallel tasks | Claude, Codex, Gemini, Aider, OpenCode, Amp | ✅ One git worktree per task | ✅ Preview, checkout, commit, push | — | ◐ Paused/running session state | — |
| **[Claude Deck](https://claudedeck.org/)** | Local browser control plane | Claude, Codex | ◐ tmux and Agent Teams | ◐ Session control and handoffs | ◐ Browser-accessible local UI | ✅ Spawn, resume, fork, attach; Agent Mail context | — |
| **[Crystal](https://github.com/stravu/crystal)** | Electron multi-session manager | Claude Code | ✅ Isolated session workflows | ✅ Change review | — | ✅ Managed Claude sessions | ◐ Cost tracking |
| **[Claude Code Agent View](https://claude.com/blog/agent-view-in-claude-code)** | Official terminal session manager | Claude Code | ◐ Native Claude background-agent model | ◐ Agent-owned workflow | ◐ Provider-supported surfaces | ✅ Switch between Claude sessions | — |
| **[Codex in the ChatGPT desktop app](https://learn.chatgpt.com/docs/environments/git-worktrees)** | Official desktop workspace | Codex | ✅ Managed local worktrees | ✅ Built-in Git review and handoff | ✅ Codex remote workflows | ✅ Parallel project chats | ◐ Provider usage surfaces, not cross-provider analytics |

Other adjacent products worth watching: [Conductor](https://www.conductor.build/),
[Vibe Kanban](https://github.com/BloopAI/vibe-kanban),
[Omnara](https://omnara.com/), and [Agents Deck](https://agents-deck.com/).

## Usage-only competitors

These do not manage live sessions, but they overlap with EpiScope's limit and
cost surfaces.

| Product | Surface | Coverage / emphasis | Price / source |
|---|---|---|---|
| **[CodexBar](https://github.com/steipete/CodexBar)** | macOS menu bar + CLI | Limits and resets across a large provider catalog; local Claude/Codex cost command | Free, MIT |
| **[ClaudeBar](https://github.com/tddworks/ClaudeBar)** | macOS menu bar | Claude, Codex, Antigravity, Gemini quotas | Free, open source |
| **[Code Meter](https://codemeter.dev/)** | macOS menu bar | Limits and history across Claude, Codex, Copilot, Cursor, OpenRouter, local and other providers | Commercial status should be rechecked |
| **[Limit Bar](https://limitbar.artsvit.com/)** | macOS menu bar | Claude/Codex windows, reset times, threshold alerts | Current price should be rechecked |
| **[AI Limitbar](https://www.ai-limitbar.com/)** | macOS menu bar | Claude and Codex 5-hour / weekly windows | Current price should be rechecked |
| **[Brim](https://getbrim.tech/)** | macOS menu bar | Claude/Codex live ring meters | Current price should be rechecked |
| **[ReserveGauge](https://reservegauge.com/)** | macOS menu bar | Forecasts whether Claude, Codex, Grok, and Copilot usage will last until reset | Current price should be rechecked |
| **[openusage](https://github.com/janekbaraniewski/openusage)** | Terminal dashboard | Quota, spend, resets, and model data across many tools | Free, open source |
| **[ccusage](https://github.com/ryoppippi/ccusage)** | CLI / TUI | Local usage and cost reporting, primarily for Claude Code with expanding provider support | Free, MIT |
| **[CodexIsland](https://github.com/ericjypark/codex-island)** | macOS notch / menu bar | Claude/Codex usage limits | Free, open source |

## Competitive conclusions

### What is already commoditized

- **Free and open source:** Agent Sessions, lazyagent, Agents Observe,
  so-agentbar, Agent Island, and several usage trackers are also free.
- **Full-text search:** AgentCue, Agent Sessions, lazyagent, and Agents Observe
  all advertise some form of conversation or transcript search.
- **Live attention monitoring:** Vibe Island, AgentCue, AgentNotch,
  so-agentbar, Silicon Workers, AgentManager, Standby, and Vibe Lane all compete
  for the same menu-bar or notch surface.
- **Usage and cost dashboards:** Claux, Agent Island, so-agentbar, Agent
  Sessions, and the usage-only tools make raw token and quota visibility a
  baseline expectation.

### EpiScope's strongest combined position

Based on the reviewed public descriptions, EpiScope's differentiation is the
combination rather than any one feature:

1. a native observer for **Claude Code, Claude Desktop, and Codex**;
2. attention alerts plus return to the **exact owning terminal tab or desktop
   thread**;
3. **cross-provider full-text history** with message-level navigation;
4. fleet statistics for tokens, cost, projects, code changes, turns, and
   permission wait;
5. shipped **automatic daily and weekly AI Insights** grounded in deterministic
   metrics;
6. a no-network, no-account, no-telemetry application boundary;
7. an MIT license and a small AppKit footprint.

No reviewed competitor publicly advertises that complete combination.

### Gaps competitors can use against EpiScope

| Gap | Competitors already demonstrating it |
|---|---|
| Approve permissions or answer questions without switching context | Vibe Island, AgentCue, AgentNotch, agmux |
| Much broader agent/provider coverage | Vibe Island, Agent Sessions, lazyagent, agmux |
| Remote SSH or phone control | Vibe Island, Quiver, agmux, SuperHQ |
| Managed worktrees, parallel attempts, and integrated diff review | Codex desktop, agmux, Claude Squad, SuperHQ, Quiver |
| Cross-provider persistent project memory | agmux |
| Cross-platform support | Agent Island; terminal/web tools such as lazyagent and Agents Observe |

### Recommended positioning

Do not position EpiScope only as a free Vibe Island alternative. A more durable
claim is:

> **A free, native observability and analytics layer for your entire AI coding
> history.**

Vibe Island and the notch products optimize real-time interaction. Agent
Sessions and lazyagent optimize retrieval. Claux and usage trackers optimize
spend visibility. EpiScope can own the intersection: **live fleet awareness,
historical search, and longitudinal analytics in one local macOS application.**
