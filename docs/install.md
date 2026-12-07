# Running it on your own computer

[← README](../README.md)

Provenance Pipeline runs on your own computer, Windows or Mac, with no account and nothing sent anywhere. You install Docker Desktop once; after that, starting and stopping it is a double-click. You use it in your browser, and from Claude Desktop, which can add companies and roles by their links, read careers pages, weigh how well roles fit you and write for your applications, all on your own Claude plan. An Anthropic API key is optional.

It starts empty: the record you build is yours, and it stays on this computer.

**What you need:** Windows 10 or 11 (64-bit), or a Mac with Apple Silicon or Intel and a recent macOS; about 8 GB of free disk, Docker Desktop's own included; an internet connection for the first start. Claude Desktop, to work with it from chat.

**Contents:** [1. Docker Desktop](#1-install-docker-desktop-once) · [2. Download](#2-download-provenance-pipeline) · [3. Start it](#3-start-it) · [4. Connect Claude Desktop](#4-connect-claude-desktop) · [5. First steps](#5-first-steps) · [Every day](#every-day) · [An API key](#an-api-key-optional) · [Backups](#backups) · [Updating](#updating) · [Restoring a backup](#restoring-a-backup) · [Uninstalling](#uninstalling) · [When something goes wrong](#when-something-goes-wrong)

## 1. Install Docker Desktop, once

Docker Desktop runs the app and its database for you. It is free for personal use (and for small businesses: fewer than 250 people and under $10 million a year).

1. Download it from [docker.com/products/docker-desktop](https://www.docker.com/products/docker-desktop/):
   - **Windows:** "Download for Windows". The installer asks for admin rights, sets up what it needs (WSL 2), and may ask you to restart.
   - **Mac:** "Download for Mac", choosing **Apple Silicon** (M1 and later) or **Intel**: Apple menu > About This Mac says which. Open the file and drag Docker into Applications.
2. Open Docker Desktop once and accept its terms. Signing in is optional: skip it. On a Mac it may ask for your password, to finish installing.
3. Wait until it says the engine is running (a green status at the bottom left). You can close its window: it keeps running in the menu bar (Mac) or the tray (Windows).

## 2. Download Provenance Pipeline

1. Open the project's [Releases page](https://github.com/ZPAlexis/provenance-pipeline/releases) and take the newest release.
2. Under **Assets**, download the zip for your computer: `…-Windows.zip` or `…-Mac.zip`.
3. Unzip it:
   - **Windows:** right-click the zip > **Extract All** > Extract.
   - **Mac:** double-click the zip.
4. You get a folder named **Provenance Pipeline**. Move it wherever you like (Documents, say). It holds the launchers and a few settings; your record itself lives in Docker, not in this folder.

## 3. Start it

Double-click **Start Provenance Pipeline**. A window shows what it does: it starts Docker Desktop if it isn't running, downloads the app (about 650 MB the first time, a minute or a few), starts it, and opens your browser at **http://localhost:3300**. When it says it is running, you can close that window.

**The first time only:**

- **Windows** may say "Windows protected your PC": click **More info**, then **Run anyway**. Or it asks "Do you want to run this file?": click **Run**.
- **Mac** says it can't check the file for malicious software. Click **Done**, open **System Settings > Privacy & Security**, scroll down, click **Open Anyway** beside "Start Provenance Pipeline", and double-click it again (your password may be asked). Terminal may then ask to reach the folder the launcher is in: click **Allow**.

Once is enough: the first launcher you open clears the others to run.

The app answers on this computer alone (`localhost`), so it needs no login: no one else on your network can reach it.

## 4. Connect Claude Desktop

1. Install [Claude Desktop](https://claude.ai/download) and sign in, if you haven't.
2. With Provenance Pipeline started, double-click **Connect Claude Desktop**. Claude Desktop opens the Provenance Pipeline extension: click **Install**. If it shows a warning that the extension isn't verified, it is because it isn't signed: install it if you downloaded it from the project's Releases page.
   If Claude Desktop doesn't open it by itself: in Claude Desktop's **Settings**, open **Extensions** (under **Desktop app**, **Manage**; or **Extensions** itself in an older version), click **Install Extension…**, and pick **Provenance Pipeline.mcpb** in the folder.
3. In a chat, its prompts are in the **+** menu, under Provenance Pipeline: **Add by link**, **Read the pages a free check left**, **Find roles that fit**, **Weigh my roles**, **Cover letter**, **Resume review** and more. Or just ask: "add this role [link] and run its fits".

Claude Desktop reaches the app while it runs. If you start Provenance Pipeline after Claude Desktop is open, quit Claude Desktop (on Windows, from the tray too) and open it again, or turn the extension off and on in its Extensions settings.

## 5. First steps

The record starts empty. In your browser, at http://localhost:3300:

1. **Profile** (top right): what you are looking for (**Search profile**: titles, places, how you want to work), your **Resume** (pasted as text), and, if you like, your **Background** (what you bring beyond the resume), **Your links** (a website, GitHub) and **What you want of a company**. Fit is weighed against these: the more they say, the better it reads.
2. **Add the companies and roles you are watching**, by their links:
   - From Claude Desktop: pick **Add by link** (or say "add this role [link] and run its fits"). It adds the role and its company, checks it, reads its description, weighs how well it fits you and reviews the company.
   - Or in the app: **Add by link** on the **Roles** page, for a role (its company comes with it).
3. **Check** whether the roles you watch are still listed: **Check free** on the Roles page reads each company's careers page with no AI. A page only an AI could read is left for Claude: in Claude Desktop, pick **Read the pages a free check left**, and the app records what it finds.
4. When you apply, start an application from the role's page, and move it along on the **Pipeline** page; Claude Desktop can write a cover letter, an outreach note or a tailored resume for it, and review your resume against it.

The **About** page explains each part, and the pages' "How this works" notes say more.

## Every day

- **Start Provenance Pipeline** when you want to use it; **Stop Provenance Pipeline** when you're done (it backs up your record first). Or leave it running: it uses little while idle.
- If Docker Desktop starts when you log in (its own setting), Provenance Pipeline comes back as you left it: running if it was running.

## An API key (optional)

Without one, everything works through Claude Desktop, and every check runs free. With an [Anthropic API key](https://console.anthropic.com/), the app's own AI agents can run too: checks that read any careers page, drafts and fit scores from the app's pages. They spend your API credit, and each says what it could cost before it runs.

1. Open **api-key.txt** in the Provenance Pipeline folder (Notepad on Windows, TextEdit on a Mac).
2. Paste the key (it starts with `sk-ant-`) on the empty line below the comments, and save.
3. Stop, then Start Provenance Pipeline.

Only the app's worker reads it, and it never leaves this computer except to Anthropic.

## Backups

Your record is backed up to the **Provenance Pipeline Backups** folder in your home folder (`C:\Users\<you>\Provenance Pipeline Backups` on Windows, `/Users/<you>/Provenance Pipeline Backups` on a Mac): when you Stop it, once a day when it starts, and always before an update changes its database. The newest ten are kept, and the newest of each week for a year. Copy one somewhere else (another disk, your cloud) to keep it safe from this computer's.

## Updating

Nothing to do: each Start fetches the newest 1.x version when you're online, backs your record up first, and moves it along. When you're offline, it starts the version it has.

A release that needs a new folder (new launchers) says so. Then download its zip, unzip it, and use the new folder: your record lives in Docker, so it is kept. Delete the old folder. If it brings a new extension, install it in Claude Desktop again.

## Restoring a backup

To bring your record back as a backup has it (after uninstalling and installing again, or after a change you want undone):

1. If Provenance Pipeline was uninstalled, install it again and Start it once (an empty record), then Stop it. Otherwise just **Stop** it.
2. Open a terminal in the Provenance Pipeline folder:
   - **Windows:** open the folder in File Explorer, click the address bar, type `powershell`, and press Enter.
   - **Mac:** open Terminal, type `cd ` (with a space), drag the folder into the window, and press Return.
3. Restore the newest backup:

   ```
   docker compose run --rm app bin/rails release:restore
   ```

   Or another one, by its name in the backups folder:

   ```
   docker compose run --rm app bin/rails release:restore FILE=provenance_pipeline-20261204T120000Z.dump
   ```

   It backs up your record as it is first, so a restore can itself be undone, then says what it restored.
4. **Start** Provenance Pipeline.

## Uninstalling

1. Double-click **Uninstall Provenance Pipeline** and type `remove`. It backs your record up one last time, then removes the app, your record and its downloads from Docker.
2. It asks whether to delete your backups too: type `delete` to delete them, anything else to keep them (they are the only copy of your record then: [Restoring a backup](#restoring-a-backup) brings it back).
3. In Claude Desktop, remove the extension: in **Settings**, its **Extensions** (under **Desktop app**, **Manage**), click **Provenance Pipeline**, then **Uninstall**.
4. Delete the Provenance Pipeline folder.
5. If you no longer need Docker Desktop: on Windows, **Settings > Apps > Installed apps > Docker Desktop > Uninstall**; on a Mac, Docker Desktop's menu > **Troubleshoot** > **Uninstall**, then drag it from Applications to the Trash.

## When something goes wrong

- **"Docker Desktop isn't installed" or "didn't start":** open Docker Desktop yourself, wait until it says the engine is running, and double-click Start again.
- **"Couldn't download Provenance Pipeline":** check the internet connection, and Start again. The first download is about 650 MB.
- **"Provenance Pipeline didn't start":** the lines above it in the window say why. Start again; if it keeps failing, Docker Desktop's **Containers** list has its log (provenance-pipeline > Logs).
- **The browser says the page can't be reached:** Start isn't finished yet, or it was stopped. Double-click Start.
- **Claude Desktop doesn't show its tools, or says it can't reach it:** Start Provenance Pipeline first, then turn the extension off and on in Claude Desktop's Extensions settings, or quit and reopen Claude Desktop. Its lines in Claude Desktop's log start with "Provenance Pipeline:" and say why it couldn't connect.
- **Another app already uses port 3300:** quit that app, and Start again.
- **Docker Desktop shows "An unexpected error occurred" as it starts** (seen on Windows after it was stopped without closing cleanly): choose **Quit**, never **Reset to factory defaults**, which deletes your record with everything else in Docker. Restart the computer and open Docker Desktop. If it still fails, rename the folder `%LOCALAPPDATA%\Docker\run` (paste that into File Explorer's address bar, go up one level, and rename `run` to `run.old`), and open Docker Desktop again.
