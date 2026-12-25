#!/bin/bash
# _lib-registry-examples.sh - find the shipped example projects in a registry.
# me2resh/apexyard#2325 / AgDR-0350
#
# Older versions of `apexyard init` copied apexyard.projects.yaml.example as
# the real project list. An entry is an example only when each of its lines is
# equal to an entry that a release shipped. One changed line makes it real.
#
# Public functions:
#   registry_shipped_examples            Print each example that a release shipped.
#   registry_example_names <file>        Print the names of the examples in <file>.
#   registry_without_examples <file>     Print <file> without the examples.
#   registry_projects                    Parse the registry without the examples.
#   registry_remove_examples <file>      Remove the examples from <file>.
#
# Bash 3.2 and BSD awk compatible.

# The text of each entry in each version of apexyard.projects.yaml.example.
# A change to the example file adds an entry here and removes none, because an
# older portfolio still holds the older text. A test compares the two files.
registry_shipped_examples() {
  cat <<'EXAMPLES'
- name: example-app
  repo: your-org/example-app
  workspace: workspace/example-app
  docs: projects/example-app
  status: active
  tier: P0
  roles:
    - tech-lead
    - backend-engineer
    - frontend-engineer
    - qa-engineer
  tags:
    - customer-facing
    - revenue
  ticket_prefix: GH
- name: billing-api
  repo: your-org/billing-api
  workspace: workspace/billing-api
  docs: projects/billing-api
  status: handover
  tier: P1
  roles:
    - tech-lead
    - backend-engineer
    - sre
    - security-auditor
  tags:
    - internal
    - inherited
  ticket_prefix: GH
- name: marketing-site
  repo: your-org/marketing-site
  # workspace omitted — skills will use GitHub-only data and mark git fields
  # as "(not cloned)" until you clone it locally.
  docs: projects/marketing-site
  status: active
  tier: P2
  roles:
    - frontend-engineer
    - ui-designer
  tags:
    - customer-facing
    - low-velocity
- name: marketing-site
  repo: your-org/marketing-site
  public: true
  # workspace omitted — skills will use GitHub-only data and mark git fields
  # as "(not cloned)" until you clone it locally.
  docs: projects/marketing-site
  status: active
  tier: P2
  roles:
    - frontend-engineer
    - ui-designer
  tags:
    - customer-facing
    - low-velocity
- name: data-pipeline
  repo: your-group/data-pipeline
  workspace: workspace/data-pipeline
  docs: projects/data-pipeline
  status: active
  tier: P1
  roles:
    - data-engineer
    - platform-engineer
  tracker:
    kind: custom
    id_pattern: "^#[0-9]+$"
    view_command: "glab issue view {id} -R {owner_repo} --output json"
- name: some-platform
  repos:
    - your-org/some-platform-backend
    - your-org/some-platform-gateway
    - your-org/some-platform-worker-a
    - your-org/some-platform-worker-b
  primary: your-org/some-platform-backend
  workspace: workspace/some-platform
  docs: projects/some-platform
  status: active
  tier: P1
  roles:
    - tech-lead
    - backend-engineer
    - platform-engineer
  tags:
    - customer-facing
- name: azure-boards-example
  repo: your-org/boards-app
  tracker:
    issue_kind: az
    review_kind: gh
    azure_organization: example-org
    azure_project: "Shop Platform"
    azure_work_item_type: Issue
EXAMPLES
}

# _registry_examples_awk <names|clean> <file>
# An entry starts at its dash and ends at its last line that is not a comment.
# Comments between two entries belong to neither, so they always stay.
_registry_examples_awk() {
  registry_shipped_examples | LC_ALL=C awk -v mode="$1" '
    function plain(s) { sub(/[ \t\r]+$/, "", s); return s }
    function lead(s) { match(s, /^ */); return RLENGTH }
    function empty(s) { return s ~ /^[ \t\r]*(#.*)?$/ }
    function add(key, s) { s = plain(s); return s == "" ? key : key "\n" s }
    NR == FNR {
      if ($0 ~ /^- / && key != "") { shipped[key] = 1; key = "" }
      key = add(key, $0)
      next
    }
    FNR == 1 { shipped[key] = 1 }
    { line[++n] = $0 }
    END {
      for (p = 1; p <= n; p++) if (line[p] ~ /^projects:[ \t\r]*(#.*)?$/) break
      total = 0; found = 0
      for (i = p + 1; i <= n; i++) if (!empty(line[i])) break
      if (i <= n && line[i] ~ /^ *- /) {
        dash = lead(line[i])
        while (i <= n && lead(line[i]) == dash && line[i] ~ /^ *- /) {
          last = i
          for (j = i + 1; j <= n; j++) {
            if (empty(line[j])) continue
            if (lead(line[j]) <= dash) break
            last = j
          }
          key = ""
          for (k = i; k <= last; k++) {
            # A comment can start left of the dash. Never cut its text.
            cut = lead(line[k]); if (cut > dash) cut = dash
            key = add(key, substr(line[k], cut + 1))
          }
          total++
          if (key in shipped) {
            found++
            name = plain(line[i]); sub(/^ *- name: */, "", name)
            if (mode == "names") print name
            for (k = i; k <= last; k++) gone[k] = 1
          }
          i = j
        }
      }
      if (mode == "names") exit
      # An empty block means null in YAML. Each reader expects a list.
      if (total > 0 && found == total) sub(/^projects:/, "projects: []", line[p])
      for (i = 1; i <= n; i++) if (!(i in gone)) print line[i]
    }
  ' - "$2"
}

registry_example_names() {
  [ -f "$1" ] || return 0
  _registry_examples_awk names "$1"
}

registry_without_examples() { _registry_examples_awk clean "$1"; }

# Parse the registry with the shared parser, but without the examples.
# The caller loads _lib-portfolio-paths.sh and _lib-multi-repo-trace.sh.
registry_projects() (
  registry=$(portfolio_registry) || exit 1
  [ -f "$registry" ] || exit 0
  if [ -n "$(registry_example_names "$registry")" ]; then
    copy=$(mktemp "${TMPDIR:-/tmp}/apexyard-registry.XXXXXX") || exit 1
    trap 'rm -f "$copy"' EXIT
    registry_without_examples "$registry" > "$copy" || exit 1
    # The parser reads the path from this function. The subshell limits it.
    # shellcheck disable=SC2329
    portfolio_registry() { printf '%s\n' "$copy"; }
  fi
  _mrt_parse_registry
)

# Say that the list is empty, and how to register the first project.
registry_no_project_text() {
  printf 'No project is registered yet.\nProject list: %s\n' "$1"
  printf 'Register one: apexyard handover <name> https://github.com/<owner>/<repo>\n'
}

# Replace the file in one step, so a reader never sees half of a list.
registry_remove_examples() (
  file=$1 hops=0
  # Keep a symlinked registry a symlink. Change the file that it names.
  while [ -L "$file" ]; do
    hops=$((hops + 1))
    [ "$hops" -le 16 ] || exit 1
    target=$(readlink "$file") || exit 1
    case "$target" in /*) file=$target ;; *) file="$(dirname "$file")/$target" ;; esac
  done
  [ -f "$file" ] && [ -w "$file" ] || exit 1
  before='' after=''
  trap 'rm -f "$before" "$after"' EXIT
  before=$(mktemp "$(dirname "$file")/.apexyard-registry.XXXXXX") || exit 1
  after=$(mktemp "$(dirname "$file")/.apexyard-registry.XXXXXX") || exit 1
  # cp -p keeps the file mode for the new file.
  cp -p "$file" "$before" && cp -p "$file" "$after" || exit 1
  registry_without_examples "$before" > "$after" && [ -s "$after" ] || exit 1
  # Stop when another program changed the file in the meantime.
  cmp -s "$file" "$before" || exit 1
  mv -f "$after" "$file"
)
