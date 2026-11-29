#!/usr/bin/env bash
# Tests for the performance rules of the `perf` pack (#757, #749, spec 472): a database, HTTP or file call inside a loop, `SELECT *`,
# a Prisma `findMany` with no `take`, a blocking call in a handler, through `senior-mode rules-check` on git fixture repositories.
set -u
cli=$(cd "$(dirname "$0")/.." && pwd)/senior-mode
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0
# After the warning period of the shipped packs (since 2026-11-28, #872): their findings block, as these cases expect.
export SENIOR_MODE_NOW=1799971200

fail() { echo "FAIL: $*"; failures=$((failures + 1)); }
g() { git -C "$repo" -c user.name=t -c user.email=t@t "$@"; }
run() { (cd "$repo" && "$cli" "$@") >"$work/out" 2>&1; }
out() { cat "$work/out"; }
has() { grep -qF -- "$1" "$work/out" || fail "$2: '$1' not in: $(out)"; }
# put <preset> <file> <content>: the file of the branch, alone in its diff, with the perf pack on.
# $PERF is extra configuration for the file, such as `, "performance": {"handlers": ["src/lib/**"]}`.
put() {
  g reset -q --hard && g clean -fdq
  printf '{"audit": false, "preset": "%s", "checks": [{"name": "lint", "run": "true"}], "rules": {"packs": ["perf"]}%s}\n' "$1" "${PERF:-}" >"$repo/.claude/senior-mode.json"
  mkdir -p "$repo/$(dirname "$2")"
  printf '%s\n' "$3" >"$repo/$2"
}
bad() { put "$1" "$2" "$3"; run rules-check && fail "$2: '$3' passes"; has "$2:$4: io-in-loop" "$2"; has "batch it or use a set-based query" "fix line"; }
# badr <rule-id> <preset> <file> <content> <line>: the rule names the file and line.
badr() { put "$2" "$3" "$4"; run rules-check && fail "$3: '$4' passes"; has "$3:$5: $1" "$3"; }
good() { put "$1" "$2" "$3"; run rules-check || fail "$2: '$3' fails: $(out)"; }

repo=$work/repo
git init -q -b main "$repo"
mkdir -p "$repo/.claude"
echo '{}' >"$repo/.claude/senior-mode.json"
g add -A && g commit -q -m "chore: base"
g checkout -q -b feat

# A call in a loop body, in each preset language: for, while, forEach, map, a list comprehension.
bad node src/a.ts $'for (const id of ids) {\n  const u = await prisma.user.findUnique({ where: { id } });\n}' 2
bad node src/a.ts $'while (more) {\n  const r = await fetch(url);\n}' 2
bad node src/a.ts $'ids.forEach(async (id) => {\n  await db.query("select 1");\n});' 2
bad node src/a.ts $'const all = await Promise.all(ids.map((id) => db.user.findFirst({ where: { id } })));' 1
bad node src/a.ts $'for (const f of files) {\n  const s = fs.readFileSync(f);\n}' 2
bad python app/a.py $'for i in ids:\n    row = cursor.execute("select 1")' 2
bad python app/a.py $'rows = [session.get(User, i) for i in ids]' 1
bad go a.go $'for _, id := range ids {\n\trow := db.QueryRow("select 1")\n}' 2
bad rust src/lib.rs $'for id in ids {\n    let r = sqlx::query("select 1").fetch_one(&pool).await?;\n}' 2

# Outside a loop, or a loop that only computes in memory: nothing.
good node src/a.ts 'const u = await prisma.user.findUnique({ where: { id } });'
good node src/a.ts $'for (const id of ids) {\n  total += id * 2;\n}'
good node src/a.ts $'const rows = await db.query("select 1");\nfor (const r of rows) {\n  total += r.n;\n}'
good node src/a.ts $'for (const id of await db.ids()) {\n  total += id;\n}'
good node src/a.ts $'const doubled = ids.map((id) => id * 2);'
good python app/a.py $'row = cursor.execute("select 1")\nfor r in row:\n    total += r'
good go a.go $'row := db.QueryRow("select 1")\nfor i := 0; i < 3; i++ {\n\ttotal += i\n}'

# The suppression syntax of #471 on the call, or senior-mode: allow on the line above.
good node src/a.ts $'for (const id of ids) {\n  await db.query("select 1"); // -- #123: ids is at most 3\n}'
good node src/a.ts $'for (const id of ids) {\n  // senior-mode: allow io-in-loop -- #123: ids is at most 3\n  await db.query("select 1");\n}'

# A migration, a seed or a test is left alone.
body=$'for (const id of ids) {\n  await db.query("select 1");\n}'
good node db/migrations/001_users.ts "$body"
good node db/seeds/users.ts "$body"
good node src/a.test.ts "$body"

# SELECT *: a line the diff adds in application code, in any language, any case.
badr select-star node src/a.ts 'const q = "SELECT * FROM users";' 1
badr select-star node src/a.ts $'const a = 1;\nconst q = `select * from users where id = $1`;' 2
badr select-star python app/q.py 'cur.execute("SELECT * FROM users")' 1
badr select-star go db.go 'rows, _ := db.Query("SELECT * FROM users")' 1
badr select-star rust src/lib.rs 'sqlx::query("SELECT * FROM users");' 1
badr select-star node db/queries.sql $'-- all users\nSELECT * FROM users;' 2
badr select-star node src/a.ts $'const q = `\n  SELECT *\n  FROM users`;' 2
good node src/a.ts 'const q = "SELECT id, email FROM users";'
good node src/a.ts 'const q = "SELECT COUNT(*) FROM users";'
good node src/a.ts 'const total = price * qty; // not a query'
good node src/a.ts 'const q = "SELECT * FROM users"; // -- #123: the table has three columns'
good node db/queries.sql 'SELECT * FROM users; -- #123: the table has three columns'
good node src/a.ts $'// senior-mode: allow select-star -- #123: the table has three columns\nconst q = "SELECT * FROM users";'
for f in db/migrations/001_users.sql db/seeds/users.sql src/a.test.ts tests/a.py; do good node "$f" 'SELECT * FROM users;'; done

# findMany with no take: a Prisma call, its arguments read across lines.
badr unbounded-find-many node src/a.ts 'const u = await prisma.user.findMany();' 1
badr unbounded-find-many node src/a.ts 'const u = await prisma.user.findMany({ where: { active: true } });' 1
badr unbounded-find-many node src/a.ts $'const a = 1;\nconst u = await prisma.user.findMany({\n  where: { active: true },\n  orderBy: { id: "asc" },\n});' 2
good node src/a.ts 'const u = await prisma.user.findMany({ where: { active: true }, take: 50 });'
good node src/a.ts $'const u = await prisma.user.findMany({\n  where: { active: true },\n  take: limit,\n});'
good node src/a.ts 'const u = await prisma.user.findFirst({ where: { id } });'
good node src/a.ts 'const u = await prisma.user.findMany({ where: { active: true } }); // -- #123: the table is a dozen rows'
good node src/a.ts $'// senior-mode: allow unbounded-find-many -- #123: the table is a dozen rows\nconst u = await prisma.user.findMany();'
for f in prisma/migrations/001/x.ts prisma/seeds/users.ts prisma/seed.ts src/a.test.ts; do good node "$f" 'const u = await prisma.user.findMany();'; done

# A blocking call in a handler: a file under performance.handlers, by default the routes, handlers, api and server folders.
for f in src/server/a.ts src/routes/a.ts src/handlers/a.ts app/api/users/a.ts app/users/route.ts; do
  badr blocking-in-handler node "$f" 'const s = fs.readFileSync(path, "utf8");' 1
done
badr blocking-in-handler node src/server/a.ts $'import { execSync } from "node:child_process";\nconst out = execSync("ls");' 2
badr blocking-in-handler node src/server/a.js 'const s = readFileSync(path);' 1
good node src/server/a.ts 'const s = await fs.promises.readFile(path, "utf8");'
good node src/server/a.ts 'const s = fs.readFileSync(path); // -- #123: read once at boot'
good node src/server/a.ts $'// senior-mode: allow blocking-in-handler -- #123: read once at boot\nconst s = fs.readFileSync(path);'
# Outside the handlers, a blocking call is left alone.
good node src/lib/a.ts 'const s = fs.readFileSync(path, "utf8");'
good node scripts/build.ts 'execSync("tsc");'
# performance.handlers replaces the default folders.
PERF=', "performance": {"handlers": ["src/lib/**"]}'
badr blocking-in-handler node src/lib/a.ts 'const s = fs.readFileSync(path, "utf8");' 1
good node src/server/a.ts 'const s = fs.readFileSync(path, "utf8");'
PERF=', "performance": {"handlers": []}'
good node src/server/a.ts 'const s = fs.readFileSync(path, "utf8");'
unset PERF
# A migration, a seed or a test under the handlers is left alone.
for f in src/server/migrations/001.ts src/server/seeds/a.ts src/server/a.test.ts; do good node "$f" 'const s = fs.readFileSync(path, "utf8");'; done
# Python: time.sleep and requests inside async def only.
badr blocking-in-handler python api/a.py $'async def get(id):\n    time.sleep(1)\n    return id' 2
badr blocking-in-handler python api/a.py $'async def get(id):\n    r = requests.get(url)\n    return r' 2
badr blocking-in-handler python api/a.py $'class V:\n    async def get(self, id):\n        if id:\n            time.sleep(1)' 4
good node api/a.py $'def get(id):\n    time.sleep(1)\n    return requests.get(url)'
good python api/a.py $'async def get(id):\n    return id\n\ndef sync(id):\n    time.sleep(1)'
good python api/a.py $'async def get(id):\n    await asyncio.sleep(1)\n    return await client.get(url)'
good python api/a.py $'async def get(id):\n    time.sleep(1)  # -- #123: a retry back-off'
good python api/a.py $'async def get(id):\n    # senior-mode: allow blocking-in-handler -- #123: a retry back-off\n    time.sleep(1)'
good python lib/a.py $'async def get(id):\n    time.sleep(1)'
good python api/test_a.py $'async def test_get():\n    time.sleep(1)'
# Rust: std::thread::sleep and std::fs inside async fn only.
badr blocking-in-handler rust src/server/a.rs $'async fn get() {\n    std::thread::sleep(d);\n}' 2
badr blocking-in-handler rust src/server/a.rs $'pub async fn get() -> String {\n    let s = std::fs::read_to_string(p).unwrap();\n    s\n}' 2
good rust src/server/a.rs $'fn get() {\n    std::thread::sleep(d);\n    let s = std::fs::read_to_string(p);\n}'
good rust src/server/a.rs $'async fn get() {\n    tokio::time::sleep(d).await;\n}\nfn sync() {\n    std::thread::sleep(d);\n}'
good rust src/server/a.rs $'async fn get() {\n    std::thread::sleep(d); // -- #123: a back-off\n}'
good rust src/lib/a.rs $'async fn get() {\n    std::thread::sleep(d);\n}'

# A blocking call or SELECT * on a line the diff did not add.
g reset -q --hard && g checkout -q main
mkdir -p "$repo/src/server"
printf '%s\n' 'const s = fs.readFileSync(p); const q = "SELECT * FROM t"; await prisma.user.findMany();' >"$repo/src/server/old.ts"
g add -A && g commit -q -m "chore: old handler"
g checkout -q -b feat3
put node src/server/new.ts 'const n = 1;'
run rules-check || fail "an old blocking call fails: $(out)"

# The same loop on a line the diff did not add.
g reset -q --hard && g checkout -q main
mkdir -p "$repo/src"
printf '%s\n' $'for (const id of ids) {\n  await db.query("select 1");\n}' >"$repo/src/old.ts"
g add -A && g commit -q -m "chore: old code"
g checkout -q -b feat2
put node src/new.ts 'const n = 1;'
run rules-check || fail "an old loop fails: $(out)"

[ "$failures" -eq 0 ] && echo "ok: perf" || exit 1
