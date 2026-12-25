#!/usr/bin/env node
// Offline release exporter for WhatWorldEdition. It never opens a network connection, reads a key,
// signs or broadcasts. See docs/RELEASE.md.
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, realpathSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { keccak256 } from "./keccak.mjs";

export const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "../..");
const SOURCE = "src/WhatWorldEdition.sol";
const CONTRACT = "WhatWorldEdition";
const CHAIN_ID = 11155111;
const TREASURY = "0x4e0fA57Bde726079356537E2F34d671E9F41ADbc";
const MAX_RUNTIME = 24_576; // EIP-170
const MAX_INITCODE = 49_152; // EIP-3860
export const FILES = {
  abi: "WhatWorldEdition.abi.json",
  creation: "WhatWorldEdition.creation.hex",
  manifest: "manifest.json",
};
// Constructor order. The name is the key used in the inputs file.
export const ROLES = ["ops", "artist", "infrastructure", "burner"];
const CONSTRUCTOR = ROLES.map((role) => ({ type: "address", name: `${role}_` }));
const SETTINGS = {
  remappings: ["forge-std/=lib/forge-std/src/"],
  optimizer: { enabled: true, runs: 200 },
  metadata: { bytecodeHash: "none", appendCBOR: false },
  compilationTarget: { [SOURCE]: CONTRACT },
  evmVersion: "cancun",
  libraries: {},
};

/** A wrong command, constructor input or file handed to the tool (exit 2). */
export class InputError extends Error {}
/** The build or the committed release is not what it must be (exit 1). */
export class ReleaseError extends Error {}

const sha256 = (data) => `0x${createHash("sha256").update(data).digest("hex")}`;
const json = (value) => `${JSON.stringify(value, null, 2)}\n`;
const digests = (data) => ({ bytes: data.length, sha256: sha256(data), keccak256: keccak256(data) });
const same = (a, b) => canonical(a) === canonical(b);
const canonical = (v) =>
  JSON.stringify(v, (_, x) =>
    x && typeof x === "object" && !Array.isArray(x)
      ? Object.fromEntries(Object.entries(x).sort(([a], [b]) => (a < b ? -1 : 1)))
      : x,
  );
function need(ok, message) {
  if (!ok) throw new ReleaseError(message);
}
function hexBytes(value, what, Kind = ReleaseError) {
  if (typeof value !== "string" || !/^0x(?:[0-9a-fA-F]{2})+$/.test(value)) {
    throw new Kind(`${what} is not 0x-prefixed, whole-byte hex`);
  }
  return Buffer.from(value.slice(2), "hex");
}

// ---------------------------------------------------------------------------------------------
// Fresh offline build
// ---------------------------------------------------------------------------------------------

/** Compiles the edition in a new temporary directory, so no cached or local output is trusted. */
export function freshBuild({ root = ROOT, forge = "forge" } = {}) {
  const temp = mkdtempSync(join(tmpdir(), "wwd2-release-"));
  try {
    const out = join(temp, "out");
    // Environment overrides must not change the frozen profile.
    const env = Object.fromEntries(Object.entries(process.env).filter(([k]) => !/^(FOUNDRY|DAPP)_/.test(k)));
    const run = spawnSync(
      forge,
      ["build", "--root", root, "--offline", "--force", "--ast", "--out", out, "--cache-path", join(temp, "cache"), SOURCE],
      { cwd: root, env, encoding: "utf8", timeout: 600_000, maxBuffer: 1 << 26 },
    );
    if (run.error) throw new ReleaseError(`cannot run ${forge}: ${run.error.message}`);
    need(run.status === 0, `offline forge build exited ${run.status}\n${run.stdout}${run.stderr}`);

    const read = (source, name) => JSON.parse(readFileSync(join(out, source, `${name}.json`), "utf8"));
    const artifact = read(`${CONTRACT}.sol`, CONTRACT);
    const asts = [];
    for (const dir of readdirSync(out)) {
      if (!dir.endsWith(".sol")) continue;
      for (const file of readdirSync(join(out, dir))) {
        const { ast } = JSON.parse(readFileSync(join(out, dir, file), "utf8"));
        if (ast) asts.push(ast);
      }
    }
    return describe({ root, artifact, asts });
  } finally {
    rmSync(temp, { recursive: true, force: true });
  }
}

function* nodes(value) {
  if (!value || typeof value !== "object") return;
  if (value.nodeType) yield value;
  for (const child of Object.values(value)) yield* nodes(child);
}

/** Bytes of the one literal returned by `library.fn()`, as solc parsed it. */
function literal(asts, library, fn) {
  for (const ast of asts) {
    for (const lib of nodes(ast)) {
      if (lib.nodeType !== "ContractDefinition" || lib.name !== library) continue;
      const def = lib.nodes.find((n) => n.nodeType === "FunctionDefinition" && n.name === fn);
      const value = def?.body?.statements?.[0]?.expression;
      need(value?.nodeType === "Literal" && value.hexValue, `${library}.${fn}() no longer returns one literal`);
      return Buffer.from(value.hexValue, "hex");
    }
  }
  throw new ReleaseError(`${library} is not in the build`);
}

function describe({ root, artifact, asts }) {
  const { abi, metadata } = artifact;
  need(same(metadata.settings, SETTINGS), `compiler settings drifted: ${JSON.stringify(metadata.settings)}`);
  need(/^0\.8\.26\+commit\./.test(metadata.compiler.version), `unexpected solc ${metadata.compiler.version}`);
  need(
    Object.keys(artifact.bytecode.linkReferences).length === 0 &&
      Object.keys(artifact.deployedBytecode.linkReferences).length === 0,
    "the edition needs library linking",
  );
  const inputs = abi.find((e) => e.type === "constructor")?.inputs.map(({ type, name }) => ({ type, name }));
  need(same(inputs, CONSTRUCTOR), `constructor changed: ${JSON.stringify(inputs)}`);
  const admin = abi.filter((e) => e.type === "function" && /owner$|^transferOwnership|^set(?!ApprovalForAll)|pause|upgrade|admin/i.test(e.name));
  need(admin.length === 0, `administrative entry points in the ABI: ${admin.map((e) => e.name)}`);

  const creation = hexBytes(artifact.bytecode.object, "creation code");
  const template = hexBytes(artifact.deployedBytecode.object, "runtime template");
  need(template.length <= MAX_RUNTIME, "runtime exceeds EIP-170");
  need(creation.length + 32 * ROLES.length <= MAX_INITCODE, "initcode exceeds EIP-3860");
  need(creation.includes(template), "creation code does not embed the runtime template");

  // solc keys immutable slots by AST id. Resolve the ids to names, which do not move between builds.
  const variables = new Map();
  let treasury;
  for (const ast of asts) {
    for (const node of nodes(ast)) {
      if (node.nodeType !== "VariableDeclaration") continue;
      if (node.mutability === "immutable") variables.set(String(node.id), node.name);
      if (node.name === "SEPOLIA_TREASURY") treasury = node.value?.value;
    }
  }
  need(treasury === TREASURY, `SEPOLIA_TREASURY is ${treasury}`);
  const immutables = {};
  for (const [id, spots] of Object.entries(artifact.deployedBytecode.immutableReferences)) {
    need(variables.has(id), `unnamed immutable ${id}`);
    for (const { start, length } of spots) {
      need(length === 32 && template.subarray(start, start + 32).every((b) => b === 0), `immutable at ${start} is not blank`);
    }
    immutables[variables.get(id)] = spots.map((s) => s.start).sort((a, b) => a - b);
  }
  const expected = ["artPointer", "artist", "buybackBurner", "infrastructure", "ledger", "ops", "renderer", "treasury"];
  need(same(Object.keys(immutables).sort(), expected), `immutables changed: ${Object.keys(immutables)}`);

  // The child's code is STOP | text | field. Both literals must be in this creation code.
  const text = literal(asts, "PlateTemplate", "text");
  const field = literal(asts, "PenroseField", "packed");
  need(creation.includes(text) && creation.includes(field), "artwork literals are not in the creation code");
  const child = Buffer.concat([Buffer.from([0]), text, field]);
  need(child.length <= MAX_RUNTIME, "artwork child exceeds EIP-170");

  const sources = {};
  for (const path of Object.keys(metadata.sources).sort()) {
    const entry = digests(readFileSync(join(root, path)));
    need(entry.keccak256 === metadata.sources[path].keccak256, `${path} is not the source solc compiled`);
    sources[path] = entry;
  }
  return {
    abi,
    creation,
    template,
    immutables,
    child,
    compiler: metadata.compiler.version,
    settings: metadata.settings,
    sources,
    config: Object.fromEntries(["foundry.toml", "remappings.txt"].map((p) => [p, digests(readFileSync(join(root, p)))])),
  };
}

// ---------------------------------------------------------------------------------------------
// Release files
// ---------------------------------------------------------------------------------------------

/** The exact text of every release file for a build. No timestamp, path or commit: the same sources give the same files. */
export function render(build) {
  const abi = json(build.abi);
  const creation = `0x${build.creation.toString("hex")}\n`;
  const receipt = () => ({ transactionHash: null, blockNumber: null, blockHash: null, status: null, gasUsed: null });
  const sourceList = Object.entries(build.sources).map(([path, d]) => `${d.sha256.slice(2)}  ${path}\n`).join("");
  const manifest = {
    schemaVersion: 1,
    contract: `${SOURCE}:${CONTRACT}`,
    symbol: "WWD2",
    network: { name: "sepolia", chainId: CHAIN_ID },
    deploymentState: "not_deployed",
    build: {
      solc: build.compiler,
      settings: build.settings,
      viaIR: false,
      config: build.config,
      sources: build.sources,
      sourceSetSha256: sha256(sourceList),
    },
    artifacts: {
      abi: { file: `release/${FILES.abi}`, fileSha256: sha256(abi), entries: build.abi.length },
      creationCode: {
        file: `release/${FILES.creation}`,
        fileSha256: sha256(creation),
        ...digests(build.creation),
        note: "Constructor arguments are not appended. This is not deployed code.",
      },
      runtimeTemplate: {
        ...digests(build.template),
        note: "Compiler output with every immutable slot blank. Deployed code differs at these 32-byte offsets.",
        immutableOffsets: build.immutables,
      },
    },
    constructorInputs: ROLES.map((role, position) => ({ position, name: `${role}_`, type: "address", value: null })),
    treasury: { value: TREASURY, origin: "SEPOLIA_TREASURY constant, not an input" },
    editionAdmin: "none",
    creations: [
      { order: 1, kind: "edition", createdBy: "deployer transaction", creatorNonce: null, address: null, deployedRuntimeKeccak256: null },
      {
        order: 2,
        kind: "sstore2-artwork",
        createdBy: "edition constructor",
        creatorNonce: 1,
        address: null,
        expectedRuntime: { ...digests(build.child), layout: "STOP | PlateTemplate.text() | PenroseField.packed()" },
      },
    ],
    burnerPreflight: {
      state: "not_performed",
      burner: null,
      burnerCodeHash: null,
      house: null,
      houseOwner: null,
      poolManager: null,
      imd: null,
      pool: { fee: null, tickSpacing: null, hooks: null, liquidity: null },
      forkProof: { blockNumber: null, blockHash: null, ethIn: null, imdOut: null },
    },
    receipts: { deployment: receipt(), buybackRelease: receipt(), imdSwap: receipt(), imdDisposal: receipt() },
  };
  return { [FILES.abi]: abi, [FILES.creation]: creation, [FILES.manifest]: json(manifest) };
}

function difference(want, got) {
  if (want.length < 200_000 && want.startsWith("{")) {
    try {
      const paths = [];
      const walk = (a, b, at) => {
        if (same(a, b)) return;
        if (a && b && typeof a === "object" && typeof b === "object") {
          for (const k of new Set([...Object.keys(a), ...Object.keys(b)])) walk(a[k], b[k], at ? `${at}.${k}` : k);
        } else paths.push(at || "root");
      };
      walk(JSON.parse(want), JSON.parse(got), "");
      if (paths.length) return `fields ${paths.slice(0, 8).join(", ")}${paths.length > 8 ? ` and ${paths.length - 8} more` : ""}`;
      return "formatting only";
    } catch {
      return "committed file is not valid JSON";
    }
  }
  let at = 0;
  while (at < want.length && want[at] === got[at]) at++;
  return `first difference at character ${at} (${got.length} committed, ${want.length} built)`;
}

/** Compares a release directory with freshly rendered files. Reads only. Returns the list of problems. */
export function compare(files, dir) {
  const problems = [];
  for (const [name, want] of Object.entries(files)) {
    const path = join(dir, name);
    if (!existsSync(path)) problems.push(`${name}: missing`);
    else {
      const got = readFileSync(path, "utf8");
      if (got !== want) problems.push(`${name}: ${difference(want, got)}`);
    }
  }
  if (existsSync(dir)) {
    for (const name of readdirSync(dir)) if (!(name in files)) problems.push(`${name}: unexpected file in the release directory`);
  }
  return problems;
}

// ---------------------------------------------------------------------------------------------
// Constructor inputs, unsigned deployment data and deployed runtime
// ---------------------------------------------------------------------------------------------

export function toChecksum(address) {
  const lower = address.slice(2).toLowerCase();
  const hash = keccak256(Buffer.from(lower)).slice(2);
  return `0x${[...lower].map((c, i) => (parseInt(hash[i], 16) >= 8 ? c.toUpperCase() : c)).join("")}`;
}
const BUYBACK = toChecksum(`0x${keccak256(Buffer.from("whatworld.drop002.ledger.BUYBACK")).slice(-40)}`);

function address(value, what) {
  if (value === undefined || value === null || value === "") throw new InputError(`${what}: missing`);
  if (typeof value !== "string" || !/^0x[0-9a-fA-F]{40}$/.test(value)) throw new InputError(`${what}: not a 20-byte address`);
  if (value !== toChecksum(value)) throw new InputError(`${what}: not in EIP-55 checksum form, copy it again from its source`);
  // Zero, precompiles and 0x…dEaD.
  if (BigInt(value) < 0x10000n) throw new InputError(`${what}: ${value} is a reserved or stand-in address`);
  if (value === BUYBACK) throw new InputError(`${what}: the BUYBACK bucket key cannot be a recipient`);
  return value;
}

/** Validates { ops, artist, infrastructure, burner }. Says nothing about code or ownership on Sepolia. */
export function parseInputs(value) {
  if (!value || typeof value !== "object" || Array.isArray(value)) throw new InputError("inputs must be one JSON object");
  const extra = Object.keys(value).filter((k) => !ROLES.includes(k));
  if (extra.length) throw new InputError(`unknown inputs: ${extra.join(", ")}`);
  return Object.fromEntries(ROLES.map((role) => [role, address(value[role], role)]));
}

const word = (a) => Buffer.from(a.slice(2).padStart(64, "0"), "hex");

/** Unsigned contract-creation request. The wallet supplies from, nonce, gas and signature. */
export function unsignedDeployment(build, rawInputs) {
  const inputs = parseInputs(rawInputs);
  const args = Buffer.concat(ROLES.map((role) => word(inputs[role])));
  const data = Buffer.concat([build.creation, args]);
  return {
    signed: false,
    chainId: CHAIN_ID,
    to: null,
    value: "0x0",
    constructorInputs: inputs,
    constructorArguments: `0x${args.toString("hex")}`,
    initcode: digests(data),
    notChecked: ["recipient ownership", "burner code, house, IMD, pool and fork swap", "deployer nonce and balance"],
    data: `0x${data.toString("hex")}`,
  };
}

/** CREATE address of a contract's first child (nonce 1). */
export function firstChild(creator) {
  const rlp = Buffer.concat([Buffer.from("d694", "hex"), Buffer.from(creator.slice(2), "hex"), Buffer.from([1])]);
  return toChecksum(`0x${keccak256(rlp).slice(-40)}`);
}

/** The code eth_getCode must return for `edition`: the template with its immutable slots filled. */
export function deployedRuntime(build, rawInputs, rawEdition) {
  const inputs = parseInputs(rawInputs);
  const edition = address(rawEdition, "edition");
  const values = {
    ledger: edition,
    renderer: edition,
    ops: inputs.ops,
    artist: inputs.artist,
    infrastructure: inputs.infrastructure,
    treasury: TREASURY,
    buybackBurner: inputs.burner,
    artPointer: firstChild(edition),
  };
  const code = Buffer.from(build.template);
  for (const [name, spots] of Object.entries(build.immutables)) for (const at of spots) word(values[name]).copy(code, at);
  return { code, artPointer: values.artPointer };
}

// ---------------------------------------------------------------------------------------------
// Command line
// ---------------------------------------------------------------------------------------------

const USAGE = `usage: node tools/release/export.mjs [mode] [--release-dir DIR] [--forge PATH]
  (no mode)                              build offline and write the release files
  --check                                compare the release files with a fresh offline build, writing nothing
  --prepare INPUTS.json                  check, then print an unsigned deployment request
  --verify-runtime CODE.hex --inputs INPUTS.json --edition ADDRESS
                                         check, then compare saved eth_getCode output with the expected runtime`;

function options(argv) {
  const names = ["--release-dir", "--forge", "--prepare", "--verify-runtime", "--inputs", "--edition"];
  const opts = {};
  for (let i = 0; i < argv.length; i++) {
    const flag = argv[i];
    if (flag in opts) throw new InputError(`${flag} given twice`);
    if (flag === "--check" || flag === "--help") opts[flag] = true;
    else if (names.includes(flag)) {
      if (argv[i + 1] === undefined || argv[i + 1].startsWith("--")) throw new InputError(`${flag} needs a value`);
      opts[flag] = argv[++i];
    } else throw new InputError(`unknown argument ${flag}`);
  }
  if (["--check", "--prepare", "--verify-runtime"].filter((m) => m in opts).length > 1) throw new InputError("choose one mode");
  if ("--verify-runtime" in opts !== ("--inputs" in opts && "--edition" in opts) || "--inputs" in opts !== "--edition" in opts) {
    throw new InputError("--verify-runtime, --inputs and --edition go together");
  }
  return opts;
}

function readInput(path, parse) {
  try {
    return parse(readFileSync(path, "utf8"));
  } catch (error) {
    throw new InputError(`cannot read ${path}: ${error.message}`);
  }
}

export function main(argv) {
  const opts = options(argv);
  if (opts["--help"]) return console.log(USAGE);
  const dir = resolve(opts["--release-dir"] ?? join(ROOT, "release"));

  // Reject bad inputs before spending a build.
  const inputsPath = opts["--prepare"] ?? opts["--inputs"];
  const inputs = inputsPath && parseInputs(readInput(inputsPath, JSON.parse));
  const edition = opts["--edition"] && address(opts["--edition"], "edition");
  const observed = opts["--verify-runtime"] && hexBytes(readInput(opts["--verify-runtime"], (t) => t.trim()), "runtime code", InputError);

  const build = freshBuild({ forge: opts["--forge"] });
  const files = render(build);
  if (!opts["--check"] && !inputs) {
    mkdirSync(dir, { recursive: true });
    for (const [name, text] of Object.entries(files)) writeFileSync(join(dir, name), text);
    return console.log(`wrote ${Object.keys(files).join(", ")} to ${dir}`);
  }

  const problems = compare(files, dir);
  need(problems.length === 0, `release files do not match a fresh offline build:\n  ${problems.join("\n  ")}`);
  if (opts["--prepare"]) return console.log(json(unsignedDeployment(build, inputs)).trimEnd());
  if (observed) {
    const { code, artPointer } = deployedRuntime(build, inputs, edition);
    need(code.equals(observed), "deployed runtime does not match this build, these inputs and this address");
    return console.log(`runtime matches: ${code.length} bytes, keccak256 ${keccak256(code)}, artPointer must be ${artPointer}`);
  }
  console.log(
    `release matches a fresh offline build: solc ${build.compiler}, ${build.abi.length} ABI entries, ` +
      `creation ${build.creation.length} bytes ${sha256(build.creation)}, runtime template ${build.template.length} bytes, ` +
      `artwork child ${build.child.length} bytes, deploymentState not_deployed`,
  );
}

if (process.argv[1] && realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    main(process.argv.slice(2));
  } catch (error) {
    if (!(error instanceof InputError || error instanceof ReleaseError)) throw error;
    console.error(error instanceof InputError ? `${error.message}\n${USAGE}` : error.message);
    process.exitCode = error instanceof InputError ? 2 : 1;
  }
}
