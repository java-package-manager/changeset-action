# changeset-action

A GitHub Action for [jpm-changeset](https://github.com/java-package-manager/jpm-changeset), like
[changesets/action](https://github.com/changesets/action) for npm. On every push to main it keeps a
`Version <version>` pull request with what `jpm changeset version` changes: the bumped versions, the
changelogs and the deleted changesets. Its description is the changelog of the release: each module's changes,
with the commit that added each changeset and a thanks to its author (with `fetch-depth: 0`; a shallow clone
does not know the commits). Modules released without changes of their own are left out of it. Empty changesets (`jpm changeset add --empty`) release nothing, so
when they are all that is pending there is no pull request; they are deleted with the next release. Merging that pull request releases: the action tags every module
whose version has no tag yet (`jpm changeset publish`), pushes the new tags and creates a GitHub
release for each, with the module's changelog entry as its notes; a prerelease version (`1.4.0-beta.0`) becomes
a GitHub prerelease. A release needs no jpm publish: it is the tag and the GitHub release. When an extension
provides `jpm publish` ([maven-publish](https://github.com/java-package-manager/maven-publish),
[mc-publish](https://github.com/java-package-manager/mc-publish), in the project's `"extensions"`), the action
publishes each module with `jpm publish --module <name>` before it tags it; `publish: true` requires that, and
`publish: false` never publishes. A tag or GitHub release that publishing made already, at the released commit
(mc-publish's GitHub releases do), is kept: the release gets the changelog entry as its notes, and its files stay.

It needs jpm-changeset 0.6.0 or newer and jpm 0.23.0 or newer.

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

With this workflow, CI on the version pull request waits for a click. To start it automatically, see
[Run CI on the version pull request](#run-ci-on-the-version-pull-request).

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

To publish to Maven Central as well (with maven-publish installed):

```yaml
      - uses: java-package-manager/changeset-action@v1
        with:
          publish-args: --repository central
        env:
          MAVEN_PUBLISH_CENTRAL_USERNAME: ${{ secrets.CENTRAL_USERNAME }}
          MAVEN_PUBLISH_CENTRAL_PASSWORD: ${{ secrets.CENTRAL_PASSWORD }}
```

The project declares jpm-changeset (`jpm add changeset`, 0.6.0 or newer to publish through the `publish` alias),
and maven-publish or mc-publish to publish.

## Run CI on the version pull request

By default, the action uses the workflow's own token (`github.token`). CI for pull requests made with that token
does not start by itself: someone with write access must click **Approve workflows to run** on the pull request,
again after each update. Workflows on `push` do not run for the version branch at all. This is
[how GitHub prevents endless workflow runs](https://docs.github.com/en/actions/concepts/security/github_token).

To run CI automatically, use a GitHub App or a personal access token:

| | Default token | GitHub App | Personal access token |
|---|---|---|---|
| CI on the pull request | After a click | Automatic | Automatic |
| Setup | None | Once per organization or account | Once per token |
| To renew | Nothing | Nothing | The token, when it expires |
| Tags and releases start other workflows | No | No | Yes |

Your CI must run on pull requests (`on: pull_request`), and its branch filters must not exclude the base branch.

### With a GitHub App (recommended)

**1. Create the app.** For an organization, an owner runs this once, with [gh](https://cli.github.com) and
Python 3:

```sh
gh auth refresh -s admin:org
git clone https://github.com/java-package-manager/changeset-action
cd changeset-action
./create-app.py my-organization
```

Confirm in the browser. The script creates a private app and stores its client ID as the organization variable
`CHANGESET_APP_CLIENT_ID` and its private key as the organization secret `CHANGESET_APP_PRIVATE_KEY`.
On the free plan, private repositories cannot read organization variables and secrets; add both to those
repositories instead, as in the manual steps below.

**2. Install the app** on the repositories that use the action. The script opens the page.

**3. Give the app to the action:**

```yaml
      - uses: java-package-manager/changeset-action@v1
        with:
          app-client-id: ${{ vars.CHANGESET_APP_CLIENT_ID }}
          app-private-key: ${{ secrets.CHANGESET_APP_PRIVATE_KEY }}
```

Keep the workflow's `permissions`: tags and releases still use `github-token`. The action makes a new app token
in each run, for this repository only, and it lasts at most an hour.

<details>
<summary>Create the app by hand (personal accounts, or without the script)</summary>

1. Open [New GitHub App](https://github.com/settings/apps/new). For an organization, use its
   **Settings → Developer settings → GitHub Apps → New GitHub App**.
2. Enter a name and a homepage URL, and turn off **Webhook → Active**.
3. Under **Repository permissions**, set **Contents** and **Pull requests** to **Read and write**.
4. Create the app, copy its **Client ID**, and click **Generate a private key**.
5. Click **Install App** and choose the repositories.
6. In each repository, under **Settings → Secrets and variables → Actions**, add the client ID as the variable
   `CHANGESET_APP_CLIENT_ID` and the content of the downloaded `.pem` file as the secret
   `CHANGESET_APP_PRIVATE_KEY`. Then delete the file.

</details>

### With a personal access token

Create a [fine-grained token](https://github.com/settings/personal-access-tokens/new) for the repository with
**Contents** and **Pull requests** set to **Read and write**, and store it as a secret:

```yaml
      - uses: java-package-manager/changeset-action@v1
        with:
          github-token: ${{ secrets.CHANGESET_TOKEN }}
```

The action also makes tags and releases with this token, so workflows on `push: tags` or `release` run for them.

### If it does not work

- **CI still waits for approval:** a pull request opened earlier with the default token changes with the next push
  to main that updates it.
- **`set both app-client-id and app-private-key`:** one of them is empty. Check the names, and that the repository
  can read the variable and the secret.
- **Creating the app token fails:** check that the app is installed on this repository, and that the client ID and
  key are from the same app.
- **`GitHub Actions is not permitted to create or approve pull requests`:** the default token is in use. Set up an
  app or a personal access token, or turn on **Settings → Actions → General → Allow GitHub Actions to create and
  approve pull requests**.

## Inputs

| Input | Default | |
|---|---|---|
| `publish` | (detected) | Publish with jpm publish before tagging. Left out: when jpm publish is installed. `true`: always, and fail when it is not installed. `false`: never, only tag |
| `publish-args` | | When publishing: arguments for `jpm changeset publish`, which passes them to `jpm publish` (such as `--repository central`) |
| `github-release` | `true` | Create a GitHub release for each new tag |
| `title` | `Version <version>` | The pull request's title and its commit's message |
| `branch` | `changeset-release/<branch>` | The pull request's branch |
| `working-directory` | `.` | The jpm project's folder |
| `github-token` | `github.token` | The token that pushes (the version branch and the tags) and opens the pull request. With the default token, CI on the pull request [waits for approval](#run-ci-on-the-version-pull-request). The action pushes with it, not with the credentials `actions/checkout` stored, so checkout needs no `token` |
| `app-client-id`, `app-private-key` | | The client ID and private key of a [GitHub App](#with-a-github-app-recommended) to use instead of `github-token` for the version branch and pull request |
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
