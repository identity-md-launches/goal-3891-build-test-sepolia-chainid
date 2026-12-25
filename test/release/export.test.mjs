// Offline tests of the release exporter: node --test test/release/export.test.mjs
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { cpSync, existsSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, before, test } from "node:test";
import { keccak256 } from "../../tools/release/keccak.mjs";
import {
  FILES,
  InputError,
  ROOT,
  deployedRuntime,
  firstChild,
  freshBuild,
  parseInputs,
  render,
  toChecksum,
  unsignedDeployment,
} from "../../tools/release/export.mjs";

const EXPORTER = join(ROOT, "tools/release/export.mjs");
const RELEASE = join(ROOT, "release");
// Fixtures derived from labels. Nobody holds their keys and they are not release inputs.
const fixture = (label) => toChecksum(`0x${keccak256(Buffer.from(`WWD2 exporter test: ${label}`)).slice(-40)}`);
const INPUTS = {
  ops: fixture("ops"),
  artist: fixture("artist"),
  infrastructure: fixture("infrastructure"),
  burner: fixture("burner"),
};

let temp;
let build;
before(() => {
  temp = mkdtempSync(join(tmpdir(), "wwd2-release-test-"));
  build = freshBuild();
});
after(() => rmSync(temp, { recursive: true, force: true }));

const cli = (...args) => spawnSync(process.execPath, [EXPORTER, ...args], { cwd: ROOT, encoding: "utf8", maxBuffer: 1 << 26 });
const save = (name, value) => {
  const path = join(temp, name);
  writeFileSync(path, typeof value === "string" ? value : JSON.stringify(value));
  return path;
};
const copyRelease = (name) => {
  const dir = join(temp, name);
  cpSync(RELEASE, dir, { recursive: true });
  return dir;
};
const snapshot = (dir) =>
  Object.values(FILES).map((f) => {
    const path = join(dir, f);
    return existsSync(path) ? [f, readFileSync(path, "utf8"), statSync(path).mtimeMs] : [f, null];
  });

test("keccak256 vectors and block boundaries", () => {
  assert.equal(keccak256(Buffer.alloc(0)), "0xc5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470");
  assert.equal(keccak256(Buffer.from("abc")), "0x4e03657aea45a94fc7d47ba826c8d667c0d1e6e33a64a036ec44f58fa12d6c45");
  // `cast keccak` of n zero bytes, around the 136-byte rate.
  for (const n of [135, 136, 137]) {
    const input = `0x${"00".repeat(n)}`;
    const cast = spawnSync("cast", ["keccak", input], { encoding: "utf8" });
    assert.equal(cast.status, 0, cast.error?.message ?? cast.stderr);
    assert.equal(keccak256(Buffer.alloc(n)), cast.stdout.trim());
  }
});

test("--check passes on the committed release and writes nothing", () => {
  const first = snapshot(RELEASE);
  const run = cli("--check");
  assert.equal(run.status, 0, run.stderr);
  assert.match(run.stdout, /not_deployed/);
  assert.deepEqual(snapshot(RELEASE), first);
});

test("--check reports every kind of mismatch without repairing it", () => {
  const cases = {
    creation: [FILES.creation, (t) => `${t.slice(0, 1000)}${t[1000] === "0" ? "1" : "0"}${t.slice(1001)}`, /creation\.hex: first difference at character 1000/],
    truncated: [FILES.creation, (t) => t.slice(0, -3), /creation\.hex: first difference/],
    abi: [FILES.abi, (t) => t.replace('"mint"', '"mintTo"'), /abi\.json: first difference/],
    digest: [
      FILES.manifest,
      (t) => t.replace(/("src\/WhatWorldDrop\.sol": \{\s+"bytes": \d+,\s+"sha256": "0x)../, "$1zz"),
      /manifest\.json: fields build\.sources\.src\/WhatWorldDrop\.sol\.sha256/,
    ],
    state: [FILES.manifest, (t) => t.replace("not_deployed", "deployed"), /fields deploymentState/],
    recipient: [FILES.manifest, (t) => t.replace('"value": null', `"value": "${INPUTS.ops}"`), /fields constructorInputs\.0\.value/],
    format: [FILES.manifest, (t) => `${t}\n`, /manifest\.json: formatting only/],
    garbage: [FILES.manifest, () => "{", /not valid JSON/],
  };
  for (const [name, [file, edit, message]] of Object.entries(cases)) {
    const dir = copyRelease(name);
    const path = join(dir, file);
    const text = readFileSync(path, "utf8");
    const edited = edit(text);
    assert.notEqual(edited, text, `${name}: fixture edit had no effect`);
    writeFileSync(path, edited);
    const damaged = snapshot(dir);
    const run = cli("--check", "--release-dir", dir);
    assert.equal(run.status, 1, name);
    assert.match(run.stderr, message);
    assert.deepEqual(snapshot(dir), damaged, `${name}: --check wrote to the release`);
  }
});

test("--check fails on missing and unexpected files", () => {
  const dir = copyRelease("files");
  rmSync(join(dir, FILES.abi));
  writeFileSync(join(dir, "extra.hex"), "0x00");
  const run = cli("--check", "--release-dir", dir);
  assert.equal(run.status, 1);
  assert.match(run.stderr, /abi\.json: missing/);
  assert.match(run.stderr, /extra\.hex: unexpected/);
  assert.equal(existsSync(join(dir, FILES.abi)), false);

  const absent = join(temp, "absent");
  assert.equal(cli("--check", "--release-dir", absent).status, 1);
  assert.equal(existsSync(absent), false);
});

test("export is reproducible in another directory", () => {
  const dir = join(temp, "again");
  assert.equal(cli("--release-dir", dir).status, 0);
  for (const file of Object.values(FILES)) assert.equal(readFileSync(join(dir, file), "utf8"), readFileSync(join(RELEASE, file), "utf8"));
});

test("a missing forge or a failed build is a failure", () => {
  const missing = cli("--check", "--forge", join(temp, "no-forge"));
  assert.equal(missing.status, 1);
  assert.match(missing.stderr, /cannot run/);
  const failing = cli("--check", "--forge", "false");
  assert.equal(failing.status, 1);
  assert.match(failing.stderr, /exited 1/);
});

test("changed source gives different files, and environment overrides do not", () => {
  const root = join(temp, "tree");
  for (const path of ["src", "lib", "foundry.toml", "remappings.txt"]) cpSync(join(ROOT, path), join(root, path), { recursive: true });
  const original = render(build);
  assert.deepEqual(render(freshBuild({ root })), original);
  process.env.FOUNDRY_OPTIMIZER_RUNS = "1";
  try {
    assert.deepEqual(render(freshBuild({ root })), original);
  } finally {
    delete process.env.FOUNDRY_OPTIMIZER_RUNS;
  }

  const drop = join(root, "src/WhatWorldDrop.sol");
  const source = readFileSync(drop, "utf8");
  writeFileSync(drop, source.replace("PUSH_GAS = 50_000", "PUSH_GAS = 50_001"));
  const changed = render(freshBuild({ root }));
  assert.notEqual(changed[FILES.creation], original[FILES.creation]);
  assert.notEqual(changed[FILES.manifest], original[FILES.manifest]);

  writeFileSync(drop, source.replace("function totalSupply()", "function setOps(address) external {}\n    function totalSupply()"));
  assert.throws(() => freshBuild({ root }), /administrative entry points/);

  writeFileSync(drop, source);
  const toml = join(root, "foundry.toml");
  writeFileSync(toml, readFileSync(toml, "utf8").replace("optimizer_runs = 200", "optimizer_runs = 201"));
  assert.throws(() => freshBuild({ root }), /compiler settings drifted/);
});

test("unknown values stay null in the manifest", () => {
  const m = JSON.parse(readFileSync(join(RELEASE, FILES.manifest), "utf8"));
  assert.equal(m.deploymentState, "not_deployed");
  assert.deepEqual(m.constructorInputs.map((i) => [i.name, i.value]), [["ops_", null], ["artist_", null], ["infrastructure_", null], ["burner_", null]]);
  assert.deepEqual(m.creations.map((c) => [c.kind, c.address]), [["edition", null], ["sstore2-artwork", null]]);
  const leaves = (v) => (v && typeof v === "object" ? Object.values(v).flatMap(leaves) : [v]);
  assert.ok(leaves(m.receipts).every((v) => v === null));
  const { state, ...preflight } = m.burnerPreflight;
  assert.equal(state, "not_performed");
  assert.ok(leaves(preflight).every((v) => v === null));
  // The treasury constant is the only address in the file.
  assert.deepEqual(JSON.stringify(m).match(/0x[0-9a-fA-F]{40}(?![0-9a-fA-F])/g), ["0x4e0fA57Bde726079356537E2F34d671E9F41ADbc"]);
});

test("missing and invalid constructor inputs are refused", () => {
  for (const role of Object.keys(INPUTS)) {
    for (const [value, message] of [
      [undefined, /missing/],
      [null, /missing/],
      ["", /missing/],
      [7, /not a 20-byte/],
      ["ops.eth", /not a 20-byte/],
      [INPUTS[role].slice(0, -1), /not a 20-byte/],
      [INPUTS[role].toLowerCase(), /EIP-55/],
      [`0x${"0".repeat(40)}`, /stand-in/],
      ["0x000000000000000000000000000000000000dEaD", /stand-in/],
      [toChecksum(`0x${keccak256(Buffer.from("whatworld.drop002.ledger.BUYBACK")).slice(-40)}`), /BUYBACK/],
    ]) {
      assert.throws(() => parseInputs({ ...INPUTS, [role]: value }), (e) => e instanceof InputError && e.message.startsWith(role) && message.test(e.message));
    }
  }
  assert.throws(() => parseInputs({ ...INPUTS, treasury: INPUTS.ops }), /unknown inputs: treasury/);
  for (const bad of [null, [], "x"]) assert.throws(() => parseInputs(bad), InputError);
});

test("the command line refuses bad input with exit 2 and no deployment data", () => {
  const good = save("good.json", INPUTS);
  const code = save("code.hex", "0x00");
  for (const args of [
    ["--prepare"],
    ["--prepare", join(temp, "none.json")],
    ["--prepare", save("broken.json", "{")],
    ["--prepare", save("nulls.json", { ops: null, artist: null, infrastructure: null, burner: null })],
    ["--prepare", save("partial.json", { ...INPUTS, burner: undefined })],
    ["--check", "--prepare", good],
    ["--check", "--check"],
    ["--broadcast"],
    ["--verify-runtime", code],
    ["--verify-runtime", code, "--inputs", good],
    ["--check", "--edition", INPUTS.ops],
    ["--verify-runtime", save("odd.hex", "0x0"), "--inputs", good, "--edition", INPUTS.ops],
  ]) {
    const run = cli(...args);
    assert.equal(run.status, 2, `${args}: ${run.stderr}`);
    assert.equal(run.stdout, "");
  }
});

test("--prepare appends the inputs in constructor order and refuses a stale release", () => {
  const inputs = save("inputs.json", { burner: INPUTS.burner, infrastructure: INPUTS.infrastructure, artist: INPUTS.artist, ops: INPUTS.ops });
  const run = cli("--prepare", inputs);
  assert.equal(run.status, 0, run.stderr);
  const request = JSON.parse(run.stdout);
  assert.deepEqual(request, unsignedDeployment(build, INPUTS));
  const committed = readFileSync(join(RELEASE, FILES.creation), "utf8").trim();
  const words = [INPUTS.ops, INPUTS.artist, INPUTS.infrastructure, INPUTS.burner].map((a) => a.slice(2).toLowerCase().padStart(64, "0"));
  assert.equal(request.data, committed + words.join(""));
  assert.equal(request.initcode.bytes, 37_119 + 128);
  assert.deepEqual([request.signed, request.chainId, request.to, request.value], [false, 11155111, null, "0x0"]);

  const dir = copyRelease("stale");
  writeFileSync(join(dir, FILES.creation), "0x00\n");
  const stale = cli("--prepare", inputs, "--release-dir", dir);
  assert.equal(stale.status, 1);
  assert.equal(stale.stdout, "");
});

test("committed creation code runs locally, and its runtime is the filled template", () => {
  const run = spawnSync(
    "forge",
    ["test", "--offline", "--match-path", "test/release/Release.t.sol", "-vv", "--out", join(temp, "out"), "--cache-path", join(temp, "cache")],
    {
      cwd: ROOT,
      encoding: "utf8",
      maxBuffer: 1 << 26,
      env: { ...process.env, WWD2_RELEASE_CREATION: readFileSync(join(RELEASE, FILES.creation), "utf8").trim() },
    },
  );
  assert.equal(run.status, 0, run.stdout + run.stderr);
  const log = Object.fromEntries([...run.stdout.matchAll(/release\.(\w+): (0x[0-9a-fA-F]+)/g)].map((m) => [m[1], m[2]]));
  const { ops, artist, infrastructure, burner } = log;
  const inputs = { ops, artist, infrastructure, burner };

  const expected = deployedRuntime(build, inputs, log.edition);
  assert.equal(`0x${expected.code.toString("hex")}`, log.runtime);
  assert.equal(expected.artPointer, log.child);
  assert.equal(firstChild(log.edition), log.child);
  assert.equal(keccak256(build.child), log.childHash);
  // Deployed code is neither the template nor the creation code.
  assert.notEqual(log.runtime, `0x${build.template.toString("hex")}`);

  const args = ["--inputs", save("local.json", inputs), "--edition", log.edition];
  const good = cli("--verify-runtime", save("runtime.hex", `${log.runtime}\n`), ...args);
  assert.equal(good.status, 0, good.stderr);
  assert.ok(good.stdout.includes(log.child));
  const template = cli("--verify-runtime", save("template.hex", `0x${build.template.toString("hex")}`), ...args);
  assert.equal(template.status, 1);
  const swapped = save("swapped.json", { ...inputs, ops: artist, artist: ops });
  assert.equal(cli("--verify-runtime", join(temp, "runtime.hex"), "--inputs", swapped, "--edition", log.edition).status, 1);
});
