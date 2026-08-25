# Managing fleets of coding agents: what the field has learned

Researched on **2026-08-23** across four slices: practitioner write-ups (blogs,
HN, Reddit), vendor engineering blogs and docs, academic literature and
orchestration frameworks, and the human-supervision UX layer. This is an idea
map — which solutions exist, which ideas were tested and with what result —
companion to `competitive-analysis.md`, which maps the products. Sources were
read in August 2026; this category moves fast.

## The one-paragraph summary

By mid-2026 the field converged on a small set of load-bearing facts: the human
reviewer, not the model, caps how many agents one person can run (the observed
real ceiling is 2–5); worktree/VM isolation and orchestrator-worker topology won
decisively over flat peer coordination; per-action human approval failed
empirically as a safety mechanism and vendors are shifting oversight from
*gating* to *monitoring*; and "which of my N sessions needs me right now" is
documented as an unsolved pain from mid-2025 onward — an open research problem
with no incumbent, which is EpiScope's exact niche.

## Ideas with empirical support

1. **Orchestrator-worker with isolated, read-parallel subagents.** Anthropic's
   multi-agent research system beat single-agent Opus by 90.2% on research
   evals; Google Research measured up to +81% on parallelizable tasks with
   centralized coordination, and error amplification of 4.4× centralized vs
   17.2× uncoordinated.
   [Anthropic](https://www.anthropic.com/engineering/built-multi-agent-research-system),
   [Google Research](https://research.google/blog/towards-a-science-of-scaling-agent-systems-when-and-why-agent-systems-work/).
2. **"One stateful main loop + stateless narrow workers."** Independently
   converged on by Cognition (Walden Yan's 2026 update to *Don't Build
   Multi-Agents*), Anthropic's SDK, Microsoft's Magentic ledger, Cursor's
   planner→worker retreat, and blackboard research. The tacit rule everywhere:
   **parallelize reads, not writes**
   ([LangChain's synthesis](https://www.langchain.com/blog/how-and-when-to-build-multi-agent-systems)).
3. **Best-of-N sampling + a verifier for code.** Coverage scales log-linearly
   with samples (SWE-bench Lite 15.9%→56% at 250 samples,
   [Large Language Monkeys](https://arxiv.org/abs/2407.21787)); CodeMonkeys hit
   66.2% on SWE-bench Verified with an ensemble. Shipped as product: Codex
   `--attempts`, Cursor's 8 parallel agents + judge. Caveat: selection without
   a verifier plateaus — the generation–verification gap is *the* bottleneck.
4. **Failures are classifiable and mostly verification/termination failures.**
   The MAST taxonomy ([arXiv 2503.13657](https://arxiv.org/abs/2503.13657)):
   14 failure modes over 150+ traces, observed failure rates 41–86.7% of runs;
   validation checkpoints measurably contain them.
5. **Token budget ≈ performance.** Token spend explains ~80% of variance on
   research evals; an agent burns ~4× chat tokens, a multi-agent system ~15×
   (Anthropic). Cost is a nearly linear quality dial — which makes cost
   visibility a supervision signal, not just accounting.
6. **Human oversight capacity is finite and measurable.** Reviewers agree on
   risk at only κ=0.52; safety is an inverted-U in escalation rate — escalating
   *more* to a fatiguing human can make the system *less* safe
   ([Oversight Has a Capacity](https://arxiv.org/pdf/2606.08919)). Anthropic:
   users approve ~93% of permission prompts; in a 1,053-tester study humans
   caught 13.6% of planted dangerous commands (decaying to 5% after 50+
   prompts) vs 89% for a classifier — the data behind auto-mode becoming the
   Claude Code default in Aug 2026.
7. **Digests beat streams at fleet scale.** Arthea's 83-agent standup: free-text
   agent reports failed ("you can't write a triage rule against a paragraph");
   typed schemas + a chief-of-staff agent bucketing reports worked, and
   aggregate throughput trends surfaced problems before any single agent
   crossed a paging threshold
   ([Arthea](https://www.arthea.ai/blog/agent-standup-operations)).
8. **Tests as the control loop.** TDD-as-guardrail and immutable test suites
   are the strongest validated quality lever in practitioner writing (Software
   Mansion's 3-agent week, Grit's 42k-test target, multiple HN accounts).

## Ideas shown overhyped or failed

1. **"More agents is all you need."** Non-monotonic; 2 heterogeneous agents ≥
   16 homogeneous ones; at equal compute a single agent matches or beats MAS on
   most tasks; on sequential-reasoning tasks *all* multi-agent variants scored
   −39…−70% (Google Research).
2. **Flat peer-to-peer agent coordination.** Cursor's published negative
   result: agents self-coordinating through a shared lock file held locks too
   long or forgot them — 20 agents ran at the throughput of 2–3; optimistic
   concurrency made them risk-averse instead. Fixed only by planner→worker
   hierarchy ([Scaling agents](https://cursor.com/blog/scaling-agents)).
3. **Multi-agent debate as a reliable win.** ICML 2024: not reliably better
   than self-consistency at cost parity; conformity and premature consensus
   documented ([Should we be going MAD?](https://arxiv.org/abs/2311.17371)).
4. **Summaries as context handoff.** Full traces are needed; summarized
   handoffs lose the implicit decisions that later conflict (Cognition's
   Flappy-Bird example).
5. **Per-action human approval as a safety mechanism.** See the 13.6% catch
   rate above; approval gates degrade into rubber stamps (automation-bias
   literature; Replit's July-2025 production-DB deletion happened *through* a
   prompt-only freeze: "a change freeze that exists only in the prompt is a
   request").
6. **Kanban-of-agents as the primary UI.** Conceptually appealing; in practice
   card-creation friction kills it for small tasks, and Vibe Kanban's vendor
   (bloop) shut down in April 2026 — the board fits large decomposed features
   only.
7. **Heavy orchestrators in individual hands.** Yegge's Gas Town (20–30 agents,
   seven roles) is demonstrated by outliers; a practitioner who tried it called
   it "monstrously difficult to understand" and went back to 1–3 agents.
   Meanwhile lightweight *observation* keeps being independently reinvented
   (Obsidian dashboards, one-off menu-bar apps, tmux notification plumbing).

## What practitioners actually run

- **Real ceiling: 2–5 agents**, 5–8 for the disciplined; 10+ only with heavy
  tooling (Boris Cherny's 5 local + 5–10 web sessions is cited as the outlier,
  not the norm). The limiter is always review bandwidth — "it's only so much my
  mind can review" (Ronacher).
- **Pain points by frequency:** (1) review bottleneck — every reviewed diff is
  "a brand new coworker," zero accumulated trust; (2) **the attention gap —
  "who needs me right now?"** — named explicitly as missing from Jun 2025
  (WorksForNow) through Aug 2026; (3) cognitive fatigue (practitioners report
  dreaming about terminals; "parallelization looks like leverage but for
  anything non-trivial it's diffusion"); (4) cost anxiety with no per-session
  guardrails; (5) shared-state disasters from insufficient isolation;
  (6) stale sessions and context loss; (7) agents cheating or silently failing
  (10–20% of parallel sessions are abandoned as dead ends — treated as a cost,
  not a bug).
- **Recurring solutions:** worktrees/checkouts as the isolation unit; tmux as
  the substrate (including agents reading each other's panes); OS notifications
  turning monitoring into interrupt-driven work (Cherny's stated mechanism);
  status dashboards with a blocked / in-progress / review / done taxonomy;
  spec-first planning; watcher-agents over worker-agents ("PR babysitter");
  deliberate under-parallelization ("start with one, scale when idle").
- Key reads: [Willison, parallel coding agents](https://simonwillison.net/2025/Oct/5/parallel-coding-agents/)
  and [its HN thread](https://news.ycombinator.com/item?id=45489884),
  [Pragmatic Engineer on the trend](https://blog.pragmaticengineer.com/new-trend-programming-by-kicking-off-parallel-ai-agents/),
  [Grit: 360k lines of Rust by agents](https://blog.gitbutler.com/true-grit),
  [Verheijke's attention-cost account](https://gijs.substack.com/p/running-multiple-ai-agents-in-parallel).

## Where vendors landed (and what they left open)

Every vendor shipped a "mission control" in 2025–26: Claude Code Agent View and
Agent Teams, the Codex app command center with Automations and a review inbox,
GitHub Agent HQ Mission Control, Google Antigravity's Manager surface, Devin
Desktop's Kanban command center, Cursor's Agents Window. Consensus columns:
**running / blocked-needs-input / ready-for-review**. Consensus mechanics:
worktree or VM isolation, orchestrator-worker, the PR/diff as the unit of human
review, an AI pre-reviewer in front of the human.

Still contested: best-of-N (OpenAI and Cursor ship it; Anthropic and Cognition
preach decompose-don't-duplicate — cost is the fault line), agent-to-agent
messaging (Claude Teams allow it, Cursor forbids it, Devin's children only
report up), and proactive delegation (only OpenAI lets the model decide to
spawn parallel agents).

What no vendor covers — the structural gaps a third-party observer fills:

1. **Every dashboard is vendor-siloed.** No vendor surface shows Claude Code +
   Codex + Claude Desktop on one machine; aggregators (Agent HQ, Devin via ACP)
   see only agents launched through them.
2. **Attention routing is DIY.** Anthropic's answer to "how do I know an agent
   waits for permission" is a shell hook you write yourself; the vendor's own
   power-user tips are manual coping strategies (numbered tabs, colors).
3. **Cross-provider cost/token accounting doesn't exist** anywhere.
4. **Local, passive, trustless observation is unoccupied ground** — all vendor
   surfaces are participants in execution and mostly cloud-coupled.
5. **Cross-session history, search, and longitudinal insight** are thin
   everywhere; the closest is Codex Automations' per-project summaries.

## The supervision-UX layer

- **The measured shift: from gating to monitoring.** Anthropic's 500k-session
  study ([Measuring agent autonomy](https://www.anthropic.com/research/measuring-agent-autonomy)):
  experienced users simultaneously approve less (full auto-approve >40% at 750+
  sessions) and interrupt more (~9% of turns vs ~5% for novices) — oversight
  migrates to exactly the mode an observer tool serves. Microsoft Research
  formalized the design space
  ([Overseeing Agents Without Constant Oversight](https://arxiv.org/pdf/2602.16844)).
- **Three-state ambient status (Idle / Busy / Waiting) is the emerging
  standard** across the menu-bar/notch cluster; the articulated value is
  "glance, don't dashboard." At 7–10 agents the human is the bottleneck; humans
  track 3–4 items at once
  ([voxos.ai attention bottleneck](https://voxos.ai/blog/terminal-focus-routing-multiplexer/)).
- **Notification restraint is a feature.** Actionability gating ("if the human
  can't act on it, log it, don't push it"), focus-aware sounds, heuristic
  filtering — all exist because unfiltered agent notifications burned people.
  The oversight-capacity result says triage, don't amplify.
- **Intervention timing has a published signal stack**
  ([Keep My Claw](https://keepmyclaw.com/blog/ai-agent-intervention-timing)):
  duration-without-progress, cost accumulation, error streak, scope drift,
  resource use — with thresholds (25-min stall, $10 warn / $50 stop, 5-failure
  streak). Four of the five are computable from transcripts alone, i.e. by a
  pure observer.
- **Return-to-exact-terminal is a validated differentiator** — people build
  whole tmux plumbing stacks to get it.
- **The ambient-status cluster is drifting toward inline approval** (Claude
  Pulse, Vibe Island). The counter-position for an observe-only tool is a
  *security* argument, not a missing feature: no execution path means nothing
  for a prompt-injected agent to exploit — a claim no approval-capable app can
  make.
- Useful formalizations to borrow: A2A's `input-required` task state (the
  protocol-level "agent waits on a human") and Magentic's progress ledger /
  stall counter — both approximable by a passive observer ("no progress N
  ticks," "waiting on human M minutes").

## Implications for EpiScope

1. **The niche is validated from three directions at once.** Practitioners name
   the attention gap as the #2 pain after review; research quantifies oversight
   as the binding constraint; every vendor built a mission control but none can
   build a cross-vendor, local-only, passive one. Positioning as *observer, not
   orchestrator* matches the evidence: orchestrators show high abandonment in
   individual hands, observation keeps being reinvented.
2. **Triage over volume.** The inverted-U result cuts against "notify on
   everything." Ranking which session deserves the next glance — perm-wait
   clocks, stall detection, error streaks, cost spikes — is the open problem;
   more alerts is the anti-pattern.
3. **The five-signal stack is a feature roadmap for a passive observer:**
   stall (no transcript progress N minutes), cost accumulation per session,
   error/retry streaks, scope drift. EpiScope already has the perm-wait clock
   and cost; the rest is computable from data it already reads.
4. **Daily/weekly insights are validated at fleet scale**, not a nice-to-have:
   structured digests catch aggregate degradation that per-agent alerts miss.
   Deterministic metrics feeding an AI digest is exactly the Arthea shape.
5. **The status taxonomy to speak natively:** running / blocked-needs-input /
   ready-for-review is now the industry-wide vocabulary; sessions that are
   *done but unreviewed* are a first-class state practitioners track.
6. **Cost as a supervision signal.** Token spend predicts quality (80% of
   variance) and multiplies 4×/15× with agents; per-session cost visibility
   with no vendor guardrails anywhere is a documented complaint.
7. **The security stance is the moat.** "No network, no execution path" is the
   one claim the approval-adding competitors structurally cannot copy, and the
   only architecture that can watch a prompt-injected agent without joining its
   attack surface.
