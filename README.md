# Provenance Pipeline

[![CI](https://github.com/ZPAlexis/provenance-pipeline/actions/workflows/ci.yml/badge.svg)](https://github.com/ZPAlexis/provenance-pipeline/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

**A CRM where AI agents work under permission sets and field-level security, run on my own job search: every change traceable, every decision human.**

![Provenance Pipeline: an AI agent over a funnel, beside a shield with a check mark](docs/images/social-preview.png)

Built by Alexis Coelho · [acoelho.dev](https://www.acoelho.dev) · [LinkedIn](https://linkedin.com/in/coelhoalexis)

AI agents do the legwork: they check at each employer's own careers page whether a role is still listed, suggest roles that fit, and score each role against the resume. The operator's own AI assistant works beside them through the MCP server: it finds and reviews companies that fit, weighs roles and recommends decisions, and what it produces is saved into the CRM as records, on the operator's word, each saying who made it and why. The CRM is the setting. The point is the governance layer most teams skip when they put agents to work:

- every agent acts under a credential scoped to the fields it may write;
- a write not allowed is refused, and the refusal is recorded;
- every change lands in an append-only audit log;
- the decisions that matter stay with the operator (human-in-the-loop), the person the CRM works for (today, me), including when their own AI assistant, Claude or another, works through the MCP server.

**Why "provenance":** every change on record says where it came from: who made it, under which permission, and why.

> **Status:** complete for now, and in use for my own job search. Anyone can [run it on their own computer](#run-it-yourself), Windows or Mac, with Docker Desktop and launchers to double-click, connected to Claude Desktop by an extension. **[The demo](https://provenance.pzlabs.tech)**, a made-up job search, is live to look around. [Build history](docs/build-stages.md).

**Contents:** [See it](#see-it) · [Why I built it](#why-i-built-it) · [How it was built](#how-it-was-built) · [At a glance](#at-a-glance) · [GTM mapping](#how-this-maps-to-gtm-work) · [The permission model](#the-permission-model) · [Measured results](#measured-results) · [How it works](#how-it-works) · [The first agent](#the-first-agent-verifying-roles-at-the-source) · [Design principles](#design-principles) · [Build stages](#build-stages) · [Stack](#stack) · [Run it yourself](#run-it-yourself) · [Using it](#using-it) · [Tests](#tests) · [Working on the code](#working-on-the-code) · [Documentation](#documentation) · [Note on data](#note-on-data)

## See it

**[The demo](https://provenance.pzlabs.tech)** is a made-up job search to look around: a Solutions Engineer in São Paulo, two months in, every page as it is in use. Nothing there changes.

Claude Desktop weighing a role through the MCP server, on the demo's made-up data. It saves the role's ATS fit and Background fit and names the must-have the resume would likely be screened out on. The role's history then shows the save as the AI assistant's, under a credential of its own:

https://github.com/user-attachments/assets/5cb3a629-26e1-4788-95f4-278dd243bd8f

**The pipeline:** applications by stage, each with its role's fit and screen risk. Only the operator starts or moves one.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/pipeline-dark.png">
  <img alt="The Pipeline page: five applications in columns from Interested to Offer, each with its fit, and three closed below" src="docs/screenshots/pipeline-light.png">
</picture>

**A role's fit, read two ways:** the ATS fit (the resume alone, as a screening system reads it), capped at 69 because a must-have shows only in the background, and the Background fit beside it.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/role-fit-dark.png">
  <img alt="A role's page: ATS fit 69, capped from 72, Background fit 80, and Likely screened out on: Kubernetes" src="docs/screenshots/role-fit-light.png">
</picture>

**The audit log:** every write on record, newest first: who made it (the operator, the AI assistant, each agent), under which credential, what changed, and why.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/audit-log-dark.png">
  <img alt="The Audit log page: events by the operator, the AI assistant and the verifier, each with what changed and why" src="docs/screenshots/audit-log-light.png">
</picture>

**Who may write what:** what is the operator's alone, and each agent's scopes, credentials and writes.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/agents-dark.png">
  <img alt="The Agents page: the decisions no scope allows, then each agent with its scopes, its last run and its credentials" src="docs/screenshots/agents-light.png">
</picture>

## Why I built it

> "A company I spoke with wanted to build its own CRM for AI agents to work from. From my Salesforce rollouts, I knew the hard part wouldn't be the build: it would be the governance over what agents are allowed to touch."

So I built one, and I use it for my own job search.

## How it was built

> "I set the scope, the architecture and every design decision. Claude Code wrote most of the code under my direction and review, and I verified it: tests on every step, rehearsals on my real data, and accuracy measured against labelled data, with every disagreement checked by hand. I built the first MCP server and client myself, from raw JSON-RPC, and the production server grew from them."

## At a glance

| | |
|---|---|
| **Demo** | [provenance.pzlabs.tech](https://provenance.pzlabs.tech): a made-up job search written through the app's own write paths, served look only through a database user that can only read, and seeded again each night |
| **Agents** | 6 agents, plus the review queue's system grant: 19 permission types in all, and 8 decisions only the operator can make |
| **AI** | Claude through the Anthropic API: Haiku 4.5 reads pages, settles near-miss matches and weighs fit; Opus 5.5 writes drafts and resume reviews; or, in a free check, the operator's own AI assistant reads the pages through MCP, on their subscription. Structured outputs, each prompt versioned, each call's cost on the record |
| **MCP** | A server of 35 tools and 11 prompts, through which the operator's AI assistant reads the record and saves its work, under a credential for each call. Any MCP client should work; only Claude Desktop has been tested so far |
| **Governance** | Permission sets and field-level security for AI agents: a credential per run, checked at every write down to the fields it sets; refused writes on the record; an append-only audit log, enforced by the database |
| **Data** | Careers pages read in a real browser, robots.txt honored; five job boards read through their own feeds (Greenhouse, Lever, Ashby, Workday, Oracle Cloud) |
| **Measured** | 58 of 59 verdicts right on fresh reads, and every role reported closed was closed (12 of 12); 87% of hidden careers pages found again ([AI evaluation](#measured-results)) |
| **Quality** | 1,065 RSpec examples and 360 worker tests; RuboCop, Brakeman, bundler-audit and ruff; CI on every push |
| **Stack** | Ruby on Rails 8.1, PostgreSQL 16, Python 3.13, the Claude API, MCP ([in full](#stack)) |

## How this maps to GTM work

The job search is the test bed; the patterns are the ones a RevOps or GTM team builds into its CRM. Nothing here connects to Salesforce, HubSpot or a sequencing tool: these are the same patterns, built from scratch.

| In a revenue team | In Provenance Pipeline | See |
|---|---|---|
| An account and its contacts | A company and its contacts, linked to its applications | [Schema](docs/schema.md) |
| An opportunity, moved through pipeline stages | An application, moved through stages by the operator alone, each change dated | [Schema](docs/schema.md) |
| Permission sets and field-level security, for AI agents | Each agent's credential, scoped down to the field and checked at every write, with actions only the operator can take | [The permission model](#the-permission-model) |
| Data you can trust: every change traceable to who made it and why | The append-only audit log, enforced by the database | [The permission model](docs/governance.md) |
| Lead scoring, with reasons | Each role scored 0 to 100 against the resume, with its matches by line and its gaps, its must-haves checked one by one (one the resume doesn't show caps the score), read two ways: as an ATS would read the resume, and with the operator's background (and what their own links show of the role) beside it | [Fit scores](docs/agents.md#fit-scores), [the `fit` rules](workers/verifier/src/verifier/writing_rules.md#fit) |
| ICP and account scoring | Each company scored 0 to 100 against the operator's company preferences (stage, size, business model, industries, what they want and avoid), point by point with its sources; one that does what they avoid is capped at 49 | [The `company_fit` rules](workers/verifier/src/verifier/writing_rules.md#company_fit) |
| Target account list | The watch list: companies chosen by judgment, never a crawl, and re-checked for months | [Sourcing](docs/sourcing.md) |
| Enrichment and verification at the source | Checking a role at the employer's own careers page or job board: a hiring signal read at its source, never an aggregator's copy, and "closed" only when the whole list was read | [12 of 12](#measured-results) |
| Waterfall enrichment | A company's careers page found cheapest and most certain step first (the page on record, common paths, homepage links, a guessed job board its vendor confirms, an LLM pick last), each find with a confidence; a low one waits for a person | [87% found again](#measured-results) |
| Enrichment imports | Clay CSV exports, each field written kept as a before-and-after diff in the audit log | [Schema](docs/schema.md) |
| Unit economics per enriched record | A cost per page read, gated behind cheap checks: free job-board feeds first, an unchanged page reuses its last read, every model call's cost on the record; or nothing at all, a free check leaving the reading to the operator's own AI assistant | [137 companies for $1.17](#measured-results) |
| Funnel analytics | Stage conversion and days in each stage, from dated stage changes; how long roles stay listed; AI cost by purpose; raw SQL over the record | The dashboard, `analytics:report` |
| How to roll AI out to a GTM team safely | Autonomy earned per kind of decision, on measured agreement: agents recommend, the operator decides, and no kind acts on its own yet | [9 of 11 agreed](#measured-results) |

## The permission model

**This is the part that matters.** Each agent works under its own permission set, with field-level security: it may write only what its scopes allow, down to the fields a write sets.

| Agent | May write | Never |
|---|---|---|
| Verifier | A company's careers page, how it was found and its free board (`companies:enrich`); verdicts on roles (`postings:verify`); the evidence: page checks, LLM calls, descriptions, and the pages the operator's links show (`evidence:write`) | Track or archive a role or a company, name a company or set its kind, decide a review item |
| Suggester | Roles proposed at companies the operator tracks, while they are still suggestions (`postings:suggest`) | Track or archive anything, or touch a role the operator decided on |
| Clay importer | The seed data (`companies:import`, `postings:import`) | Set tracking or a company's proposal, or rename a company on record |
| Review queue (a system grant) | Raise, restate and close what resolved (`review:keep`) | Decide an item |
| Draft agent | A new draft or resume review as it wrote it (`drafts:write`, `resume_reviews:write`, one per run) | Edit or approve a draft, delete a review, send anything |
| Fit scorer | A role's fit score (`fit:write`): each role scored 0 to 100 against the resume, with its matches by line, its gaps and why, by the [`fit` rules](workers/verifier/src/verifier/writing_rules.md#fit), its must-haves by [`must_haves`](workers/verifier/src/verifier/writing_rules.md#must_haves), and the Background fit beside it, by [`background_fit`](workers/verifier/src/verifier/writing_rules.md#background_fit); and the LLM call that weighed it | Touch a role, change a score, send anything |
| AI assistant (the operator's own, Claude or another, through MCP) | Only the scopes of the save tool it calls, a credential per call: drafts and reviews, contacts and activities, role and company proposals, fit scores and company reviews, recommendations on the review queue, what a careers page lists as it read it (a free check then records the verdicts from it, by the app's own matching); and, on the operator's word with their reason, the watch list (a company or a role added by its link included, checked free after), the company preferences, and an application's notes (a dated note added, never in place of theirs) and pay expectation | Change the watch list on its own judgment; set a verdict, a company's name or kind, or a careers page the operator didn't give; decide a review item; edit, approve or delete what it saved; move a stage; send anything |
| **No agent** | Starting an application or moving it between stages; editing or approving a draft; deciding a review item; editing the search profile, the resume, or the background and its links (the company preferences aside, on the operator's word); naming a company; deleting a contact; issuing or revoking a credential; asking for a check that spends API credit | **Human-only by design** |

The last row is the point: the most consequential write is withheld from every agent. It is the code's own list (`Authority::HUMAN_ONLY`), shown on the Agents page.

```mermaid
sequenceDiagram
    participant Run as An agent run
    participant Auth as Authority
    participant Model as The write
    participant Log as audit_events
    Run->>Auth: issue a credential holding that run's scopes alone
    Run->>Model: create, update or destroy
    Model->>Auth: this model, action, attributes and state allowed?
    alt allowed
        Model->>Log: what changed, by whom, under which credential, and why
    else refused
        Model->>Log: a denied event, kept even when the transaction rolls back
    end
    Run->>Auth: revoke the credential when the run ends
```

- **A credential per run,** with exactly that run's scopes, revoked when the run ends and expiring anyway after 4 hours (a batch) or 1 hour (one check). Only a SHA-256 digest of its token is stored.
- **Checked where the write happens,** at the model layer, for every create, update and destroy. The credential is read again at each write, so revoking it stops its run at the next one.
- **Refusals are on the record,** as `denied` audit events, and every agent write names its credential.
- **The audit log is append-only,** in the database itself: a trigger refuses any update, delete or truncate, so a write that slips past the app is refused as well.
- **MCP reads are read-only by construction,** each inside a read-only transaction, and the record's text comes back fenced as data, never instructions. Viewing a page writes nothing.

Every scope in full, and every rule: [the permission model](docs/governance.md).

## Measured results

*AI evaluation: the agents measured against labelled data, against the operator's own decisions, and against what they cost.*

Measured on the operator's real target list, which stays out of the repo; the tests that produce them run locally ([Tests](#tests)).

- **Verdicts (2026-10-02):** on fresh reads of 59 roles with research labels, 58 were called right: 54 as labelled, and 4 where hand checks showed the label wrong. The one miss was a live role left as couldn't confirm. Every role it reported closed was closed: 12 of 12. When it couldn't read the whole list, it gave no answer (15 roles) instead of guessing.
- **Roles no longer listed:** of the 192 roles checked at the employer's own page between 2026-10-02 and 2026-11-03, 38 were no longer listed, about 1 in 5: 31 already gone at their first check, and 7 closed while being watched.
- **Finding careers pages (2026-09-30):** the known pages of 71 labelled companies were hidden and found again: 59 of 68 measured correct (87%), none wrong at high or medium confidence.
- **Recommendations against decisions (as of 2026-11-16):** the AI assistant made 11 recommendations, and 9 matched the operator's decision, measured per kind of decision. Of 89 questions, the operator decided 87 and 2 settled themselves. No kind has been granted autonomy.
- **Cost (2026-10-14):** 137 companies checked in about 47 minutes for $1.17. Since the cost pass, a check pays the AI to read a page only when its role links changed or its last full read is more than 14 days old, and a free job board is read in its place when it lists the same roles. Checks run when the operator asks: there is no schedule yet. Since 4f a check can also run free, the pages that need reading read by the operator's own AI assistant on their subscription; how its reading compares with the app's AI's is measured by `verifier:compare_reads`, with no figures yet.
- **Traceability (as of 2026-11-19):** 1,850 recorded changes, in an audit log that is append-only in the database. None was refused in real use; refusals are proven in the tests.
- **Prompts, before they ship:** the agents' prompts were smoke-tested against the API on made-up records. At 4c, that caught the fit scorer citing resume lines for role preferences only the background states, fixed before it shipped.

## How it works

```mermaid
flowchart TB
    op(["Operator"]) --> pages["Rails pages (Hotwire)"]
    op --> desk["Claude Desktop<br/>the operator's own client"]
    desk -- "stdio" --> mcp["MCP server<br/>35 tools · 11 prompts"]
    pages --> services["Rails services"]
    mcp --> services
    services --> authority["Authority<br/>checks every agent write"]
    authority --> db[("PostgreSQL<br/>the record and an append-only audit log")]
    services -- "targets.json" --> worker["Python worker (Playwright)"]
    worker -- "results.jsonl, checked against a contract" --> services
    worker --> web["Employers' careers pages<br/>and job-board APIs"]
    worker --> claude["Anthropic API<br/>Haiku 4.5 · Opus 5.5"]
```

**A watch list, not a search.** The system watches a chosen set of companies and reports what changed. Deciding which companies are worth watching is a judgment call, left to a person; their AI assistant may propose, and they decide. Checking whether those companies opened or closed a role is mechanical, so the system does it. Roles at companies outside the list are missed, on purpose: it is built for precision and fit, not recall. [More on sourcing](docs/sourcing.md).

- **Watching.** The verifier finds each watched company's careers page, reads it in full, and records whether each tracked role is still listed. A repeat run pays the AI only for pages whose roles may have changed. Or a check runs free: the pages that need reading are left for the operator's own AI assistant, which reads them on their subscription, and the app's own matching records the verdicts from its read. A company or a role is added by its link, in the app or from chat through the operator's AI assistant, and checked free.
- **Finding.** The suggester proposes the roles on watched pages that fit a search profile, at no AI cost. The operator's AI assistant finds roles by meaning, and companies that fit what the operator wants of one, each researched and scored. Only the operator decides what is watched.
- **The pipeline.** An application per role, moved through its stages by the operator alone. What the agents and the operator's AI assistant produce for it (the role's fit, a resume review, its contacts and what happened, the materials written for it) is saved on it as records, each naming who wrote it. Nothing is ever sent.
- **Fit, read two ways.** Each role is scored from the resume alone, as a recruiter's screening system would read it, and again with the background the operator keeps beside it, and the lines of their own website or GitHub that apply to the role. Its must-haves are read one by one first, as a screener checks them: one the resume doesn't show caps the score at 69, however strong the rest, and the app applies the cap, not the model. Each kind of writing sees only the part of that background it may use.
- **Governance.** Every agent write is checked against a credential issued for its run, and refused on the record when no scope allows it. Every change lands in an append-only audit log that can be searched. What agents can't settle waits in a review queue, where the AI assistant recommends and the operator decides.

**The worker never touches the database.** Rails writes a targets file, runs the Python worker, validates every result against a fixed contract, and records it through one audited write path, under a credential issued for that run alone. How a page is read, a careers page found and a role verified: [the worker's README](workers/verifier/README.md).

## The first agent: verifying roles at the source

The first agent in the system is a **job finder**: it watches a curated set of companies (see [Sourcing](docs/sourcing.md)). Its job is verification: checking, at each employer's own applicant tracking system, which postings are actually still open. Job aggregators scrape listing URLs but never check the employer's careers page, so they cannot distinguish a live posting from a filled one. Two proven error cases, one in each direction:

| Observed | Aggregator said | Employer's ATS said |
|---|---|---|
| Case A | 5 months old, presumed stale | **Live**, accepting applications |
| Case B | Listed and current | **"Job not found"** |

How fast this data goes stale, from the record: of the 192 roles checked at the employer's own page between 2026-10-02 and 2026-11-03, 38 were no longer listed, about 1 in 5: 31 already gone at their first check, and 7 closed while being watched.

### Why it can't just be an HTTP request

Most applicant tracking systems — Greenhouse, Lever, Ashby, Workable — render listings client-side. An HTTP fetch receives an empty shell.

That produces the worst available failure mode: the agent *reaches* the page, so it doesn't report an access error, but sees no roles in the DOM, so it reports "not found." **A parsing failure gets reported as a confident negative**, indistinguishable downstream from a true one.

There's no pattern-match shortcut either. Of the 154 careers pages on record, **89 (58%) are on the company's own domain** rather than a recognizable ATS URL (2026-11-19), and those often embed a client-side job board anyway. The vendor is often invisible from the URL while the rendering requirement stays identical.

**So the verification worker needs a headless browser, not an HTTP client.** (A hosted board's public API is the exception: when the worker recognizes one, it reads the list there, exact and free; the browser is for everything else.)

## Design principles

Seven patterns: three found while prototyping this in Clay, a commercial enrichment tool, before writing any code, three from building it against real pages and real agents, and one from making the record answerable. [In full](docs/design-principles.md).

1. **Require corroborating observables the agent can't fake.** Every read also reports `roles_listed_count`, the roles the page shows whatever matched: `not_found` beside 23 roles listed is a credible negative, beside 0 it is almost certainly a parse failure. A carefully specified output contract doesn't guarantee the agent can tell apart the states you defined.
2. **Prose reasoning beats the structured verdict.** The free-text evidence was read every time to interpret the enum. A structured verdict is a lossy compression of a judgment, so `audit_events.reasoning` is where the fidelity lives.
3. **Gate expensive operations behind cheap ones.** The checks run as a waterfall: deterministic ones first (does the URL resolve? has the page changed?), model calls only on what survives. In the Clay prototype, the AI research step cost ~25x the standard enrichment columns combined.
4. **A negative needs the whole list.** A role is marked closed only when every role the page lists was read: through the ATS's own API to the end, or up to the total the page states. Anything less is inconclusive and writes no verdict, a rule enforced by the worker and again at the write path.
5. **What the agent isn't sure of goes to a person, and the person's call is on the record too.** A low-confidence find waits as a candidate, and every decision the operator makes is audited under their own identity, with their reason. An agent may recommend a decision, never make it; agreement is measured per kind, the only ground on which a kind would ever act on its own.
6. **A permission is checked where the write happens, not where the agent starts.** A scope table that nothing enforces describes intent, so the check sits at the model layer, where every write passes, down to the attributes it sets. A write some future code path forgets to check is still caught, and refused on the record.
7. **Every figure is worked out from the record, never kept beside it.** Days in a stage come from the operator's dated stage changes, how long a role stayed listed from the checks' own times, and AI cost from each call as it was made. A rate with fewer than five to go on says so rather than showing a percentage.

## Build stages

Built in stages, each decided, built step by step, and recorded as built. [Every stage in full](docs/build-stages.md).

| Stage | What it added | Complete |
|---|---|---|
| 1 — Job Finder | Careers pages found and read in full, roles matched and verified; scoped writes and provenance; checks on demand; capture by link, suggestions from a search profile, and the review queue | 2026-10-14 |
| 2 — Pipeline system | Applications moved by the operator alone; role descriptions and the resume; the draft agent; the MCP server; contacts; fit scoring; the review agent | 2026-10-27 |
| 3 — Governance completion | The audit log, searchable; analytics in raw SQL | 2026-10-29 |
| Review pass | Dependencies brought up to date, record text fenced as data, private text kept out of the logs, the audit log's trigger, no page view that writes; private data removed from the git history, and a guard now blocks it | 2026-11-03 |
| 4a — Curating the watch list | Companies tracked or archived as roles are; the operator's AI assistant curates them through [MCP](docs/mcp.md), on their word | 2026-11-05 |
| 4b — Finding companies | Company proposals and company reviews from the operator's AI assistant through [MCP](docs/mcp.md), against company preferences kept on the profile | 2026-11-10 |
| 4c — Background, and fit read two ways | A background in three parts, each read only by what may use it; the ATS fit and the Background fit, through [MCP](docs/mcp.md) first, then in the app's own agents | 2026-11-12 |
| 4d — Screen risk, and your links | Each role's must-haves read one by one, one the resume doesn't show capping the fit; the operator's own website and GitHub read free, and the lines that apply to each role read as extended background | 2026-11-18 |
| 4e — The first major review of the pages | From the operator's own use: tabs inside the detail pages, a role's fit first, the AI assistant's work in every record's history, a check of every tracked company, a role added by its link alone, the dashboard and analytics in one page, check results in the audit log, and a top bar of tabs | 2026-11-26 |
| 4f — Checks through the AI assistant | A free check of every tracked company, the pages that need reading read by the operator's own AI assistant on their subscription and the verdicts recorded by the app's own matching; and the assistant adding to an application's notes on their word | 2026-11-30 |
| 4g — Add by link, through the AI assistant | A company, or a role and its company, added by a link from chat on the operator's word, checked free, its fits weighed by the assistant | 2026-12-02 |
| 5a — Run it yourself | A release anyone can run on their own computer, Windows or Mac: Docker Desktop installed once, then launchers to double-click (start, stop, uninstall), Claude Desktop connected by an extension, backups and restore; production booted and the image checked on every push | 2026-12-07 |
| 5b — The demo | A made-up job search to look at, at [provenance.pzlabs.tech](https://provenance.pzlabs.tech): written through the app's own write paths, so its audit log, credentials and costs are the real thing; served look only, through a database user that can only read; seeded again each night, beside my website on a VPS, deployed by GitHub Actions on each release; the video and screenshots here | 2026-12-11 |
| Later | Nothing planned: complete for now, and in use. Kept in mind: the demo inside the downloaded release; stopping the app from its pages; usage guidance on the pages | |

## Stack

- **Rails 8.1 / Ruby 3.4.13 / PostgreSQL 16** — core application and system of record
- **solid_queue** — production's background checks, run inside Puma one at a time, in the record's own database (Stage 5); development runs them in its own process. There is no schedule: a check runs when asked
- **Hotwire (Turbo, Stimulus) and importmap** — the operator's pages, plain Rails views with no build step
- **Python + Playwright** — agent workers (managed with uv). Required rather than preferred: the verification step needs headless rendering plus LLM tooling, and both are strongest there.
- **Claude, through the Anthropic API** — Haiku 4.5 reads pages, decides near-miss matches, and weighs fit; Opus 5.5 writes drafts and resume reviews. Through MCP, the operator's own AI assistant can do the reading and the writing instead, on their subscription. The key stays outside the repo and reaches the worker process alone.
- **MCP, through the Ruby SDK (gem `mcp`)** — the server the operator's AI assistant connects to (any MCP client should work; only Claude Desktop has been tested so far)
- **fx** — database functions and triggers in migrations and `schema.rb`, so the audit log's append-only trigger is rebuilt wherever the schema loads (the test database, CI, a fresh setup)
- **Docker** — the release that runs on someone's own machine (Stage 5): one image, for Intel and AMD and for Apple Silicon, holding the app, the worker with its Chromium and the MCP server, beside PostgreSQL 16 (`Dockerfile`, `release/compose.yaml`), published to GitHub's container registry; the same image runs the hosted demo, in demo mode beside my website on a VPS (`release/demo/`), deployed over SSH by GitHub Actions
- **RSpec, RuboCop, Brakeman, bundler-audit**; ruff and pytest for the worker

## Run it yourself

Provenance Pipeline runs on your own computer, Windows or Mac, starting empty, for a job search of your own: your record stays on that computer, with no account and nothing sent anywhere. Use it in your browser and from Claude Desktop, which adds companies and roles by their links, reads careers pages, weighs how well roles fit you and writes for your applications, on your own Claude plan. An Anthropic API key is optional.

1. Install [Docker Desktop](https://www.docker.com/products/docker-desktop/), once, and open it.
2. Download the zip for your computer (Windows or Mac) from the newest of the [releases](https://github.com/ZPAlexis/provenance-pipeline/releases), and unzip it.
3. Double-click **Start Provenance Pipeline**: it downloads the app the first time (about 650 MB) and opens it at http://localhost:3300.
4. Double-click **Connect Claude Desktop**, and click Install in Claude.

**[The install guide](docs/install.md)** has every step for Windows and for a Mac, backups, updating, restoring a backup, uninstalling, and what to do when something goes wrong.

## Using it

Once it's running, a few minutes take an empty record to a first application:

1. **Profile** (top right): your search profile (the titles you're after, where you can work, how) and your resume, pasted. Everything is weighed against them; your background, your links and what you want of a company sharpen it.
2. **Companies:** **Add a company** by its website or its job board, or ask Claude to find companies that fit you: they wait on the **Suggested** tab for you to track.
3. **Roles:** paste a role's link in **Add by link**, or track the roles the app suggests from the companies you watch. **Check free** says whether each is still listed at its employer's own careers page.
4. **Fit:** ask Claude to weigh your roles. Each gets an ATS fit (your resume as a recruiter's screening system reads it) and a Background fit, and names the must-haves you'd likely be screened out on.
5. **Apply:** on a role's page, **Start an application**; move it along on the **Pipeline** page, and have Claude write for it.

In Claude Desktop, ask in your own words, or pick one of its prompts from the **+** menu:

- "Add this role [link] and run its full fits."
- "Find five companies like Acme that may fit me."
- "Review my resume against my Contoso application, and save it."
- "Write a cover letter for the Acme application, and save it."
- "I had a call with the recruiter at Acme today. Log it."

Claude saves only when you ask, and never moves an application or sends anything. **[Using it](docs/using.md)** has each step in full, more to ask Claude, and what lives on each page and tab.

## Tests

`bin/ci` runs everything the project is held to, locally: RuboCop, the gem and importmap audits, Brakeman, the privacy check, RSpec (`bundle exec rspec`), production booted as the release runs it (`bin/rails release:boot_check`: against an empty database of its own, every page, a background job and the MCP server), and the worker's lint and tests (`uv run ruff check .`, `uv run pytest`). GitHub's workflow runs the same on every push, the privacy check aside, which needs the record; it boots production with the production gems alone. A second workflow builds the release's image on each architecture's own runner, starts it as a user's machine does and checks it (`release/check-image.sh`: every page, a backup in the folder mapped in and restored, the worker's Chromium, and the MCP server through `docker exec` and through the Claude Desktop extension's own script), runs the Mac launchers from the release's own zip (`release/check-launchers.sh`: Start, Stop, Start again, and Uninstall with its typed answers), seeds and serves the demo from the image (`release/check-demo.sh`: nothing served while its database user could write, then every page as its read-only user, every change refused, the MCP server off), deploys it as its VPS does beside a stand-in for the website (`release/check-demo-deploy.sh`: a reseed swapped in, and a seed that fails leaving the demo served as it was), packages the release (`release/package.py`: a zip for Windows, one for Mac, and the extension), and publishes the image on a version tag. A third deploys the demo once a release's image is published. No test calls the AI.

The accuracy tests behind the measured figures (1.2b, 1.2c) run locally against the private target list, so they aren't part of CI: `verifier:test_resolution` (hide each labelled company's known careers page and find it again), `verifier:test_a` (can the renderer extract listings at all: every careers page with a recorded roles count read, its count within 25% or 3 of the recorded one), and `verifier:test_b` (verify the labelled roles end to end: `REPLAY=1` replays each company's latest verification run, whole, with the worker's own answer to whether it read the whole list, at no API cost (runs from 1.4 on); `FRESH=1` reads the pages now). Since 4f, `verifier:compare_reads` sets each page the operator's AI assistant read beside the app's AI's latest read of it (roles both found, found by one alone, the list's flags), split by whether the page's text was the same at both: free, counts only.

## Working on the code

For developers changing the code: not needed to use the app, which [Run it yourself](#run-it-yourself) covers whole. It needs Ruby 3.4.13, PostgreSQL 16, and Python 3.13 with uv; it was built in WSL (Ubuntu), with the Ruby from mise.

```bash
bundle install
bin/rails db:create db:migrate
(cd workers/verifier && uv sync && uv run playwright install chromium)
bin/rails server    # http://localhost:3000
```

The AI steps read a key kept outside the repo, in `~/.config/provenance-pipeline/anthropic.env` (one line: `ANTHROPIC_API_KEY=...`), handed to the worker process alone. Without it, what needs no model still works (job-board feeds, suggestions, descriptions, the pages), every check runs free (a careers page that needs reading is left unread, and says so), and through MCP the operator's own AI assistant does the model's work, on their own subscription.

The operator's record is built from their own target list, imported or added by link, and kept out of the repo. For made-up data to work on, `bin/rails demo:seed` builds the demo's search in a database of its own, never the record ([The demo](docs/operating.md#the-demo)). Every command, the import, backups, the demo and the pages: [Running it](docs/operating.md). Connecting an AI assistant: [the MCP server](docs/mcp.md).

## Documentation

| Document | File | What it covers |
|---|---|---|
| [Sourcing](docs/sourcing.md) | `docs/sourcing.md` | The watch list, its three inputs, and the tradeoff |
| [The permission model](docs/governance.md) | `docs/governance.md` | Every agent's scopes, and how they are enforced |
| [Design principles](docs/design-principles.md) | `docs/design-principles.md` | The seven principles in full |
| [Schema](docs/schema.md) | `docs/schema.md` | The tables, the choices behind them, and the verification fields |
| [The agents' work](docs/agents.md) | `docs/agents.md` | Suggestions, drafts and resume reviews, fit scores, the review queue |
| [The MCP server](docs/mcp.md) | `docs/mcp.md` | Its tools and prompts, and using it from Claude Desktop |
| [Running it on your own computer](docs/install.md) | `docs/install.md` | The release, for Windows and Mac: installing, backups, updating, restoring, uninstalling |
| [Using it](docs/using.md) | `docs/using.md` | From an empty record to an application: the profile, companies, roles, fit, applying, what to ask Claude, and what lives on each page |
| [Running it](docs/operating.md) | `docs/operating.md` | Setup in full, every command, backups, the demo and its hosting, the pages, and how private data is kept out |
| [Build stages](docs/build-stages.md) | `docs/build-stages.md` | Every stage as built, and what is kept for later |
| [The worker](workers/verifier/README.md) | `workers/verifier/README.md` | How a page is read, a careers page found, and a role verified |
| [The writing rules](workers/verifier/src/verifier/writing_rules.md) | `workers/verifier/src/verifier/writing_rules.md` | What every drafter and scorer must follow, shared by the app and the MCP prompts |

## Note on data

Nothing private is in the repo. The target list, the record and its backups, and the agents' run files stay on the operator's machine; a run file that quotes the resume is deleted as soon as its results are read, and the logs filter out the record's private text. No company on the record is named in the repo or its history: examples use made-up names, and `bin/rails privacy:names`, which local CI runs before every push, checks every file and unpushed commit against the record. [The details](docs/operating.md#note-on-data).
