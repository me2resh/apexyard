#!/bin/bash
# Registry and forge evidence readers for AgDR-0335. No Rex marker changes.

# Read only candidate entries selected by the hook's text scan.
# yq is the existing registry parser dependency. Failure stays fail closed.
works_config() {
  local json
  if command -v yq >/dev/null 2>&1; then
    json=$(printf '%s\n' "$1" | yq eval -o=json '.' - 2>/dev/null) || return 1
  else
    json=$(printf '%s\n' "$1" | python3 -c 'import json,sys,yaml; json.dump(yaml.safe_load(sys.stdin),sys.stdout)' 2>/dev/null) || return 1
  fi
  printf '%s' "$json" | jq -ce --arg repo "$2" '
    def norm: ascii_downcase | sub("^[a-z][a-z0-9+.-]*://"; "")
      | sub("^git@[^:]+:"; "") | sub("/+$"; "") | sub("\\.git$"; "")
      | split("/") | .[-2:] | join("/");
    [(.projects // [])[] | select(([.repo // empty] + (.repos // [])) | any(norm == $repo))] as $p
    # No entry for this repo: the check is not required (AC8, design step 4).
    | if ($p|length) == 0 then {required: false, kind: "", forge: ""}
      elif ($p|length) > 1 then error("ambiguous project")
      else $p[0]
        | . as $project
        | (if .works_check == null then {} else .works_check end) as $w
        | if ($w|type) != "object" then error("invalid works_check") else $w end
        | {required: ((.required // false | tostring | ascii_downcase) as $r
            | ["true","yes","on"] | index($r) != null), kind: (.kind // ""),
           container: (.container // null), start: .start, ready: .ready, seed: (.seed // ""), env: (.env // []),
           ready_timeout_seconds: (.ready_timeout_seconds // 180),
           run_timeout_seconds: (.run_timeout_seconds // 1800),
           forge: (($project.tracker.review_kind // "")
             | if . == "" then ($project.tracker.kind // "") else . end)}
      end'
}

# Input is the single GraphQL response. Output is the latest trusted stamp.
# $3 is the app login, or empty for operator mode. $4 is a known Rex login.
works_latest_stamp() {
  jq -ce --arg head "$1" --arg mode "$2" --arg app "${3%\[bot\]}" --arg rex "${4:-}" '
    if .errors != null then error("GraphQL errors") else .data.repository.pullRequest end
    | . as $pr
    | if (.comments.nodes|type) != "array" or (.reviews.nodes|type) != "array"
        or (.comments.pageInfo.hasPreviousPage|type) != "boolean"
        or (.reviews.pageInfo.hasPreviousPage|type) != "boolean"
      then error("missing stamp lists") else . end
    | [(.comments, .reviews) | select(.pageInfo.hasPreviousPage)
        | if (.nodes|length) == 0 then error("empty truncated list")
          else [.nodes[].createdAt] | min end] as $cuts
    | [($pr.comments.nodes[] | . + {time: .createdAt}),
       ($pr.reviews.nodes[] | . + {time: .submittedAt})
       | select(.lastEditedAt == null and .author.login != null)
       | select(if $mode == "github_app" then
           .author.__typename == "Bot" and .author.login == $app
         else .authorAssociation as $a
           | (["OWNER","MEMBER","COLLABORATOR"] | index($a)) != null
             or ($rex != "" and .author.login == $rex) end)
       | select(.time != null and (.time as $t | all($cuts[]; $t >= .)))
       | . as $item | (.body // "" | split("\n")) as $lines
       | select($lines[0] == "## Pre-merge QA (Salim)")
       | select(([ $lines[] | scan("<!-- apexyard-works:") ] | length) == 1)
       | $lines[]
       | capture("^<!-- apexyard-works: sha=(?<sha>[0-9a-f]{40}) status=(?<status>WORKS|FAIL|INCOMPLETE)( kind=[a-z][a-z0-9-]*)?( reason=[a-z][a-z0-9-]*)? -->$")
       | select(.sha == $head)
       | . + {time: $item.time, author: $item.author.login, url: $item.url}]
    | sort_by(.time) | last // {status:"NONE"}'
}
