# Writes the changelog of a version pull request: a section for each released module with changes, the largest bump
# first. Modules released without changes, such as those that only share a version with others, are left out.
# Input, in this order (each file's kind is set by a `kind=` argument before it):
#   commits    a line per changeset: its file, then the commit that added it (as Markdown) and its author ("Thanks ..."),
#              separated by tabs
#   changesets the changeset files
#   names      a line per CHANGELOG.md: its file, then the module's name, separated by a tab
#   changelogs the CHANGELOG.md files; the entry at the top of each is the new one
# Blank lines within a change count as equal with and without spaces: jpm-changeset up to 0.10.1 indents them.
# With -v brief=1, it lists only those modules, without their changes.

function trim(s) { sub(/^[ \t\n]+/, "", s); sub(/[ \t\n]+$/, "", s); return s }

function end_changeset(   i, n, lines, text) {
  if (cs == "") return
  text = trim(summary)
  n = split(text, lines, "\n")
  text = lines[1]
  for (i = 2; i <= n; i++) text = text "\n" (lines[i] ~ /^[ \t]*$/ ? "" : "  " lines[i])
  for (i = 1; i <= modules; i++) queue[module[i], text, ++queued[module[i], text]] = cs
  cs = ""; summary = ""; modules = 0
}

# one finished bullet of a changelog entry
function end_bullet(   key, c, prefix) {
  if (bullet == "") return
  bullet = trim(bullet)
  key = name[log_file] SUBSEP bullet
  if (taken[key] < queued[key]) {
    c = queue[key, ++taken[key]]
    used[c] = 1
    prefix = commit[c]
    if (thanks[c] != "") prefix = prefix " " thanks[c]
    if (prefix != "") bullet = prefix " - " bullet
  }
  text_of[logs, ++items[logs]] = "- " bullet
  bullet = ""
}

# "Updated dependencies: a@1.0.1, b@2.0.0" as a list, with the commits that changed them
function dependencies(line,   n, i, deps, dep, commits, seen, c, k, j, out) {
  n = split(substr(line, length("- Updated dependencies: ") + 1), deps, ", ")
  for (i = 1; i <= n; i++) {
    out = out "\n  - " deps[i]
    dep = deps[i]
    sub(/@[^@]*$/, "", dep)
    for (k = 1; k <= total; k++) {
      c = order[k]
      if (used[c] && releases[c, dep] && commit[c] != "" && !(commit[c] in seen)) {
        seen[commit[c]] = 1
        commits = commits (commits == "" ? "" : ", ") commit[c]
      }
    }
  }
  return "- Updated dependencies" (commits == "" ? "" : " [" commits "]") ":" out
}

{ sub(/\r$/, "") }

kind == "commits" { split($0, f, "\t"); order[++total] = f[1]; commit[f[1]] = f[2]; thanks[f[1]] = f[3]; next }
kind == "names" { split($0, f, "\t"); name[f[1]] = f[2]; next }

kind == "changesets" {
  if (FNR == 1) { end_changeset(); cs = FILENAME; front = 1; next }
  if (front && /^---/) { front = 0; next }
  if (front) {
    if (!/:/) next
    m = $0
    sub(/:[^:]*$/, "", m)
    m = trim(m)
    if (m ~ /^".*"$/ || m ~ /^'.*'$/) m = substr(m, 2, length(m) - 2)
    if (!((cs, m) in releases)) module[++modules] = m
    releases[cs, m] = 1
    next
  }
  summary = summary $0 "\n"
  next
}

kind == "changelogs" {
  if (FNR == 1) { end_changeset(); end_bullet(); logs++; log_file = FILENAME; file[logs] = FILENAME; rank[logs] = 4; state = 0 }
  if (state == 2) next
  if (state == 0) {
    if (/^# / && name[log_file] == "") name[log_file] = substr($0, 3)
    if (/^## /) { version[logs] = substr($0, 4); state = 1 }
    next
  }
  if (/^## /) { end_bullet(); state = 2; next }
  if (/^### /) {
    end_bullet()
    r = /^### Major/ ? 1 : /^### Minor/ ? 2 : /^### Patch/ ? 3 : 4
    if (r < rank[logs]) rank[logs] = r
    text_of[logs, ++items[logs]] = $0
  } else if (/^- /) { end_bullet(); bullet = substr($0, 3) }
  else if (bullet != "") bullet = bullet "\n" (/^[ \t]+$/ ? "" : $0)
}

END {
  end_bullet()
  for (r = 1; r <= 4; r++) for (l = 1; l <= logs; l++) {
    if (rank[l] != r || version[l] == "" || !items[l]) continue
    released = name[file[l]] "@" version[l]
    if (brief) { print "- " released; continue }
    print "## " released "\n"
    for (i = 1; i <= items[l]; i++) {
      t = text_of[l, i]
      print (t ~ /^- Updated dependencies: / ? dependencies(t) : t) "\n"
    }
  }
}
