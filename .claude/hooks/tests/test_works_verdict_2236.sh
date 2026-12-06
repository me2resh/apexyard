#!/bin/bash
# Works verdict evidence cases for #2236 / AgDR-0335.
# shellcheck source=/dev/null
. "$(dirname "$0")/_test-session-isolation.sh"
export WORKS_TEST_GROUP=evidence
# shellcheck source=/dev/null
. "$(dirname "$0")/_works-verdict-fixture.sh"
