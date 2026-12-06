#!/usr/bin/env bash
# Keeps a "Version <version>" pull request with the changes `jpm changeset version` makes; once it is merged
# and no changesets are left, tags what has no tag yet with `jpm changeset publish`, pushes the new tags and
# creates a GitHub release for each. It publishes with jpm publish first when `publish` is true, or when it is
# left out and jpm publish is installed; otherwise it only tags (--tag-only).
set -euo pipefail

base="$(git rev-parse --abbrev-ref HEAD)"
if [ "$base" = HEAD ]; then base="${GITHUB_REF_NAME:?the checkout has no branch; run on a push to a branch}"; fi
branch="${INPUT_BRANCH:-changeset-release/$base}"
dry="${INPUT_DRY_RUN:-false}"
out="${GITHUB_OUTPUT:-/dev/null}"

command -v jpm >/dev/null || { echo "::error::jpm is not on PATH, although the action installs it when it is missing"; exit 1; }
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo "::error::not in a git repository; check out the repository first"; exit 1; }

# with a GitHub App, commits and tags are by its bot user
if [ -n "${APP_SLUG:-}" ] && ! git config user.name >/dev/null && ! git config user.email >/dev/null; then
  if id="$(gh api "users/$APP_SLUG%5Bbot%5D" --jq .id 2>/dev/null)" && [ -n "$id" ]; then
    git config user.name "$APP_SLUG[bot]"
    git config user.email "$id+$APP_SLUG[bot]@users.noreply.github.com"
  fi
fi
git config user.name >/dev/null || git config user.name "github-actions[bot]"
git config user.email >/dev/null || git config user.email "41898282+github-actions[bot]@users.noreply.github.com"

# pushes with github-token, not with the credentials actions/checkout stored: CI on a pull
# request pushed with github.token waits for approval, although github-token is another token.
# An empty http.<server>/.extraheader drops the header checkout set; the next one sends github-token.
# The header is masked whenever GH_TOKEN is set, not in git_remote: its output is read, so it prints only git's.
mask_token() {
  if [ -n "${GH_TOKEN:-}" ] && [ -n "${GITHUB_REPOSITORY:-}" ]; then
    echo "::add-mask::$(printf 'x-access-token:%s' "$GH_TOKEN" | base64 | tr -d '\n')"
  fi
}
mask_token

git_remote() {
  if [ -n "${GH_TOKEN:-}" ] && [ -n "${GITHUB_REPOSITORY:-}" ]; then
    local server="${GITHUB_SERVER_URL:-https://github.com}"
    local auth
    auth="$(printf 'x-access-token:%s' "$GH_TOKEN" | base64 | tr -d '\n')"
    git -c "http.$server/.extraheader=" -c "http.$server/.extraheader=AUTHORIZATION: basic $auth" "$@"
  else
    git "$@"
  fi
}

push() {
  git_remote push "$@"
}

git checkout -q -B "$branch"
trap 'git checkout -q "$base" 2>/dev/null || true' EXIT
jpm changeset version
if [ -z "$(git status --porcelain -- . ':(exclude).changeset')" ]; then
  if [ -n "$(git status --porcelain)" ]; then
    echo "The pending changesets release nothing (they are empty): no version pull request; they stay until a release."
    git reset -q --hard
    git clean -fdq -- .changeset
  else
    echo "No changesets to release."
  fi
  git checkout -q "$base"
  git branch -q -D "$branch"
  if help="$(jpm publish --help 2>&1)"; then
    installed=true
  elif printf '%s' "$help" | grep -Eq 'Unknown command "publish"|which is not installed'; then
    installed=false
  else
    echo "::error::could not tell whether jpm publish is installed: $help"
    exit 1
  fi
  case "${INPUT_PUBLISH:-}" in
    "") publish="$installed" ;;
    true)
      if [ "$installed" = false ]; then
        echo "::error::publish is true, but nothing provides jpm publish; add maven-publish or mc-publish, e.g. \`jpm add maven-publish\`"
        exit 1
      fi
      publish=true
      ;;
    false) publish=false ;;
    *)
      echo "::error::publish must be true, false or left out, not \"$INPUT_PUBLISH\""
      exit 1
      ;;
  esac
  if [ "$publish" = "true" ]; then
    echo "Publishing with jpm publish, then tagging."
    # shellcheck disable=SC2206
    args=(${INPUT_PUBLISH_ARGS:-})
  else
    echo "Tagging without jpm publish ($([ "$installed" = true ] && echo "publish is false" || echo "it is not installed"))."
    args=(--tag-only)
  fi
  before="$(git tag -l | sort)"
  jpm changeset publish "${args[@]}"
  tags="$(comm -13 <(printf '%s\n' "$before") <(git tag -l | sort) | tr '\n' ' ' | sed 's/ *$//')"
  echo "tags=$tags" >> "$out"
  if [ -z "$tags" ]; then
    echo "published=false" >> "$out"
    exit 0
  fi
  echo "published=true" >> "$out"
  if [ "$dry" = "true" ]; then
    echo "Dry run: tagged $tags; nothing is pushed and no release is created."
    exit 0
  fi
  # jpm publish may have made a tag already, at the same commit: mc-publish's GitHub releases create the tag with
  # the release, before jpm changeset publish tags. That one stays; a tag at another commit is an error.
  refs=()
  for t in $tags; do
    remote="$(git_remote ls-remote --tags origin "refs/tags/$t" "refs/tags/$t^{}" | tail -n1 | cut -f1)"
    if [ -z "$remote" ]; then
      refs+=("refs/tags/$t")
    elif [ "$remote" != "$(git rev-parse "$t^{commit}")" ]; then
      echo "::error::the tag $t exists on origin at $remote, not at the released commit $(git rev-parse "$t^{commit}")"
      exit 1
    else
      echo "The tag $t exists on origin already, at the released commit"
    fi
  done
  if [ ${#refs[@]} -gt 0 ]; then
    push -q origin "${refs[@]}"
  fi
  echo "Pushed $tags"
  if [ "${INPUT_GITHUB_RELEASE:-true}" = "true" ]; then
    for t in $tags; do
      name="$(git tag -l "$t" --format='%(contents:subject)')"
      notes="$(git tag -l "$t" --format='%(contents:body)')"
      pre=()
      case "${t##*@}" in *-*) pre=(--prerelease) ;; esac
      if gh release view "$t" >/dev/null 2>&1; then
        gh release edit "$t" --title "${name:-$t}" --notes "${notes:-$t}" "${pre[@]}" >/dev/null
        echo "Added the changelog to the release $t"
      else
        gh release create "$t" --verify-tag --title "${name:-$t}" --notes "${notes:-$t}" "${pre[@]}" >/dev/null
        echo "Released $t"
      fi
    done
  fi
  exit 0
fi

# the default title names the version `jpm changeset version` wrote (the first "version" in project.jsonc)
version="$(sed -nE 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' project.jsonc 2>/dev/null | head -n1)"
title="${INPUT_TITLE:-${version:+Version $version}}"
title="${title:-Version packages}"
git add -A
git commit -q -m "$title"

# The released modules' new changelog entries, as Markdown. Each change names the commit that added its changeset and
# that commit's author; a shallow clone does not know the commit, so there the changes are listed without it.
changelog() {
  local tmp f sha login link thanks i shallow
  local web="${GITHUB_SERVER_URL:-https://github.com}"
  local repo="${GITHUB_REPOSITORY:-}"
  local sets=() logs=()
  tmp="$(mktemp -d)"
  mkdir "$tmp/changesets"
  : > "$tmp/commits"
  : > "$tmp/names"
  shallow="$(git rev-parse --is-shallow-repository)"
  while IFS= read -r f; do
    case "${f##*/}" in [Rr][Ee][Aa][Dd][Mm][Ee].md) continue ;; *.md) ;; *) continue ;; esac
    i="$tmp/changesets/${f##*/}"
    git show "HEAD~1:./$f" > "$i"
    sets+=("$i")
    link="" thanks="" sha=""
    if [ "$shallow" = false ]; then sha="$(git log --diff-filter=A -1 --format=%H HEAD~1 -- "$f")"; fi
    if [ -n "$sha" ]; then
      link="${sha:0:7}"
      if [ -n "$repo" ]; then
        link="[\`$link\`]($web/$repo/commit/$sha)"
        if login="$(gh api "repos/$repo/commits/$sha" --jq '.author.login // empty' 2>/dev/null)" && [ -n "$login" ]; then
          thanks="Thanks [@$login]($web/${login%"[bot]"})!"
          case "$login" in *"[bot]") thanks="Thanks [@$login]($web/apps/${login%"[bot]"})!" ;; esac
        fi
      fi
    fi
    printf '%s\t%s\t%s\n' "$i" "$link" "$thanks" >> "$tmp/commits"
  done < <(git -c core.quotePath=false ls-tree --name-only HEAD~1 .changeset/ | LC_ALL=C sort)
  while IFS= read -r f; do
    logs+=("./$f")
    printf './%s\t%s\n' "$f" "$(sed -nE 's/^[[:space:]{]*"name"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' "$(dirname "$f")/project.jsonc" 2>/dev/null | head -n1)" >> "$tmp/names"
  done < <(git -c core.quotePath=false diff --relative --diff-filter=AM --name-only HEAD~1 HEAD -- CHANGELOG.md '**/CHANGELOG.md')
  if [ "${#logs[@]}" -gt 0 ]; then
    awk "$@" -f "$(dirname "${BASH_SOURCE[0]}")/changelog.awk" kind=commits "$tmp/commits" kind=changesets "${sets[@]}" \
      kind=names "$tmp/names" kind=changelogs "${logs[@]}"
  fi
  rm -rf "$tmp"
}

intro="This pull request was opened by [changeset-action](https://github.com/java-package-manager/changeset-action). When you're ready to do a release, merge it, and the versions below are released automatically. If you're not ready yet, that's fine: whenever you add more changesets to \`$base\`, this pull request is updated."
body="$intro

# Releases

$(changelog)"
# GitHub allows 65536 characters
if [ "${#body}" -gt 60000 ]; then
  body="$intro

# Releases

The changelog is too long for a pull request description; see the changed CHANGELOG.md files.

$(changelog -v brief=1)"
fi

if [ "$dry" = "true" ]; then
  echo "Dry run: committed \"$title\" on $branch; nothing is pushed. The pull request's description:"
  printf '%s\n' "$body"
  git log --oneline -1
  exit 0
fi

# the app makes only the pull request: tags and releases made with it would start the workflows that run on them
if [ -n "${APP_TOKEN:-}" ]; then export GH_TOKEN="$APP_TOKEN"; mask_token; fi
push -q --force origin "$branch"
number="$(gh pr list --head "$branch" --base "$base" --state open --json number --jq '.[0].number // empty')"
if [ -n "$number" ]; then
  gh pr edit "$number" --title "$title" --body-file - <<< "$body" >/dev/null
  echo "Updated #$number"
else
  gh pr create --head "$branch" --base "$base" --title "$title" --body-file - <<< "$body" >/dev/null
  number="$(gh pr list --head "$branch" --base "$base" --state open --json number --jq '.[0].number')"
  echo "Opened #$number"
fi
echo "pull-request=$number" >> "$out"
git checkout -q "$base"
