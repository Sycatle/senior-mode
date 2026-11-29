#!/usr/bin/env bash
# gh api for the git database, shared by the tests of the lease module (a stub `gh` on PATH, or called by one): refs
# (create-if-absent, fast-forward-only, matching-refs), commits, the empty tree. State in $GH_SERVER (refs/, obj/, log). The
# `Date` header is the server's clock: $GH_SERVER/now, else SENIOR_MODE_NOW, else the machine's. Locked: one request at a time.
set -u
[ "${1:-}" = api ] || { echo "gh stub: only api" >&2; exit 1; }
shift
method=GET include=0 input="" path="" jqf=""
declare -A f
parents=()
while [ $# -gt 0 ]; do
  case $1 in
    -X | --method) method=$2; shift ;;
    -i | --include) include=1 ;;
    --input) input=$2; shift ;;
    --jq | -q) jqf=$2; shift ;;
    -f | -F | --field | --raw-field)
      k=${2%%=*}; v=${2#*=}
      case $k in parents\[\]) parents+=("$v") ;; *) f[$k]=$v ;; esac
      shift ;;
    -H | --header) shift ;;
    -*) ;;
    *) path=$1 ;;
  esac
  shift
done
if [ -n "$input" ]; then
  body=$(cat)
  for k in ref sha message tree force; do v=$(jq -r --arg k "$k" '.[$k] // empty' <<<"$body"); [ -z "$v" ] || f[$k]=$v; done
  while IFS= read -r p; do [ -z "$p" ] || parents+=("$p"); done < <(jq -r '.parents[]? // empty' <<<"$body")
fi
exec 9>"$GH_SERVER/lock"
flock 9
now=$(cat "$GH_SERVER/now" 2>/dev/null || echo "${SENIOR_MODE_NOW:-$(date +%s)}")
echo "$method $path" >>"$GH_SERVER/log"
reply() { # status json
  if [ "$include" = 1 ]; then
    printf 'HTTP/2.0 %s\r\nDate: %s\r\nContent-Type: application/json\r\n\r\n' "$1" "$(LC_ALL=C date -u -d "@$now" '+%a, %d %b %Y %H:%M:%S GMT')"
  fi
  if [ -n "$jqf" ]; then jq -r "$jqf" <<<"$2"; else printf '%s\n' "$2"; fi
  [ "${1%% *}" -lt 400 ] || { [ "$include" = 1 ] || echo "gh: $(jq -r .message <<<"$2") (HTTP ${1%% *})" >&2; exit 1; }
  exit 0
}
refkey() { printf '%s' "$1" | tr '/' '_'; }
is_ancestor() { # ancestor descendant
  local c=$2
  while [ -n "$c" ]; do
    [ "$c" != "$1" ] || return 0
    c=$(jq -r '.parents[0].sha // empty' "$GH_SERVER/obj/$c")
  done
  return 1
}
case "$method $path" in
  "POST repos/"*/git/trees) reply "201 Created" '{"sha":"4b825dc642cb6eb9a060e54bf8d69288fbee4904"}' ;;
  "POST repos/"*/git/commits)
    sha=$(printf '%s' "${f[message]:-}${parents[*]:-}$now$RANDOM$RANDOM" | sha1sum | cut -d' ' -f1)
    jq -n --arg s "$sha" --arg m "${f[message]:-}" --arg t "${f[tree]:-}" '$ARGS.positional as $p | {sha: $s, message: $m, tree: {sha: $t}, parents: [$p[] | {sha: .}]}' --args "${parents[@]:-}" |
      sed 's/{"sha":""}//' >"$GH_SERVER/obj/$sha"
    jq -c '.parents |= map(select(.sha != ""))' "$GH_SERVER/obj/$sha" >"$GH_SERVER/obj/$sha.tmp" && mv "$GH_SERVER/obj/$sha.tmp" "$GH_SERVER/obj/$sha"
    reply "201 Created" "$(cat "$GH_SERVER/obj/$sha")" ;;
  "GET repos/"*/git/commits/*) sha=${path##*/}; [ -e "$GH_SERVER/obj/$sha" ] || reply "404 Not Found" '{"message":"Not Found"}'; reply "200 OK" "$(cat "$GH_SERVER/obj/$sha")" ;;
  "GET repos/"*/git/ref/* | "GET repos/"*/git/refs/*)
    ref=${path#*/git/ref/}; ref=${ref#refs/}; ref=refs/${ref#refs/}
    [ -e "$GH_SERVER/refs/$(refkey "$ref")" ] || reply "404 Not Found" '{"message":"Not Found"}'
    reply "200 OK" "$(jq -n --arg r "$ref" --arg s "$(cat "$GH_SERVER/refs/$(refkey "$ref")")" '{ref: $r, object: {sha: $s, type: "commit"}}')" ;;
  "GET repos/"*/git/matching-refs/*)
    prefix=refs/${path#*/git/matching-refs/}
    list=[]
    for file in "$GH_SERVER"/refs/*; do
      [ -e "$file" ] || continue
      ref=$(basename "$file")
      [[ $ref == "$(refkey "$prefix")"* ]] || continue
      list=$(jq -c --arg r "${ref//_//}" --arg s "$(cat "$file")" '. + [{ref: $r, object: {sha: $s, type: "commit"}}]' <<<"$list")
    done
    reply "200 OK" "$list" ;;
  "POST repos/"*/git/refs)
    ref=${f[ref]:-}
    [[ $ref == refs/* ]] || reply "422 Unprocessable Entity" '{"message":"Invalid ref"}'
    [ ! -e "$GH_SERVER/refs/$(refkey "$ref")" ] || reply "422 Unprocessable Entity" '{"message":"Reference already exists"}'
    [ -e "$GH_SERVER/obj/${f[sha]:-}" ] || reply "422 Unprocessable Entity" '{"message":"Object does not exist"}'
    printf '%s' "${f[sha]}" >"$GH_SERVER/refs/$(refkey "$ref")"
    echo "write $ref ${f[sha]}" >>"$GH_SERVER/log"
    reply "201 Created" "$(jq -n --arg r "$ref" --arg s "${f[sha]}" '{ref: $r, object: {sha: $s}}')" ;;
  "PATCH repos/"*/git/refs/*)
    ref=${path#*/git/refs/}; ref=refs/${ref#refs/}
    [ -e "$GH_SERVER/refs/$(refkey "$ref")" ] || reply "422 Unprocessable Entity" '{"message":"Reference does not exist"}'
    [ -e "$GH_SERVER/obj/${f[sha]:-}" ] || reply "422 Unprocessable Entity" '{"message":"Object does not exist"}'
    [ "${f[force]:-false}" = false ] || reply "422 Unprocessable Entity" '{"message":"force is not allowed"}'
    is_ancestor "$(cat "$GH_SERVER/refs/$(refkey "$ref")")" "${f[sha]}" || reply "422 Unprocessable Entity" '{"message":"Update is not a fast forward"}'
    printf '%s' "${f[sha]}" >"$GH_SERVER/refs/$(refkey "$ref")"
    echo "write $ref ${f[sha]}" >>"$GH_SERVER/log"
    reply "200 OK" "$(jq -n --arg r "$ref" --arg s "${f[sha]}" '{ref: $r, object: {sha: $s}}')" ;;
  *) reply "404 Not Found" '{"message":"stub: not implemented"}' ;;
esac
