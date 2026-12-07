// Provenance Pipeline's connection for Claude Desktop (Stage 5a). The MCP server runs inside the app's container, so
// this passes Claude's messages to `docker exec -i provenance-pipeline bin/mcp-server` and its answers back, and
// nothing more. Claude Desktop starts it with its own Node and without the Terminal's PATH, so Docker is also looked
// for where Docker Desktop puts it.
//
// The messages go through this process's own streams, piped, never its file handles inherited: Claude Desktop's
// built-in Node gives it stdin and stdout through a transport of its own, and a docker started with the handles
// themselves read nothing (found on a Mac, v1.0.0-rc.1: the server saw its input end at once, and exited).
"use strict";

const { spawn, spawnSync } = require("child_process");
const fs = require("fs");
const os = require("os");
const path = require("path");

const CONTAINER = process.env.PROVENANCE_PIPELINE_CONTAINER || "provenance-pipeline";
const windows = process.platform === "win32";

// What Claude Desktop shows in its log for this extension.
function log(line) {
  process.stderr.write(`Provenance Pipeline: ${line}\n`);
}

function stop(line) {
  log(line);
  process.exitCode = 1;
  process.stderr.write("", () => process.exit(1));
}

function findDocker() {
  const exe = windows ? "docker.exe" : "docker";
  const fromPath = (process.env.PATH || "").split(path.delimiter).filter(Boolean).map((dir) => path.join(dir, exe));
  const installed = windows
    ? [path.join(process.env.ProgramFiles || "C:\\Program Files", "Docker", "Docker", "resources", "bin", exe)]
    : ["/usr/local/bin/docker", "/opt/homebrew/bin/docker", path.join(os.homedir(), ".docker", "bin", "docker"),
       "/Applications/Docker.app/Contents/Resources/bin/docker"];
  return [...fromPath, ...installed].find((file) => {
    try {
      fs.accessSync(file, fs.constants.X_OK);
      return true;
    } catch {
      return false;
    }
  });
}

function main() {
  const docker = findDocker();
  if (!docker) return stop("Docker Desktop isn't installed. Install it, then double-click Start Provenance Pipeline.");

  // Docker's own helpers sit beside it, and it finds Docker Desktop through the home folder's settings.
  const env = { ...process.env, PATH: [path.dirname(docker), process.env.PATH].filter(Boolean).join(path.delimiter) };
  if (!env.HOME && !windows) env.HOME = os.homedir();

  const state = spawnSync(docker, ["inspect", "--format", "{{.State.Running}}", CONTAINER], { env, encoding: "utf8", windowsHide: true });
  if (state.error) return stop(`docker couldn't be run (${state.error.message}).`);
  if (state.status !== 0 || state.stdout.trim() !== "true") {
    const said = (state.stderr || "").trim().split("\n").pop();
    return stop(`it isn't running${said ? ` (${said})` : ""}. Double-click Start Provenance Pipeline, then turn this ` +
                "extension off and on in Claude Desktop's settings (or restart Claude Desktop).");
  }
  log(`reaching the app through ${docker}`);

  const server = spawn(docker, ["exec", "-i", CONTAINER, "bin/mcp-server"], { stdio: ["pipe", "pipe", "pipe"], env, windowsHide: true });
  server.on("error", (error) => stop(`docker couldn't be run (${error.message}).`));

  // Claude's messages in, the server's answers out, its log to Claude's. When Claude closes its end, the server's
  // input ends and it exits; when the server exits, its last answers are written before this process ends.
  process.stdin.pipe(server.stdin);
  server.stdout.pipe(process.stdout);
  server.stderr.pipe(process.stderr);
  server.stdin.on("error", () => {}); // the server gone: its exit says so
  server.on("close", (code, signal) => {
    if (code !== 0) log(`the connection ended (${signal || `exit ${code}`}).`);
    process.stdin.unpipe(server.stdin);
    process.stdin.pause();
    process.exitCode = code ?? (signal ? 1 : 0);
    process.stdout.write("", () => process.exit(process.exitCode));
  });
  for (const signal of ["SIGINT", "SIGTERM"]) process.on(signal, () => server.kill(signal));
}

main();
