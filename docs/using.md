# Using it

[← README](../README.md)

You have Provenance Pipeline running ([Run it yourself](install.md)) and an empty record. This page is the way in: what to set up first, how a company, a role and an application come onto the record, what to ask Claude, and what lives where. To see the pages with a search already well under way, look around [the demo](https://provenance.pzlabs.tech).

**Contents:** [First, your profile](#1-first-your-profile) · [Companies](#2-the-companies-you-watch) · [Roles](#3-the-roles-you-watch) · [Fit](#4-how-well-a-role-fits) · [Applying](#5-applying) · [Asking Claude](#asking-claude) · [What lives where](#what-lives-where)

Two ways in, side by side: **the pages**, in your browser at http://localhost:3300, and **Claude Desktop**, through its Provenance Pipeline extension, which reads your record and saves to it only when you say so. A few things the pages do with an Anthropic API key (writing in the app, weighing fit in the app) Claude does on your own Claude plan instead.

## 1. First, your profile

Everything is weighed against it, so start here: **Profile**, top right. Its tabs:

- **Search profile:** the titles you're after, the places you can work from, how you want to work (remote, hybrid, on site). The app suggests roles from what it finds on the companies you watch, against these.
- **Resume:** paste it as text. Fit is weighed against it, line by line, and every letter or review drawn from it names the lines it used.
- **Background** (optional): what you bring beyond the resume, in three parts: what you're looking for, your role preferences, and experience your resume doesn't show. Each part is read only by what may use it, and it never raises the fit a recruiter's screening would read from your resume alone.
- **Your links** (optional): your website and GitHub, read free as more background.
- **What you want of a company** (optional): what makes a company right for you. Claude reviews companies against it.

## 2. The companies you watch

A company is watched at its own careers page: the app reads the roles it lists there, and says whether each role you track is still listed.

- **On the Companies page:** **Add a company**, with its website, or a link on its site or its job board (an ATS such as Greenhouse, Lever, Ashby or Workday). The app finds its careers page, or takes the one you give.
- **From Claude:** "add this company [link]", or the **Add by link** prompt.
- **Companies found for you:** ask Claude to **Find companies that fit** (what you want of a company, a company like one you have in mind). It proposes them on the Companies page's **Suggested** tab, each reviewed with its sources; **Track** one to watch it, **Archive** one you don't want.

The Companies page's tabs: **Tracked** (what you watch), **Suggested** (proposed, waiting for you), **Archived** (declined or done with), **All**.

## 3. The roles you watch

- **By its link:** paste a role's link in **Add by link** on the **Roles** page, or ask Claude "add this role [link] and run its fits". Its company comes with it. A link from a job board such as LinkedIn is kept as where you found it, never read: give the employer's own link where you can.
- **Suggested for you:** once you watch a few companies, the app proposes the roles on their pages that fit your search profile, on the Roles page's **Suggested** tab (**Find suggestions** looks again, free). **Track** the ones you want.
- **Checked:** **Check free**, on the Roles page, reads every tracked company's careers page with no AI, and says which roles are still listed. A page only an AI could read is left for Claude: pick **Read the pages a free check left**, and the app records what it finds. **Check now** on a role's or a company's page checks that one. With an API key, **Check all tracked companies** reads them all with the app's own AI, and says what it could cost first.

The Roles page's tabs: **Tracked**, **Suggested**, **Archived**.

## 4. How well a role fits

A role is weighed against your resume two ways: the **ATS fit**, your resume alone as a recruiter's screening system would read it, and the **Background fit**, with your background beside it. Its must-haves are read one by one: one your resume doesn't show caps the ATS fit at 69, and the role's page names what you'd likely be screened out on.

- **From Claude:** "weigh the fit of my new roles", the **Weigh my roles** prompt, or **Find roles that fit**, which also finds roles on your watched pages by meaning and suggests them.
- **In the app**, with an API key: **Weigh its fit** on a role's **Fit** tab.

A company is reviewed against what you want of one (from Claude: **Review companies**, or "review Acme for me"), never weighed into a role's fit.

## 5. Applying

1. On the role's page, **Start an application**: its stage (Interested, Preparing, Applied, …) and the day. It tracks the role too.
2. The **Pipeline** page holds every application by stage. Open one: its **Activity** tab moves it along and logs what happened (a call, an email, an interview), and with whom.
3. **Writing**, on the application's page: a cover letter, an outreach note, a review of your resume against the role, or a resume tailored to it. Ask Claude (below), or, with an API key, **Write it** and **Review my resume** right there. Each is yours to edit and approve; nothing is ever sent from the app.
4. **Contacts** (the people you deal with at the company) and **Notes** (yours, and what Claude adds when you ask, dated) are tabs beside it.

Only you start an application or move it between stages: no agent can, Claude included.

## Asking Claude

In a chat, the **+** menu lists Provenance Pipeline's prompts, ready to fill in: **Add by link**, **Find roles that fit**, **Weigh my roles**, **Find companies that fit**, **Review companies**, **Read the pages a free check left**, **Review the queue**, **Cover letter**, **Outreach note**, **Resume review**, **Tailored resume**. Or just ask:

- "Add this role [link] and run its full fits." (It adds the role and its company, checks it free, reads its description, weighs it both ways and reviews the company.)
- "Find five companies like Acme that may fit me." (Proposed on the Suggested tab, never tracked until you say.)
- "Which of my tracked roles fit me best? Weigh the ones not weighed yet."
- "Review my resume against my Contoso application, and save it."
- "Write a cover letter for the Acme application, and save it." Then "make the second paragraph shorter, and save that version."
- "Tailor my resume for the Northwind role, and save it to the application."
- "Write an outreach note to Ana, the recruiter at Acme." ("Add Ana as a contact at Acme first", if she isn't one.)
- "I had a call with Ana today: they'll send a take-home. Log it."
- "Add to my Acme notes: ask about their on-call rotation, because the recruiter mentioned it."
- "Read the careers pages yesterday's free check left."
- "How is my search going?" or "What did the agents change this week, and why?"

Claude saves only when you say so, and each save is on the record as your AI assistant's, with what it was asked. It never moves an application, sends anything, or changes your profile, resume or background: those are yours, in the app. A role's, an application's or a company's page you have open says when Claude changes it, with **Refresh**.

## What lives where

The top bar, left to right:

| Page | What it holds |
|---|---|
| **Dashboard** | Where things stand and how they have gone, in three tabs: **Pipeline** (applications by stage, how far they get), **The watch** (companies and roles watched, what needs a look, how long roles stay listed), **Agents** (what the AI cost, the checks and runs asked for lately, by you or Claude) |
| **Pipeline** | Every application by stage. An application's page has tabs: **Activity** (move it, log what happened), **Fit**, **Writing** (letters, notes, resume reviews, tailored resumes), **Contacts**, **Notes**, **History** |
| **Roles** | **Tracked**, **Suggested** and **Archived** roles, with **Add by link**, **Check free** and **Check all tracked companies**. A role's page has tabs: **Fit**, **Description**, **Checks and history** |
| **Companies** | **Tracked**, **Suggested**, **Archived** and **All**, with **Add a company**. A company's page has tabs: **Roles**, **Review** (how well it fits you), **Careers page** (where it's watched, and its checks), **Contacts**, **History** |
| **Review** | What the app couldn't settle on its own (a careers page not found, a role it couldn't confirm), each waiting for your decision. Claude can recommend one (**Review the queue**); you accept it in one click, or decide otherwise |
| **Audit log** | Every change on record, yours, the app's and Claude's, each with who made it and why; **Check results** lists what each check of all your companies found |
| **Profile** | **Search profile**, **Resume**, **Background**, **Your links**, **What you want of a company** |
| **Agents** | What each of the app's agents and Claude may change, the passes each run held, and every change refused |
| **About** | Each part of the app in a few lines: watching, finding, applying, governance, and Claude |

Most pages also have a **How this works** note that says more.
