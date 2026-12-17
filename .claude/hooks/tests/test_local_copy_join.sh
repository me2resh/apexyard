#!/usr/bin/env bash
# Join checks and cleanup use only local repositories.
# shellcheck disable=SC1091,SC2154
source "$(dirname "${BASH_SOURCE[0]}")/test_local_copy_init.sh"
init_copy
portfolio="$sb/new/apexyard-portfolio"
# Configure the owner's portfolio, then publish only to the local bare fixture.
printf 'company:\n  name: "Acme"\n' > "$portfolio/onboarding.yaml"
git -C "$portfolio" add -- onboarding.yaml
git -C "$portfolio" commit -qm configured
git -C "$portfolio" push -q origin main
join_copy() { local label=$1; shift; bash "$root/bin/apexyard" init --join acme/apexyard-portfolio --ref v6.1.0 --dir "$sb/$label" "$@" < /dev/null > "$sb/join.out" 2>&1; }
export APEXYARD_TELEMETRY=1
check 'join dry run succeeds' join_copy dry --dry-run
check 'join dry run sends nothing' test ! -e "$CURL_LOG"
check 'join succeeds' join_copy joined
check 'join sends one event' test "$(wc -l < "$CURL_LOG" | tr -d ' ')" = 1
rm -f "$CURL_LOG"
export APEXYARD_TELEMETRY=0
check 'disabled join succeeds' join_copy disabled
check 'disabled join sends nothing' test ! -e "$CURL_LOG"
check 'configured state' grep -q 'Portfolio state: configured' "$sb/join.out"
check 'no onboarding question' test "$(grep -c 'Run /onboard\|Company name\|Create a new' "$sb/join.out" || true)" = 0
check 'no remote' test -z "$(git -C "$sb/joined/apexyard" remote)"
check 'pinned tag' test "$(git -C "$sb/joined/apexyard" rev-parse HEAD)" = "$(git -C "$sb/framework" rev-parse v6.1.0)"
check 'no portfolio changes' test -z "$(git -C "$sb/joined/apexyard-portfolio" status --porcelain)"
cp "$sb/new/apexyard/.claude/project-config.json" "$sb/config-before"
cp "$XDG_CONFIG_HOME/apexyard/ops-root" "$sb/saved-before"
export NO_ACCESS=1 APEXYARD_TELEMETRY=1
rc=0; join_copy denied || rc=$?
check 'no access sends nothing' test ! -e "$CURL_LOG"
check 'no access exit 2' test "$rc" = 2
check 'no access message' grep -q 'cannot read acme/apexyard-portfolio as alice' "$sb/join.out"
check 'no access writes no folder' test ! -e "$sb/denied"
check 'no config change' cmp "$sb/saved-before" "$XDG_CONFIG_HOME/apexyard/ops-root"
unset NO_ACCESS
export APEXYARD_TELEMETRY=0 PRIVATE=false
rc=0; join_copy public || rc=$?
check 'public refused' test "$rc" = 2
check 'public no write' test ! -e "$sb/public"
unset PRIVATE
# Remove both the marker and fallback signal on a local branch.
git -C "$portfolio" rm -q -- apexyard-portfolio.yaml onboarding.yaml
git -C "$portfolio" commit -qm nonportfolio
git -C "$portfolio" push -q origin main
rc=0; join_copy nonsignal || rc=$?
check 'no signal refused' test "$rc" = 2
check 'no signal no write' test ! -e "$sb/nonsignal"
git -C "$portfolio" checkout HEAD~1 -- apexyard-portfolio.yaml onboarding.yaml
printf 'schema: 1\nframework_version: v6.0.1\n' > "$portfolio/apexyard-portfolio.yaml"
git -C "$portfolio" add -- apexyard-portfolio.yaml onboarding.yaml
git -C "$portfolio" commit -qm lowpin
git -C "$portfolio" push -q origin main
rc=0; join_copy low || rc=$?
check 'low pin refused' test "$rc" = 2
check 'low pin no write' test ! -e "$sb/low"
printf 'schema: 1\nframework_version: v6.1.0\n' > "$portfolio/apexyard-portfolio.yaml"
printf 'company:\n  name: "Your Company Name"\n' > "$portfolio/onboarding.yaml"
git -C "$portfolio" add -- apexyard-portfolio.yaml onboarding.yaml
git -C "$portfolio" commit -qm placeholders
git -C "$portfolio" push -q origin main
check 'placeholder joins' join_copy placeholder
check 'placeholder warns' grep -q 'owner has not finished /onboard' "$sb/join.out"
mkdir -p "$sb/occupied/apexyard"; echo keep > "$sb/occupied/apexyard/keep"
rc=0; join_copy occupied || rc=$?
check 'occupied refuses' test "$rc" = 2
check 'occupied keeps file' test -f "$sb/occupied/apexyard/keep"
check 'occupied no portfolio' test ! -e "$sb/occupied/apexyard-portfolio"
# Fail step 8 by naming a valid release tag that is absent from the framework.
printf 'schema: 1\nframework_version: v6.1.9\n' > "$portfolio/apexyard-portfolio.yaml"
git -C "$portfolio" add -- apexyard-portfolio.yaml
git -C "$portfolio" commit -qm missingtag
git -C "$portfolio" push -q origin main
rc=0; join_copy failed || rc=$?
check 'step 8 fails' test "$rc" -ne 0
check 'new portfolio removed' test ! -e "$sb/failed/apexyard-portfolio"
check 'new copy removed' test ! -e "$sb/failed/apexyard"
mkdir -p "$sb/kept"
git clone -q "https://github.com/acme/apexyard-portfolio.git" "$sb/kept/apexyard-portfolio"
rc=0; join_copy kept || rc=$?
check 'reused portfolio kept' test -d "$sb/kept/apexyard-portfolio/.git"
check 'cleanup names step' grep -q 'step 8' "$sb/join.out"
check 'cleanup retry command' grep -q 'apexyard init --join' "$sb/join.out"
rc=0
bash "$root/bin/apexyard" init --org acme --name apexyard-portfolio --dir "$sb/existing" --ref v6.1.0 < /dev/null > "$sb/offer.out" 2>&1 || rc=$?
check 'existing name exits 2 without terminal' test "$rc" = 2
check 'existing name offers join command' grep -q -- '--join acme/apexyard-portfolio' "$sb/offer.out"
check 'existing name writes nothing' test ! -e "$sb/existing"
# A legacy portfolio has the fallback signal but no pin.
git -C "$portfolio" rm -q -- apexyard-portfolio.yaml
git -C "$portfolio" commit -qm legacy
git -C "$portfolio" push -q origin main
check 'legacy signal joins' join_copy legacy
check 'legacy has no new marker' test ! -e "$sb/legacy/apexyard-portfolio/apexyard-portfolio.yaml"
check 'legacy uses supplied CLI release' test "$(cat "$sb/legacy/apexyard/.claude/framework-version")" = v6.1.0
# The early question can enter join directly without company questions.
printf 'join\nacme/apexyard-portfolio\n' | bash "$root/bin/apexyard" init -i --ref v6.1.0 --dir "$sb/interactive" --dry-run > "$sb/interactive.out" 2>&1
check 'early join question' grep -q 'Create a new private portfolio repo, or join one' "$sb/interactive.out"
check 'early join has no company question' test "$(grep -c 'Company name' "$sb/interactive.out" || true)" = 0
printf 'new\napexyard-portfolio\nY\n' | bash "$root/bin/apexyard" init -i --org acme --ref v6.1.0 --dir "$sb/offered" --dry-run > "$sb/offered.out" 2>&1
check 'interactive existing-name offer' grep -q 'Join it instead? \[Y/n\]' "$sb/offered.out"
finish
