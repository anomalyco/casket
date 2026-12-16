#!/usr/bin/env node
const { spawnSync } = require("node:child_process")
const { join } = require("node:path")
const target = {
  "linux-x64": "linux-x64",
  "darwin-arm64": "macos-arm64",
  "win32-x64": "windows-x64.exe",
}[`${process.platform}-${process.arch}`]
if (!target) {
  console.error("Casket requires Linux x86-64, macOS arm64 or Windows x64.")
  process.exit(1)
}
const binary = join(__dirname, `casket-${target}`)
const args = process.argv.slice(2)
if (process.platform !== "win32" && process.execve) {
  process.execve(binary, [binary, ...args], process.env)
}
const result = spawnSync(binary, args, { stdio: "inherit" })
if (result.error) throw result.error
if (result.signal) process.kill(process.pid, result.signal)
process.exitCode = result.status ?? 1
