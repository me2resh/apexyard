#!/usr/bin/env bash
# Warn only. Use the local pin without fetching or writing repository files.
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P) || exit 0
# Local copies use the portfolio pin and have no remote.
layout=""
if [ -r "$root/.claude/hooks/_lib-read-config.sh" ]; then
  # shellcheck source=/dev/null
  . "$root/.claude/hooks/_lib-read-config.sh"
  _CONFIG_ROOT_CACHE=$root
  _CONFIG_ROOT_CACHE_SET=1
  layout=$(config_get '.install.layout // empty' 2>/dev/null)
fi
if [ "$layout" = local-copy ] \
  || grep -Eq '"layout"[[:space:]]*:[[:space:]]*"local-copy"' "$root/.claude/project-config.json" 2>/dev/null; then
  if [ "$layout" != local-copy ]; then
    echo "WARN: cannot read install.layout. Fix $root/.claude/project-config.json and its config reader."
  fi
  remotes=$(git -C "$root" remote 2>/dev/null) || remotes=unknown
  if [ -n "$remotes" ]; then
    echo "WARN: local copy $root has git remotes. Run git -C $root remote remove $(printf '%s\n' "$remotes" | head -1)."
  fi
  [ -z "${GH_REPO+x}" ] || echo 'WARN: GH_REPO is set. Unset GH_REPO.'
  if [ ! -r "$root/.claude/hooks/_lib-portfolio-paths.sh" ]; then
    echo "WARN: restore $root/.claude/hooks/_lib-portfolio-paths.sh to read the portfolio pin."
  else
    # shellcheck source=/dev/null
    . "$root/.claude/hooks/_lib-portfolio-paths.sh"
    _PORTFOLIO_ROOT_CACHE=$root
    registry=$(portfolio_registry 2>/dev/null)
    pin_file="$(dirname "$registry")/apexyard-portfolio.yaml"
    if [ -f "$pin_file" ]; then
      pin=$(sed -n 's/^framework_version: *\([^ #]*\) *$/\1/p' "$pin_file")
      version=$(cat "$root/.claude/framework-version" 2>/dev/null)
      if [ "$pin" != "$version" ]; then
        echo "WARN: $root/.claude/framework-version ($version) differs from $pin_file ($pin). Run apexyard update."
      fi
    fi
  fi
fi
# A clone of the framework source itself (origin is the framework repo) has
# no pin. It is not a team's copy, so it gets no notice; contributors would
# see it every session. A team's ops fork without a pin still gets the warning.
if [ ! -f "$root/.claude/framework-version" ]; then
  origin=$(git -C "$root" remote get-url origin 2>/dev/null || true)
  case "$origin" in
    *[:/]me2resh/apexyard|*[:/]me2resh/apexyard.git) exit 0 ;;
  esac
fi
if ! bash "$root/bin/update-files.sh" --drift --repo "$root" >/dev/null 2>&1; then
  echo 'WARN: framework drift or unavailable pin; run apexyard doctor --drift.'
fi
exit 0
