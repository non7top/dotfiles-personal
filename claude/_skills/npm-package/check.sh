#!/usr/bin/env bash
# Read-only audit of npm packages. Usage: check.sh [repo-path...]
set -u
[ $# -eq 0 ] && set -- .
bad=0

for repo in "$@"; do
  pkg="$repo/package.json"
  [ -f "$pkg" ] || continue
  [ "$(jq -r '.private // false' "$pkg")" = "true" ] && continue
  name="${repo##*/}"
  gap() { echo "$name: $1"; bad=1; }
  has() { jq -e "$1" "$pkg" > /dev/null 2>&1; }

  for field in name version license description; do
    has ".$field | strings | length > 0" || gap "package.json has no $field"
  done
  has '.repository | if type == "string" then length > 0 elif type == "object" then (.url | strings | length > 0) else false end' || gap "package.json has no repository"
  has '.files | arrays | length > 0' || gap "no files whitelist, the tarball ships everything not ignored"
  has '.engines.node | strings' || gap "no engines.node"
  has '.exports or .main' || gap "no exports or main"
  has '(.types or .typings) or (.exports | tostring | test("types"))' || gap "no type declarations entry"
  has '.scripts.prepublishOnly | strings' || gap "no prepublishOnly (build and test before a hand publish)"
  has '.publishConfig.access == "public"' || gap "publishConfig.access is not public"

  grep -qE '^pack/?$' "$repo/.gitignore" 2>/dev/null || gap ".gitignore does not list pack/"
  [ -f "$repo/release-please-config.json" ] || gap "no release-please-config.json"

  shopt -s nullglob
  for f in "$repo"/.github/workflows/*.yml "$repo"/.github/workflows/*.yaml; do
    grep -qE 'npm publish' "$f" || continue
    wf="$name: ${f##*/}"
    wgap() { echo "$wf: $1"; bad=1; }

    grep -qE 'id-token: *write' "$f" || wgap "missing id-token: write"
    grep -qE '^ +environment: *npm$' "$f" || wgap "no environment: npm on the publish job"
    grep -qE 'NPM_TOKEN|NODE_AUTH_TOKEN' "$f" && wgap "uses an npm token; use trusted publishing"
    grep -qE 'registry-url:' "$f" || wgap "setup-node without registry-url"
    grep -qE 'npm publish +"?(\$TARBALL|\./|\$\{?[A-Za-z_]*TARBALL)' "$f" || wgap "npm publish does not take a packed tarball (./path.tgz or \$TARBALL)"
    if grep -qE 'npm publish +"?\$\{?TARBALL' "$f"; then
      grep -qE 'TARBALL=\./' "$f" || wgap "TARBALL does not start with ./, so npm reads it as a GitHub owner/repo"
    fi
    grep -qE 'npm publish .*--provenance( |$)' "$f" || wgap "npm publish without --provenance"
    grep -qE 'workflow_dispatch' "$f" || wgap "no workflow_dispatch to backfill a release"
    grep -qE 'uses: [^ ]+@(main|master|latest)$' "$f" && wgap "an action is pinned to a branch"
  done

  # A pin that does not exist fails in "Set up job", before any step; actionlint does not look.
  if command -v gh > /dev/null 2>&1; then
    for f in "$repo"/.github/workflows/*.yml "$repo"/.github/workflows/*.yaml; do
      [ -f "$f" ] || continue
      for u in $(grep -hoE 'uses: [A-Za-z0-9_-]+/[A-Za-z0-9_.-]+(/[A-Za-z0-9_./-]+)?@[A-Za-z0-9_.-]+' "$f" | sed 's/^uses: //' | sort -u); do
        ref="${u##*@}"
        [[ "$ref" =~ ^[0-9a-f]{40}$ ]] && continue
        slug=$(echo "${u%@*}" | cut -d/ -f1,2)
        gh api "repos/$slug/git/ref/tags/$ref" > /dev/null 2>&1 && continue
        gh api "repos/$slug/git/ref/heads/$ref" > /dev/null 2>&1 && continue
        echo "$name: ${f##*/}: $u does not resolve to a tag or branch"; bad=1
      done
    done
  fi
  shopt -u nullglob
done

[ "$bad" -eq 0 ] && echo complete
exit "$bad"
