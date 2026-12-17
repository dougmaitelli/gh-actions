# gh-actions

Reusable GitHub Actions workflows and local Git hooks for Conventional Commits and monthly dependency releases. Use either workflow independently. The consuming repository keeps its own build, tests, and publishing pipeline.

## Check commits and PR titles

Create `.github/workflows/commits.yml` in the consuming repository. Replace `main` with your default branch in both places.

```yaml
name: Commit policy

on:
  pull_request:
    branches: [main]
    types: [opened, edited, synchronize, reopened]
  push:
    branches: [main]

permissions:
  contents: read

jobs:
  commits:
    uses: dougmaitelli/gh-actions/.github/workflows/conventional-commits.yml@latest
```

For pull requests, the workflow checks the title, not the format of every intermediate commit. If any commit marks a breaking change, the title must include `!`, for example `fix(api)!: remove the legacy endpoint`. Enable squash merging and choose **Pull request title** as the default squash title, including for single-commit PRs.

Direct pushes are supported. CI checks every new commit after the push. To block merges on invalid PR titles, make the commit check required in the consuming repository.

Use `type: description` or `type(scope): description`. Mark breaking changes with `!` before the colon or a `BREAKING CHANGE:` or `BREAKING-CHANGE:` footer.

| Commit                                                                                                           | Effect on monthly releases                                     |
| ---------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------- |
| `build(deps):` or `chore(deps):`                                                                                 | At least one application dependency update is required         |
| `feat:` or any breaking change                                                                                   | Blocks automatic release, even alongside dependency updates    |
| `fix:`, `security:`, `perf:`, `refactor:`, `docs:`, `test:`, `ci:`, `style:`, other `build:` or `chore:` commits | Can ship alongside an update but never trigger a release alone |
| Invalid subject                                                                                                  | Fails validation and stops automatic release                   |

The policy reads commit messages, not changed files. Configure Dependabot's `commit-message.prefix` by ecosystem and directory: `build(deps)` for application dependencies, `ci(deps)` for Actions, `docs(deps)` for documentation, and `test(deps)` for test tooling. Use `prefix-development: build(deps-dev)` for npm development dependencies.

## Schedule monthly patch releases

Use this workflow when the version comes from a Git tag. The repository needs a published stable release and a release pipeline that validates and publishes `v*` tags. No GitHub App, personal token, or repository secret is needed.

A tag created with `GITHUB_TOKEN` [does not trigger push workflows](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/trigger-a-workflow). The scheduler creates the tag and explicitly dispatches the repository's release workflow on it. Tags pushed by maintainers continue to use the normal push trigger.

### Prepare the release workflow

In your release workflow (here `ci.yml`), keep the existing tag push trigger and add this input under `on.workflow_dispatch`:

```yaml
on:
  push:
    tags: ["v*"]
  workflow_dispatch:
    inputs:
      release_sha:
        description: Publish only a version tag pointing to this full commit SHA. Leave blank to validate.
        type: string
        required: false
```

Enable the same release checks and publishing steps for a matching dispatch. For example, use this condition **in addition to** your existing tag validation and successful build and test requirements:

```yaml
if: >-
  github.ref_type == 'tag' &&
  (github.event_name == 'push' ||
   (github.event_name == 'workflow_dispatch' && inputs.release_sha == github.sha))
```

A dispatch on a branch, with an empty input, or with a mismatched SHA must not publish. Keep any development-image publishing restricted to branch pushes.

### Add the scheduler

Create `.github/workflows/monthly-release.yml` on the default branch:

```yaml
name: Monthly dependency release

on:
  schedule:
    - cron: "17 6 1 * *"
  workflow_dispatch:

permissions:
  contents: write
  actions: write

jobs:
  release:
    uses: dougmaitelli/gh-actions/.github/workflows/monthly-release.yml@latest
    with:
      release-workflow: ci.yml
```

Set `release-workflow` to the filename under `.github/workflows/`. The tag job needs `contents: write` to create a new tag. Only the dispatch job needs `actions: write` to launch release CI.

**Try it first:** select **Actions → Monthly dependency release → Run workflow** on the default branch. Manual runs only report the candidate or the reason for skipping. They never create a tag or start release CI.

The example runs at 06:17 UTC on the first day of each month. It checks all commits since the latest stable `vMAJOR.MINOR.PATCH` release, not just the previous month. An eligible update after `v1.3.3` produces `v1.3.4`. An unreleased prerelease on the default branch pauses automation. Features and breaking changes wait for a manual release.

Before tagging, the workflow rechecks the published version, default branch, and version tags. A successful dispatch means release CI started, not that publication succeeded. Follow the run link in the job summary.

### Recover an interrupted release

- If dispatch failed after tag creation, choose **Re-run failed jobs** on the scheduled run. The dispatch job reuses the same tag, verifies its commit and checks for an earlier automated dispatch before sending another request.
- If release CI started but failed, rerun that release CI run instead.
- If no dispatch exists and the scheduled run cannot be retried, verify the tag and its original SHA. From the consuming repository, run `gh workflow run ci.yml --ref "$TAG" -f release_sha="$SHA"` with those values. This explicitly requests publication.

Never move the tag. The scheduler stops while the latest stable tag is unpublished.

## Install local hooks

Run the project's `make hooks`, `npm run hooks`, or `pnpm run hooks` command to install or refresh the hooks. Use the project command so you also get its extra checks. You need Git, Node.js, Bash and curl.

To add hooks to a project, use this command in its build tool:

```sh
bash -o pipefail -c 'curl -fsSL https://raw.githubusercontent.com/dougmaitelli/gh-actions/latest/install-hooks.sh | sh'
```

To add a project-specific check, pass one quoted shell command to the installer:

```sh
bash -o pipefail -c 'curl -fsSL https://raw.githubusercontent.com/dougmaitelli/gh-actions/latest/install-hooks.sh | sh -s -- "make fmt-check lint"'
```

The hooks validate commit messages and outgoing branch commits offline. The optional command runs once from the repository root after all outgoing branches pass. A nonzero exit blocks the push. Only install commands you trust: Git saves the command in this clone's `gh-actions.prePush` setting. Reinstall without a command to clear it.

Installation replaces the clone's `core.hooksPath`. To return to Git's default hooks, run `git config --local --unset core.hooksPath` and `git config --local --unset gh-actions.prePush`.

## How `latest` works

After the commit check and policy tests pass on `main`, [CI](.github/workflows/ci.yml) fast-forwards the `latest` branch. Consumers using `@latest` pick up changes on their next workflow run. Pin a full commit SHA instead if you want to review updates before adopting them.

GitHub requires both checks on `latest` and blocks force pushes, deletion, and creation of a `latest` tag that would take precedence over the branch. Writers can also fast-forward `latest` to a commit that has passed both checks.

To test the policy locally, run `sh tests/commits.sh` from this repository's root. It uses a temporary Git repository and does not publish anything.
