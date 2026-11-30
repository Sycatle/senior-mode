# Configuration

How `.claude/senior-mode.json`, the checks, the CI mode, presets, git hooks, `CLAUDE.md` and releases are set up.

`setup` writes all of this; you rarely edit it by hand. Re-run `/senior-mode:setup` after a change
to repair anything it owns. The design is in [spec §13](../specs/0001-senior-mode.md#13-project-config)
and [§14](../specs/0001-senior-mode.md#14-stack-presets-and-ci).

## `.claude/senior-mode.json`

An example written by setup for a JavaScript Next.js project using pnpm:

```json
{
  "preset": "node",
  "framework": "next",
  "commands": { "lint": "pnpm run lint", "test": "pnpm run test", "build": "pnpm run build" },
  "checks": [
    { "name": "lint", "run": "pnpm run lint" },
    { "name": "test", "run": "pnpm run test" },
    { "name": "build", "run": "pnpm run build" },
    { "name": "commit subjects", "run": ".githooks/commit-msg --branch" }
  ],
  "protected": ["**/migrations/**", "**/auth/**", ".github/workflows/**", "Dockerfile*"],
  "ci": { "mode": "local" },
  "project": { "owner": "acme", "number": 3, "id": "PVT_...", "fields": { "Status": { "id": "...", "options": { "Ready": "..." } } } }
}
```

### Keys the plugin reads today

| Key | Default | Used for |
|---|---|---|
| `language` | `en` | Language of the templates (`en` or `fr`) and of what Claude writes for you; setup proposes the language of your `CLAUDE.md` or conversation and writes it before the templates (`senior-mode setup answers --language`) |
| `lsp` | unset | The answer to the language server proposal of `setup repo`: `true` when you enable it in Claude Code, `false` when you decline; once set, in either value, setup stops proposing it (`senior-mode setup answers --lsp yes\|no`). Setup installs nothing |
| `preset` | detected | `node` with a `package.json`, else `go`, `rust` or `python` from their manifest, else `generic`; a stored value wins |
| `commands` | detected or asked | `lint`, `typecheck`, `test` (for node, the `test` script, else `node --test` when a test file imports `node:test`), `build`, and `e2e` for node; `format` for python and rust; `install` (no check), the command `senior-mode start` runs in a new worktree: the lockfile's `npm ci`, `pnpm install --frozen-lockfile`, `yarn install --frozen-lockfile` or `bun install --frozen-lockfile` for node, `uv sync` or `poetry install` for python, `go mod download`, `cargo fetch`; change it with `setup repo --command install=...` |
| `packages` | none | The packages of a monorepo, by directory: `{ "packages/api": { "preset": "node", "commands": { ... }, "deps": ["packages/shared"] } }`, written by `setup repo` from the manifests of npm, pnpm and yarn workspaces (`workspaces`, `pnpm-workspace.yaml`), a Cargo workspace (`members` and `exclude`, path dependencies) and Go (every tracked `go.mod`, or the `use` of a `go.work`; `require` and local `replace` between them). The commands run in the package directory; `install` runs once at the root, except for Go, once per module. A rerun reads `preset`, `commands` and `deps` again without changing what you edited, and writes no key for a repository without a workspace. With `packages`, `check` runs [only the packages the diff affects](#affected-packages) |
| `framework` | none | `next` when Next.js is a dependency; the node preset then adds `middleware.*`, `src/middleware.*`, `proxy.*` and `src/proxy.*` to `protected` |
| `envGuard.forbidden` | none | Strings, or `/regex/` patterns, that must never appear on an agent machine; turns on the `env guard` check |
| `performance.queries.helper` | set by `setup repo` | Path of the [query-count helper](#query-count-helper) of the project's ORM; a path you set is kept |
| `performance.migrations.linter`, `performance.migrations.paths` | none, `django-migration-linter` for Django; SQL or Django migrations | The linter `check` runs on [the migrations a branch adds or changes](#checks), `squawk` or `django-migration-linter`, and the globs that say which files are migrations |
| `performance.bench.command`, `performance.bench.threshold` | none, `10` | The benchmark command: a [hot path](#checks) of a spec must name a benchmark, and the lookup of `check` reports `bench: not measured` without it; it writes a JSON object of benchmark name to median to the file `{out}` stands for, or prints it, and the percent a benchmark may be slower than on the base before [tier 3](#checks) fails it |
| `performance.handlers` | the routes, handlers, api and server folders | Globs of the files that serve requests: the `blocking-in-handler` rule of the [`perf` pack](#code-rules) fails on a blocking call added under them; an empty list turns the rule off |
| `performance.bundle.command`, `performance.bundle.tolerance`, `performance.bundle.budgets` | `next-build` for Next.js, none otherwise; `5kB`; none | Where the [bundle budget](#ratchet-for-legacy-code) reads the gzip size of each route's JavaScript: `next-build` runs `commands.build` and reads `.next`, any other command prints a size-limit JSON report; how much a route may grow over its baseline (`B` or `kB`); and a size per route (`{ "/blog": "120kB" }`) that replaces the baseline of that route |
| `checks` | from `commands` | The check list: `{ "name", "run" }` entries, run in order; an optional `"changed"` is the command `check --changed` runs on the changed files only, see [Changed checks](#changed-checks); an optional `"tier"` (2, the default, or 3) says [when it runs](#checks); an optional `"lane": "full"` on a tier 2 check lets the [fast lane](autonomy.md#lanes) defer it to the heavy run; an optional `"fix"` is the command that fixes what the check reports, printed as `fix: <command>` under a failure; an optional `"inputs"` (globs) turns on the [cache](#checks) of its successes; an optional `"since"` (`YYYY-MM-DD`) makes a failure [only warn](#checks) for `check.warnDays` days; an optional `"paths"` (globs) limits it, in `check --changed`, to the diffs that touch them, see [Changed checks](#changed-checks) |
| `check.warnDays` | `14` | Days a check with a `since` only warns when it fails before it blocks; the first day after the period it blocks |
| `check.budget` | `120` | The time budget of a tier 2 `check`, in seconds: a run over it [warns and files a ticket](#checks) for its slowest check |
| `check.edit` | none | Tier 1 fixers, such as `["pnpm prettier --write {file}", "pnpm eslint --fix {file}"]`: after each `Edit`, `Write` or `MultiEdit`, the `edit-fix` hook runs them on the edited file, `{file}` standing for its quoted path, see [Checks](#checks) |
| `lanes.full` | none | Globs of critical or hot code: a ticket whose Paths overlap one gets the [full lane](autonomy.md#lanes) at `start`, with the Paths that overlap a [protected zone](autonomy.md#protected-zones) of the base branch |
| `protected` | preset's globs | Globs of [protected zones](autonomy.md#protected-zones): setup writes the preset's list (plus the framework's, for Next.js) when the key is absent and keeps yours, adding `.claude/senior-mode.json` and `.claude/senior-mode/**` (the levers: hooks, roles, overrides) at the end when it lacks them (an empty list stays empty), so what controls customization is code the owner reviewed; `senior-mode protected` and the reviewer read it, and `setup github` maps it to [CODEOWNERS](autonomy.md#code-owners) |
| `ci.mode` | `local` | `local`, `actions` or `existing` (the project's own CI is reused, see [CI mode](#ci-mode)) |
| `workflow.ci.jobs`, `workflow.ci.required` | detected | With `ci.mode` `existing`: the jobs of the project's CI that cover a check (`{ "context", "covers" }`, one per job) and its required status contexts; setup writes both, see [Following the project's workflow](#following-the-projects-workflow) |
| `workflow` | none | What `setup repo` detected of the project's branch model, commits, pull requests, merge method, labels and tracker, see [Following the project's workflow](#following-the-projects-workflow); absent, everything behaves as senior-mode's defaults |
| `adopt.kind` | detected | `evergreen` or `legacy`, from four signals (commits, age, source files, tests and lint); setup records it and a value you set is kept |
| `audit` | `true` | `false` turns off the [dependency audit](#dependency-audit) of `check`; `status` then says so. Set it yourself, setup does not write it |
| `security.minPackageAgeDays` | `30` | A dependency the branch adds fails `check` when its package was first published fewer days ago ([new dependencies](#new-dependencies)); a whole number from 1 |
| `security.minWeeklyDownloads` | `50` | A dependency the branch adds fails `check` when its package had fewer downloads last week; a whole number from 1 |
| `secrets` | none | Extra globs the [secrets guard](autonomy.md#secrets-guard-guard-secretssh) denies, added to its defaults: `"*.token"` matches a file name anywhere, `"config/prod.*"` and `"**/vault/*"` match from the repository root. It never allows a default. Add it yourself; setup does not write it |
| `data` | `*.sqlite`, `*.sqlite3`, `*.db`, `*.dump`, `*.bak`, `*.mdb`, `*.accdb` | Globs of business or production data (dumps, backups, exports) whose content the [secrets guard](autonomy.md#secrets-guard-guard-secretssh) denies, same syntax as `secrets`; listing them stays allowed. Setting it replaces the built-in list: add your dump folders (`"exports/**"`), and keep the built-in globs you still want |
| `egress.allow` | `[]` | Hosts the [Bash guard](autonomy.md#bash-guard-guard-bashsh) lets an agent send a local file to (`curl -T`, `-d @file`, `-F f=@file`, `wget --post-file`), for instance your own artifact server; anything else is denied. Host names only, compared without case |
| `sandbox.allow` | `[]` | Hosts the [egress proxy](autonomy.md#egress-proxy) of sandboxed sessions passes besides the model API and the registries of the project's preset: an exact host (`"api.stripe.com"`), or `"*.suffix"` for any subdomain, not the apex. Compared without case |
| `github.protection` | written by setup | `ruleset` when the `senior-mode` ruleset protects the default branch; `local` when GitHub refused it (private repository on a Free plan): the branch is not protected on the server, so `run` and `serve` themselves require the three `senior-mode/*` statuses on the head (whatever `github.requiredChecks` says) and a branch up to date with the base before they merge, and an [audit workflow](autonomy.md#audit-of-direct-pushes) reports a push outside a pull request; `none` (write it yourself to opt out) merges nothing on its own ([ADR 0032](../adr/0032-local-protection-on-github-free.md)) |
| `github.requiredChecks` | `true` | `false` keeps `setup github` from adding required status checks: the `senior-mode` ruleset then has no `required_status_checks` rule (one it already had is removed, a check added by hand included), and setup says so. `run` and `serve` then wait for no `senior-mode/*` status before merging (the other bounds hold: protection, `needs-human`, protected zones, external pull requests). For a repository that delivers as [ADR 0016](../adr/0016-this-repository-delivery.md) describes, with `senior-mode check` green as the only gate. Only `true` or `false` |
| `deploy.previews` | `"platform"` | Whether Vercel, Netlify and Cloudflare Pages deploy the branches senior-mode pushes, see [Hosted previews](#hosted-previews). `platform` leaves the platform as it is, `ready` deploys one preview per pull request once `senior-mode preview` asks, `off` deploys none; `setup answers --previews` writes it and `setup repo` applies it |
| `review.sections` | none | Project review checklists, see [below](#project-review-sections) |
| `review.crossModel` | `true` | Whether the reviewer session of [`serve`](autonomy.md#session-roles) runs on another model than the one that implemented the ticket: Opus, or `review.otherModel` when the ticket ended on Opus (an [escalation](autonomy.md) still applies on top). The model is written at the start of the description of `senior-mode/review`. `false` keeps the reviewer on Opus whatever the implementer used. Only `true` or `false` |
| `review.followUps` | `blocking` | Which review findings become follow-up issues. `blocking`: the reviewer and the security pass file an issue only for a finding that blocks the milestone in progress or is a real security risk (labelled `security`); every other finding is a comment on the pull request. `all` files each out-of-scope or pre-existing defect, as before |
| `review.otherModel` | `sonnet` | The model the reviewer runs on when `review.crossModel` is on and the implementer ended on Opus (an alias such as `sonnet`) |
| `project` | written by setup | Board owner, number, id, and field and option ids, so no agent looks them up again; the text field `Paths` has an id and no options |
| `project.home` | written by `setup github --project` | `owner/name` of the repository that holds the duties of a Project shared by several repositories: the one given with `--home`, else the one named like the Project's title, else the first repository linked to it. Every member of the product names the same one; absent when the repository has a Project of its own |
| `board.template` | the senior-mode template Project | Id of the Project that `setup github` copies (`copyProjectV2`, without draft issues) when the repository has none, and that `setup github --migrate` builds the new board from. Set the id of your own template, for instance an organization's; the copy brings its views, fields and built-in workflows. A fine-grained token bound to another owner cannot read the default one: setup says what to do, and `--upgrade` then uses a built-in list of its fields |
| `vision.maxLines` | `100` | Lines `docs/vision.md` may have; `check` fails above it (a positive whole number). See [`docs/vision.md`](commands.md#frame) |
| `knowledge.maxLines` | `40` | Lines the body of a [knowledge note](#knowledge-notes) may have; `check` fails above it (a positive whole number) |
| `knowledge.staleMonths` | `6` | Months after which the [briefing](commands.md#the-senior-mode-script) marks a note `stale` and `check` warns about it (a positive whole number) |
| `knowledge.churnCommits` | `15` | Commits on a note's `paths` since its `verified` date above which [`serve`](autonomy.md#alerts) files a gardening ticket to re-verify the note (a positive whole number) |
| `maintenance.share` | `0.2` | Share of `autonomy.parallel` kept for Ready `gardening` tickets, rounded up (0.2 of 4 slots keeps 1): [`serve`](autonomy.md#maintenance-budget) does not let a feature ticket take the last of them while a gardening ticket waits; `0` reserves nothing (a number from 0 to 1) |
| `survey.maxNotes` | `30` | Most knowledge notes (risk zones included) the [adoption survey](#architecture-survey-of-a-legacy-project) writes into its pull request; the rest are listed in it (a positive whole number) |
| `survey.maxAdrs` | `10` | Most retroactive ADRs the adoption survey writes (a positive whole number) |
| `survey.maxRules` | `15` | Most `architecture.rules` the adoption survey adds (a positive whole number) |
| `maintenance.maxOpen` | `5` | Most open tickets labelled `gardening`: `serve` files no more while that many are open (a positive whole number) |
| `maintenance.debt` | `false` | Set by `setup repo --adopt --debt`: `serve` files the next ranked [debt ticket](#debt-tickets) of a legacy project (`adopt.kind`) when a gardening ticket closes, within `maintenance.maxOpen` |
| `retro.repeat` | `3` | Tickets with the same `cause:<x>` label on the same paths or skill, in the period, that make [`retro`](commands.md#retro) open one improvement ticket aimed at that cause (a positive whole number) |
| `retro.routing.minSessions` | `10` | Sessions of a role and size that the configured model, and the model it is compared with, each need before [`retro`](commands.md#retro) proposes a routing change (a positive whole number); below it, no proposal |
| `retro.routing.rateMargin` | `0.1` | Gain in first-pass review rate (pull requests approved with no changes requested), a fraction above 0 and up to 1, that makes `retro` propose a stronger model: 0.1 is ten points |
| `retro.routing.costMargin` | `0.2` | Saving in mean cost per session (API-equivalent dollars), a fraction above 0 and up to 1, that makes `retro` propose a cheaper model that has no lower first-pass rate: 0.2 is 20% |
| `models` | `[]` | Routing rows of the [model routing table](#model-routing-table): `{role, size, type, model, effort, provider, tier, escalate, fallback, budget}` (`model` required). [`retro`](commands.md#retro) proposes edits of it as a pull request on `retro/routing` that a person merges, and never routes the reviewer onto the implementer's model or below its tier (#304). A row of the local, repository, organization or profile layer chooses the model of the sessions of its role, see [the launch](#model-routing-table) |
| `roles` | `{}` | Custom [roles](#custom-roles), by name: `{agent, kind, blocking, checklist, model, effort, when, always, position, budget}` (`agent` and `kind` required). `config validate` checks the name, the trigger, the agent file on the base branch and a reviewer's tools; `role_select` picks the roles of a ticket and a diff. The launch of role sessions is not there yet |
| `hooks` | `{timeout: 30, maxConcurrent: 4, maxAge: 3600, env: [], enable: [], on: []}` | [Event hooks](#event-hooks): a script (`run`) or a URL (`url`) per event, with `block`, `timeout`, `onError`, `version`, `when` and `secretEnv`. `config validate` checks the names, the events, `block`, the path of a script and the secrets. The delivery of the events is not there yet |
| `bestOf.n` | `1` | Candidates [`serve`](autonomy.md#best-of-n) tries for a ticket whose pull request still has changes requested after its 2 fix rounds, that pull request being the first (1 to 3; `1`, the default, turns it off) |
| `commands.coverage` | the preset's | Command that runs the tests and writes the report of `ratchet.coverage.report`: lcov from the runner (vitest, jest, c8) for node, `coverage xml` for python, `go test -coverprofile` converted to Cobertura with `gocover-cobertura` for go, `cargo llvm-cov --lcov` for rust. It is not a check, and a coverage command the project already has is kept |
| `ratchet.lint.command` | the preset's | Lint command whose output the [ratchet](#ratchet-for-legacy-code) reads, in a machine format: ESLint (`--format json`), ruff (`--output-format json`), golangci-lint (`--out-format json`), clippy (`--message-format json`), or a list of `{ "file", "rule", "line" }`; the presets of node, python, go and rust have one, the generic preset none |
| `ratchet.coverage.report` | the preset's | Path of the lcov or Cobertura report the ratchet reads (produced by the tests; the ratchet does not run them). `setup repo` sets it with `commands.coverage` (node `coverage/lcov.info`, python and go `coverage.xml`, rust `lcov.info`) unless the project already has a coverage command |
| `ratchet.a11y.report` | `test-results/a11y` | Directory of the axe reports of the journey E2E tests, one JSON file per journey, written by the helper `presets/node/e2e/axe.ts`; the ratchet reads it for `a11y` |
| `ratchet.mutation` | `60` | Mutation score (percent) a new logic file must reach in the tier 3 [mutation](#code-rules) step. A touched file never falls under its entry of the baseline, whatever this says. It blocks only in a project that has a ratchet baseline |
| `ratchet.patchCoverage` | `80` | Percent of lines a new file must cover under the ratchet (0 to 100). It blocks only in a project that has a ratchet baseline (`.claude/ratchet-baseline.json`) |
| `architecture.rules` | `[]` | Rules `check` enforces, see [Architecture rules](#architecture-rules): `{ "id", "forbidImport": { "from", "to" } \| "maxLines" \| "banned", "paths", "why" }` |
| `rules.packs` | the preset's | Rule packs the `code rules` step of `check` runs on the diff, see [Code rules](#code-rules); `common` (the rules of every language) is always added |
| `rules.off` | `{}` | Rules turned off, by id: `{ "<id>": { "why", "paths" } }`; `why` is required, `paths` narrows the rule off to those globs |
| `rules.shared` | `[]` | Globs of the folders that hold the shared code: the `duplication` rule names the first one as the place to extract a block that the diff copies a third time |
| `rules.envModule` | the preset's | Globs of the files allowed to read the environment (`process.env`, `os.environ`, `os.Getenv`, `std::env::var`): the `scattered-env` rule fails on a read anywhere else; the preset's default is `**/config.*`, `**/config/**`, `**/env.*` (and `**/settings.py` for python) plus the build configs `**/*.config.*` |
| `docs.extra` | none | Extra living documents the `docs` skill keeps current after a merge: a list of `{ "path", "purpose" }`; its changes are flagged for human review. Add it yourself |
| `context.claudeMdLines` | `80` | Most lines a tracked `CLAUDE.md` may have before `check` fails (context hygiene); a whole number from 1 |
| `context.budget` | `2000` | Tokens (estimated as bytes / 4) the session briefing of [`senior-mode context`](commands.md#the-senior-mode-script) may take; the router and the ticket with its criteria are never dropped, the lowest ranked items go first: the related work, then the history, then the notes, specs and ADRs (a positive whole number) |
| `context.repoMapTokens` | `400` | Tokens (bytes / 4) of the repo map of the briefing, inside `context.budget`: the top-level symbols and signatures of the ticket's Paths and of the files they import, most referenced first (a positive whole number) |
| `wip` | `3` | Open tickets In progress at once: `senior-mode start` refuses another and names the one to finish first; `status` shows the count when it is over. A [run](autonomy.md#run) is bounded by `autonomy.parallel` instead, and is the only caller that skips `wip`: it proves itself with a token, so setting `SENIOR_MODE_RUN=1` by hand does not |
| `hygiene.days` | `14` | Age in days (a positive whole number). [`senior-mode clean`](autonomy.md#hygiene) removes the remote branch of a merged or closed pull request and the run files under `.git/senior-mode` older than that (`--days` overrides it). The hygiene report of `senior-mode status` and `retro` ([commands](commands.md)) calls an open pull request with no activity for that long stale (reported, never acted on), and `status --fix` only deletes a branch whose last commit, or moves a ticket whose last activity, is older |
| `ui.paths` | `[]` | Globs of the files of the user interface (same glob rules as `protected`). A pull request whose diff touches one is a UI pull request, and so is one whose ticket is labelled `ui`; a project with neither has no UI tickets. [`ready`](commands.md#the-senior-mode-script) predicts it from a ticket's Paths (a line `#<n> UI ticket (predicted)`), `publish` says `ui: UI pull request` when the diff decides it is, and keeps one comment on the pull request (`<!-- senior-mode:preview -->`, edited in place after each push, none on a pull request that is not UI): `Preview: <url>` or `No preview: <reason>`. `setup repo` writes it from the preset for a Next.js project (`app/**/*.tsx`, `components/**`, `**/*.css`, `public/**`) and never overwrites a value that is set |
| `preview.url` | none | Template of the preview URL of a UI pull request (see `ui.paths`): `{{pr}}`, `{{branch}}`, `{{sha}}` and `{{slug}}` (the branch as lower case letters, digits and `-`) are replaced. It is shown only after one `curl -fsS --max-time 10` of it answers 2xx or 3xx, else the comment says why it is not. Without it, the `environment_url` of a successful GitHub deployment status on the head commit is used |
| `preview.waitSeconds` | `300` | Seconds `publish` waits, polling every 15, for that deployment status when `preview.url` is not set; then the comment says `No preview: not deployed within <n> s`. With no `preview` key and no `deploy.previews: ready`, the comment says `No preview: not configured` at once |
| `preview.routes` | `["/"]` | Routes [`senior-mode shots`](commands.md#the-senior-mode-script) renders |
| `preview.viewports` | `["390x844","1280x800"]` | Viewports (`<width>x<height>`) it renders each route at |
| `preview.baseUrl` | none | The "before" site of the screenshots (production or staging); without it, `preview.command` is run on the merge base |
| `preview.command` | none | Command that serves the app for the screenshots, run in a slot of its own in a checkout of the head (after) and of the merge base (before); `{{port}}` is the `PORT` of the slot's environment (`.senior-mode/slot.env`) |
| `preview.maxKB` | `400` | Largest screenshot pushed, in kilobytes; larger ones are scaled down with `magick` or `convert`, else not pushed |
| `preview.public` | `false` | In a public repository the screenshots are pushed to `senior-mode/shots` only when this is `true` |
| `hierarchy.enforce` | `false` | `true` makes the [Definition of Ready](commands.md#the-senior-mode-script) refuse an orphan ticket (`needs-human` and a comment naming the missing link) and `pick` leave it out. An orphan has no parent epic, or a parent epic whose milestone description has no `Goal:` line. Off by default until the repository is migrated: [`status`](commands.md#status) then lists the orphans in an "Orphans" section and `pick` is unchanged |
| `hierarchy.exempt` | `["security", "hotfix"]` | Labels of the tickets that need no parent epic (a list replaces the default). A ticket under the epic labelled `maintenance` is never an orphan either, and an epic (label `epic`) needs no parent |
| `autonomy.maxTickets` | `0` | Tickets per [run](autonomy.md#run); `0` means no cap |
| `autonomy.parallel` | `3` | Tickets a run works on at once, and the number of [session slots](autonomy.md#session-slots); those whose [Paths](autonomy.md#run) overlap never run together, and one with no Paths runs alone |
| `limits.prLines` | `400` | A positive whole number of lines. `senior-mode pick` batches Ready S tickets whose Paths overlap, at most `prLines` / 50 per batch (3 at most; an S is about 50 lines), see [batches](autonomy.md#run) |
| `limits.diffLines` | `{ "S": 300, "M": 800, "L": 2000 }` | Positive whole numbers of changed lines by Size: the budget of a pull request for the ticket it closes (a batch sums its tickets' budgets). Lockfiles, generated files and fixtures are not counted, and test and documentation lines weigh less than code (`limits.diffWeights`). `ready --pr`, `run` and `serve` [warn](autonomy.md#ready-pull-request) on a pull request over budget and merge it all the same (ADR 0034); a key you set replaces its default, the others stay |
| `limits.diffWeights` | `{ "tests": 0.5, "docs": 0.25 }` | How much a changed line weighs against `limits.diffLines`, from 0 to 1 (code weighs 1): `tests` for a test file (a `test`, `tests`, `spec` or `__tests__` directory, `*.test.*`, `*.spec.*`, `*_test.*`, `test_*`, `test-*`), `docs` for documentation (`docs/`, a README, a changelog, Markdown, except the Markdown of a skill, an agent or a command, which is code). The weighted total is rounded up; a refusal says the code, test and doc counts |
| `limits.diffExclude` | `[]` | Globs of the files the size budget does not count at all, for generated or fixture data the built-in list misses (`*` matches across directories) |
| `autonomy.maxConsecutiveFailures` | `3` | Failed tickets in a row after which a run starts no new one |
| `autonomy.fixRounds` | `2` | Times `serve` resumes a ticket session on a mechanical gap of its pull request (no red-tests record, a ticket with no commit, an unimplemented red skeleton), with the gap and its fix command, before the pull request is `needs-human` |
| `autonomy.merge` | `true` | Whether `run` and `serve` merge the pull requests that pass every bound (green statuses, no protected zone, no `needs-human`, no security finding): [ADR 0034](../adr/0034-autonomous-by-default.md). `false` stops at the reviewed pull request and leaves the merge to a person ([ADR 0008](../adr/0008-merge-off-by-default.md), [ADR 0018](../adr/0018-daemon-merge-policy.md)); the setup question "may agents work alone" writes it (`setup answers --autonomy`) |
| `autonomy.mergeProtected` | `false` | Whether `run` and `serve` merge a pull request that touches a [protected zone](autonomy.md#protected-zones-and-mergeprotected) when `senior-mode/ci`, `senior-mode/review` and `senior-mode/security` are all `success` on its head, read whatever `github.requiredChecks` says; the report names the zones. Off, it waits for a person. `.claude/**`, `.github/workflows/**` and `.githooks/**` stay human-only. For `github.protection: local` or a ruleset with no code owner review: GitHub keeps refusing the merge where one is required |
| `autonomy.revert` | `true` | Whether `serve` [reverts the merge that turned the base branch red](autonomy.md#red-default-branch-after-a-merge): when its check fails on the new head and passed on the parent, a revert pull request is opened (one at a time) and the ticket reopened with `needs-human`; `false` files the issue and pauses the merges only |
| `autonomy.train` | `3` | Most pull requests `serve` stacks into one [merge train](autonomy.md#the-merge-train) on the base branch and checks once on the tip, when `autonomy.merge` is on; `1` forms no train and `serve` merges one pull request per poll, each rechecked after its rebase |
| `autonomy.escalate` | `true` | Whether a ticket that fails on Sonnet is retried once on Opus |
| `autonomy.startupMinutes` | `3` | Minutes after which a `serve` session on which nothing moved since its launch (worktree, process group, log) is [stopped as hung at startup](autonomy.md#the-watchdog) and resumed once |
| `autonomy.stallMinutes` | `20` | Minutes with no output (log) and no file change in the worktree of a `serve` session, after which it is [stopped as hung](autonomy.md#the-watchdog) and resumed once; CPU alone does not count as progress; keep it above 10, the API client's request timeout |
| `autonomy.sessionTimeoutBySize` | `{ "S": 45, "M": 120, "L": 240 }` | Minutes a ticket session may run, by the Size of its ticket, when `autonomy.sessionTimeout` is not set by the project |
| `autonomy.sessionTimeout` | none (the Size decides) | Minutes a ticket session may run (a whole number from 1 to 1440): a value a project sets applies to every Size and replaces `autonomy.sessionTimeoutBySize`. Past it, a [run](autonomy.md#run) kills the session (its process group), labels the ticket `needs-human` with the log path, counts a failure for the circuit breaker and does not retry on Opus; the ticket's Status is left as it is. The docs session after merges is bounded by the same limit |
| `autonomy.schedule` | `"02:00"` | Time of day (`HH:MM`) of the [scheduled run](autonomy.md#scheduled-runs), unless `senior-mode schedule install --at` says otherwise |
| `autonomy.ticketsPerHour` | `0` | Tickets [`serve`](commands.md#the-senior-mode-script) begins in any 60 minutes (`0`, the default, means no limit). It counts ticket starts, not the role sessions a ticket costs (test author, implementer, retries, reviewer, integrator); a resume after a transient error is no start. Past it a new ticket waits for the next poll and the log names this cap |
| `autonomy.sessionsPerHour` | `0` | Safety cap on all the sessions `serve` launches in any 60 minutes, roles and Opus retries included; `0` means 6 per slot (6 × `autonomy.parallel`). Past it any launch waits for the next poll and the log names this cap |
| `autonomy.userSettings` | `false` | Whether `run` and `serve` sessions load the owner's user-level Claude Code configuration (user `CLAUDE.md`, plugins, MCP servers, settings). Off, a session sees only the project's settings and MCP servers and the plugin, the same on every machine ([autonomy](autonomy.md#sessions-without-a-human)) |
| `autonomy.minMemoryMB` | `1024` | Available memory (MB, `MemAvailable`) under which `serve` launches nothing until the next poll; `0` turns the check off. `serve` also waits while the load average is over the CPU count |
| `autonomy.quotaReserve` | `20` | Percent of the subscription's usage windows (five hours and seven days) kept for your own use, `0` to `100`. `serve` may use `B` = 100 minus this, lowered by 10 while a `claude` you started yourself runs, and slows down in bands by `u`, the larger `used_percent` of the two windows: under 0.6 `B` the full `autonomy.parallel`; up to 0.85 `B` half of it (at least 1) and no framing of raw ideas; up to `B` no new ticket, while reviewers, the integrator and finishing sessions go on; from `B` nothing launches until the window resets (held, reason "usage reserve"). The seven-day window 15 points or more over the share of the week elapsed halves the target. With no usable signal `serve` keeps the reactive hold on the usage limit and `autonomy.parallel`, and says "no usage signal" once an hour. `status` and the daily digest print the band |
| `stuck.tokens` | `{ "S": 5000000, "M": 10000000, "L": 20000000 }` | Tokens of every kind (input, output, cache) a `serve` session may use, by the Size of its ticket, before the watchdog [stops it as stuck](autonomy.md#the-watchdog) (the same rule as a stall: the first stop resumes, the second is `needs-human` with a diagnosis). The defaults are generous: the sessions in the usage ledger of this project used 0.1 to 2.5 million; recalibrate them from `retro`'s token figures per Size. Read from the session's transcript, so only for `agent.command` `claude`. The rule of the same error three times in a session's tool results has no setting |
| `serve.interval` | `60` | Seconds between two polls of `serve` (a whole number of at least 1) |
| `serve.grace` | `600` | Seconds `serve` lets running sessions finish after `TERM` before it kills them and labels their tickets `needs-human` (`0`: at once). The unit written by `serve --install` waits this long plus a minute |
| `serve.envFiles` | `[]` | Paths of environment files (a list; `~` is the home directory) that `serve --install` writes into the unit, one `EnvironmentFile=-<path>` line each: a proxy, the `GH_TOKEN` of another owner. The `-` makes a missing file no error. Not an array: `config validate` fails naming `serve.envFiles` |
| `serve.breakerCooldown` | `900` | Seconds `serve` stays paused after `autonomy.maxConsecutiveFailures` ticket failures in a row, doubled at each further pause (15, 30, 60, 120 minutes, up to `serve.breakerMax`); a merged ticket, `senior-mode serve --resume` or 24 hours without a pause start the count again, and `--resume` ends the pause sooner |
| `serve.breakerMax` | `14400` | Seconds, the longest pause of the circuit breaker |
| `serve.backoffBase` | `30` | Seconds before a transient session end (network, API 5xx or 529, Claude startup error) is tried again; doubled at each end in a row, plus a random 0 to 20% |
| `serve.backoffMax` | `900` | Seconds, the longest backoff after a transient end (before the jitter), and the longest launch backoff after sessions that died at startup |
| `serve.unknownBackoffMax` | `60` | Minutes, the longest wait before `serve` retries a ticket whose session ended on an environment failure it does not recognise (`failed: environment: ...` with no known cause): 1, 2, 4... minutes, unless the plugin version or SHA or the head of the default branch changes first |
| `serve.pendingReviewHours` | `12` | Hours after which a pull request that is behind its base and whose review is `pending` (approve, human merge) gets a fresh review. A review older than the last change of `CLAUDE.md` or `.claude/senior-mode.json` on the base branch gets one at once. |
| `serve.fallbackAfter` | `3` | Transient ends (network, API 5xx) in a row of sessions on one model after which a ticket that ended so launches on the `fallback` of its `models` row. A session that ends for its own reasons resets the count. |
| `serve.unknownMaxAttempts` | `3` | Launches of a ticket that ends on such a failure, with nothing changed, before it is labelled `needs-human` with the last output and not launched again until a change or `senior-mode serve --resume` |
| `serve.callTimeout` | `60` | Seconds after which a `gh` call of `serve` is cut (a GraphQL call gets twice as much). The first cut of a poll ends the calls to GitHub of that poll, so a `gh` that never answers costs one timeout, not one per call; the poll goes on with what needs no GitHub and tries again at the next one. `SENIOR_MODE_GH_TIMEOUT` overrides it |
| `serve.worker` | the hostname | The name of this machine's `serve` among the workers that share a board ([spec 327](../specs/327-parallelism-and-scale.md), section 8). It is the `worker` of the ticket leases `serve` holds and the name of the label `worker:<name>` that mirrors them |
| `serve.leaseTtl` | `600` | Seconds a ticket lease lasts (a whole number of at least 1). `serve` refuses to start when it is under three `serve.interval`, naming both values. Part 1 of the leases does not renew: see [Leases](autonomy.md#leases) |
| `serve.sharedPaths` | `[]` | Root files that parallel tickets each add to (`package.json`, `README.md`, a lockfile). When a pull request conflicts with its base only in these files, `serve` rebases it itself with the additive merge helper (`lib/additive.sh`) before it starts an integrator session ([autonomy](autonomy.md)); the helper merges `package.json` as the union of the keys of `scripts`, `dependencies`, `devDependencies` and `peerDependencies` (the same key with two values, or a key one side removed, fails and names it), a Markdown file as both sides appended after the common text (ours first; an edited line fails), and never merges a lockfile: it regenerates it with the install command of its package manager (`pnpm install --lockfile-only`, `npm install --package-lock-only`, `yarn install`) and stages it. Not an array: `config validate` fails naming `serve.sharedPaths`. Read as empty when unset (`config get` does not print it) |
| `serve.dependabot.minReleaseDays` | `7` | Days a version must have been published before a Dependabot pull request that bumps it is ready to merge (a whole number of at least 0; the workspace's own `minimumReleaseAge` of `pnpm-workspace.yaml` when the project sets one and this key does not). `dependabot_assess <pr>` (`lib/dependabot.sh`; serve does not call it yet) reads the `updated-dependencies:` trailer of the pull request's commits and the publish time of each new version (`npm view <name> time --json`), and answers `ready` (patch and minor bumps old enough), `wait` with the instant the youngest version passes, or `human` (a major bump, a changed file in a `protected` zone, or a release age it cannot read: the pull request is for a person, `needs-human`) |
| `sandbox.mode` | `auto` | Whether a session runs in a container ([autonomy](autonomy.md#sandbox)): `auto` uses one when a runtime and a model credential exist, else the host; `required` holds every launch (cause `sandbox`) when it cannot; `off` never looks for a runtime. `setup repo` writes `required` when a runtime exists and the serve unit is installed, and never changes a mode that is set |
| `sandbox.runtime` | `auto` | The container runtime: `auto` finds `podman` (rootless, the reference), then `docker`; `SENIOR_MODE_RUNTIME` names one for tests |
| `sandbox.image` | `""` | The image of sessions, used as is and never built; empty means the project's `.senior-mode/Dockerfile`, built as `senior-mode/<repo>:<12 hex of its sha256>` (the tag changes with the file), else the plugin's base, built from `sandbox/Dockerfile` as `senior-mode/base:<plugin version>`. A failed build holds launches (cause `sandbox`) with the last 20 lines of its output |
| `sandbox.credentialFile` | `~/.config/senior-mode/credentials.env` | File, mode `0600`, whose lines `NAME=value` (`NAME` matching `ANTHROPIC_*` or `CLAUDE_CODE_*`) are the model credential of containers: the token of `claude setup-token`. `ANTHROPIC_API_KEY` is never accepted: subscription auth only |
| `sandbox.network` | `allowlist` | The network of a container: `allowlist` joins an internal network (`network create --internal`, one per repository, no route out and no resolver) whose only way out is the repository's [egress proxy](autonomy.md#egress-proxy), with `HTTPS_PROXY`, `HTTP_PROXY`, their lower-case forms and git's `http.proxy` pointing to it; `none` is `--network none`; `open` is the bridge network with no proxy, and `status` warns `sandbox network: open` |
| `sandbox.memory`, `sandbox.cpus`, `sandbox.pids` | `4g`, `2`, `512` | Limits of a container (read when containers launch) |
| `autonomy.minDiskMB` | `2048` | Free megabytes (the repository's file system and the temporary directory) under which `serve` cleans (merged branches, logs over 7 days) and, if it is still not enough (`git gc --auto` runs too), holds every launch with the diagnosis until there is room; `0` turns the check off |
| `autonomy.maxWorktrees` | `0` | Worktrees of the repository (the main one apart) above which `serve`, before a launch, cleans (`senior-mode clean`, `git worktree prune`) and, if there are still more, holds every launch with the count and the limit (cause `worktrees`); `0` means 4 per slot (4 × `autonomy.parallel`) |
| `autonomy.startupSeconds` | `30` | A session that exits with an error within this many seconds, with a Claude startup message or no output, is a startup failure (a transient end), not the ticket's |
| `notify.mention` | `""` | Who the comment of an [alert](autonomy.md#alerts) mentions (a login, with or without `@`); the repository owner when empty |
| `notify.webhook` | `""` | URL that gets a JSON `POST` `{event, repo, number, url, reason}` for each alert (`needs-human`, `failed`, `breaker` for the circuit breaker's pause, `environment` for a hold of the launches, `recovered` when it is lifted); off when empty. The environment variable `SENIOR_MODE_NOTIFY_WEBHOOK`, when not empty, wins over it: a URL that is its own secret (an ntfy.sh topic, a Slack incoming webhook) then stays out of the tracked config, for instance in an `Environment=` or `EnvironmentFile=` line of the `serve` unit |
| `notify.heartbeat.url`, `notify.heartbeat.interval` | `""`, `300` | The dead-man's switch of `serve` ([autonomy](autonomy.md#dead-mans-switch)): at the end of a completed poll, once `interval` seconds have passed since the last ping, one `POST` goes to the URL (ntfy, healthchecks.io, a webhook); off when the URL is empty |
| `notify.telegram.tokenFile`, `.chat`, `.users` | `""`, `""`, `[]` | Answering [decisions from Telegram](autonomy.md#alerts): the file (mode 0600, outside the repository) with the bot token, the id of the chat that gets the questions, and the user ids that may answer from it (the chat's own id when empty). Off while `tokenFile` or `chat` is empty. `chat` and `users` are numeric ids, as strings |
| `notify.digest` | `true` | Whether `serve` posts `status --since 24h` as a Project status update once a day |
| `notify.digestAt` | `""` | A time of day (`HH:MM`, the local time of the machine that runs `serve`). Once it has passed, `serve` sends one digest a day to the webhook (`notify.webhook` or `SENIOR_MODE_NOTIFY_WEBHOOK`) as a JSON `POST` `{event: "digest", repo, number: null, url: null, reason, digest}`: `reason` is the text, `digest` its facts for the last 24 hours (pull requests merged, tickets done, what waits for a human, tokens and their estimated cost, work in progress and board drift). Nothing is sent when nothing was merged or closed and no token was used, or when there is no webhook; off when empty |
| `notify.batchMinutes` | `60` | Under `serve`, how long the webhook waits to gather the `needs-human` questions into one `decisions` notification (at most one per window); `0` sends them at each poll. `failed`, `breaker` and `environment` alerts are never delayed |
| `decision.ttl` | `168h` | How long a [decision with options](autonomy.md#alerts) (a question raised with `--option`) waits for an answer: a duration (`90m`, `12h`, `7d`, `2w`). Past it, `serve` posts one `decision expired` comment and `status --json` marks the decision `expired`; the ticket stays `needs-human` |
| `agent.command` | `claude` | The headless CLI `run` starts for each ticket and for the docs session, on `PATH` or in `~/.local/bin`; the guards of senior-mode do not hold under another CLI until it supports them (see [Run](autonomy.md#run)) |
| `release.summary` | `true` | Whether `senior-mode release` writes a summary a non-developer can read at the top of the GitHub release body, under `## Summary` ([`release --summary`](commands.md)); `false`: no summary and no session |
| `release.summaryLanguage` | `en` | The language of that summary, `en` or `fr` (the deterministic check on the text is the same in both) |
| `commit.coAuthor` | `true` | `false` makes `run` and `serve` start each claude session with `--settings '{"attribution": {"commit": ""}}'`, which ranks above the user, project and local settings: the commits of a session carry no `Co-Authored-By: Claude` trailer. It also adds a `commit trailers` step to `check`, which fails and names every commit of the branch (those the default branch lacks) whose message has a `Co-Authored-By:` line naming Claude or an `anthropic.com` address, or a `Generated with Claude Code` line |
| `characterize.below` | `50` | The coverage percent (ratchet baseline `coverage.files`) under which an existing file counts as untested: a `refactor` branch that changes it needs a `test(<scope>): characterize <unit>` commit first (`senior-mode untested`); a feature or a bug branch does not (ADR 0034) |
| `characterize.exempt` | `[]` | Globs of files that need no characterization commit, on top of docs, tests, generated files, types and constants |
| `e2e.slots` | `2` | End-to-end suites that may run at once on the machine (the check named `e2e`) |
| `sandbox.verbs` | `[]` | Extra read-only `gh` verbs a sandboxed session may run through the [credential broker](autonomy.md#credential-broker), each as `gh <group> <view\|list\|status\|diff\|checks>` (`gh release view`). `gh pr merge`, `gh auth`, `gh repo`, `gh api` (so any method but `GET`), the secret and key groups and any write verb fail `config validate` naming `sandbox.verbs[<i>]`, and the broker denies them anyway |
| `journeys.required` | `true` | The `journeys` step of `check` (it exists once an accepted spec declares `journeys` in its front matter): a selected journey whose test file is missing, or has no title with the journey id, fails the check; `false` makes it a warning. The selected journeys' test files then run through the `e2e` command (`commands.e2e`, `{files}` replaced by them; without the placeholder the whole suite runs once) under the `e2e` lock; a file that fails runs once more, and a pass is reported `flaky: J1` in the summary. With no `e2e` command the step fails: `senior-mode setup repo --command e2e=...` |
| `slot` | `""` | A shell command that derives the environment of a [session slot](autonomy.md#session-slots) from `SENIOR_MODE_SLOT`: it prints `KEY=VALUE` lines (a `PORT`, a `DATABASE_URL`, a cache directory) that are exported into the session. Empty: the session only gets `SENIOR_MODE_SLOT`. Names starting with `SENIOR_MODE_` are refused |
| `slotDown` | `""` | A shell command, idempotent, that tears down the environment of a [session slot](autonomy.md#session-slots) (for example `docker compose down -v`). It runs in the session's worktree with the slot's environment: before `slotUp`, and after the session whatever way it ends (a SIGTERM included) |
| `slotUp` | `""` | A shell command that brings up the environment of a session slot (for example `docker compose up -d --wait`), run after `slotDown` and before the session. If it fails the session does not start and the message names `slotUp` |

`senior-mode config get <key>` prints a value, with dots for nested keys (`ci.mode`). The optional keys
(`protected`, `secrets`, `envGuard.forbidden`, `review.sections`, `docs.extra`, `github.protection`, `slot`, `slotDown`, `slotUp`)
print `[]` (an empty line for `github.protection`, `slot`, `slotDown` and `slotUp`) when absent (`github.requiredChecks` prints `true`); a key the plugin does not know is an error.

### Multi-repo keys

The keys of [products of several repositories and organizations](multi-repo.md), all optional. A repository that sets none
behaves as before. Only `project.home`, `serve.include`, `serve.exclude` and the `org.*` keys are read today; the others are **planned**, with the
ticket that adds each, and the plugin does not know them yet: `config get` and `config validate` refuse them until then.

| Key | Default | Meaning | Where | Ticket |
|---|---|---|---|---|
| `serve.scope` | `repo` | `project`: one `serve` serves every repository of the Project's served set | repository, local | planned, #402 |
| `serve.include` | `["*"]` | Globs of `owner/name` that bound the served set: a repository that matches none is left out, silently | repository, local | available |
| `serve.exclude` | `[]` | Globs of `owner/name` left out of the served set, silently (`acme/legacy-*`; `*` also matches `/`, the case is ignored) | repository, local | available |
| `serve.repos` | `{}` | Map of `owner/name` to the path of a clone on this machine; a missing clone is made with `gh repo clone` | local only | planned, #725 |
| `serve.repoOrder` | `[]` | Repositories that win a tie in the queue, first to last; the unlisted come last | repository, organization | planned, #455 |
| `autonomy.repoParallel` | `0` | Cap on the sessions of one repository at once, `0` for none beyond `autonomy.parallel` | repository | planned, #455 |
| `epics.available` | `merged` | Default `Available:` of a cross-repo ticket: `merged` (closed) or `released` (closed and contained in a published release) | repository, organization | planned, #399 |
| `org.inherit` | `true` | `false` turns off the read of the organization layer | repository, local | available |
| `org.repo` | `.github` | Repository of the owner that holds the organization layer | repository, local | available |
| `org.path` | `senior-mode` | Directory of that repository that holds it; selects one of several product directories | repository, local | available |
| `org.ref` | default branch | Branch, tag or commit of the organization layer to read, to pin it | repository, local | available |
| `org.allowExec` | `[]` | Keys that run a command (`commands`, `checks`, `packages`, `agent.command`, `slot`, `slotUp`, `slotDown`, `notify.webhook`) accepted from the organization layer; every other key that runs a command is ignored when the organization sets it | repository, local | available |
| `project.home` | written by `setup github --project` | The repository that holds the Project's duties (digest, Ready-by-rule pass); every member names the same one | repository | available |

## Validation and the JSON schema

The file has a JSON schema, `plugins/senior-mode/schema/senior-mode.schema.json`. `setup repo` writes
its URL as `$schema` in `.claude/senior-mode.json` (an existing `$schema` is kept), so an editor
completes the keys and flags a typo as you write it.

`senior-mode config validate` reads the file against the same schema, with no other dependency than `jq`,
and `check` runs it as its `config` step:

```
error: autonomy.maxTicket: unknown key, did you mean maxTickets
error: ci.mode: "actoins" is not one of "local", "actions", "existing", did you mean "actions"
error: autonomy.sessionTimeout: 0 is below the minimum 1
warning: preset: "typescript" is deprecated, use "node"
```

- An **unknown key** is an error, with the closest known key when there is one: a typo no longer
  falls silently back to a default.
- A value **out of its domain** (a type, a list of values, a bound, a pattern) is an error that says
  what is allowed.
- A **deprecated** key or value is a warning, with its replacement; `check` prints it under the `ok`
  of the step.

- A file written for a **newer plugin** is one error, not one per unknown key: when `minVersion` (the oldest
  senior-mode that reads the file) is above the installed version, `config validate` and `doctor` say
  `this config needs senior-mode >= 0.8.0, installed 0.6.0: update the plugin` with the update command, and report
  nothing else of that file. `setup repo` records `minVersion` as the version of the plugin that writes the file, and
  raises it on a later run with a newer plugin; it never lowers it. Without `minVersion`, an unknown key keeps its message above.

A key that the plugin reads but the schema lacks is a bug of the plugin: a test keeps every key of the
defaults in the schema.

## Layers, overrides and process profiles

Customization follows the [levers that add and never lift](../adr/0027-customization-levers-that-add-and-never-lift.md)
([spec](../specs/330-customization-levers.md)).

### Layers

A key takes the value of the highest of five layers; objects merge key by key, a list or a scalar of a
higher layer replaces the lower one. Lowest first:

1. the plugin defaults;
2. the **profile** (`process.profile`, below);
3. the **organization**: `config.json` in the directory `org.path` of the repository `<owner>/<org.repo>` (default
   `.github/senior-mode`; it exists for a user account too), read from its default branch only, or from `org.ref`;
   a pull request or another branch is never read. A file `<git common dir>/senior-mode/organization.json` of the
   machine replaces it when present. `org.inherit: false` turns the read off, and the `org.*` keys come from the
   repository and local layers only (an `org` key of the organization is ignored);
4. the **repository**: `.claude/senior-mode.json`;
5. the **local** file, untracked: `.claude/senior-mode.local.json` at the root of the main worktree.

The organization layer is fetched with one conditional read (ETag) at most every 10 minutes per clone (every hour for
`serve`) and kept in `${XDG_CACHE_HOME:-~/.cache}/senior-mode/org/<owner>/<sha>/`. With GitHub unreachable the last good
copy is used and one line says `org layer: cached <sha>, <age>`; with none the layer is empty and one line says so. A
missing repository or directory is an empty layer, checked again after an hour. Reading it never fails a command.

What the organization may not set (spec 329 §6.1): a configuration that anyone with write access to one repository can
change must not run code on every machine that serves the others.

- **Commands do not inherit.** `commands`, `checks`, `packages`, `agent.command`, `slot`, `slotUp`, `slotDown` and `notify.webhook` are
  ignored when they come from the organization, unless the repository (or its local file) lists the key in `org.allowExec`:
  `{"org": {"allowExec": ["commands"]}}`. `config explain commands.test` says `ignored: runs commands, needs org.allowExec`,
  `config validate` warns, and `status` lists the ignored keys on one line.
- **Machine keys do not inherit.** `serve.repos`, `serve.worker` and `serve.scope` name this machine: ignored, with a warning.
- **The locked base is not liftable by the organization.** A `process.lifts` of the organization is refused with its reason;
  only an accepted ADR of the repository, named in the repository's own `process.lifts`, lifts a gate, and `status` flags it.
  The trust gate is not a key.

The same directory carries what is true of the whole organization: `knowledge/<slug>.md` (a knowledge note, with an
optional `repos` list of globs of repository names), `adr/org-<NNNN>-<slug>.md` (an ADR, optional `paths` and `repos`) and
`vision.md`. They are fetched when something asks for them (the briefing, `check`, `status`), by commit, into
`<sha>/<key>.files/` next to `config.json`. The briefing takes the accepted ones whose `paths` overlap the ticket's and
whose `repos` match the repository's name, **after** the repository's own of the same class and within `context.budget`;
a superseded ADR is not listed, and an invalid item is skipped with one line (`status` lists it). The vision of the
repository is `docs/vision.md` when it exists, else the organization's (in the briefing of a ticket branch: the default branch calls no GitHub); a milestone's `Goal: org:G<n>` always names a goal of
the organization's. A spec or an ADR cites an organization ADR as `adrs: ["org-0003"]`: `check` resolves it from the
cached layer (an unknown id fails only when a layer was read, else it warns). In the `<owner>/<org.repo>` repository,
`check` validates the whole `org.path` directory (notes, ADRs, vision, `config.json` against the schema) and reports the
command keys that repositories must opt into with `org.allowExec`. A repository's own `check` never fails because of an
organization item.

The safety lists (`protected`, `secrets`, `envGuard.forbidden`) are the **union** of the layers: a layer adds to
them, none removes (an empty list in the repository leaves the organization's entries). `senior-mode config explain <key>` prints the value, the layer that won, and every layer's
value with the ones it shadows:

```
wip = 7
winner: local (.claude/senior-mode.local.json)
layers, highest first:
  local         7  wins
  repository    4  shadowed by local
  defaults      1  shadowed by local
```

`senior-mode serve` and `run` read the configuration, the profile files, the lifts' ADRs and the overrides from
the **base branch** (`origin/HEAD`), never from a pull request's head or the working tree
(`SENIOR_MODE_CONFIG_SOURCE=base` does the same by hand). The result is checked first: an invalid one (an unknown
key, an unknown profile, a lift without its ADR) leaves the **last valid** config in force, says so once on
stderr, and says when a valid one returns. The last valid one is kept in `<git common dir>/senior-mode/`; with none yet (first start) the plugin defaults and the strict profile stand, plus the guard lists of the config (`protected`, `secrets`, `envGuard.forbidden`) that parse: a repository's guards are never dropped by a fault elsewhere in its config, and an entry that is not a string is dropped alone. A layer that is not JSON at all leaves the guards unknown: `serve` holds every session and merge (cause `config`) and `run` refuses until the config parses.

### Overrides

A file under `.claude/senior-mode/overrides/` with the path of a plugin file **replaces** it, and
`NAME.append.EXT` **adds** to it: `overrides/skills/review/SKILL.append.md` extends the review skill,
`overrides/agents/reviewer.md` replaces the reviewer agent. Only `skills/`, `agents/` and `templates/` can be
overridden: the hooks and the CLI are the safety base. `senior-mode override list` lists them, `override show
skills/review/SKILL.md` prints the text in force, and `context` tells a session which overrides bind it.
`setup repo` writes a template with its override applied. `config validate` refuses a file that targets nothing
(with the closest plugin file) or a hook.

### Process profiles

The shipped profile is `fast` ([ADR 0034](../adr/0034-autonomous-by-default.md)): a repository with no
`.claude/senior-mode.json`, or with no `process.profile`, reads it. To go back to the strict process, set
`process.profile` in the repository layer:

```json
{ "process": { "profile": "strict" } }
```

`senior-mode setup answers --strictness strict|fast` writes the same choice (see [`setup answers`](commands.md)).

A profile is a file: `plugins/senior-mode/profiles/<name>.json` (shipped), or
`.claude/senior-mode/profiles/<name>.json` in the project (shadows a shipped one of the same name). It has
`description`, `extends` (the profile it derives from), `config` (a layer of `.claude/senior-mode.json` keys) and
`gates` ([schema](../../plugins/senior-mode/schema/profile.schema.json)). `process.profile` chooses it:

```json
{ "process": { "profile": "team" } }
```

- `fast` (the default): no independent review at the merge, a pull request merges once `check` is green and no bound
  stops it. It lifts the review gate by [ADR 0034](../adr/0034-autonomous-by-default.md), so a project needs no ADR of
  its own for it. It does not change the numbers: the autonomous values (merge on, 3 in parallel, no ticket cap, a
  timeout per Size, a breaker at 3) are the plugin defaults, so `strict` has them too.
- `strict` (opt-in, `process.profile: "strict"`): every locked gate stands, the independent review included. The
  profile does not bring back the old numbers: to merge by hand, set `autonomy.merge: false`; to run one ticket
  at a time, `autonomy.parallel: 1` and `wip: 1`.
- A custom profile: `{"extends": "strict", "config": {"wip": 2}}`.

The **locked safety base** is the secret scan, the protected zones, the bash guard, no force-push or
`--no-verify`, `check` green before a merge, and the trust gate; `process.gates` says which stand. Lifting one
means a profile that sets it to `false` **and** an entry in `process.lifts` of the repository layer naming an ADR of
the repository whose status is `accepted` and which is on the base branch. The shipped `fast` profile is the one
exception: ADR 0034 is the record of its review lift. A project profile that lifts a gate, and `strict` with a lift,
still need the ADR:

```json
{ "process": { "profile": "team", "lifts": [{ "rule": "review", "adr": "docs/adr/0016-this-repository-delivery.md" }] } }
```

Without the ADR the lift is refused with the reason (`config validate` fails, the gate stays locked, the daemon
keeps the last valid config). A lift in another layer is ignored. In this version only the review gate can be
lifted: a profile that opens another gate is refused. `status` shows the profile and one `WARNING locked gate
lifted` line per lift.

### Upgrading to 0.9.0: autonomous by default

0.9.0 changes the shipped defaults ([ADR 0034](../adr/0034-autonomous-by-default.md)): the plugin asks for less ceremony
and keeps it for risky work. A project that already has a `.claude/senior-mode.json` loses nothing it chose:

- **A key the project sets keeps its value.** Only a **missing** key takes the new default. `senior-mode config explain
  <key>` says which layer wins, and `senior-mode doctor` lists what the project sets.
- **No file, or no `process.profile`, now reads `fast`.** A project that wants the independent review before every
  merge sets `"process": { "profile": "strict" }`.
- **Security does not change:** the secret scan and secret reads, egress, self-protection, `--no-verify` and `--admin`,
  the dependency audit on high and critical, the protected zones, the trust gate, `audit`, `protected`, `secrets` and
  `envGuard` keep their defaults.

The behaviour changes, and the key that brings each one back when the project does not set it:

| Before 0.9.0 | From 0.9.0 | Go back |
|---|---|---|
| `autonomy.merge` `false` for `run`, `true` for `serve` | `true` for both: a pull request merges once its statuses are green, outside protected zones and security findings | `autonomy.merge: false` |
| `autonomy.parallel` 1, `wip` 1 | 3 and 3 | `autonomy.parallel: 1`, `wip: 1` |
| `autonomy.maxTickets` 3 per run | `0`, no cap | `autonomy.maxTickets: 3` |
| `autonomy.ticketsPerHour` 6 | `0`, no limit | `autonomy.ticketsPerHour: 6` |
| `autonomy.maxConsecutiveFailures` 2 | 3 | `autonomy.maxConsecutiveFailures: 2` |
| `autonomy.sessionTimeout` 90 minutes for every ticket | by Size: S 45, M 120, L 240 (`autonomy.sessionTimeoutBySize`); a `sessionTimeout` a project sets applies to every Size | `autonomy.sessionTimeout: 90` |
| A session that repeats the same error or spends too many tokens runs until it times out | Stopped as stuck after the same error 3 times in its tool results, or above `stuck.tokens` for its Size, as a stall is (first stop resumed, second `needs-human` with a diagnosis) | `stuck.tokens`: very large values; the error rule has no setting |
| A session stalls after `autonomy.stallMinutes` with nothing moving, CPU included | No output and no file change for that long; CPU alone is not progress | none |
| `bestOf.n` 2 | 1 | `bestOf.n: 2` |
| An M ticket: test-author, implementer, reviewer, and a plan | S and M outside the protected zones: one dev session that writes its own red tests, then a light Sonnet reviewer that blocks only on a defect. L or a protected zone: architect plan, test-author, full reviewer, security agent | none |
| `strict` profile, an independent review at every merge | `fast`: no independent review at the merge | `process.profile: "strict"` |
| The pre-push hook runs the full `check` | `check --changed` (about 2 minutes); the full `check` runs once, before the merge. The dependency audit and the registry lookup are cached for 24 hours | none |
| An open decision stops on a person | S and M: the agent applies the recommended option and writes it in the pull request as "decided by the agent". A person is needed for L, high and critical security, and protected zones | none |
| `ready` accepts a ticket an agent filed when it is size S (M from a framing) | S and M. `pick` also takes an L ticket whose spec is on the default branch | none |
| The size budget and the self-review table block a pull request | They warn | none |
| A characterization commit before any change to an untested file | `refactor` branches only | none |
| The skill eval table is asked for the skills and agents of the project too | Only the shipped ones (`plugins/senior-mode/`) | none |
| `brief-guard` refuses a delegation without its seven sections, `proof.sh` can block the Stop | `brief-guard` requires the goal and the verification, advises the rest; `proof.sh` reminds and never blocks | none |

A repository that wants the whole of the old process sets, in `.claude/senior-mode.json`:

```json
{ "process": { "profile": "strict" }, "autonomy": { "merge": false, "parallel": 1, "maxTickets": 3, "ticketsPerHour": 6, "maxConsecutiveFailures": 2, "sessionTimeout": 90 }, "wip": 1, "bestOf": { "n": 2 } }
```

### Model routing table

`models` is a list of rows, and the plugin's own defaults are rows too (the models and efforts of ADR 0004, and ADR 0014's one
retry of the implementer on Opus). A row matches a ticket by `role` (an agent role, a custom role or `*`), `size` and `type` (one
value or a list; absent means any), and chooses `model`, `effort`, `tier`, `provider`, `escalate`, `fallback` and `budget`:

```json
"models": [
  { "role": "implementer", "size": "S", "model": "sonnet", "effort": "medium" },
  { "role": "implementer", "size": ["M", "L"], "model": "sonnet", "effort": "high",
    "escalate": [{ "after": 1, "model": "opus", "effort": "high" }], "fallback": { "model": "sonnet" },
    "budget": { "sessions": 3, "cost": 8.0 } },
  { "role": "reviewer", "model": "opus", "effort": "high" },
  { "role": "*", "type": "chore", "model": "haiku", "effort": "low" },
  { "role": "implementer", "type": "chore", "provider": "local", "model": "qwen3-coder", "tier": 1, "effort": "low" }
]
```

The row with the most dimensions that are not wildcards (role, size, type) wins; among equal rows the one of the highest layer
(local, repository, organization, profile, plugin) wins, each layer's `models` being read on its own, not merged with the
others. Within one layer, rows with as many dimensions but not the same ones (a role and a type against a role and a size)
are ordered by the file: the later row wins. Two rows of one layer that name the same dimensions and both match one ticket are an
error of `config validate`, which names both. With no `models` key, every role resolves as the plugin's rows say. `senior-mode
config explain models.<role>.<size>.<type>` (`models.implementer.M.bug`) prints the winning row and the rows it shadows, each with
its layer and why.

`config validate` also checks the floors for every role, size and type: the model of `reviewer`, of `security` and of each
blocking reviewer role differs from the implementer's and has a tier at least as high (`haiku` 1, `sonnet` 2, `opus` 3, a family
name inside a full model id counts). A model of another family needs `tier` in its row, for the implementer's and the
reviewers' rows. `provider` is accepted by the schema and not read yet.

A session launches on the row that resolves for its role, size and type: its `model`, and `effort` as `--effort`. A row of the
plugin's layer leaves the model to the caller, so with no `models` key every session runs as it always did; only a row of a layer
above it chooses.

- `escalate`: `[{after, model, effort}]`. After `after` sessions of the role on the ticket that failed as the ticket's (a transient
  end, a usage limit or a rejected model is not one), the next session uses the last step reached; a step never lowers the tier.
  `autonomy.escalate: false` turns the steps off. The plugin's implementer row is ADR 0014's one retry on Opus (`after: 1`).
- `fallback`: `{model, effort}`. After `serve.fallbackAfter` transient ends in a row on a model, a ticket that ended so resumes on
  the fallback; a fresh ticket probes the first model again, and a session that ends for its own reasons resets the count.
- `budget`: `sessions` (sessions of the role on the ticket, a resumed one not counted), `cost` (API-equivalent dollars of the
  role's sessions on the ticket, from the ledger) and `minutes` (the wall clock of a session, instead of `autonomy.sessionTimeout`).
  Checked between sessions: a used-up budget stops the role, the ticket is `needs-human` with the cause `budget`, the row and the
  figures; it is not a failure for `autonomy.maxConsecutiveFailures`. A `cost` on a model with no price (`config validate` warns)
  is not enforced.
- A model that the CLI rejects (`issue with the selected model`, `model_not_found`): the session is not a failure; one `config` alert
  names the row, and the ticket goes on with the plugin's row of that role. `status` lists the rejected rows (`rejectedRows`)
  while they are configured. If the plugin's row is rejected too, or breaks a floor, the ticket is `needs-human` with the cause `config`.
- The floors are checked again when a session is about to launch: a reviewer or security row that is the implementer's model or
  below its tier holds the launch, with one `config` alert (the reviewer's ticket is `needs-human`, the implementer's stays Ready).

### Custom roles

`roles` adds a reviewer or a step to the pipeline, each named `[a-z0-9-]+` and never as a built-in agent (`architect`,
`implementer`, `ops`, `researcher`, `reviewer`, `scout`, `security`, `test-author`):

```json
"roles": {
  "designer": {
    "agent": ".claude/senior-mode/roles/designer.md", "kind": "reviewer", "blocking": true,
    "checklist": "docs/review/design.md", "model": "opus", "effort": "medium",
    "when": { "paths": ["src/ui/**", "**/*.css"], "labels": ["ui"], "sizes": ["M", "L"], "types": ["feature"] },
    "budget": { "sessions": 2, "minutes": 30 }
  },
  "legal": { "agent": ".claude/senior-mode/roles/legal.md", "kind": "step", "position": "after-implement",
             "when": { "labels": ["privacy"] }, "blocking": false }
}
```

`kind` is `reviewer` (reads the pull request) or `step` (a session before or after the ticket's, `position`
`before-implement` or `after-implement`, the default). `agent` is a Claude Code agent file of the repository, read from the base
branch: its front matter needs `name`, `description` and `tools`. A reviewer's `tools` can only narrow the built-in reviewer's
read-only set (`Read, Grep, Glob, Bash`): `Edit`, `Write` or any other tool is an error of `config validate`, which names the role
and the file. A role needs `when` with at least one dimension, or `always: true`.

`when` has the dimensions `paths`, `labels`, `sizes` (`S`, `M`, `L`) and `types`. The dimensions are ANDed, the values of one are
ORed, and an absent dimension matches anything. `paths` are globs as [`protected`](autonomy.md#protected-zones) reads them, matched
against the files of the diff, or, for a step before the work, against the ticket's Paths. The selection (`role_select`) is a pure
function of the ticket, the diff and the configuration, in the order of `roles`. The pull request body gets a `## Roles` block that
lists each selected role with the dimensions that matched (`paths, labels, sizes`). The sessions of the roles are launched by a
later release (#405).

### Event hooks

`hooks.on` lists the hooks that the daemon calls on its events (`ticket.starting`, `ticket.started`, `pr.opened`,
`review.finished`, `pr.merging`, `pr.merged`, `needs-human`, `daemon.alert`, `release.published`):

```json
"hooks": {
  "timeout": 30, "maxConcurrent": 4, "maxAge": 3600, "env": ["SLACK_WEBHOOK_URL"],
  "on": [
    { "name": "slack", "event": ["needs-human", "release.published"], "run": ".claude/senior-mode/hooks/slack.sh" },
    { "name": "freeze", "event": "pr.merging", "run": ".claude/senior-mode/hooks/freeze.sh", "block": true, "timeout": 10 },
    { "name": "audit", "event": "pr.merged", "url": "https://hooks.example.com/sm", "secretEnv": "AUDIT_SECRET",
      "when": { "sizes": ["M", "L"] } }
  ]
}
```

A hook has a `name` (`[a-z0-9-]+`, unique), one or a list of `event` (no wildcard) and exactly one of `run` and `url`. `run` is a
script under `.claude/senior-mode/hooks/`: no `..`, no symlink on the path. `url` is https, or http for localhost. `block: true`
is for `ticket.starting` and `pr.merging` only, and for a `run` hook only. A secret is named by variable (`secretEnv`,
`hooks.env`), never written: a value that looks like a token or a credentialed URL is an error, and `config validate` does not print
it. A misspelt key names the closest one (`hooks.on[0].evnet: unknown key, did you mean event`).

The payload of an event is one JSON object (`plugins/senior-mode/schema/hook-event.v1.json`, one frozen example per event in
`plugins/senior-mode/schema/fixtures/v1/`): numbers, titles, labels, sizes, paths, URLs and `external`, never an issue or pull
request body or a comment. Its `id` is a hash of the event, its subject and its sequence, so a replay has the same id. The daemon
writes each event to `events/pending/<id>.json` of its state directory before it goes on. Running the hooks comes in a later release.

### Diagnosing the configuration

`senior-mode doctor` reads the configuration like `config validate` does and adds the rest of the installation
(tools, logins, hooks, board, ruleset). Each finding names its layer and the command that fixes it. Its
"Customization" section answers "what did we change?": the profile, the lifted gates with their ADR, the overrides and
the values each layer sets. See [`senior-mode doctor`](commands.md).

## Project review sections

`review.sections` is a list of Markdown checklist files, relative to the repository root. The
`review` skill reads each one and applies it as an extra section of its review. This is where a
project puts checks the plugin cannot know: a regulated activity, a stack, a company rule.

```json
{ "review": { "sections": ["docs/review/payments.md", "docs/review/api.md"] } }
```

```markdown
# Payments

Apply when the diff touches `src/billing/`.

- Amounts are integers in cents, never floats.
- Every webhook handler verifies the signature before reading the body.
- A new provider call has a timeout and a retry that cannot charge twice.
```

- Write each file as a checklist a reviewer can answer from the diff, with the condition for
  applying it on top. Findings come out in the review comment like any other.
- The reviewer reads the files from the base branch, so a pull request cannot weaken its own checks;
  a section file added or changed by the pull request applies from the next one.
- A missing file is reported by the review, not skipped silently. A section adds checks; it does not
  lift the rule for protected zones.
- Setup does not write this key. Add it by hand; without it, no extra section applies.

## Query-count helper

An N+1 (one query per record of a list) passes every test that only checks the rows. When the project uses Prisma
(node), SQLAlchemy or Django (python) or sqlx (rust), read from `package.json`, `pyproject.toml`, `requirements*.txt`,
`Pipfile` or `Cargo.toml` at the root, `senior-mode setup repo` offers the preset's helper and records its path:

| ORM | Default path | Use |
|---|---|---|
| Prisma | `test/support/query-count.ts` | `new PrismaClient().$extends(countQueries)`, then `queriesOf(fn)` and `expectQueries(n, fn)` |
| SQLAlchemy | `tests/query_count.py` | `count_queries(engine)` and `expect_queries(engine, n)`, context managers |
| Django | `tests/query_count.py` | `count_queries()` and `expect_queries(n)`, context managers |
| sqlx | `tests/support/query_count.rs` | `queries_of(fut)` and `expect_queries(n, fut)`, counting the `sqlx::query` events (needs `tracing` and `tracing-subscriber`) |

```json
{ "performance": { "queries": { "helper": "test/support/query-count.ts" } } }
```

A file already at that path is kept, and so is a `helper` the config already names (nothing is written then). A
project with no supported ORM gets nothing, and `setup repo` prints `queries: not measured`. The
[`test-author`](agents.md#test-author) and the [`tdd`](skills.md#tdd) skill write the journey test of a list with
it: the count for 1 record, then the same count for 10; a list that queries once per record fails with
`expected <n> queries, got <m>`.

## Checks

The check list is the one list of things that must pass. The `pre-push` hook, `senior-mode check`
and, in `actions` mode, the workflow all run it, from the repository root.

- Setup derives one check per stored command, named after it, in the order lint, typecheck, test,
  build, e2e.
- It adds `commit subjects` (every commit of the branch is a Conventional Commit) when the
  `commit-msg` hook is senior-mode's own.
- Checks you add by hand are kept on re-run. `senior-mode setup repo --command test="npm test"`
  replaces the command of the check with the same name.
- `senior-mode check` prints `ok`, `skip` or `FAIL` per check with the time it took. A failure prints one line per finding, `<file>:<line> <check> <message>`, 10 at most then `… <n> more`, when the output has `file:line[:col]` lines (compilers, ESLint unix, ruff, golangci-lint, clippy short); any other output is shown as its last 20 lines. The `fix: <command>` of the check (`"fix"`) follows when it has one. The output of a passing check is not printed. The dependency audit shows every blocking advisory, up to 100.
  The full output of a failed check is kept in `senior-mode/check-logs/<time>-<pid>-<check>.log` of the git
  directory (the 20 latest are kept) and its path is printed as `full log: <path>` under those lines.
  A check whose first output line is `skipped: <reason>` passes and prints `skip <name>: <reason>`,
  so a check that had nothing to do is visible instead of a silent `ok`.
- `senior-mode check` keeps the time of every check in `senior-mode/check-times.jsonl` of the git directory: one line a check with
  `ts`, `branch`, `check`, `seconds` and `status` (`pass`, `warn` or `fail`); a cached check is a line of 0 seconds. A tier 2 run
  whose checks add up to more than `check.budget` seconds (120 by default) prints `warning: check took 3m10s, over the 2m budget;
  slowest: test (1m50s)`. Under `run` or `serve` it also files `perf(check): <name> is the slowest check over the budget` (Size S,
  `P2 later`, label `check-budget`, the last 5 times of the check in its body), reusing the open issue of that title, so a slow check
  never opens two. A cached check counts zero, and `check --all` or `--tier 3` is not held to the budget.
- A new check warns before it blocks. A check with `"since": "2026-11-27"` that fails prints `warn  <name>` with its findings and
  passes for `check.warnDays` days (14 by default) after that date; from the day after, it blocks as any check. `setup repo` stamps
  `since` (today) on every check it adds to a configuration that already had checks, and leaves the existing ones alone; a new
  project starts blocking at once, and so does a check without `since`. The secret scan and the dependency audit never warn: a
  `since` on them is a configuration error. `.claude/senior-mode.json` is a protected path, so moving a `since` forward is a human's
  change.
- A check may say when it runs with `"tier": 2` or `"tier": 3`. A check with no `tier` is tier 2, so an existing
  configuration behaves as before. `senior-mode check` and the `pre-push` hook run tier 2; a tier 3 check (the
  heavy ones) is skipped there with `heavy: <name> runs after the push`. `senior-mode check --tier 3` runs the
  tier 3 checks alone, and `senior-mode check --all` runs both tiers. A tier 3 run is not recorded for `publish`. `senior-mode publish` starts the tier 3 run detached and reports it as the [heavy status](autonomy.md#the-heavy-status).
  Any other tier, or a `tier` on the `secret scan` or the `dependency audit` (built-in, always tier 2), is a
  configuration error that names the key (`checks[1].tier must be 2 or 3, not 4`).
- A tier 2 check may carry `"lane": "full"` (e2e, the slowest suites). In the [fast lane](autonomy.md#lanes) of a ticket,
  `senior-mode check` and the `pre-push` hook skip it with `deferred: <name> (fast lane)`, and `senior-mode publish` starts the
  heavy run for it, so `senior-mode/heavy` is required for the merge and covers it; in the full lane it runs at every push. `check
  --all` and `check --tier 3` run it. Only the value `full` exists: a lane never removes a check from the merge bar.
- `check.edit` lists tier 1 fixers (formatter, `lint --fix`). After each edit of the agent, the `edit-fix` hook runs them on that
  file, one after the other, each for at most 10 seconds and the hook for at most 15; a fixer that runs longer is killed and
  the agent is told `edit-fix: <fixer> timed out`. It never blocks and never fails the edit: what the fixers leave unfixed
  goes back to the agent as `<file>:<line> <message>` lines (10 at most) from the `file:line` lines of their output. A file
  that git ignores or that is outside the repository gets no fixer, and without `check.edit` the hook does nothing.
- A check may list the files it reads with `"inputs": ["src/**", "eslint.config.js"]` (globs). A success is then kept under a
  key made of the check's name and command, the blob ids of the tracked files the globs match, the configuration and the
  lockfiles (`package-lock.json`, `pnpm-lock.yaml`, `yarn.lock`, `Cargo.lock`, `go.sum`, `uv.lock`...), and the next run prints
  `ok    <name> (cached)` without running the check while that key is unchanged: a change outside the inputs, such as
  `docs/a.md`, does not miss it. Only successes are kept, never while a matching file has uncommitted changes (the
  check then runs, every time), and a check with no `inputs` always runs. The results are in `senior-mode/cache` of the
  common git directory, so every worktree of the repository shares them. A run narrowed to the changed paths (`--pre-push`,
  `--changed`) neither reads nor writes it. `senior-mode check --no-cache` runs every check.
- When the branch adds or changes a Prisma schema (`*.prisma`) or a SQL migration (`*.sql`), `senior-mode check` runs the
  `foreign keys` step (tier 2): a foreign key the branch adds (a Prisma `@relation` with `fields`, `REFERENCES` or
  `FOREIGN KEY` in SQL) needs an index that starts with that column, or it fails with `<file>:<line>` and the column. The index is a
  `@@index`, `@@unique` or `@@id` of the model, `@unique` or `@id` on the field (Prisma), or a `CREATE INDEX`, `PRIMARY KEY` or
  `UNIQUE` anywhere in the SQL of the tree (an earlier migration counts). A key the base branch already had is not reported, and
  with no schema or migration change the step does not run.
- When the branch adds or changes a migration, `senior-mode check` runs the `migrations` step (tier 2): the linter named by
  `performance.migrations.linter` on those files only, never on a migration the branch leaves alone. `squawk` (Postgres) fails,
  naming `<file>:<line>` and the rule, on an index created without `CONCURRENTLY`, a `NOT NULL` column with no default, a column
  renamed or dropped, a type changed or a constraint added without `NOT VALID`; `django-migration-linter` is the linter of a
  Django project (a `manage.py` at the root) and lints the changed migration modules by name. `performance.migrations.paths`
  (globs) says which files are migrations; the default is `**/migrations/**/*.sql`, or `**/migrations/*.py` for Django. With no
  linter, or one that is not installed, the step says `migrations: not measured` and passes: the reviewer applies the
  expand/contract checklist. A diff with no migration does not run it.
- A spec can name its hot paths in an optional `## Hot paths` section (the [spec template](skills.md#spec) has it): one list
  item per path, with the path glob and the benchmark that measures it between backquotes, then why it is hot
  (``- `src/billing/**`: benchmark `invoiceTotal`, called for every line``). When the branch's diff falls under the `paths` of
  such a spec, `senior-mode check` runs the `hot paths` step (tier 2): it fails, naming `<spec>:<line>`, the path and the
  benchmark, when the benchmark's name appears in no tracked file that is not Markdown. With no `performance.bench.command` the
  step says `bench: not measured` and passes; a spec with no such section is never checked. The presets name the tool of the
  command: `vitest bench` (node), `pytest-benchmark` (python), `criterion` (rust), `go test -bench` with `benchstat` (go).
- In the heavy run (tier 3: `senior-mode check --tier 3`, `--all`, and the run `publish` starts after the push), when the diff falls
  under the path of a hot path, the `perf` step runs `performance.bench.command` twice on the merge base and twice on the head, in
  the same slot and interleaved, and compares each benchmark the touched hot paths name. The command writes a JSON object of
  benchmark name to median to the file `{out}` stands for, or prints it. A benchmark whose mean median is slower on the head by
  more than `performance.bench.threshold` percent (default 10) fails the heavy status, naming the benchmark, both medians and the
  change. Two runs of one commit that differ by more than the threshold make the result `unstable`: the step fails, the pull
  request gets `needs-human` and an issue is filed for the benchmark, it is never reported as a pass. Without
  `performance.bench.command` it says `bench: not measured`.
- On a push the `pre-push` hook runs `senior-mode check --changed` ([changed checks](#changed-checks)), which gives the
  checks the paths the branch changes against the merge base, in a file named by `SENIOR_MODE_CHANGED_FILES`
  (unset in a full run). A check that can narrow itself to them does; the others ignore it. The hook that `setup repo`
  installs does this when `senior-mode` is on the `PATH`, and otherwise runs the check list itself with the pushed
  paths. A narrowed run is not recorded for `publish`: `senior-mode check` without a flag, `publish` and CI run every
  check in full (ADR 0034).
  This repository's `script tests` check (`.github/scripts/script-tests.sh`) runs its test files in
  parallel, one per CPU, and on a push only those the changed paths touch: a changed test, or a test that
  names the changed file; a path no test names (or `bin/senior-mode`) runs them all.
- Two `check` runs at once (parallel sessions in two worktrees) share no temp path: each run gives its checks
  a `TMPDIR` of its own, removed when it ends (the `e2e` suite gets one too, its machine-wide slot lock
  does not), and the `script tests` check gives its test files a temp directory and an `XDG_RUNTIME_DIR`
  of their own. A check that needs a port or a fixed name derives it from `TMPDIR`, or from
  `SENIOR_MODE_E2E_SLOT` for the `e2e` check, never from a constant.
- A node project that declares dependencies but has no `node_modules` fails at once with
  `dependencies not installed: run <install command>`, before any check runs.
- When `envGuard.forbidden` lists something, setup adds the `env guard` check (below).
- `check` starts with three built-in steps that are not in the list: the `secret scan`, which cannot be
  turned off, the `dependency audit`, which `audit: false` turns off, and the `new dependencies`
  lookup (all below). A passing check
  that has warnings prints them under its `ok`.

Not in the list yet: spec drift (planned, no milestone yet). You can add your own as a check entry.

### Secret scan

`senior-mode check` reads the lines your branch adds (`git diff <base>...HEAD`, the base being the
default branch) and fails on a provider key (AWS, GitHub, GitLab, npm, Stripe, Slack, Google, OpenAI,
Anthropic, SendGrid, Azure storage), a JWT, a URL with credentials (`scheme://user:password@host`, the
user may be empty: `redis://:password@host`), a private key, or a value of 16 characters or more
assigned to a name such as `password`, `secret`, `token` or `api_key`. That last kind is a heuristic,
not an entropy measure: the value needs a letter and a digit, and placeholders, brackets and dotted
identifiers (`process.env.TOKEN_1`) are left alone. In a URL, the password is skipped only when
it is, as a whole, one template (`${X}`, `$(X)`, `$X`, `{X}`, `{{X}}`, `%(x)s`, `%s`, `<x>`, `***`, with `X` an
identifier) or, as a whole, a word such as `password`, `changeme`, `your_password` or `test`; a short password,
one with digits (`Secret123`) or one that merely contains a template or `test` (`Zq9{x}`) is reported. Known
trade-off: a real password that is only `$name` or `{name}` is taken for a template and not reported. A password made only of digits is a port (`https://host:443@evil.invalid`) and is not reported. The scan prints `file:line: kind` and never the value. The patterns
are in `plugins/senior-mode/secret-patterns`.
Without a default branch to compare with, the scan shows as `skip`.

A false positive is lifted by a human: add `<sha256 of the value> <reason>` to
`.claude/secret-allowlist` and merge that change first (compute the hash with
`printf %s '<value>' | sha256sum`). The value is the key, token or password itself, without the name or
quotes; for a URL it is the whole URL, up to the first quote, backtick, comma or closing bracket, and for a private key the whole block from the `BEGIN` line to the
`END` line, so `printf %s "$(cat key.pem)" | sha256sum` for a file that holds only the key. An entry
lifts that value and nothing else. The file is read from the base branch, so a pull request cannot
allowlist its own secret; `setup` adds it to `protected`, and agents in a run cannot write it.

The scan reads the net diff of the branch. A secret added in one commit and deleted in a later one is
already in the pushed history: rotate it, do not just delete it. It does not read binary files or
commits that are not part of `<base>...HEAD`.

### Dependency audit

`senior-mode check` runs the audit tool of the lockfile at the repository root, whatever the preset:

| Lockfile | Command | Install it with |
|---|---|---|
| `pnpm-lock.yaml` (before `package-lock.json`) | `pnpm audit --json` | `npm install -g pnpm` |
| `package-lock.json` | `npm audit --json` | Node.js |
| `requirements.txt` | `pip-audit -r requirements.txt -f json` | `pipx install pip-audit` |
| `go.sum` | `govulncheck -json ./...` | `go install golang.org/x/vuln/cmd/govulncheck@latest` |
| `Cargo.lock` | `cargo audit --json` | `cargo install cargo-audit --locked` |

A high or critical advisory fails the check and is printed as `critical: <package> <advisory>, fixed in
<version>`. An advisory of another severity, or with none, passes and is printed as a `warning:` line:
`pip-audit`, `govulncheck` (only the vulnerabilities your code calls) and `cargo audit` give no
severity, so Dependabot is the net for those. A missing tool fails the check and says how to install
it, and so does a tool that gives no usable answer (no network): nothing was audited. Without any of
these lockfiles the step shows as `skip`. Yarn, Bun, uv and Poetry lockfiles are not audited yet, and
only the repository root is looked at: a `go.sum`, `Cargo.lock` or `requirements.txt` in a
subdirectory is not audited (a root pnpm or npm lockfile covers its workspaces). `requirements.txt` is
not a lockfile: `pip-audit` resolves what is unpinned when it runs, so the result is for today's
resolution. A dependency `pip-audit` skips (a local path, `-e`, a package the index does not know) is a
`warning: not audited:` line.

Each tool runs under `timeout` (600 seconds, `SENIOR_MODE_AUDIT_TIMEOUT` changes it) when the machine
has it, and a tool that hangs fails the check saying it timed out; without `timeout`, nothing bounds it.

The verdict is kept 24 hours: a pass on the same lockfiles is not audited again (`skip  dependency audit: audited clean 3 h
ago`), a changed lockfile or an older verdict is. Only a pass is kept, so a high or critical advisory blocks on every run.
The cache is `senior-mode/scan-cache` of the git directory.

`"audit": false` turns the step off, and `senior-mode status` prints `Dependency audit: off` while it
is. Turning it off is a human's call.

### New dependencies

Agents invent package names, or mistype popular ones, and an attacker can publish under that name
(slopsquatting). The `new dependencies` step looks up every dependency the branch adds, against where it
left the default branch, to a `package.json`, `requirements*.txt`, `pyproject.toml` (PEP 621 and
Poetry), `Cargo.toml` or `go.mod`, on its registry (npm, PyPI, crates.io, the Go module proxy). Local,
git, URL and indirect Go dependencies are left out. The step fails when a package:

- is not on its registry;
- was first published less than `security.minPackageAgeDays` days ago (default 30);
- had fewer than `security.minWeeklyDownloads` downloads last week (default 50; crates.io gives 90
  days, divided by 13; the Go proxy gives none, so Go modules are not held to it).

A name one or two letters from a popular package of `popular-packages` (in the plugin) is a warning.
A registry that does not answer leaves its packages unchecked and says so: the step is a `skip` when
none answered, and a warning names the unchecked packages otherwise. Both thresholds are whole numbers
from 1. `SENIOR_MODE_REGISTRY_TIMEOUT` bounds each request (15 seconds).

A lookup that every registry answered and that passed is kept 24 hours for the same lockfiles, dependencies and thresholds
(`skip  new dependencies: looked up clean 3 h ago`); a failure or an unanswered registry is looked up again. The secret
scan of the diff has no cache and never skips.

### Environment guard

Agent machines use development environments only. Name what must never be there, and the check
enforces it:

```json
{ "envGuard": { "forbidden": ["db.prod.example.com", "prod-project-ref", "/acct-[0-9]{12}/"] } }
```

An entry is a literal string, or an extended regular expression between slashes. Run
`senior-mode setup repo` after adding the key: it copies `.githooks/env-guard.sh` (a script of your
own with that name is kept) and adds the `env guard` check. The check fails when an entry appears in
any `.env*` file under the repository (tracked or not, `.git` and `node_modules` left out) or in the
environment variables of the process that runs the checks. It prints file names, variable names and
line numbers, never a value or a pattern. Remove the key and the check shows as `skip`. It is not a
secrets scanner: it catches the production host, ref or account you listed, not any secret.

## CI mode

| `ci.mode` | What setup does |
|---|---|
| `local` | Disables the repository's workflows on GitHub (files kept). Checks run before each push; `senior-mode publish` sets `senior-mode/ci`. |
| `existing` | Reuses the project's CI ([ADR 0022](../adr/0022-adapt-to-the-existing-project.md)): no workflow is disabled and no `senior-mode.yml` is written; the ruleset requires the project's own contexts (`workflow.ci.required`) next to `senior-mode/ci`, `senior-mode/review` and `senior-mode/security`. A check that a job of `ci.jobs` covers is not run again by `check --ci-only` or by `publish`: the state of that job on the commit is read instead (`success` passes, a running or missing job is `wait`, a failure fails with the URL of its run). `setup repo` proposes it when workflows ran on pull requests in the last 30 days; the pre-push hook still runs the covered commands so a push fails fast. |
| `actions` | Adds `.github/workflows/senior-mode.yml`: on pull requests and pushes to the default branch, it installs dependencies (with caching), runs the checks, sets `senior-mode/ci`, runs a dependency review, and releases (below). Re-enables it if `local` disabled it before. |

Switch with `senior-mode setup github --ci actions` (or `local`, or `existing`), then `senior-mode setup repo`.
Your other workflows stay as they are in `actions` mode; turn one back on with `gh workflow enable <name>`.

When `github.protection` is `local` (private repository on GitHub Free), setup keeps or forces `ci.mode` `local`:
the pre-push hook is the only gate on a push, because nothing makes GitHub wait for the statuses. `run` and `serve`
still merge, with senior-mode as the gate (see `github.protection` above); anyone with push access can still push to
the default branch, and the audit workflow only reports it. Upgrade or go public, then run `senior-mode setup github`
again to get the ruleset and `"ruleset"`; `ci.mode` stays `local` until you pass `--ci actions`.

`setup github` also turns on Dependabot alerts, secret scanning and push protection where the plan
allows it. It turns on no Dependabot security updates; for a node project without Dependabot or Renovate config it writes a weekly `.github/dependabot.yml`; see [GitHub's scanners](autonomy.md#githubs-scanners).

### Following the project's workflow

`senior-mode setup repo` reads the repository and GitHub (never changes them) and records what differs from
senior-mode's defaults under `workflow`; `--dry-run` prints the findings with their evidence and writes
nothing, `--adopt` opens them as one pull request, `docs: adopt senior-mode`. A question it cannot ask
takes the recommended answer, printed as `ask: ... (assumed)`. A key you already set is kept. Without a
`workflow` key nothing below applies.

The pull request conventions (`workflow.pr.title`, `pr.link`) are read from the last 50 merged pull requests, but not
below 5: with fewer, nothing is recorded and setup says `not enough history`, so the default stays.

| Key | Used for |
|---|---|
| `workflow.model`, `base`, `integration` | `trunk`, `integration` or `gitflow`; `base` is the production branch, `integration` the branch tickets start from and their pull requests target (`start`, `run`, `serve`, `ready`, `check`, the hooks) |
| `workflow.release.branches`, `release.hotfix` | Release lines a ticket may target with a `Base: release/1.4` line (else it is `needs-human`), and the prefix of a `hotfix` ticket's branch, cut from `base` |
| `workflow.branch.pattern`, `branch.types` | Branch name with `{type}`, `{issue}`, `{key}`, `{slug}` (default `{type}/{issue}-{slug}`) and the project's names for `feat`, `fix`, `chore`; the pattern also maps a branch back to its ticket for `status` and `clean` |
| `workflow.commit.format`, `pattern`, `scopes` | `conventional`, `ticket-prefix` or `free`; the regex the `commit subjects` check and the `commit-msg` hook enforce (`free`: any subject, and no release-please configuration) |
| `workflow.pr.template`, `title`, `link` | Template whose headings a pull request keeps, title style, and the keyword that links the issue; `ready` refuses a pull request that differs |
| `workflow.merge` | `rebase`, `squash` or `merge`: `run`, `serve` and the merge helper use it, and `setup github` allows it in the ruleset without `required_linear_history` and keeps the repository's other methods |
| `workflow.unmapped` | Written by `setup github` and `setup repo`: what an organization ruleset requires and senior-mode cannot satisfy, as `organization ruleset "<name>" requires <rule>` (an approving review, merge methods without the project's, a status context senior-mode does not publish, a merge queue, signed commits). While one is there `run` and `serve` do not merge in the repository and the pull request waits for a person ([Organization rulesets](autonomy.md#organization-rulesets)); a rerun of `setup github` refreshes the entries |
| `workflow.labels` | The project's own label that stands for a senior-mode one (`"type:bug": "bug"`); `setup github` does not create the mapped ones |
| `workflow.tracker` | `{ "kind", "key" }` of an external tracker; a ticket carries its key in a `Tracker: ABC-123` line, and a pattern that needs the key labels a ticket without one `needs-info` |

The ruleset still covers the default branch only: a project that works on `dev` is not protected there by
`setup github`.

### Architecture survey of a legacy project

On a project recorded `adopt.kind: legacy`, `senior-mode setup repo --adopt` also surveys the architecture, and the one pull
request `docs: adopt senior-mode` holds the result: the prose map in `docs/architecture.md` (with the generated block after it),
knowledge notes with `origin: "survey"` (`Risk: <zone>` notes for the zones with a signal: high churn and fixes, no tests,
nothing imports it and no change in 12 months, many `TODO`), retroactive ADRs, `architecture.rules` with the baseline of the
violations that exist, and a proposal of `protected` globs for the security-sensitive paths (listed, never applied).
`senior-mode survey` prints the measures as JSON (churn and fix ratio per zone over 12 months, tests next to the code, `TODO`
density, imports between zones, the coverage report); the architect agent reads them and writes drafts under `.claude/survey/`,
which setup checks against `survey.maxNotes`, `survey.maxAdrs` and `survey.maxRules` and removes once the pull request is open.
`--dry-run` prints the measures and the files, and writes nothing.

A retroactive ADR carries `retroactive: true`, `confidence` and `evidence`. `high`: the reason is stated in a commit, a pull
request, the README or a comment (it needs `evidence`, else it is `medium`); `medium`: the code follows it nearly everywhere and
no reason is stated; `low`: inferred. Below `high`, `Why` says "Not documented, owner to fill": a reason is never invented. A `low`
ADR is `proposed` and binds no agent until you set `accepted`. The pull request lists each file with its confidence and a
checkbox; you validate by editing or deleting files, and the merge is the validation. A second run never rewrites a file: new
findings come as a separate pull request.

Once merged, agents follow the project's conventions before senior-mode's defaults. The briefing opens its project block with
`Project conventions`: the `workflow` keys, the architecture rules, the notes of kind `convention` whose `paths` overlap the ticket,
then `CLAUDE.md` and the lint configuration; the implementer and the test author follow it, and the reviewer flags a diff that breaks
it. The secret scan, protected zones, independent review, a green `check` and tests for new behaviour still apply.

## Knowledge notes

A note is a Markdown file `docs/knowledge/<slug>.md` (`<slug>` kebab-case, one fact per note) that tells agents what
the code does not: a trap, a rule the code follows, a procedure that is not obvious, why something is as it is.

```markdown
---
paths: ["src/billing/**", "src/lib/money.ts"]
verified: 2026-11-23
origin: "#312"
kind: pitfall
---

# Reordering imports in billing breaks currency rounding
```

- `paths`: a non-empty list of globs (the dialect of `protected`): the files the note is about.
- `verified`: `YYYY-MM-DD`, not in the future: when a person or an agent last confirmed the note is true.
- `origin`: `#<n>` (the ticket or pull request that taught it; several, `#41, #57`, when more than one did), `retro`, `survey` (written by the [adoption survey](#architecture-survey-of-a-legacy-project)) or a path under `docs/spikes/`.
- `kind`: `pitfall`, `convention`, `howto` or `context`.
- The body (after the front matter) has at most `knowledge.maxLines` lines (default 40): a longer subject is split in notes, or becomes an ADR or a spec.

The session briefing lists the notes whose `paths` overlap the ticket's Paths, each with its age: `verified 2026-09-01 (83 days ago)`,
and `stale` after `knowledge.staleMonths` (default 6) months.

`senior-mode check` runs a `knowledge` step when `docs/knowledge/` exists and fails, naming the file and the key, on a note
that breaks one of these rules; a repository with no such directory sees nothing.

Notes enter through pull requests only. The [`implementer`](agents.md#implementer) adds or re-verifies one in
its own pull request when it hit a pitfall; the [`reviewer`](agents.md#reviewer) opens a separate
`docs(knowledge): <slug>` pull request for a finding seen on two pull requests.

The step also keeps notes true. It warns, and still passes, on a `paths` glob that matches no file of the tree and on a note
whose `verified` is older than `knowledge.staleMonths`. It fails, naming the file and the note, when the branch deletes or
renames a file that a note's `paths` match and the note is not in the diff: re-read the note against the code, bump `verified`
(or edit or delete the note) in the same branch.

## Architecture rules

`architecture.rules` lists rules that `senior-mode check` enforces (the `architecture` step, run when the list is not empty):

```json
"architecture": { "rules": [
  { "id": "ui-not-db", "forbidImport": { "from": "src/ui/**", "to": "src/db/**" }, "why": "ui goes through services" },
  { "id": "file-size", "maxLines": 500, "paths": ["src/**"] },
  { "id": "no-console", "banned": "console\\.log", "paths": ["src/**"] }
] }
```

A rule has an `id` and exactly one kind; one without an `id`, with an unknown kind or without its parts is a configuration error that fails `check`.

- `forbidImport`: a file under `from` fails when one of its imports resolves under `to`. Relative imports are resolved from the file, aliases and `baseUrl` from the `compilerOptions` of `tsconfig.json` (or `jsconfig.json`), Python modules (`from a.b import c`, relative ones too) from the root, Go imports below the module path of `go.mod`; JavaScript and TypeScript, Python and Go files are read.
- `maxLines`: a file matched by `paths` with more lines fails (reported at the first line over the limit).
- `banned`: a line of a text file matched by `paths` that matches the extended regular expression fails.
- `why` (optional) is appended to the message. A failure reads `<id>: <file>:<line>: <message>`.

Existing violations are recorded in `.claude/architecture-baseline.json`, a ratchet written by hand once:

```json
{ "violations": [ { "rule": "file-size", "file": "src/old/big.ts" }, { "rule": "no-console", "file": "src/app.ts", "count": 3 } ] }
```

`count` (1 when absent) is how many violations of the rule the file may keep. `check` fails only on the violations beyond it (all those of the rule in the file are listed). An entry that no longer violates, or that allows more than what is left, is a warning; `senior-mode check --update-baseline` removes or lowers it, and never adds one: a new violation is refused (exit 1) and the file keeps what it had.

## Code rules

`check` has a `code rules` step when the project has rule packs (`rules.packs`, else the preset's). A pack is a file of the
plugin, `plugins/senior-mode/rules/<pack>.json`, with a `rules` list; the step runs each rule on the lines the branch adds or
changes against the merge base (a match on a line the diff did not touch is never reported) and fails with
`<file>:<line>: <rule-id>: <message> (fix: <fix>)`.

A rule has an `id`, a `tier` (2; a tier 3 rule is not run by this step, see `mutation` below), a `kind` and a `fix` line, and may carry `ext` (the
file extensions it reads), `prodOnly` (test files are left out) and `skip` (globs it leaves out). A pack entry without them, or with
an unknown `kind`, is a configuration error naming the pack and the entry. `kind` is `pattern` (an extended regular expression on
each added line) or `tool` (an outside tool, its `run` command and the `format` of its report; a tool that is not installed fails
with `tool missing: <tool>`, its `install` command and the `rules.off` key, and never passes silently).

A shipped rule carries a `since` (`YYYY-MM-DD`, the day it was added to the pack). For `check.warnDays` days after it
(14 by default) a finding of that rule is listed as `warning: <file>:<line>: <rule-id>: ... [new rule since <date>: ...]` and
does not fail; from the day after, it fails. A `since` that is not a date is a configuration error naming the pack and the entry.
`rules.off` still turns a rule off, and the warnings are shown by `check` under the `code rules` step.

The packs of the node, python, go and rust presets hold these rules on added lines (the `debug-print`, `outbound-no-timeout` and
`scattered-env` rules skip test files): `swallowed-error` (an empty `catch`, `except: pass`, Go `_ = err`, Rust `let _ = <call>;`),
`debug-print`, `todo-without-issue` (a TODO, FIXME, XXX or HACK with no `#<issue>`), `commented-code` (two or more added comment
lines that read as code; doc comments are left out), `outbound-no-timeout` (`fetch`, `axios`, `requests`, `http.Get`, `reqwest`
with no timeout, the arguments read across lines) and `scattered-env`. The `common` pack also holds `suppression`: an added
`eslint-disable`, `@ts-ignore`, `# noqa`, `#[allow(`, `//nolint`, `.skip` and the like needs `-- #<issue>: <reason>` on its
line or the line above, the issue must exist (`suppression: #<n> not found`; when `gh` cannot be reached, `suppression: #<n>
not verified` is a warning), a focused test (`.only`) fails whatever the comment says, and `senior-mode: allow <rule-id> --
#<issue>: <reason>` lifts that rule's finding on the next line (the lifted finding is listed).

The `perf` and `duplication` packs stay opt-in (jscpd is not a dependency the plugin declares, and the loop heuristic of `io-in-loop` has false alarms to measure first). The `perf` pack (opt-in: `"rules": { "packs": ["node", "perf"] }`) holds `io-in-loop`: a database, HTTP or file call
added inside a loop body (`for`, `while`, `forEach`, `map`, a list comprehension, a Go or Rust loop) fails with the fix "batch it or
use a set-based query", naming file and line. The call outside a loop, a loop that only computes, a migration, a seed, a fixture
and a test file are left alone, and `-- #<issue>: <reason>` on the call lifts the line. The loop is read from the brackets
(or the indentation in Python), a heuristic: `senior-mode: allow io-in-loop -- #<issue>: <reason>` on the line above is the way out.

The `perf` pack also holds three rules for the reads and the calls that stall a service (since 2026-11-29, they warn for `check.warnDays` days first). `select-star`
fails on an added `SELECT *` (any case, any language, `.sql` files included), and `unbounded-find-many` on a Prisma `findMany(` whose arguments, read
across lines, have no `take`; both name file and line. `blocking-in-handler` fails on a synchronous blocking call added in a file under
`performance.handlers`: `readFileSync` and `execSync` in JavaScript and TypeScript, `time.sleep` and `requests.` inside an `async def`, `std::thread::sleep` and
`std::fs` inside an `async fn`; a blocking call outside those files is left alone. A migration, a seed, a fixture and a test file are never read, and
`-- #<issue>: <reason>` on the line (or `senior-mode: allow <rule-id> -- #<issue>: <reason>` on the line above) lifts a finding.

The `duplication` pack (opt-in, `"rules": { "packs": ["node", "duplication"] }`, because it needs jscpd on the machine) runs `duplication` (the tool [jscpd](https://github.com/kucherenko/jscpd), 10 lines or 50 tokens, the
rule of three): a block the diff adds with one existing copy is a warning, `duplication: 2nd copy of <file>:<line>`; with two or more
copies it fails, naming both places and the `rules.shared` folder to extract into. A duplicate that existed before the diff is never
reported. Without jscpd on the machine the step fails with `tool missing: jscpd`, `npm install -g jscpd` and the `rules.off.duplication`
key that turns it off.

The `dead-code` pack (opt-in, `"rules": { "packs": ["node", "dead-code"] }`, one tool per preset) runs `dead-code` and
`unused-dependency` on what the diff adds: an export (or a file) that nothing uses fails with `file:line`, a package that the diff adds
to a manifest and no file imports fails naming the package. Unused code that existed before the diff is never reported. The tools are knip
(node), vulture and deptry (python), staticcheck `U1000` and `go mod tidy -diff` (go), the `dead_code` warning of `cargo check` and
cargo-udeps (rust). A tool that is not installed fails with `tool missing: <tool>`, its install command and the `rules.off.<id>` key.

The packs of the node, python, go and rust presets also hold `mutation`, a tier 3 rule: in the heavy run (`check --tier 3`, started by `publish`
as `senior-mode/heavy`, so the agent is not blocked and the merge waits for the status) the logic files the branch touches are measured by a
mutation tool, [Stryker](https://stryker-mutator.io) (node), mutmut (python), gremlins (go) or cargo-mutants (rust), through an adapter that
turns its report into a score per file (killed mutants over killed and survived ones). Tests, files the preset's `ext` does not list (JSX,
Vue), the glue of the pack's `skip` globs (configuration, wiring, entry points, generated code) and `ui.paths` are not measured. The step
exists in a project that has a [ratchet baseline](#ratchet-for-legacy-code), which holds the scores. A tool that is not installed fails with
`tool missing: <tool>`, its install command and the `rules.off.mutation` key that turns the rule off (everywhere, or under the `paths` you
give); a tool that prints no report fails `tool failed`.

The `cycles` pack (opt-in, `"rules": { "packs": ["node", "cycles"] }`) runs `import-cycle` with dependency-cruiser (node) and
import-linter (python): an import that the diff adds and that closes a cycle fails, naming the files of the cycle in order. A cycle
that existed before the diff is never reported. Go (the compiler) and Rust (`forbidImport` rules) have no cycle rule here.

A rule is turned off only with a reason, in `.claude/senior-mode.json` (a protected path, so the change reaches a human):

```json
"rules": { "off": { "debug-print": { "why": "a CLI prints by design", "paths": ["src/cli/**"] } } }
```

`check` prints `off  debug-print: a CLI prints by design`; without `paths` the rule is off everywhere, with them only under them.

## Ratchet for legacy code

On a project with years of lint findings and little coverage, the whole code base cannot meet the bar on day one. The ratchet
freezes what exists in `.claude/ratchet-baseline.json`, holds the code a branch adds or touches to the bar, and lets the
baseline only improve. A project with no baseline (an evergreen one) is held to the full bar by its own lint and test checks:
`senior-mode ratchet` says `no baseline: full bar`, and `check` has no `ratchet` step.

```json
{ "version": 1, "createdAt": "2026-11-23",
  "lint": { "total": 412, "files": { "src/a.ts": { "no-explicit-any": 7 } } },
  "coverage": { "total": 41.2, "files": { "src/a.ts": 12.5 } } }
```

`senior-mode ratchet --init` writes it once from the tree (a pull request adds it, like any file). Lint counts findings per
file and rule, not line numbers, so unrelated edits do not move them; coverage is the percent of lines per file from the report.
When the baseline exists, `check` runs the `ratchet` step (`senior-mode ratchet-check`) against the merge base with the default branch:

- A **new file** has no lint finding, whatever the baseline says, and covers at least `ratchet.patchCoverage`. A renamed file counts as new.
- A **touched file** has no finding on a line the branch adds or changes, no more findings per rule than its entry
  (`src/a.ts:41: no-explicit-any: 8 findings in the file, the baseline allows 7`), and no less coverage than its entry.
- A touched file **better** than its entry fails `baseline stale` until `senior-mode check --update-baseline` lowers the entry (deleting it at
  zero) and raises the coverage floor, so an improvement is locked in the pull request that made it. It refuses, writing nothing, when a
  file got worse or a finding is not in the baseline.
- The baseline is compared with the one on the base branch: a hand edit that raises a count or `lint.total`, adds a file or a rule, adds
  a coverage entry or lowers a coverage floor fails. Raising a coverage floor is allowed: it only tightens the bar. A baseline the base
  branch does not have yet is the first freeze and is accepted.
- An **untouched file** is never held to the bar, whatever it contains.

The baseline may also hold a `mutation` section, `{ "files": { "src/a.ts": 70 } }`: the mutation score of a logic file, a percent. The tier 3 step
`mutation` (`senior-mode mutation-check`, see [code rules](#code-rules)) measures the logic files the branch touches: a new file reaches
`ratchet.mutation` (`src/n.ts: mutation score 55 of a new file, 60 required`), a touched file with an entry never falls under it
(`src/a.ts: mutation score 62, the baseline says 70`), one above its entry is `baseline stale` until `check --update-baseline` raises it, and a
touched file with no entry has no bar until the update records it. The update measures the touched files, so it runs the mutation tool; it
refuses, writing nothing, when a file got worse, and says `ratchet: mutation: not measured: ...` when the tool is missing. A hand edit that
lowers an entry fails like a lower coverage floor. `ratchet --init` does not run a mutation tool: entries come from `--update-baseline`.

The baseline may also hold an `a11y` section, `{ "total": 3, "journeys": { "checkout": { "label": 3 } } }`: the serious and critical
[axe](https://github.com/dequelabs/axe-core) violations a journey already has, counted per journey and rule. The journey E2E tests call
`expectAccessible(page, '<journey>')` (the helper `presets/node/e2e/axe.ts`) on each page they visit: a serious or critical violation beyond
its baseline count fails the test with the rule id, the selector and the page (`label (critical) #email on /signup`); a moderate or minor
one is printed and never fails. `senior-mode ratchet --init` freezes what the reports hold, `check --update-baseline` only lowers a
count from the reports of the journeys that ran, and refuses, writing nothing, when a rule exceeds its entry or is not in the baseline.

The baseline may also hold a `bundle` section, `{ "/": 88213, "/blog": 142500 }`: the gzip bytes of the JavaScript of each route. When the baseline has it
(or `performance.bundle.budgets` names a route), the `ratchet` step reads the sizes from the build and compares them with the baseline:

- `performance.bundle.command` says where the sizes come from. `next-build` (the default of a Next.js project) runs `commands.build` and reads
  `.next/app-build-manifest.json` and `.next/build-manifest.json`; a `.next` newer than every file of the tree (your `build` check
  just made it) is read without building again. The JavaScript files of each page (of `_app` too, for the pages router),
  gzipped, summed per route. Any other command prints a [size-limit](https://github.com/ai/size-limit) JSON report,
  `[{ "name": "/blog", "size": 142500, "modules": [{ "name": "chart.js", "size": 9000 }] }]` (`modules` is optional).
- A route **larger** than its baseline by more than `performance.bundle.tolerance` (default `5kB`) fails, naming the route, both sizes and, when
  the report names its modules, the largest one (`bundle /blog: 151000 B gzip, the baseline says 142500 B (+8500 B, more than the 5000 B tolerance); largest module: chart.js (9000 B)`).
- A route with an entry in `performance.bundle.budgets` is held to that budget instead of its baseline, tolerance included, and is never stale;
  raising a budget is a change of `.claude/senior-mode.json`, which is protected.
- A route **smaller** than its baseline by more than the tolerance fails `baseline stale` until `check --update-baseline` lowers the entry. The update never raises one.
- A **new** route is never rejected: `check --update-baseline` records its size, and the hand edit that adds it is accepted. A hand edit that raises an
  existing entry fails, like a lint count. `ratchet --init` freezes the bundle when the build reports it.
- With no command (not Next.js and `performance.bundle.command` unset), or a build that reports no route, `check` warns
  `bundle: not measured: set performance.bundle.command` and does not fail.

A metric that cannot be read is `not measured`, never guessed: `ratchet` and `check` print `lint: not measured: set ratchet.lint.command`
(no lint command with a machine format, or output in none of the known ones) or `coverage: not measured: set ratchet.coverage.report`
(`check` then only warns about it). `senior-mode ratchet` prints the baseline against the tree for lint, coverage and the
[architecture rules](#architecture-rules), which keep their own baseline.

### Debt tickets

The debt the baselines freeze is not forgotten: `senior-mode setup repo --adopt --debt` files it as `gardening` tickets under the
[maintenance budget](autonomy.md#maintenance-budget), for a project recorded as `adopt.kind: "legacy"` (an evergreen one gets none:
it prints `evergreen project, no debt ticket filed`). The sources are `.claude/ratchet-baseline.json` (lint findings, coverage),
`.claude/architecture-baseline.json` and the survey's dormant zones (nothing imports them and nothing changed for 12 months).

- **One ticket per metric and directory** at depth 2, ranked by findings (or missing coverage) times the directory's changes over 12 months,
  so what changes most comes first; the dormant zones come last. Size S, P2, label `gardening`, under the epic labelled `maintenance`
  (`setup repo --knowledge` creates it), filed as an agent's ticket so [ready by rule](autonomy.md#ready-by-rule) takes it.
- **Kinds.** `lint` fixes the rule with most findings of its directory; `coverage` writes characterization tests, with no behaviour change,
  for the least covered file of its directory under `ratchet.patchCoverage`; `architecture` fixes the most repeated baselined violation;
  `dead` is filed with `needs-human` and no agent mark, in Backlog, and neither `ready` nor `pick` takes it: deleting needs you.
  Each ticket states in Given/When/Then what leaves the baseline, which `check --update-baseline` then lowers.
- **Fingerprint.** The body ends with `debt-id: debt:<metric>:<dir>`; nothing is filed while an open ticket carries it.
- **Budget.** At most `maintenance.maxOpen` tickets labelled `gardening` are open, whatever filed them (the first run files up to the room
  left). The same run records `maintenance.debt: true` in the adoption pull request: once it is merged, [`serve`](autonomy.md#debt-tickets)
  files the next ranked ticket when one closes. `--dry-run --debt` prints the tickets it would file and files nothing.

## Affected packages

With `packages` in the config (a monorepo, see [keys](#keys-the-plugin-reads-today)), `senior-mode check` runs the packages
the branch's diff affects, not all of them. The affected set is every package that owns a file of the diff against the default
branch (committed or not, deleted files included; a file belongs to the deepest package that contains it) and the packages that
depend on them, transitively. The dependencies are the union of the recorded `deps`, those of the manifests at `HEAD` and those
of the manifests at the merge base, so a dependency a branch adds, or removes in the same diff, is followed.

A check whose name is a command of a package (`lint`, `typecheck`, `test`, `build`, `e2e`...) is replaced by that command in
each affected package, run in its directory and listed as `ok    lint [packages/api]`; a package without that command is left out,
and when no affected package has it the check is skipped. The other checks (secret scan, audit, docs, commit subjects, your own)
always run. The run says `packages: 3 of 12 packages: api, shared, web`, and the same words end the description of
`senior-mode/ci` (`14/14 checks passed; 3 of 12 packages: api, shared, web`).

Every package runs, with the checks as configured (the root commands), when the diff has a file outside every package (a root
config, a lockfile, a workflow, this config), when it is empty or cannot be told (no default branch), and with
`senior-mode check --all`. `check --pre-push` is the full check too (the hook runs `check --changed`). A repository with no `packages` key is checked as before.

## Changed checks

`senior-mode check --changed` is for the loop of a session: it takes the files the branch changed against the default
branch (committed or not, new files included, deleted ones left out) and runs each check that has a `changed` variant on
those files only; a check without one runs in full, and every line says which (`[changed: 3 files]` or `[full]`). The secret
scan, the dependency audit and the other steps of `check` always run in full. A variant with no file to take (a
documentation-only change for a linter) is skipped. The checks also get the changed files, deleted ones included, in the
file named by `SENIOR_MODE_CHANGED_FILES`, so a check that narrows itself (this repository's `script tests`) runs only the
tests the change touches, or none. The exit status is that of the checks, as for `check`, but the run is not recorded: it is
what the `pre-push` hook runs, the full `check` is the merge path and `publish`, and `check --pre-push --changed` and
`publish --changed` are refused.

A check may declare `"paths": ["web/**"]` (globs): `check --changed` then runs it only when the diff against the default branch
touches them, and says `skip  <name>: no changed file under its paths` otherwise. The built-in steps and the checks with no
`paths` always run; a diff with a file outside every declared path runs the full list. A tree that already passed (a full
`check` or a `check --changed` that went green, on a clean tree) is kept by its tree hash in `senior-mode/green` of the common
git directory: the next `check --changed` on that tree, under another branch name or after a rebase that changed nothing, prints
`ok    tree <hash> already passed the checks` and runs nothing. A run with uncommitted changes neither reads nor writes it, and
`check --no-cache` runs the checks anyway.

```json
{ "name": "lint", "run": "npm run lint", "changed": "npx eslint {files}" }
```

`{files}` stands for the changed files, quoted for the shell. A check with no `changed` of its own, named `lint` or `test`
and running the command the preset detected, gets the preset's variant:

| Preset | `lint` | `test` |
|---|---|---|
| `node` | `eslint` or `biome check` on the JavaScript and TypeScript files, when the dependencies name one | `vitest related --run` or `jest --findRelatedTests` on them, which find the tests that import them |
| `python` | `ruff check` or `flake8` on the `.py` files | `pytest` on the `.py` files (a run that collects no test is not a failure) |
| `go` | `go vet` (and `golangci-lint run`) on the packages of the `.go` files | `go test` on those packages |
| `rust` | `cargo clippy` in each crate that holds a changed `.rs` or `.toml` file | `cargo test` in those crates |

A project that changed the command of a check (`setup repo --command lint=...`) keeps it in full unless it adds its own `changed`.

## Presets

| Preset | State | Commands |
|---|---|---|
| `node` | Available | Next.js aware (see `framework`) with no separate preset. Your `package.json` scripts (`lint`, `typecheck` or `type-check`, `test`, `build`, `test:e2e` or `e2e`), run with the package manager of your lockfile (npm, pnpm, yarn, bun). With a `tsconfig.json`, no typecheck script and `typescript` installed: `tsc --noEmit`, never downloaded. npm's placeholder test script does not count. |
| `generic` | Available | Asked once, then stored |
| `python` | Available | From the tools the project uses: `ruff check .` or `flake8`; `black --check .` or `ruff format --check .`; `mypy .` or `pyright`; `pytest`; `python -m build` with a `[build-system]`. Prefixed with `uv run` (with `uv.lock`) or `poetry run` (with `poetry.lock`). Detected by `pyproject.toml`, `setup.py` or `requirements.txt`. |
| `go` | Available | `go vet ./...` (plus `golangci-lint run` when a `.golangci` config exists), `go test ./...`, `go build ./...`. Detected by `go.mod`. |
| `rust` | Available | `cargo clippy --all-targets -- -D warnings`, `cargo fmt --check`, `cargo test`, `cargo build`. Detected by `Cargo.toml`. |

When several match, `package.json` wins, then `go.mod`, `Cargo.toml` and the Python files. Each of the
python, go and rust presets also carries default `protected` globs (migrations, auth and security
directories, CI workflows, Dockerfiles and `infra/`; never lockfiles), used by the protected zones.

The node preset reports the language: TypeScript when `typescript` is a dependency or a tsconfig
exists, else JavaScript (no typecheck expected). A missing linter or test runner is reported, and
Claude proposes one (Biome, Vitest) in a separate commit, only on your yes.

## Hosted previews

Every push to a ticket branch (and each rebase, fixup or `-r2` branch) can start a preview deployment that counts against the quotas of Vercel, Netlify or Cloudflare Pages. `deploy.previews` lets the owner stop that, with no secret and no platform token. `setup detect` lists the platforms it finds; `setup answers --previews platform|ready|off` stores the answer (recommended: `ready`; without the flag the stored value stays, `platform` at first, so a non-interactive setup changes nothing); `setup repo` applies it and, set back to `platform`, takes its edits out again. A work branch is one that matches the branch pattern of the project (`workflow.branch.pattern`, by default `<type>/<issue>-<slug>`); the default branch, the platform's production context and the branches of people deploy as before.

- `platform`: nothing is written; a platform file senior-mode edited earlier is restored.
- `off`: no deployment of a work branch.
- `ready`: no deployment of a work branch either, except one: `senior-mode preview`, run once the pull request is open, pushes its head to `preview/<branch>` and that ref deploys. The head and its statuses do not change, so the review stands. No platform exposes whether a pull request is ready to a build step without a token, so the ready signal is that ref. `preview` also deletes the `preview/*` refs whose branch is gone.

| Platform | Mechanism (nothing written when `platform`) |
|---|---|
| Vercel | `git.deploymentEnabled` of `vercel.json` ([docs](https://vercel.com/docs/project-configuration/git-configuration)): the work-branch globs set to `false` (and `preview/**` to `true` under `ready`), added only where the key is absent. No deployment is created at all, unlike an ignored build step, whose canceled builds still count as deployments ([docs](https://vercel.com/docs/project-configuration/project-settings#ignored-build-step)). An existing `ignoreCommand` is not touched. `vercel.ts` is code: setup prints the keys to add |
| Netlify | `[build] ignore` of `netlify.toml` ([docs](https://docs.netlify.com/configure-builds/ignore-builds/)) runs `.claude/senior-mode/ignore-build.sh`; a command of the project's own stays, composed as `<ours> \|\| (<yours>)`, and a build is skipped when either says so. An ignore command that is not one quoted string is left alone and setup says so. Under `ready`, branch deploys must be on for `preview/*` |
| Cloudflare Pages | No repository file controls it ([docs](https://developers.cloudflare.com/pages/configuration/branch-build-controls/)): setup prints the dashboard steps, Preview branch `None` under `off`, `Custom branches` with Include `preview/*` under `ready` |
| Any other host | Call `.claude/senior-mode/ignore-build.sh` from its ignore step: it exits 0 to skip a build and 1 to build, reading the branch from `BRANCH`, `VERCEL_GIT_COMMIT_REF`, `CF_PAGES_BRANCH`, `GITHUB_REF_NAME` or `CI_COMMIT_REF_NAME` |

`setup remove` takes the settings and the script out; JSON formatting of `vercel.json` may be normalised. Vercel keys that setup added are listed in the script (`# vercel-key:`), which is how they are told from yours.

## Git hooks

Setup copies two hooks to `.githooks/` and sets `core.hooksPath` to `.githooks`:

- `commit-msg` refuses a subject that is not `type(scope): subject`, with type among `feat`, `fix`,
  `docs`, `style`, `refactor`, `perf`, `test`, `build`, `ci`, `chore`, `revert`;
- `pre-push` runs the check list and stops the push if one fails.

They need only `bash`, `git` and `jq`. A hook of your own with the same name is kept. If
`core.hooksPath` already points elsewhere, setup leaves it and tells you to call the two hooks from there.

## `CLAUDE.md` Principles

Setup adds a `Principles` block between `<!-- senior-mode:principles -->` and
`<!-- /senior-mode:principles -->` markers: keep it simple, test first, atomic Conventional Commits,
one PR per issue of about 400 lines at most, decisions in `docs/adr/`, done means the checks pass,
agent machines use development environments only (`envGuard` enforces it when configured), ask when a
decision is open. Re-running setup refreshes the block; edit outside it. Without a
`CLAUDE.md`, setup creates a skeleton (commands, code map, pitfalls) that Claude fills from the code.
Setup warns when the file goes over 80 lines.

## Releases (release-please)

Setup writes `release-please-config.json` (release type `node` or `simple`) and
`.release-please-manifest.json`, both only if absent. A new project starts at 0.1.0; a version already
in `package.json`, `Cargo.toml` (`[package]`) or `pyproject.toml` (`[project]` or `[tool.poetry]`), or for
a Go module the latest `vX.Y.Z` tag, counts as the last release, so the next release bumps it.

```
senior-mode release --dry-run
senior-mode release
```

This runs release-please 17.11.2 through `npx` (Node 22 or later) with your `gh` token. It tags and
publishes a merged release pull request, then opens or updates the next one. Versions and
`CHANGELOG.md` come from your Conventional Commits ([ADR 0005](../adr/0005-rebase-and-release-please.md)).

Each release published this way also gets a plain-language summary at the top of its GitHub release body (`release.summary`,
`release.summaryLanguage`), and `senior-mode release --summary [<tag>]` writes it for a release made by hand.

### In `actions` mode

The workflow releases for you ([ADR 0006](../adr/0006-local-ci.md)): on each push to the default
branch, its `release` job runs the official release-please action with your
`release-please-config.json`. Do not run `senior-mode release` as well; both would race for the same
release.

By default the job uses the workflow's own token. GitHub then runs no workflow on the release pull
request it opens, so that pull request gets no `senior-mode/ci` status and cannot merge. Two ways
out:

- store a fine-grained token with Contents and Pull requests write access as the repository secret
  `RELEASE_PLEASE_TOKEN`; the job uses it when present, and its pull requests trigger the checks;
- or, on the release pull request, run `senior-mode check` and `senior-mode publish` yourself.

The job also needs GitHub Actions to be allowed to open pull requests (Settings > Actions > General)
unless the token secret is stored. `setup github --ci actions` warns when neither is the case.

## Rule packs

Each preset proposes a quality pack: linter, typing and format rules, and `setup repo` names it under `rules.packs`.
It lists each rule as `covered by your config`, `proposed` or `written to <file>`, and `setup repo --adopt` carries the
same list under "Quality pack" in the adoption pull request. A config the project has is never changed.

| Preset | Rules of the pack |
|---|---|
| node | `tsconfig strict` (TypeScript projects); ESLint `@typescript-eslint/no-explicit-any` (TypeScript), `complexity` 15, `max-lines-per-function` 60; `eslint-plugin-jsx-a11y` (react, next) or `eslint-plugin-vuejs-accessibility` (vue) for a UI project |
| python | `mypy strict` (or pyright `strict`); `ruff` with `BLE`, `T20`, `C90`, `PLR`; `ruff format` |
| go | `go vet`; `staticcheck`; `errcheck`, `gocognit` and `funlen` of golangci-lint; `gofmt` |
| rust | `clippy -D warnings` with `cognitive_complexity` and `too_many_lines`; `rustfmt` |

On node, a tool the project has no config for gets the config of the pack written: `tsconfig.json` with
`strict: true`, an `eslint.config.mjs` with the rules above (setup installs no package: add `eslint` and
`typescript-eslint`). Nothing is written in a legacy project, in one that formats and lints with Biome, or over a
config that exists; the a11y plugin is only proposed. Python, go and rust get no config file: one would make the
detection declare a tool the project has not installed.
