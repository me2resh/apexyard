#!/usr/bin/env bash
# The shared runner owns the recipe. Exercise its default file plan.
set -euo pipefail
root=$(cd "$(dirname "$0")/../../../.." && pwd)
bash "$root/.claude/skills/update/tests/test_default_path.sh"
bash "$root/.claude/skills/update/tests/test_one_update_path.sh"
# Keep the history escape hatch and explicit staging in the runner.
runner=$root/.claude/skills/update/scripts/update.sh
grep -Fq -- '--git-merge)        GIT_MERGE=1 ;;' "$runner"
# shellcheck disable=SC2016
grep -Fq -- 'git add -- "$p"' "$runner"
if grep -Eq 'git add (-A|\.)( |$)' "$runner"; then
  echo 'FAIL: bulk staging in update runner'; exit 1
fi
echo 'PASS: file plan, shared callers, history option, explicit staging'
