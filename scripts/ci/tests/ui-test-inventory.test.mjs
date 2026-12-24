import test from "node:test"
import assert from "node:assert/strict"
import { execFileSync } from "node:child_process"
import fs from "node:fs"
import { discoverEnumeratedTests, discoverSource, discoverTests, validateManifest } from "../ui-test-inventory.mjs"

test("discovers XCTest methods in source order", () => {
  const source = "func testAlpha() {}\n  func testBeta() throws {}\n"
  assert.deepEqual(discoverTests(source), ["testAlpha", "testBeta"])
})

test("normalizes Xcode JSON enumeration identifiers", () => {
  const enumeration = { values: [{ identifier: "FoilUITests/FoilUITests/testAlpha()" }] }
  assert.deepEqual(discoverEnumeratedTests(enumeration), ["testAlpha"])
})

test("rejects missing, duplicate, stale, and overlapping assignments", () => {
  const manifest = {
    schemaVersion: 1,
    suite: "FoilUITests/FoilUITests",
    shards: { a: ["testAlpha"], b: ["testAlpha"], c: ["testStale"] },
    specialTests: { testFixture: { shard: "c", command: "make test-fixture-transcription-e2e" } },
    excluded: { testFixture: { reason: "overlap", workflow: "fixture.yml" } }
  }
  assert.deepEqual(validateManifest(["testAlpha", "testBeta", "testFixture"], manifest), [
    "duplicate assignment: testAlpha",
    "overlapping assignment and exclusion: testFixture",
    "stale assignment: testStale",
    "unassigned test: testBeta"
  ])
})

test("rejects missing and unknown shards", () => {
  const manifest = {
    schemaVersion: 1,
    suite: "FoilUITests/FoilUITests",
    shards: { a: [], b: [], unexpected: [] },
    specialTests: {},
    excluded: {}
  }
  assert.deepEqual(validateManifest([], manifest), [
    "missing shard: c",
    "unknown shard: unexpected"
  ])
})

test("rejects non-array shard assignments and invalid special-test shards", () => {
  const manifest = {
    schemaVersion: 1,
    suite: "FoilUITests/FoilUITests",
    shards: { a: [], b: "testBeta", c: [] },
    specialTests: { testAlpha: { shard: "unexpected", command: "make test-fixture-transcription-e2e" } },
    excluded: {}
  }
  assert.deepEqual(validateManifest(["testAlpha"], manifest), [
    "invalid shard assignments: b",
    "invalid special-test shard: testAlpha (unexpected)"
  ])
})

test("prints ordinary selectors from the default manifest", () => {
  const selectors = execFileSync("node", ["scripts/ci/ui-test-inventory.mjs", "selectors", "--shard", "a"], {
    encoding: "utf8"
  }).trim().split("\n")
  assert.ok(selectors.length > 0)
  assert.match(selectors[0], /^-only-testing:FoilUITests\/FoilUITests\/test/)
})

test("class identity survives discovery, enumeration and same-name methods", () => {
  const source = `final class FoilUITests: XCTestCase {
    func testAlpha() {}
  }
  final class SetupTests: XCTestCase {
    @MainActor func testAlpha() throws {}
  }`
  const keys = ["testAlpha", "SetupTests/testAlpha"]
  assert.deepEqual(discoverTests(source), keys)
  assert.deepEqual(discoverEnumeratedTests([
    { identifier: "FoilUITests/SetupTests/testAlpha()" },
    { identifier: "FoilUITests/FoilUITests/testAlpha()" }
  ]), keys.sort())
})

test("checked-in inventory covers all UI classes and keeps fixture and live tests out of ordinary selectors", () => {
  const discovered = discoverSource("FoilUITests")
  const manifest = JSON.parse(fs.readFileSync("scripts/ci/ui-test-shards.json", "utf8"))
  assert.deepEqual(validateManifest(discovered, manifest), [])
  assert.ok(discovered.includes("testWiFiDictationIsOffByDefaultWithoutLocalModel"))
  assert.ok(discovered.includes("ManagedLocalSetupUITests/testUnansweredLanguageDoesNotRecommendOrDownload"))
  assert.deepEqual(manifest.specialTests, {
    testE2ETranscription: { shard: "c", command: "make test-fixture-transcription-e2e" }
  })
  assert.deepEqual(Object.keys(manifest.excluded).sort(), [
    "ManagedLocalLiveAcceptanceUITests/testLiveManagedLocalAcceptanceRequiresExplicitDriver",
    "ManagedLocalSetupUITests/testLiveSettingsInstallSwitchAndRestore",
    "testLiveMicrophoneSmoke"
  ])
  for (const { reason, workflow } of Object.values(manifest.excluded)) {
    assert.ok(reason.trim() && fs.existsSync(workflow))
  }
  const actual = Object.keys(manifest.shards).flatMap(shard =>
    execFileSync("node", ["scripts/ci/ui-test-inventory.mjs", "selectors", "--shard", shard],
      { encoding: "utf8" }).trim().split("\n"))
  const expected = discovered.filter(key => !(key in manifest.excluded || key in manifest.specialTests))
    .map(key => "-only-testing:FoilUITests/" + (key.includes("/") ? key : "FoilUITests/" + key))
  assert.deepEqual(actual.sort(), expected.sort())
  assert.deepEqual(validateManifest([...discovered, "NewTests/testNew"], manifest), ["unassigned test: NewTests/testNew"])
})

test("moving opt-in or fixture tests into ordinary coverage is rejected even when totals match", () => {
  const manifest = JSON.parse(fs.readFileSync("scripts/ci/ui-test-shards.json", "utf8"))
  const live = "ManagedLocalSetupUITests/testLiveSettingsInstallSwitchAndRestore"
  delete manifest.excluded[live]
  delete manifest.specialTests.testE2ETranscription
  manifest.shards.a.push(live, "testE2ETranscription")
  const errors = validateManifest(discoverSource("FoilUITests"), manifest)
  assert.ok(errors.includes(`live test must be excluded: ${live}`))
  assert.ok(errors.includes("fixture must run separately on shard c: testE2ETranscription"))
})
