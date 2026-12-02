#!/usr/bin/env bash
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

sandbox
mkdir fake
cat >fake/npx <<'SH'
#!/usr/bin/env bash
echo "$*" >>"$NPX_LOG"
[ -f "$NPX_LOG.fail" ] && exit 1
for last; do :; done
echo png >"$last"
SH
chmod +x fake/npx
export PATH=$PWD/fake:$PATH NPX_LOG=$PWD/npx.log

expect "shots" 0 "$SM" shots http://localhost:3000
contains "names each file" "shot  shots/390-dark.png"
expect "six images" 0 test "$(find shots -name '*.png' | wc -l)" -eq 6
OUT=$(cat npx.log)
contains "a phone viewport" "--viewport-size 390,844"
contains "the dark theme" "--color-scheme dark"
expect "--out and --full-page" 0 "$SM" shots http://localhost:3000 --out review --full-page
expect "into the directory" 0 test -f review/1440-light.png
OUT=$(tail -1 npx.log)
contains "full page passed on" "--full-page"
: >npx.log.fail
expect "a failing capture fails" 1 "$SM" shots http://localhost:3000
contains "with the likely fix" "playwright install chromium"
expect "no URL fails" 1 "$SM" shots

done_testing
