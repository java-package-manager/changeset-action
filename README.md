# changeset-action

A GitHub Action for [jpm-changeset](https://github.com/java-package-manager/jpm-changeset), like
[changesets/action](https://github.com/changesets/action) for npm. On every push to main it keeps a
`Version <version>` pull request with what `jpm changeset version` changes: the bumped versions, the
changelogs and the deleted changesets. Its description is the changelog of the release: each module's changes,
with the commit that added each changeset and a thanks to its author (with `fetch-depth: 0`; a shallow clone
does not know the commits). Empty changesets (`jpm changeset add --empty`) release nothing, so
when they are all that is pending there is no pull request; they are deleted with the next release. Merging that pull request releases: the action tags every module
whose version has no tag yet (`jpm changeset publish`), pushes the new tags and creates a GitHub
release for each, with the module's changelog entry as its notes; a prerelease version (`1.4.0-beta.0`) becomes
a GitHub prerelease. A release needs no jpm publish: it is the tag and the GitHub release. When
[jpm-publish](https://github.com/java-package-manager/jpm-publish) is installed (in the project or globally),
the action publishes with it before it tags; `publish: true` requires that, and `publish: false` never publishes.

It needs jpm-changeset 0.3.1 or newer.

```yaml
name: Release
on:
  push:
    branches: [main]
permissions:
  contents: write
  pull-requests: write
jobs:
  release:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
        with:
          fetch-depth: 0
      - uses: java-package-manager/changeset-action@v1
```

The action installs jpm with [setup-jpm](https://github.com/java-package-manager/setup-jpm) when it is not
on `PATH` yet. To choose its version, JDK or cache, add `java-package-manager/setup-jpm@v1` with those inputs
before the action; jpm is then not installed again.

CI that runs `jpm check` or `jpm changeset status --check` on pull requests needs `fetch-depth: 0` too. The check
compares the pull request with main, which the default checkout does not download, so it fails with
`no branch to compare with`:

```yaml
name: CI
on: pull_request
permissions:
  contents: read
jobs:
  check:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
        with:
          fetch-depth: 0
      - uses: java-package-manager/setup-jpm@v1
      - run: jpm check --frozen
```

To publish to Maven Central as well (with jpm-publish installed):

```yaml
      - uses: java-package-manager/changeset-action@v1
        with:
          publish-args: central
        env:
          JPM_PUBLISH_CENTRAL_USERNAME: ${{ secrets.CENTRAL_USERNAME }}
          JPM_PUBLISH_CENTRAL_PASSWORD: ${{ secrets.CENTRAL_PASSWORD }}
```

The project declares jpm-changeset (`jpm add github:java-package-manager/jpm-changeset`), and jpm-publish to
publish.

## GitHub App

GitHub starts no workflows for a pull request opened with the default token, so CI does not run on the version
pull request. A GitHub App fixes that without a personal access token to renew. Each organization has its own
app: its private key does not expire, and the action makes a token from it that lasts at most an hour.

An organization owner creates it once, with [gh](https://cli.github.com) and Python 3:

```sh
gh auth refresh -s admin:org
./create-app.py my-organization
```

Confirm in the browser, then choose the repositories to install the app on. The script stores the app's client ID
and private key as the organization's variable `CHANGESET_APP_CLIENT_ID` and secret `CHANGESET_APP_PRIVATE_KEY`
(on the free plan, only public repositories can read them). Then:

```yaml
      - uses: java-package-manager/changeset-action@v1
        with:
          app-client-id: ${{ vars.CHANGESET_APP_CLIENT_ID }}
          app-private-key: ${{ secrets.CHANGESET_APP_PRIVATE_KEY }}
```

The app is only used for the version pull request and its branch. Tags and releases still use `github-token`, so
using the app does not start workflows on `push: tags` or `release`.

## Inputs

| Input | Default | |
|---|---|---|
| `publish` | (detected) | Publish with jpm publish before tagging. Left out: when jpm publish is installed. `true`: always, and fail when it is not installed. `false`: never, only tag |
| `publish-args` | | When publishing: arguments for `jpm changeset publish`, which passes them to `jpm publish` (such as a repository name) |
| `github-release` | `true` | Create a GitHub release for each new tag |
| `title` | `Version <version>` | The pull request's title and its commit's message |
| `branch` | `changeset-release/<branch>` | The pull request's branch |
| `working-directory` | `.` | The jpm project's folder |
| `github-token` | `github.token` | The token that pushes (the version branch and the tags) and opens the pull request. GitHub starts no workflows for a pull request opened or pushed with the default token; use a personal access token or a GitHub App token when CI should run on it. The action pushes with it, not with the credentials `actions/checkout` stored, so checkout needs no `token` |
| `app-client-id`, `app-private-key` | | The client ID and private key of a [GitHub App](#github-app) to use instead of `github-token` for the version branch and pull request |
| `dry-run` | `false` | Version and commit on the branch, but push nothing and open no pull request |

Outputs: `pull-request` (its number, when one is open), `published` (`"true"` when this run released) and
`tags` (the tags it created, separated by spaces).

A project whose current version has no tag yet is released on the action's first run.

## Versions

Releases are tagged `v<version>` (`v1.2.3`), and `v1` always follows the newest `v1.x.y`. To release, change
`VERSION` and push to main: once the tests pass, CI tags the commit, creates the GitHub release and moves
`v1`.

## License

MIT, see [LICENSE](LICENSE).
