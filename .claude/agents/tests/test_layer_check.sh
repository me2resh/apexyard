#!/usr/bin/env bash
# Tests for me2resh/apexyard#2335 (AgDR-0352): the layer check, its two workflow steps, and one statement of the rule.
# Covers golden-paths/pipelines/scripts/layer-check.mjs, golden-paths/pipelines/scripts/layer-check.config.json,
# golden-paths/pipelines/code-quality.yml and golden-paths/pipelines/ci.yml.
set -u
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd) || exit 1
command -v node >/dev/null 2>&1 || { echo 'FAIL: node is not installed'; exit 1; }
node --test --test-reporter=spec "$here/layer-check.test.mjs"
