// Runs the Claude Desktop extension's script (Stage 5a) as Claude Desktop's built-in Node runs it: in a worker whose
// stdin and stdout are streams from its parent, never file handles. Sends an MCP session (started, its tools
// listed, the record read) and checks the answers. release/check-image.sh runs it against a running container:
//
//   PROVENANCE_PIPELINE_CONTAINER=<container> node release/check-extension.js release/extension/server/index.js
//
// Under plain Node, file handles and streams look alike; v1.0.0-rc.1's script passed there and read nothing in Claude.
"use strict";

const { Worker } = require("worker_threads");

const script = process.argv[2];
const session = [
  { jsonrpc: "2.0", id: 1, method: "initialize", params: { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "check-extension", version: "1" } } },
  { jsonrpc: "2.0", method: "notifications/initialized" },
  { jsonrpc: "2.0", id: 2, method: "tools/list" },
  { jsonrpc: "2.0", id: 3, method: "tools/call", params: { name: "get_company_status", arguments: { company: "no-such-company.example" } } },
];

const worker = new Worker(script, { stdin: true, stdout: true, stderr: true, env: { ...process.env } });
let answers = "";
const answered = () => answers.split("\n").filter(Boolean).length;
worker.stderr.on("data", (chunk) => process.stderr.write(chunk));
worker.stdout.on("data", (chunk) => {
  answers += chunk;
  if (answered() >= 3) worker.stdin.end(); // done, as Claude closes it when it quits
});
for (const message of session) worker.stdin.write(`${JSON.stringify(message)}\n`);
const deadline = setTimeout(() => worker.stdin.end(), 90000);

worker.on("exit", () => {
  clearTimeout(deadline);
  const listed = answers.includes('"add_by_link"');
  const read = answers.includes("No company matches");
  if (listed && read) {
    console.log("the Claude Desktop extension reaches it, as Claude Desktop's own Node runs it");
  } else {
    console.log(`the extension got ${answered()} answers (add_by_link listed: ${listed}, the record read: ${read})`);
    process.exitCode = 1;
  }
});
