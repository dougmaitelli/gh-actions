import { execFileSync } from "node:child_process";
import { appendFileSync, readFileSync } from "node:fs";

const git = (...args) => execFileSync("git", args, { encoding: "utf8" });
const header = /^(feat|fix|security|perf|refactor|build|docs|test|ci|chore|style)(?:\(([-\w./]+)\))?!?: \S/;

function fail(reason) {
  console.error(reason);
  process.exit(1);
}

function isBreaking(message) {
  return /^[\w-]+(?:\([^\r\n)]+\))?!:/.test(message) || /^BREAKING[ -]CHANGE:/m.test(message);
}

function classify(message, source) {
  const match = header.exec(message);
  if (!match) {
    fail(`${source}: expected type(scope): description, e.g. fix(api): handle expired certificates`);
  }
  const [, type, scope] = match;
  if (isBreaking(message)) return "breaking change";
  if (type === "feat") return "feature";
  if (scope === "deps" && (type === "build" || type === "chore")) return "dependency";
  return "other";
}

function* commits(...revisions) {
  // Preserve full bodies for breaking-change footers, including in squash commits.
  const log = git("log", "-z", "--format=%H%x00%B", ...revisions, "--").split("\0");
  for (let i = 0; i < log.length - 1; i += 2) {
    yield [log[i].slice(0, 12), log[i + 1]];
  }
}

function checkTitle(title, range) {
  if (classify(title, "PR title") === "breaking change") return;
  for (const [sha, message] of commits(range)) {
    if (isBreaking(message)) {
      fail(`${sha} marks a breaking change. Add ! to the PR title, e.g. fix(api)!: change the endpoint.`);
    }
  }
}

function inspect(...revisions) {
  let dependency = false;
  let blocker;
  for (const [sha, message] of commits(...revisions)) {
    const kind = classify(message, sha);
    if (kind === "dependency") dependency = true;
    if (kind === "feature" || kind === "breaking change") blocker ??= `${kind} in ${sha}`;
  }
  return { dependency, blocker };
}

const stable = /^v(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)$/;

function baseline(published) {
  const latest = git("tag", "--sort=-version:refname").split("\n").find((tag) => stable.test(tag));
  if (!latest || latest !== published) {
    fail("Latest stable tag and published release disagree. Check for an incomplete release.");
  }
  return latest;
}

function verifyRefs(published, branch) {
  baseline(published);
  // A manual release can add a tag without moving the branch or finishing publication.
  const ref = `refs/heads/${branch}`;
  const tags = git("for-each-ref", "--format=%(objectname)%09%(refname)", "refs/tags/v*");
  const expected = `${git("rev-parse", "HEAD").trim()}\t${ref}\n${tags}`;
  const current = git("ls-remote", "--refs", "--sort=refname", "origin", ref, "refs/tags/v*");
  if (current !== expected) fail("Default branch or version tags changed during inspection. Skipping release.");
}

function monthly(published) {
  const latest = baseline(published);
  git("merge-base", "--is-ancestor", latest, "HEAD");
  if (git("tag", "--merged", "HEAD", "--no-merged", latest, "--list", "v*-*")) {
    return "Skipped: unreleased prerelease tag on the default branch.";
  }
  const { dependency, blocker } = inspect(`${latest}..HEAD`);
  if (blocker) return `Skipped since ${latest}: ${blocker}.`;
  if (!dependency) return `Skipped since ${latest}: no application dependency updates.`;

  const [, major, minor, patch] = stable.exec(latest);
  const tag = `v${major}.${minor}.${BigInt(patch) + 1n}`;
  if (process.env.GITHUB_OUTPUT) appendFileSync(process.env.GITHUB_OUTPUT, `tag=${tag}\n`);
  return `Monthly patch candidate: ${tag} at ${git("rev-parse", "HEAD").trim()}.`;
}

const [command, ...args] = process.argv.slice(2);
switch (command) {
  case "message":
    classify(readFileSync(0, "utf8"), "Commit subject");
    break;
  case "pr":
    checkTitle(readFileSync(0, "utf8"), args[0]);
    break;
  case "verify":
    verifyRefs(args[0], args[1]);
    break;
  case "range":
    inspect(...args);
    break;
  case "monthly":
    console.log(monthly(args[0]));
    break;
  default:
    fail("Expected message, pr, range, monthly or verify");
}
