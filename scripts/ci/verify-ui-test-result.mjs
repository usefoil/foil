import { execFileSync } from "node:child_process"
import { classifyShard } from "./shard-receipt.mjs"

// The preceding xcodebuild test step must succeed before this step runs.
function readResult(component) {
  return JSON.parse(execFileSync("xcrun", [
    "xcresulttool", "get", "test-results", component,
    "--path", process.env.RESULT_BUNDLE_PATH, "--compact"
  ], { encoding: "utf8", maxBuffer: 16 * 1024 * 1024 }))
}

const receipt = classifyShard({
  buildExit: 0, testExit: 0,
  expectedSelectors: process.env.UI_TESTS.trim().split(/\s+/),
  ordinary: { summary: readResult("summary"), tests: readResult("tests") }
})
console.log(JSON.stringify(receipt, null, 2))
if (receipt.classification !== "passed") {
  console.error("::error::Focused UI results did not confirm every selected test passed exactly once")
  process.exitCode = 1
}
