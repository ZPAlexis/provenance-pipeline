// Provenance Pipeline's connection for Claude Desktop (Stage 5a). The MCP server runs inside the app's container, so
// this hands Claude's stdin and stdout to `docker exec -i provenance-pipeline bin/mcp-server`, and nothing more.
// Claude Desktop starts it with its own Node and without the Terminal's PATH, so Docker is also looked for where
// Docker Desktop puts it.
"use strict";

const { spawn, spawnSync } = require("child_process");
const fs = require("fs");
const os = require("os");
const path = require("path");

const CONTAINER = process.env.PROVENANCE_PIPELINE_CONTAINER || "provenance-pipeline";
const windows = process.platform === "win32";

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

// What Claude Desktop shows in its log when the connection can't start.
function stop(line) {
  process.stderr.write(`Provenance Pipeline: ${line}\n`);
  process.exit(1);
}

const docker = findDocker();
if (!docker) stop("Docker Desktop isn't installed. Install it, then double-click Start Provenance Pipeline.");

// Docker's own helpers sit beside it.
const env = { ...process.env, PATH: [path.dirname(docker), process.env.PATH].filter(Boolean).join(path.delimiter) };

const state = spawnSync(docker, ["inspect", "--format", "{{.State.Running}}", CONTAINER], { env, encoding: "utf8", windowsHide: true });
if (state.status !== 0 || state.stdout.trim() !== "true") {
  stop("it isn't running. Double-click Start Provenance Pipeline, then turn this extension off and on in Claude Desktop's settings (or restart Claude Desktop).");
}

const server = spawn(docker, ["exec", "-i", CONTAINER, "bin/mcp-server"], { stdio: "inherit", env, windowsHide: true });
server.on("error", (error) => stop(`docker couldn't be run (${error.message}).`));
server.on("exit", (code, signal) => process.exit(code ?? (signal ? 1 : 0)));
for (const signal of ["SIGINT", "SIGTERM"]) process.on(signal, () => server.kill(signal));
