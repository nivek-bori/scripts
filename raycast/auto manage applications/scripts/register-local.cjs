const { execFileSync } = require("node:child_process");
const { resolve } = require("node:path");
const { name } = require("../package.json");

const projectRoot = resolve(__dirname, "..");
const query = new URLSearchParams({ cwd: projectRoot, info: "" });
const url = `raycast://cli/${name}/build-success?${query}`;

execFileSync("/usr/bin/open", ["-g", "-b", "com.raycast.macos", url]);
console.log("Raycast registration requested");
