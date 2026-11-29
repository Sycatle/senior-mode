# shellcheck shell=bash
# The usage band (#752): where the subscription's usage windows put serve (serve-bands.sh): the band, the window that decides, the
# share the daemon may use, the target of sessions and the reset time. {usage: {band: "unknown"}} without a usable signal.
STATUS_SECTION_USAGE_ORDER=1910
# shellcheck disable=SC2016 # a jq program, not shell
STATUS_SECTION_USAGE_TEXT_JQ='if .usage.band != "unknown" then "Usage: \(.usage.line)" else empty end'
status_section_usage_json() {
  (
    cd "$3" || exit 1
    SERVE_DIR=$(git rev-parse --path-format=absolute --git-common-dir)/senior-mode/serve
    usage_band 0 "$(config_get autonomy.parallel)" "$4" || true
    jq -c '{usage: .}' <<<"$USAGE_BAND"
  )
}
