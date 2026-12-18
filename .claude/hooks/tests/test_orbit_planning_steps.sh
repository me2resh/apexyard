#!/bin/bash
# Each planning skill names the ORBIT step and says nothing changes when it is off.
set -u
src=$(cd "$(dirname "$0")/../../.." && pwd)
fail=0
for s in idea validate-idea plan-initiative write-spec roadmap; do
  f="$src/.claude/skills/$s/SKILL.md"
  grep -q 'orbit.default_planning' "$f" || { echo "FAIL: $s lacks the setting"; fail=1; continue; }
  grep -q '/orbit plan\|/orbit slice\|progress of each ORBIT outcome from the latest snapshot' "$f" || { echo "FAIL: $s lacks the ORBIT step"; fail=1; continue; }
  grep -q 'default planning is off, this step does not apply and nothing changes' "$f" || { echo "FAIL: $s lacks the off statement"; fail=1; continue; }
  echo "PASS: $s"
done
exit $fail
