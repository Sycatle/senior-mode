# shellcheck shell=bash
# The mechanical side of senior-ui (ADR 0035 point 8): screenshots of a page at the widths and themes a review
# needs, through the Playwright CLI (the project's own when installed, else npx fetches it). Its skill and its
# browser agent live in src/senior-ui.

UI_WIDTHS="390x844 768x1024 1440x900"

# shots_run <url> [--out <dir>] [--full-page]: one PNG per width and theme, named <width>-<theme>.png.
shots_run() {
  local url="" out=shots full=() size theme failed=0 file
  while [ $# -gt 0 ]; do
    case $1 in
      --out) out=${2:?--out needs a directory}; shift 2 ;;
      --full-page) full=(--full-page); shift ;;
      -*) die "usage: senior-mode shots <url> [--out <dir>] [--full-page]" ;;
      *) [ -z "$url" ] || die "usage: senior-mode shots <url> [--out <dir>] [--full-page]"; url=$1; shift ;;
    esac
  done
  [ -n "$url" ] || die "usage: senior-mode shots <url> [--out <dir>] [--full-page]"
  command -v npx >/dev/null || die "shots: npx is needed (Node.js), for the Playwright CLI"
  mkdir -p "$out"
  for size in $UI_WIDTHS; do
    for theme in light dark; do
      file=$out/${size%x*}-$theme.png
      if npx -y playwright screenshot --viewport-size "${size/x/,}" --color-scheme "$theme" "${full[@]}" \
        "$url" "$file" >/dev/null 2>&1; then
        echo "shot  $file"
      else
        echo "FAIL  $file (npx playwright install chromium, when the browser is missing)"
        failed=1
      fi
    done
  done
  return "$failed"
}
