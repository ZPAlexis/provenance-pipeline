# verifier

The Python worker behind Stages 1.2, 1.5 and 2, and parts of 4b (the free board read) and 4c (the background). It never touches the database: Rails writes a targets file, runs the worker, validates every result against a fixed contract, and records it through one audited write path, under a credential issued for that run with only the scopes it needs (Stage 1.3). One JSON result per target, appended as it goes, so a run that stops early keeps everything it finished.

```bash
uv run verifier extract --targets targets.json --out results.jsonl   # read careers pages, list their roles
uv run verifier resolve --targets companies.json --out results.jsonl # find each company's careers page
uv run verifier own_board --targets proposed.json --out results.jsonl # read the board a company was proposed with; whose is it? (no LLM)
uv run verifier verify  --targets companies.json --out results.jsonl # read each watched page in full, match its postings
uv run verifier match   --targets snapshots.json --out results.jsonl # match against listings read before (nothing fetched)
uv run verifier check   --targets roles.json --out results.jsonl     # is one role still listed? its own page first
uv run verifier boards  --targets companies.json --out results.jsonl # find free boards listing the same roles (no LLM)
uv run verifier suggest --targets companies.json --out results.jsonl # weigh stored roles against a search profile (no fetch, no LLM)
uv run verifier describe --targets roles.json --out results.jsonl   # read roles' descriptions from their own pages (no LLM)
uv run verifier related --targets profile.json --out results.jsonl   # propose titles in the same area as a profile's (one LLM call)
uv run verifier draft   --targets drafts.json --out results.jsonl    # write a cover letter or outreach note (one LLM call, never sent)
uv run verifier review  --targets reviews.json --out results.jsonl   # review the resume against a role (one LLM call)
uv run verifier fit     --targets roles.json --out results.jsonl     # weigh roles against the resume, 0 to 100 (one LLM call each)
uv run verifier portfolio --targets links.json --out results.jsonl  # read the operator's own links (no LLM)
uv run verifier read    --targets pages.json --out results.jsonl     # open careers pages for the AI assistant to read (no LLM)
```

Every command takes `--model` (default `claude-haiku-4-5`; `claude-opus-5-5` for `draft` and `review`) and `--delay` (seconds between requests to one host, default 5). `verify`, `check`, and `match` take `--no-llm` to leave near-miss matches undecided, so a replay costs nothing; `verify` and `check` also take `--free` (4f), a free check that calls no LLM at all: a page only Claude could list is opened, left unread, and its check says so (`error`, `needs_reading`, read via `render`, nothing billed), a role's own page is never named by the LLM, and near-misses stay undecided, while boards and pages whose role links are unchanged are read as ever; `boards`, `suggest` and `describe` never call the LLM. The browser and the LLM client are imported only by the commands that use them: from a checkout under `/mnt` in WSL the LLM client alone takes about 15 seconds to import, and `suggest` starts in about one. In practice the worker is run from Rails (see [Running it](../../docs/operating.md)), which supplies the API credential to this process alone.

Exit codes: 0 finished; 2 bad input; 3 stopped, API credit exhausted; 4 stopped, credential missing or rejected; 5 stopped, the LLM service kept failing.

## How a page is read

1. **robots.txt is honored.** A disallowed page is never requested; an unreachable robots.txt counts as "disallow" and is retried once.
2. **A known board is read through its vendor's public API**: Greenhouse, Lever, Ashby, Workday, or Oracle Cloud, whether the address is the board, one job on it, or a company page that embeds it. Exact, free, and complete. Workday's and Oracle's APIs sit on the company's own host, so its robots.txt decides. An Oracle careers page filtered to a place (`?locationId=`) is read with the same filter, the list the operator confirmed; one role's own page names the whole site. A board larger than the reader's limit (2,000 roles on Workday or Oracle) is read as a part that says so, never as the whole list. A board read page by page asks a failed request again once, and one that keeps failing partway is kept as the part that was read.
3. **Otherwise the page is rendered in Chromium**: its JavaScript runs, it is scrolled for lazy loading, "load more" / "show more" buttons are clicked the way a person would (buttons only, never links, up to ten times), and every frame is read.
4. **Claude reads the rendered text**, by the rules in [`reading_rules.md`](src/verifier/reading_rules.md) (the extractor's prompt, word for word; since 4f the MCP server gives the operator's own AI assistant the same rules, and `read` hands it a page as the extractor would see it: its text cut where the extractor's is, its links numbered alike), and returns structured output: each role with its title, location, link (by number, so URLs come back exactly as the page had them), work mode, department, and employment type when the page states them; plus what the page itself says about the list: a stated total, "no openings", only part of the list (paginated, filtered to one department), one job's own posting, or many employers' roles.
5. **Pagination is followed** through the "next page" link the extractor points to, up to ten pages per company.

The crawler names itself in its user agent, waits between requests to one host, and never tries to get past a bot challenge: a challenged or refused page is `inaccessible`, never "no openings".

## How a careers page is found

Cheapest, most certain step first. A page counts as found only when a check reads the company's own listings off it, or reads that it has none.

1. **The page already on record**, if it still lists jobs.
2. **Common paths** on the company's domain (`/careers`, `/jobs`, ...). A plain request goes first; only a path that answers is rendered.
3. **Homepage links** that say careers or jobs (English, Portuguese, Spanish), on the company's own site or into a known board.
4. **One link further** from a careers landing page that only links to its jobs, or a page showing only part of them: "All jobs" before a single department.
5. **A guessed board** on Greenhouse, Lever, or Ashby, from the domain and name, kept only if its vendor records the same company name or **its own page links home to the company's domain**. A guess that links to another company's site is discarded.
6. **Claude picks a link** from the homepage's numbered links, as a last resort.

Every result carries a confidence, so a person looks only where it matters. **High**: the company's own site, or a page it links to. **Medium**: a guessed board confirmed by its vendor's name record or its home link. **Low**: an unconfirmed guess, a link Claude picked, or a page that still shows only part of its list. A low-confidence find comes back as a *candidate* that Rails never watches until a person confirms it.

One job's own posting is never a careers page. A company's own page of many employers' roles comes back as a candidate with a *suggested kind*: a recruiter's client roles (its careers page, once the operator says so) or an aggregator's listings (never its careers page).

**A board a company was proposed with** (4b, `own_board`): when the operator tracks a company their own AI assistant proposed, the board it named is read through its API and kept only as a guessed board is, if its vendor records the same company name or its own page links home (medium); a board nothing ties to the company is a candidate (low); another company's is discarded. Nothing else is tried, and the command never calls the LLM: Rails starts it with no API key at all. The same read, followed by `suggest` against the profile's titles, is how the client's `check_company` and `suggest_companies` see a board before a company is proposed, recording nothing but what a proposal keeps of it.

## How postings are verified

Each company's watched page is read in full, then every tracked posting (every one the operator has not archived, at a company they track) is matched against everything read. Matching knows nothing about what anyone is looking for:

1. **The posting's own link**: a listing at the role's own address at the employer is its role, whatever its title says now (a renamed title is noted). The link is learned from the listing a posting last matched.
2. **The same title**, ignoring case, punctuation, accents, and "Sr."/"Jr."
3. **A close variant**: one title's words all within the other's. The listing may add words that don't change the level ("Solutions Engineer" / "Senior Solutions Engineer, LATAM", but not "... Manager"); the posting may add only seniority or region, so a generic listing never stands in for a more specific posting ("Quality Engineer" is not "Quality Engineer – After Market Solutions").
4. **Near-misses only** (half the words shared) go to Claude, one call per page. A "same role" answer is not trusted when each title names something the other lacks.

The location picks which listing is the posting's and is noted when it differs; it never decides the verdict. The verdict follows the evidence:

| What was read | Matched | Not matched |
|---|---|---|
| The whole list (an ATS API, every page, or up to the stated total) | `verified_live` | `not_found` |
| Only part of it, or a page that showed no roles and didn't say it has none | `verified_live` | *inconclusive*: no verdict |
| Nothing: the site refused us, or robots.txt keeps us off | `inaccessible` | `inaccessible` |

Verification never guesses: it reads the watched page resolution decided, or the free board the board search confirmed lists the same roles (see below).

## Checking one role now

`check` answers one question for one tracked role: is it still listed? It matches as above, the role's own link first.

1. **The role's own page**, when it is known. On a known ATS, the board's API lists every role, free, so it settles the answer either way. On the company's own site, the page is loaded but never read by the LLM: when it loads, shows the role, and doesn't say it is closed ("no longer accepting applications", in English, Portuguese, or Spanish), the role is still listed. A redirect to an address that still carries the role's own id (Greenhouse's `gh_jid`, a requisition number, a UUID) is the same page.
2. **The company's careers page** otherwise: when the role's page is gone, leads elsewhere, says the role is closed, doesn't show it, or isn't known. The role or a close one is looked for there, and "no longer listed" needs the whole list, as for any verdict. A role found again under a new link is still listed, and the verdict carries the new link. (Since 4g, a free check of a role whose company has no careers page on record is given the role's own page in place of its company's: its own page settles it, or nothing is written.)

The answer is *still listed*, *no longer listed*, or *couldn't confirm*, with why. Whether a role was filled is never claimed: a page rarely says.

A role added without a title (`title_from_page`) is named by what the check reads: on an ATS, the board's own listing for its link, free; on the company's own site, the page's heading when it plainly names a role (`titles.heading_title`: the company's name and words like "Careers" set aside), and one LLM read of the page only when it does not. Links are compared as `links.link_key` compares them, so a link pasted from a browser names the same role as the board's API gives: tracking parameters, "www.", a trailing slash, a Workday page's language, and Greenhouse's older host aside.

## Weighing roles against a search profile

`suggest` takes one company per target: the roles its watched page last listed (stored, never fetched again), the search profile, and the company's roles already on record. It never calls the LLM. Each role is weighed by these rules in order, and the first one it fails rules it out:

1. **Title**: it holds every word of one of the profile's titles, in any order, plurals folded and filler words aside ("Engineer, Solutions" holds "Solutions Engineer"). A one-word title is a keyword.
2. **Excluded words**: it holds every word of none of them.
3. **Level**: the level its title states (`titles.title_level`: entry, senior, lead, director, executive; the highest stated wins; "Manager" states none) is one sought.
4. **Place**: it is open to one of the places, which mean where someone can work (`places`). A country takes roles that name it by any name or code, or name a city or state in it, and roles open to a region containing it; a region takes roles open to it, never every role inside it; "Global", "Worldwide", or "Anywhere" opens a role to every place unless the location names something narrower. When the location names no place ("Remote"), a place the title names stands in. A place the vocabulary does not know is matched by its words.
5. **Work mode**: as the listing states it, or as its location says ("Remote").

What a role does not state is never held against it: it fits, with a note (`place_not_stated`, `work_mode_not_stated`, `level_not_stated`), noted only where the profile narrows. Every role holding a profile title comes back with its reasoning, fitting or ruled out; the rest are only counted. A fitting role that is already on record names the posting it is (`on_record`), matched by `match.Matcher` exactly as verification matches, without the LLM; `listed` says where every posting on record was found in the read.

## Reading the operator's links

`portfolio` (4d) takes one of the operator's own links per target: their website, their GitHub, or another portfolio. It never calls the LLM, and Rails starts it with no API key at all. A GitHub link is read through GitHub's public REST API, as the boards' job APIs are: the profile (its name, its bio and its README) and, for an account, each public repo of its own (forks and the profile's own repo left out, the 12 most recently pushed), each with what it says of itself and its README; a repo link is that repo alone. Any other site is rendered, robots.txt honored, with the pages its sitemap lists (named in its robots.txt, or at `/sitemap.xml`; an index read one level, read as text for each `<loc>`, never parsed as XML), then those it links to on the same site, one level deep, the usual delay between requests to the host (a site whose pages are reached only by script is read through its sitemap, or not at all): never a file, an email address, another site, or a page already read under another address, and within 15 pages and 150,000 characters (20,000 a page), the rest counted as left unread. Where the address names a language (`/en`, `/pt-br`), only the pages under it are followed. Each page's main text is kept with a hash, as a description's is. Progress output counts pages and characters, never what they say.

## Reading a role's description

`describe` takes one role per target, by its own page. A role on Greenhouse, Lever, Ashby, Workday, or Oracle Cloud is read through that board's job endpoint: free, exact, and nothing rendered (Workday's and Oracle's, the ones the company's own site calls, answer to its robots.txt and are spaced like any request to that host). Any other is rendered and its main text kept as it is: its `<main>` or `<article>` when the page marks one, else all its text. HTML becomes text with the standard library, a line per block and list items as dashes; a text over 60,000 characters is cut, and says so. Each result says `ok` (with the text and a hash), `gone` (a 404, or no longer on its board), `blocked`, `inaccessible`, or `no_page`. Rails keeps one row per distinct text, so a changed description is a new version.

## Writing a draft

`draft` takes one draft per target: its kind (`cover_letter` or `outreach`), the role, its description, the resume, the search profile, the operator's notes and guidance, the language asked (none: the description's own), and for an outreach note the contact it is to, when there is one (their name, role and kind, fenced as data): the note opens with their first name, and without one it opens "Hi [name],". It fetches nothing and makes one structured-output call to Claude Opus 5.5 at medium effort (`DRAFT_MODEL`): its thinking can't be turned off on that model, so effort is the control, and 16k `max_tokens` bounds a draft's worst case at about $0.32 where one costs about $0.06. Its rules come from [`writing_rules.md`](src/verifier/writing_rules.md), shared with the MCP server's prompts (a change there changes this command's prompt version). The prompt fences everything on record between markers as data, the operator's guidance aside, and puts one rule above the rest: claim only what the resume shows, with figures only as it states them (no years added up) and an employer only as it describes it.

The resume's non-blank lines are numbered in the prompt, and the draft names the lines it drew on by number, as listings name links: each maps back to the line's exact text, and a number the resume doesn't have is dropped and counted (`dropped_lines`). The result carries the text (and an outreach note's subject), the language it was written in, those lines with what each answers, the gaps (what the role asks that the resume doesn't show), a note to the operator, and the call's usage. A refusal, a cut-off or an unusable answer is an `error` that keeps what it cost. Progress output names the draft's kind, language and size, never its text.

Since 4c, when the operator's background has its first part, `draft` is given that part alone (`looking_for`, what they're looking for), fenced as data, for motivation: the `background_letter` rules say it is never a claim of experience, and the lines a draft drew on stay resume lines.

`review` takes the same record and returns a review of the resume against the role, for the operator: strengths with the lines that show them, gaps, suggestions naming the lines they touch, and a note, each line cited by number and mapped back as `draft` maps them. Its system prompt is built from the same `writing_rules.md` (grounding, and the resume review's own section), with the same model, effort and limit; an answer with nothing in it is an `error` that keeps what it cost. Since 4c it is also given the background not on the resume (`not_on_resume`), its lines numbered B1, B2 and so on as the app numbers them: a strength or a suggestion drawn from it names those lines (`background_lines`), mapped back within that part, any other dropped and counted, for the operator to confirm (`background_resume`). Since 4d those lines may be followed by the lines of the operator's own links that apply to the role (part `links`, each with the page it is from as its `source`), numbered on after them and printed under a header per page.

## Weighing a role's fit

`fit` takes one role per target: its title, company and place, its description as its own page states it, the resume, and the titles the operator searches for. It fetches nothing and makes one structured-output call per role with the default model, Haiku 4.5 (the operator's choice; no effort setting, and 4k `max_tokens` bounds its worst case at 2 cents, where one costs under a cent). Its rules are the shared grounding rule and the `fit` section of [`writing_rules.md`](src/verifier/writing_rules.md), which anchors the 0-100 scale: 85 and up for every must-have at the level asked, down to under 25 for another field. The result carries the score, the level the role asks beside the resume's, the strongest matches with the resume lines behind them (mapped back and dropped as `draft`'s are), the gaps, and one line why. A score outside 0-100, an empty why, a refusal or a cut-off is an `error` that keeps what it cost.

Since 4c, given the operator's background (all three parts, each under its part's label, numbered B1, B2 and so on as the app numbers them), it also gives the Background fit, by the `background_fit` rules: its score and why, the gaps of the ATS reading the background covers (each with the background lines that cover it and where to address it), and how the role sits with each role preference it touches (each naming the one line that states it, from the role preferences or what they're looking for). The score stays the ATS fit, the resume alone. The model writes background lines apart from the resume's (`background_lines`, `preference_line`) on purpose: with one `lines` field for both, a smoke run cited resume lines as a preference's. A line the background lacks, or a preference line from another part, is dropped and counted (`background_dropped_lines`); a Background fit outside 0-100 is an `error`. Without a background the result carries none.

Since 4d it reads the role's must-haves first, by the `must_haves` rules (what the role states it requires; a minimum in years is a must-have, never "a level one step off"), given where the operator can work and how (`places`, `work_modes`). Each is shown on the resume (`lines`), shown only in the background (`background_lines`), or not shown; one said to be shown whose lines don't hold up is read as not shown, since a screener wouldn't find it either. The command never caps the score: the app does, for a must-have not on the resume. A role may also carry the lines of the operator's own links that apply to it (part `links`, with its page as `source`), numbered on after the background's, printed under "What their own links show that applies to this role" with a header per page, and read as the background is: a covered gap or a must-have may cite them, a preference never. Progress output counts the must-haves not on the resume, never what they ask.

## Paying for a read only when something may have changed

Claude's reading of rendered pages is nearly all of a run's cost, so verification avoids it in two ways, both decided by free signals (and a free check, `--free`, pays for none: what would need reading is left for another reader, the operator's own AI assistant through MCP from 4f, or a check that pays):

- **Unchanged role links reuse the last read.** Each page is still rendered (free). When it links to exactly the role pages it did at the last run (role links under the same folders as before, none gone, none new), the listings read then are reused and the check says so, naming the read it reused (Rails keeps the read that listed the roles, never a reuse of it; since 4f that read may be the operator's own AI assistant's, saved through MCP). A role link is compared without tracking parameters or in-page anchors, but a route after the hash (`#/jobs/405`, as single-page job boards use) names the role and is kept. Roles without distinct links fall back to the page's whole text being identical. Every page of a list is judged on its own, so only the pages that changed are read. Whatever the links say, a page's listings are read again in full once they are 14 days old.
- **A free board read in place of the page.** `boards` looks for a Greenhouse, Lever, or Ashby board for each company whose page Claude had to read, and compares its roles with the roles the page showed. When no guessed board lists them, one of the company's own job pages is looked at for a board behind the site, such as an Apply button into Workday, whose boards can't be guessed by name. A board is adopted only on the roles themselves: it must list at least 90% of the page's distinct titles. Who owns it (the vendor's name record, or the site its page links to) is recorded as evidence, not required: a board with a company's exact name can belong to another company and share none of its roles, while a company's own board can link to a sister domain. Verification then reads the board's API; the page stays the one on record and is read instead if the board fails or lists nothing. A board's finding is trusted for 30 days, then the page is read again and the board checked against it.

## Code map

`cli` runs a command over its targets; the orchestrators do one job each: `resolve` (finding the careers page, and `own_board`, whose a proposed board is), `verify` (reading it in full and matching), `check` (one role now), `describe` (a role's description), `draft` (a cover letter or outreach note), `review` (the resume against a role), `fit` (a role weighed against the resume), `portfolio` (the operator's own links: a site through its sitemap and its links, GitHub through its API), `related` (titles near a profile's), `boards` (the board search), `match` (posting against listings), `profiles` (which stored roles fit a search profile, and why). Under them: `pipeline` (one page read: robots, render, ATS API, extraction, reuse), `render`, `extract` (the LLM steps), `ats` (vendors, their APIs, whose board a board is), `robots`, `politeness`. `contract` is the boundary with Rails; `config` holds the model, limits, and delays; `errors` holds why a whole run stops early.

**Helpers several modules share live in a neutral module, never inside an orchestrator:** `titles` (what a title is, word by word, and the level of experience it states: matching, board overlap, check now, and search profiles share one meaning of a title), `links` (whether two addresses name the same role or page), and `places` (what a location names, and whether a role there is open to where someone can work: a role in São Paulo, or open to Latin America, is open to Brazil). A change there changes every caller on purpose.

## Development

```bash
uv sync
uv run playwright install chromium
uv run ruff check . && uv run ruff format --check .
uv run pytest
```

Tests run against a local synthetic site (JavaScript-rendered lists, iframes, pagination, "load more", one job's posting, a maintenance page, job pages open, closed, and moved) with a fake LLM: no network, no API key, no cost.
