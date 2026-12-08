#!/usr/bin/env bash
# D1 release versions. A candidate precedes its final release.
version_valid() {
  [[ $1 =~ ^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-rc\.(0|[1-9][0-9]*))?$ ]]
}
version_core() {
  version_valid "$1" || return 2
  printf '%s\n' "${1%%-rc.*}"
}
# Sort numeric fields separately. The final-release field follows every RC.
version_sort() {
  local v core rc final records=''
  while IFS= read -r v; do
    version_valid "$v" || return 2
    core=${v#v}; core=${core%%-rc.*}
    rc=0 final=1
    case "$v" in *-rc.*) rc=${v##*-rc.}; final=0 ;; esac
    records="${records}${core//./ } $final $rc $v"$'\n'
  done
  [ -n "$records" ] || return 0
  printf '%s' "$records" | LC_ALL=C sort -k1,1n -k2,2n -k3,3n -k4,4n -k5,5n | awk '{print $6}'
}
version_gt() {
  version_valid "$1" && version_valid "$2" || return 2
  [ "$1" != "$2" ] || return 1
  [ "$(printf '%s\n%s\n' "$1" "$2" | version_sort | tail -1)" = "$1" ]
}
