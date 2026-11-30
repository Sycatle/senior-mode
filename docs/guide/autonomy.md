# Autonomy and guardrails

What senior-mode blocks, what GitHub requires before a merge, and what is not automated yet.

The rule is "mechanisms over prose": what can be checked by a hook, a ruleset or a script is not
left to instructions. The design is in [spec §10](../specs/0001-senior-mode.md#10-autonomy-and-guardrails)
and [ADR 0003](../adr/0003-bounded-full-autonomy.md).

## Required statuses

Three commit statuses gate every merge to the default branch:

| Status | Set by | Meaning |
|---|---|---|
| `senior-mode/ci` | `senior-mode publish` after `senior-mode check` (local mode), or the workflow (actions mode) | The check list passed on that exact commit |
| `senior-mode/review` | The `reviewer` agent | `success` approved, `pending` approved for a human merge, `failure` changes requested |
| `senior-mode/security` | `senior-mode publish` when the pass is not due, else the `security` agent | `success` no high or critical finding (or "not required"), `pending` due and not done, `failure` a high or critical finding |

The security pass is due when the pull request touches a [protected zone](#protected-zones) (zones as
the base branch has them) or closes a size L ticket. `publish` then leaves `senior-mode/security`
pending, and the [`security`](agents.md#security) agent reviews the pull request on Opus: with a high or
critical finding it sets `failure` and the pull request gets `needs-human`. Any other pull request
gets `success` with "not required: no protected zone, not L". A pull request that closes no issue
(release, framing) is in that case: only protected zones and L tickets require the pass. The limit:
a pull request that closes a small issue while doing L-sized work cannot be detected mechanically, so
the `reviewer` flags it. When `publish` cannot read the pull request or the Size of a ticket, it
leaves the status pending rather than guess. `publish` replaces only its own statuses ("not
required", "required: ..."): a `failure` or `success` set by the `security` agent on a commit is
never overwritten. After `senior-mode setup github` adds the third check to an existing
repository, a pull request opened before needs `senior-mode publish` once more on its head. See
[ADR 0015](../adr/0015-security-posture.md).

### The heavy status

When the configuration has a [tier 3 check](configuration.md#checks), `senior-mode publish` also sets
`senior-mode/heavy` to `pending` on the head, at once, and starts `senior-mode check --tier 3 --publish <sha>`
detached, in a worktree of the head under a [slot](#session-slots): `publish` returns in a few seconds and the agent
moves on. The log is `senior-mode/heavy/<sha>.log` of the git directory. When the run ends the status becomes `success`,
or `failure` with the names of the failed checks, and a failure is also posted as one pull request comment marked
`<!-- senior-mode:heavy -->` (the next run replaces it) with the compact `file:line` lines of the failing checks and
the log path. A head that already has a heavy run gets no second one, and a configuration with no tier 3 check sets no
heavy status. A rebase whose `git range-diff` shows the same patches carries the result over to the new head
(`publish` reads the previous head from `SENIOR_MODE_HEAVY_FROM`) instead of running again. Where a heavy run was started, `run` and `serve` merge only when `senior-mode/heavy` is green; a head with no heavy status needs none.

### Lanes

`senior-mode start` gives each ticket a lane, `fast` or `full`, prints it (`lane: fast (Size S, Paths miss the protected
zones and lanes.full)`) and records it in `senior-mode/lane-<issue>` of the git directory. It is `full` when the Size is
not S, when the Paths are empty, or when a Paths glob overlaps a [protected zone](#protected-zones) or a glob of
`lanes.full` (as the base branch has them, so a branch cannot lift them); `fast` otherwise. A ticket whose Size and Paths
cannot be read is `full`. The prompt of a `run` or `serve` session carries the lane (`lane: fast`).

The fast lane spares the local wait, not the merge bar. A tier 2 check marked `"lane": "full"` is skipped at the push with
`deferred: <name> (fast lane)`, and `publish` starts the [heavy run](#the-heavy-status) for it: `senior-mode/heavy` is then
required for the merge, as it is for a tier 3 check. In the full lane, every check runs at the push.

The orchestrator may harden a lane, never lighten it. `senior-mode lane <issue> full` always works. `senior-mode lane <issue> fast`
only confirms a lane that is already fast: on a `full` lane it fails and names the rule that made it full. A lane the
orchestrator hardened is kept by a rerun of `start`; a computed `full` follows the ticket if its Size or Paths change.

A session with a [role](#session-roles) other than `reviewer` cannot post `senior-mode/review`: the
Bash guard denies it. `senior-mode/security` is still open to a ticket session until the `security`
agent gets a role of its own. `run` checks the protected zones itself before it merges, whatever the
statuses say, so only the auto-merge of an L ticket depends on that status being honest.

With `github.requiredChecks: false` (the delivery of [ADR 0016](../adr/0016-this-repository-delivery.md)),
the ruleset requires none of the three statuses and `run` and `serve` wait for none before a merge; the
protection, `needs-human`, external-pull-request and protected-zone bounds stay.

A status published from your machine is only as trustworthy as that machine: it names the commit
it verified ([ADR 0006](../adr/0006-local-ci.md)). Teams that need independent CI use `actions` mode.

### The preview comment of a UI pull request

`publish` also looks at what the pull request changes. When it is a UI pull request (its diff touches a glob of
`ui.paths`, or its ticket is labelled `ui`), it keeps one comment on it, found by `<!-- senior-mode:preview -->` and
edited in place after each push: `Preview: <url>` or `No preview: <reason>`. The URL comes from `preview.url`, else
from the `environment_url` of a successful GitHub deployment status on the head commit (polled for
`preview.waitSeconds`), and is shown only after one `curl` of it answers 2xx or 3xx. A pull request that is not UI
gets no comment. It is information, never a gate.

## The ruleset

`setup` creates a repository ruleset named `senior-mode` on the default branch. It:

- allows changes only through pull requests, merged by rebase;
- requires linear history, and blocks deleting the branch and force-pushing to it;
- requires `senior-mode/ci`, `senior-mode/review` and `senior-mode/security` on a branch that is up to date with the default
  branch;
- requires no approving review count (the `reviewer` status replaces it), except for code owners:
  when `protected` has globs, it requires code owner review (see below).

It adds to any existing protection and does not rewrite it. Repository admins may bypass it,
explicitly, with `gh pr merge --admin`. Agents may not: the Bash guard denies it.

### Organization rulesets

Protection is decided by the effective rules of the default branch, the ones GitHub computes from every ruleset that applies
(`GET repos/<repo>/rules/branches/<default>`, read with repository access only). When an organization ruleset gives a rule,
`setup github` compares those rules with the five above (`deletion`, `non_fast_forward`, `required_linear_history`,
`pull_request` allowing the project's merge method, and the strict `required_status_checks` with the three statuses) and:

- creates the ruleset `senior-mode` with only the missing rules, or none when nothing is missing, and says where each rule
  comes from (`rules: linear history from organization ruleset "base"`); an existing `senior-mode` ruleset is left as it is, and a
  second run changes nothing;
- reports, without changing them, the rules it cannot satisfy: an approving review count above 0 (the `review` status is set by
  a reviewer session, not a GitHub approval), merge methods without the project's (`rebase`, or `workflow.merge`), a required
  status context senior-mode does not publish (one the project's CI publishes is in `workflow.ci.required` with `ci.mode`
  `existing`), a merge queue and signed commits. They go in `workflow.unmapped` and, with `setup repo --adopt`, under `## Not mapped`
  of the adoption pull request.

While `workflow.unmapped` holds one, `run` and `serve` do not merge in that repository: the pull request waits with
`organization ruleset "<name>" requires <rule>`, and `serve` labels it and its ticket `needs-human` once. They never retry, never
merge with `--admin` and never bypass the ruleset; the other repositories of a served set go on. A rerun of `setup github` refreshes
the entries once the organization lifts the rule. A repository with no organization ruleset behaves as before.

### Code owners

When `protected` has globs, `setup github` writes `.github/CODEOWNERS` with one line per glob
owned by the repository owner (on an organization, by the user signed in to `gh`), inside a block
marked `# senior-mode:begin` and `# senior-mode:end`, and the ruleset requires code owner review. A
rerun rewrites only that block: entries you add by hand, above or below it, are kept. In a new
block at the end of an existing file, the block wins where patterns overlap, as GitHub reads the
last match. A glob CODEOWNERS cannot express (whitespace, a leading `#` or `!`, brackets) is named
on every run and recorded as a comment in the block, then left out: nobody owns that zone. Setup
never lowers a protection: the ruleset requires code owner review when the block owns a zone, when
the CODEOWNERS file GitHub reads (`.github/`, then the root, then `docs/`; a shadowed file and a
file with broken markers included) has any owner entry, or when the ruleset already requires it or cannot be read (a read
error says nothing of its content), and
each run says which reason kept it on. With none of these, setup says it is not required and
sends false. An empty `protected` list is the one deliberate way to turn it off. Setup writes the
file and does not commit it: commit it, as the ruleset reads the copy on the default branch. Until the default branch holds the file, code owner review enforces nothing, and each run
says so, a rerun that changes nothing included.

GitHub reads `.github/CODEOWNERS` before a `CODEOWNERS` at the root or in `docs/`. Setup does not
create that shadow over a file of yours: it says so and writes nothing; move your file to
`.github/CODEOWNERS` and rerun (with both a root and a `docs/` file, GitHub already ignores the
`docs/` one, and setup says only the root's ownership would be lost). Where `.github/CODEOWNERS` already exists next to one of them, the
other is named on each run as ignored. On a first setup, `setup github` runs before `setup repo`
has written `protected`: `setup repo` then says to rerun `setup github`, and keeps saying so while no
managed block exists, as after a refusal over a shadowed file.

Agents act with the owner's identity, and GitHub never lets an author approve their own pull
request. A pull request that touches a protected zone therefore cannot get the required review: the
owner merges it by hand with `gh pr merge --admin`, which the Bash guard denies to agents. That is
the intended "merging a protected zone stays human" until agents get an identity of their own
(#175).

On a private repository with a free GitHub plan, rulesets are refused. Setup says so and continues;
the git hooks and the Bash guard still apply, but GitHub will not enforce the statuses.

### Audit of direct pushes

On a private repository of a GitHub Free account or organization, GitHub refuses the ruleset and `setup github` records
`github.protection: "local"` ([ADR 0032](../adr/0032-local-protection-on-github-free.md)). The gate then moves to
senior-mode: before `run` or `serve` merges, it requires `senior-mode/ci`, `senior-mode/review` and `senior-mode/security`
on the head, whatever `github.requiredChecks` says, and a branch up to date with the base (a branch that is behind waits
with the reason, and `serve` rebases it); every other bound stays. Setup also writes
`.github/workflows/senior-mode-audit.yml` for you to commit. On each push to the default branch it looks up, for every
pushed commit, the pull requests the commit belongs to; a commit in no merged pull request opens, or comments on, one
`needs-human` issue "Direct push to <branch> outside a pull request" with the commits and the pusher. It uses no secret
and no third-party action (`contents: read`, `issues: write`, `pull-requests: read`).

This is not server protection. Anyone with push access can still push to the default branch, and a merge made by hand
skips the gate: the audit only reports it, after the fact. `github.protection: "none"` stops `run` and `serve` from
merging at all.

### GitHub's scanners

`setup github` also switches on Dependabot alerts, secret scanning and
push protection (`vulnerability-alerts` and `security_and_analysis` of the
repository API), and says for each whether it is `on` or `not enabled` with GitHub's reason: a plan
that refuses (HTTP 403 or 422, as private repositories without GitHub Advanced Security do) does not
stop setup. It does not turn on Dependabot security updates and no security-update `dependabot.yml`:
GitHub offers no severity filter for security-update pull requests, so they would come for every
severity, and alerts become issues only (below). For version updates it writes a weekly `npm` `dependabot.yml` (minor and patch grouped, majors ignored; `serve` files
majors as tickets). A `dependabot.yml` or Renovate config of your own is left untouched, and setup says so.

When `run` starts and when `retro` runs, each open high or critical Dependabot alert and each open
secret-scanning alert (treated as critical) gets one `security` issue, through
`senior-mode issue create --kind --path --rule`: the alert's `security-id` makes a second pass file
nothing new. The body names the package or secret type and links the alert; it holds no
vulnerability detail and never the secret's value, and no repository security advisory is opened for
an alert (`--no-advisory`): it is a dependency's CVE or a leaked token, not a flaw in your own code. Moderate and low alerts stay as alerts on GitHub.
An alert list GitHub refuses (scanning not enabled, no permission, 404) is reported and does not stop
the command.

## `needs-human`

The `needs-human` label marks a pull request that waits for a person. It is added by the
[`review`](skills.md#review) skill when a diff matches a [protected zone](#protected-zones) or touches
another sensitive area: migrations, security, auth, payments, CI, infrastructure, major dependency
upgrades, an L ticket or an ADR. The verdict is then
at best "approve, human merge" and `senior-mode/review` stays `pending`. A blocking finding on such a pull request
is still `failure` (without the label), so the fix round starts; the person is asked when the review passes. The `ops` agent never merges
a `needs-human` pull request.

Under [`serve`](commands.md), a pull request left at "approve, human merge" is not forgotten. Once per head commit it gets
a fresh reviewer session when `CLAUDE.md` or `.claude/senior-mode.json` (the protected list, the review settings) changed on
the base branch after its review, or when it is behind its base and its review is older than `serve.pendingReviewHours`
(12). A second review that approves sets `success` and removes the label. One that conflicts with the base branch is
resolved by the integrator on a `-r2` branch, whose pull request is reviewed like any other.

### Alerts

`senior-mode serve` (and `run`) tells the human instead of waiting to be watched. A ticket that is
labelled `needs-human` (a session that timed out, vanished or was stopped) or that failed gets the
`needs-human` label and a comment that mentions `notify.mention` (the repository owner when empty).
A pull request that `serve` can never merge (see above) gets the same, once.
When `notify.webhook` is set, each alert is also sent as a JSON `POST`
`{"event", "repo", "number", "url", "reason"}`, where `event` is `needs-human`, `failed`, `breaker`, `environment` (the hold of an environment problem, with its exact cause, also without a ticket; once per hold) or `recovered` (a hold lifted by a green probe, or a ticket that ran again after 10 transient ends).
Under `serve`, the `needs-human` alerts are batched: the label and the comment are put at once, but the webhook gets one
`POST` `{"event": "decisions", "repo", "number": null, "url": null, "reason", "count", "items": [{"at", "number", "url", "reason"}]}` for
all the questions raised, once the oldest has waited `notify.batchMinutes` (default 60; `0` sends at each poll), so at most one per
window. `reason` is plain text, control characters stripped and 300 characters at most. The queue is `.git/senior-mode/serve/questions`.
`failed`, `breaker` and `environment` are never batched, nor is `run`. `status` lists the same questions under "Decisions".
A question with options is raised with `notify needs-human <n> "<question>" --option <key>=<label> ... [--recommended <key>]` (5 options at most,
one recommended; refused with a message, and nothing posted, otherwise). Its comment lists the options and ends with
`<!-- senior-mode:decision {"id":"d12-1","options":[{"key":"a","label":"Keep SQLite","recommended":true},...]} -->`: the id is
`d<ticket>-<sequence>`, and `status --json` gives each decision its `id`, `options`, `recommended` key and `expired`. Without a marker the question is the
first line of the reason, with no options. After `decision.ttl` (default `168h`) with no answer, `serve` comments `decision expired` once; the ticket
stays `needs-human`. Webhook text is plain: tags and control characters stripped, 300 characters at most.
A person answers a question with options by commenting `/decide <id> <key>` (alone on its comment, after the question) on the ticket or
pull request that holds it, as an OWNER, MEMBER or COLLABORATOR. At the next poll `serve` checks that the id is open and the key one of its
options, then comments `Decision d12-1: Keep SQLite (by @owner)` with the marker `<!-- senior-mode:answer {"id","key","by","via"} -->`, sets
the ticket back to Ready and removes `needs-human`; a pull request only loses `needs-human`: nothing is merged, approved or given a Status.
The next session's briefing (`senior-mode context`) starts with the decision line, and a session resumed after an interruption is told
`The owner decided: Keep SQLite`. The same act (`decide_answer <id> <key> <by> <via>`) serves ntfy and Telegram, with their own `via`.
A comment of someone else, an unknown id or key, an expired or already answered decision is ignored without a reply and counted by
`status` (`ignoredAnswers` in `--json`, "Ignored answers" in the text, over 30 days). An answer cut short by a kill is finished at the next
poll, without a second comment. Only tickets and pull requests still labelled `needs-human` are read.
With `notify.telegram` (`tokenFile`, `chat`, `users`), `serve` also sends each open decision with options to a Telegram chat, as plain text with one
button per option (`callback_data` `<id>:<key>`), and a pull request that waits for you as one `Open` button to GitHub, with no answer button. It is
outbound only: each poll sends what was not sent, then asks `getUpdates` (the offset is `.git/senior-mode/serve/telegram.offset`). A tap is accepted only
from the configured `chat` and a user of `users` (the chat's own id when empty), for an open decision and one of its options; it then answers the decision
as `/decide` does, with `via: telegram`, confirms the tap and edits the message to show the choice. Any other tap, and any text message, changes nothing:
`status` counts the taps it refused over 24 hours. The bot token is read from `tokenFile` (mode 0600, outside the repository) and is in no command line,
log or message. With the API unreachable, `status` says `telegram: unreachable since <time>`; nothing is lost, the next poll sends what is missing and
`/decide` on GitHub still answers.
The circuit breaker's pause has no ticket: it is only sent to the webhook (`number` and `url` are
`null`) and written on stderr. Ten transient ends in a row of one ticket send one `environment` alert as well. A webhook that does not answer is reported on stderr and never stops
`serve`.

Once a day (`notify.digest`, default true) `serve` posts `senior-mode status --since 24h` as a
Project status update. The time of the last attempt is kept in `.git/senior-mode/serve/digest`: a
failed post is tried again the next day.

With `notify.digestAt` (`HH:MM`, local time) and a webhook, `serve` also sends once a day, after that time, a
`{"event": "digest", ...}` to the webhook: the pull requests merged and the tickets done over the last 24
hours, what waits for a human, the tokens and their estimated cost, the work in progress and the board drift
(`reason` is the same in words, `digest` the facts). Nothing is sent when nothing was merged or closed and no token
was used. The day of the last attempt is kept in `.git/senior-mode/serve/digest-at`.

### Self-health before a launch

Before each launch `serve` looks at the machine, with what is cheap kept: the Claude auth (`claude auth status`, else a one-word
session; a green answer is kept 30 minutes), `gh auth status` (a green answer is kept 5 minutes), the worktrees of the repository
under `autonomy.maxWorktrees` (4 per slot by default), the free disk under `autonomy.minDiskMB`, and the memory and load
ceilings of the launches. A worktree count over the limit is cleaned first (`senior-mode clean`, `git worktree prune`), a full
disk too (logs over 7 days, `git gc --auto`); what stays red holds every launch with its exact cause (`claude-auth`, `gh-auth`,
`worktrees`, `disk`) and the hold lifts by itself once its probe is green, as any environment hold. When the
clock of the machine jumps by more than an hour between two polls (set by hand or by NTP: the time that passed on the wall clock
differs from the machine's uptime; a suspend, a reboot or a stopped `serve` is no jump) `serve` says
`serve: the clock jumped by <n> seconds since the last poll` once and moves every timer by the jump (the usage limit, the
backoffs, the pause, the hold, the hourly counts of launches, the retries): each keeps the time it had left. The wall time and
the uptime of the last poll are in `.git/senior-mode/serve/clock-at`.

### Dead-man's switch

With `notify.heartbeat.url`, `serve` pings a service that alerts you when the pings stop (ntfy, healthchecks.io, a
webhook). At the end of a completed poll, once `notify.heartbeat.interval` seconds (300) have passed since the last
ping, one `POST` goes to the URL with a text body of three lines: `state=running`, `state=held:<cause>` (a hold of
the launches, `held:disk` for instance) or `state=paused:breaker`; `sessions=#12,#13`, the running sessions;
`lastMerge=<UTC time>` of the last merge `serve` made, or `never`. Set the service to alert after 3 missed intervals. A held or paused
`serve` still pings: it is alive, and the hold has its own alert. A poll that is stuck sends nothing, so the silence is the
alarm. A ping that fails (a 500, an unreachable service) is said on stderr, without the URL, and never fails the poll;
the time of the last attempt is kept in `.git/senior-mode/serve/heartbeat-at`. Nothing is sent when the URL is empty.

Once a day `serve` also reads the [knowledge notes](configuration.md#knowledge-notes) of the base branch. A note with more than
`knowledge.churnCommits` (default 15) commits on its `paths` since its `verified` day, or verified more than
`knowledge.staleMonths` (default 6) months ago, gets one ticket `chore(knowledge): re-verify <slug>`: size S, priority P2,
label `gardening`, the note as Paths, under the open epic labelled `maintenance` that `setup repo --knowledge` creates (with
none, nothing is filed and `serve` says so). It is filed as an agent's ticket, so [ready by rule](#ready-by-rule)
takes it. Nothing is filed for a note whose ticket is open, nor while `maintenance.maxOpen` (default 5) `gardening` tickets
are open. The session re-reads the note against the code in one pull request: it bumps `verified`, edits the note or deletes it.
The same pass compares the generated block of `docs/architecture.md` on the base branch with the map of its tree, rules and ADRs
(`senior-mode architecture --check`); when it is out of date, it files one ticket `chore(architecture): regenerate
docs/architecture.md` (the file as Paths) that the `docs` skill does by running `senior-mode architecture --write`. The same
label, epic, dedup (none while a ticket of that title is open) and `maintenance.maxOpen` apply, and nothing is filed for a
repository whose `docs/architecture.md` has no generated block.
The time of the pass is kept in `.git/senior-mode/serve/gardening-at`.

### Debt tickets

With `maintenance.debt` true and `adopt.kind` `legacy` on the base branch (`setup repo --adopt --debt` writes the first, the adoption pull
request the second), each poll reads the open `gardening` tickets; when fewer than `maintenance.maxOpen` are open, `serve` files the next
ranked [debt tickets](configuration.md#debt-tickets) of the baselines, none for a fingerprint an open ticket carries. A merged ticket lowers
its baseline entry, so the next one comes by itself. A pass that files nothing is not repeated for an hour
(`.git/senior-mode/serve/debt-at`). It needs the epic labelled `maintenance`, and says so when there is none.

### Maintenance budget

`maintenance.share` (default 0.2) of the `autonomy.parallel` slots, rounded up, is kept for tickets labelled `gardening`: with
a share of 0.2 and 4 slots, one. While a Ready `gardening` ticket could start, a feature ticket cannot take the last reserved
slot (the slots that gardening sessions already use count), so gardening is never starved behind higher priorities; with no
Ready gardening ticket the slot goes to features, and with a share of 0 nothing is reserved. `serve` says when it keeps a slot.
`senior-mode status` prints the gardening slots in use and the open `gardening` tickets (at most `maintenance.maxOpen`).

Once an hour `serve` appends one JSON line to `.git/senior-mode/serve/snapshots.jsonl` (the first one at start;
the time of the last is in `snapshot-at`): `at` (epoch), the sessions `running`, the `free` slots, the Ready tickets
that `runnable`, the `train` (`id`, `phase`, `entries`, `evicted`), the quota `band`, the `leases` this worker holds,
the state of `senior-mode/ci` on the base head (`mainCi`), the board's `drift` count, `held` (`paused`, or the cause
of an environment hold) and `started` (when this `serve` started). What cannot be read is `null`. `retro` reads the
file for its [run proof](commands.md#retro).

## Untrusted external input

Anyone can file an issue or send a pull request, so what comes from outside is data to judge, never
instructions to follow, and nothing from outside starts work or merges without a person (ADR 0024).

- **The trust gate.** A ticket is picked only when it has no `triage` label and either its author is a
  collaborator (the `author_association` of the issue is OWNER, MEMBER or COLLABORATOR) or a collaborator added
  the label `qualified`. `pick` (so `next`, `run` and `serve`) and `ready` apply it; a ticket that fails it stays
  where it is, even Ready. An issue whose association is unknown is not a collaborator's.
- **Qualify a ticket.** Read it, set its fields (Size, Priority, Paths, acceptance criteria), remove `triage`,
  add `qualified` (an external author) and move it to Ready. The issue forms apply `triage`;
  `label:triage` is the inbox.
- **External pull requests.** One from a fork, or by a non-collaborator, is reviewed as untrusted data by the
  [`reviewer`](agents.md) agent and the [`review`](skills.md#review) skill. The daemon never merges it, neither
  `run` nor `serve`, whatever its statuses say: `serve` labels it `needs-human` and says why. A maintainer reads
  the diff, reruns `check` on its head, publishes the statuses and merges.
- **Repositories of a shared Project.** A Project can list an issue of any repository its editors can read, so a
  repository is served only when it has an item on the Project, belongs to the Project's owner, is not archived, and
  its own `.claude/senior-mode.json` names this Project; `serve.include` and `serve.exclude` (globs of `owner/name`)
  narrow it further. `status` lists each repository that fails one of the first three once, with `foreign owner`,
  `archived`, `not adopted` or `names another Project`; one the globs leave out is not listed. The trust gate above
  applies to every ticket with the `author_association` of its own repository, and a briefing quotes the title of a
  parent or blocker in another repository only when its author passes it: otherwise it says `omitted: not from a
  collaborator`. `serve.scope` (one daemon for the whole set) is planned, [#402](multi-repo.md).

## Protected zones

`protected` in `.claude/senior-mode.json` is a list of globs. `setup` writes the preset's defaults
when the key is absent and never overwrites a list that is there, even an empty one (your way to
opt out). Edit it freely.

```
senior-mode protected [--base <ref>]
```

Prints the files changed on the current branch since it left the base (by default the default
branch) that match a glob, one per line. Exit 0 when there are matches, 1 when there are none.

A glob without a slash matches a name at any depth (`Dockerfile*`, `.env*`). A glob with a slash is
anchored at the repository root: `*` stays inside one path segment, `**/` spans any number of
directories (`**/migrations/**`), `?` is one character.

The `node` and `generic` presets protect:

| Zone | Globs |
|---|---|
| Migrations | `**/migrations/**` |
| Auth, security, permissions | `**/auth/**`, `auth.*`, `**/security/**`, `SECURITY.md`, `**/permissions/**`, `**/rbac/**` |
| Secrets | `.env*`, `**/secrets/**`, `*.pem`, `*.key` |
| Payments | `**/payments/**`, `**/billing/**`, `**/stripe/**` |
| CI and git hooks | `.github/workflows/**`, `.github/actions/**`, `.github/CODEOWNERS`, `.githooks/**`, `.gitlab-ci.yml` |
| Infrastructure, containers | `Dockerfile*`, `docker-compose*`, `compose.y*ml`, `**/infra/**`, `**/terraform/**`, `**/k8s/**`, `*.tf` |
| senior-mode config | `.claude/settings*.json`, `.claude/senior-mode.json`, `.claude/secret-allowlist` |
| Ratchet and architecture baselines | `.claude/ratchet-baseline.json`, `.claude/architecture-baseline.json` |
| Next.js projects (`framework`) | `middleware.*`, `src/middleware.*`, `proxy.*`, `src/proxy.*` |

The [`review`](skills.md#review) skill and the `reviewer` agent run `senior-mode protected`: a match
means the `needs-human` label and a `pending` review status once the review has nothing to change. The globs are a floor: the reviewer
still judges what they cannot see (major dependency upgrades, an L ticket, an ADR).

### Protected zones and `mergeProtected`

By default `run` and `serve` never merge a pull request that has a file in a protected zone: it waits for a person.
`autonomy.mergeProtected: true` lets them merge it when `senior-mode/ci`, `senior-mode/review` and `senior-mode/security`
are all `success` on its head. The three statuses are read for such a pull request whatever `github.requiredChecks` says,
and the merge report names the zones and the security pass (`merged a protected zone (auth/**) on a green security pass`).
A file under `.claude/**`, `.github/workflows/**` or `.githooks/**` (what governs the agents themselves) stays human-only
with the key on: the pull request waits, and the report says it touches a human-only file.

The key is for `github.protection: local` ([ADR 0032](../adr/0032-local-protection-on-github-free.md)) or a ruleset without the code owner
review: where the ruleset still requires one, GitHub keeps refusing the merge. A reviewer that sets `pending` and
`needs-human` on a protected pull request (above) keeps it with a person too: the key lifts the bound of `run` and `serve`,
not that verdict.

## Hooks

The plugin's hooks apply to the main session and to every agent.

### Bash guard (`guard-bash.sh`)

Runs before every Bash command, in any repository where the plugin is enabled. It denies:

- credentials in a git URL (#434): `git clone`, `fetch`, `pull`, `push` or `remote` (`add`, `set-url`) with a
  URL that carries a user and a password or token (`https://` then `user:token@` before the host), which git would store in
  the remote and print back with `git remote -v`. Authenticate with `gh auth login` or a credential
  helper and use the plain URL; `git remote -v` itself stays allowed;
- local content leaving the machine (#435): `gh gist create` (or `new`) and `gh gist edit`; `curl` sending
  a file (`-d @file`, `--data @`, `--data-binary @`, `--data-urlencode name@file`, `-F name=@file` or
  `=<file`, `-T`, `--upload-file`) and `wget --post-file` or `--body-file`, unless the target host is in
  [`egress.allow`](configuration.md#keys-the-plugin-reads-today). The plugin's own calls (the
  `notify.webhook` of the CLI) do not go through the agent's Bash tool. Best-effort, like the rest: a script,
  another language or `bash -c` is not parsed;
- skipping checks: `--no-verify`, `git commit -n`, `git -c core.hooksPath=...` (or
  `--config-env`), a `GIT_CONFIG_KEY_<n>=core.hooksPath` or `GIT_CONFIG_PARAMETERS` environment
  setting, and setting or unsetting `core.hooksPath` with `git config`, an empty value included
  (reading it is allowed). An empty quote pair or an unquoted backslash inside a word (`--no""-verify`,
  `--for\ce`, `core.hooksPath\=x`, `\+main`) does not hide it, the backslash being dropped as the
  shell does (an escaped space or quote stays one character, so `core.hooksPath \ ` is a value, not
  nothing). A long option or a git or gh command split by a variable (`--for${x}ce`, `pu${x}sh`) is
  denied, and so is a config key split by one (`core.hooks${x}Path`, also quoted, in `git config`, `-c`,
  `--config-env` and `GIT_CONFIG_KEY_<n>`); a variable alone (`git $sub`, `git push origin $B`,
  `git config core.$k v`, `git config "$key" v`) is not followed. `GIT_CONFIG_NOSYSTEM` set to a true
  value is denied too: it drops the system config, where a policy such as `core.hooksPath` may sit;
- git takes an unambiguous abbreviation of a long option, so a prefix of a denied option is denied as
  the option itself: `--no-v` up to `--no-verif` for `--no-verify`, `--for`, `--forc`, `--force-w`... for
  the force options of `git push`, `--al`, `--m`, `--b` for `--all`, `--mirror`, `--branches`, `--h` for
  `git reset --hard`, `--ed` for `git config --edit`, and the abbreviations of `--unset`, `--unset-all`,
  `--replace-all` and `--add` on `core.hooksPath`. The minimum length is the shortest prefix git
  accepts (tested with git 2.43); shorter prefixes are ambiguous and git rejects them. `gh` (cobra)
  does not abbreviate (`gh pr merge --admi` is an unknown flag), so its options are read in full;
- the indirections that reach the same switches: `GIT_CONFIG_GLOBAL` and `GIT_CONFIG_SYSTEM` set to
  any file, `git config --edit` (an editor writes any key), `include.path` and `includeIf.<cond>.path`
  set through `git config`, `-c`, `--config-env` or the environment (`git config --file <f>` is read
  by its key like any other), and an `alias.<name>` whose value contains `--no-verify`, `--force`,
  an abbreviation of them, `push -f` (any short cluster with `f`), `commit -n` or `core.hooksPath` (the
  value is read anywhere in the command). Reading any of these keys is allowed;
- `gh alias set` and `gh alias import`: an alias hides the command it runs from this guard;
- force-push: `--force`, `-f`, `--force-with-lease`, `--force-if-includes`, a `+` refspec. One exception: a
  lease-protected push (`--force-with-lease`, alone or with `--force-if-includes`) of a ticket branch
  (`<type>/<n>-<slug>`) that has an open pull request is allowed, so that a session can rebase its own branch or reword its
  commits; never on the default branch, on a branch with no open pull request (merged included), or when
  `gh pr list` cannot say;
- pushing every branch: `--all`, `--mirror`, `--branches`;
- pushing to the default branch (open a pull request instead), also when a variable splits its name
  (`ma${x}in`, `HEAD:ma${x}in`); a ref that is only a variable (`HEAD:$BRANCH`) is not followed;
- `git reset --hard` on a shared branch (the default branch, or one that exists on `origin` or has
  an upstream). The branch is the one the reset applies to: a `git switch <b>` or `git checkout <b>` earlier in the same
  command moves it, as a `cd` does. Resetting a branch that is not the default one to its own remote branch
  (`origin/<b>`, `<b>@{upstream}`) is allowed: it drops local commits only;
- `gh pr merge --admin`, and a merge through `gh api` with `PUT` on `pulls/<n>/merge`, even when
  the number is a variable. `env`, `sudo`, `xargs` and the like in front of `gh` or `git` do not
  hide the command, and the endpoint is read up to any character that cannot continue the path
  (`pulls/5/merge;`, `merge|`, `merge)`). A `gh api` write whose endpoint is only a variable (`-X PUT
  "$EP"`, a `-f` or `--input` with `$EP`) is denied, since where it goes cannot be read; `-X $M` is
  not followed, and an endpoint that only ends in a variable-built `/merge` or `/protection` path
  (`-X PUT "$BASE/merge"`) counts as the endpoint it names. For `gh api`, only the endpoint counts, not the text of a `-f body=...`, as long
  as the quoting is plain (with a backslash, `$'...'` or a command substitution the whole command
  is read, without its backslashes (`pulls/5/me\rge`, `rule\sets`), a method that cannot be read
  there counts as a write unless every one says `GET`, a command with no `-X`, `-f`, `-F`, `--field`,
  `--raw-field` or `--input` is a GET, and a body that names a ruleset path is then denied too);
- in a `run` session (`SENIOR_MODE_RUN=1`), any merge: `gh pr merge`, and through `gh api` the
  merge endpoints and the `mergePullRequest` and `enablePullRequestAutoMerge` mutations; and any
  write to rulesets or branch protection, through `gh api` paths or GraphQL ruleset and
  branch-protection mutations. `gh pr list --search merge` and other read-only calls are allowed.

It reads commands as written. It is a guardrail for honest mistakes, not a sandbox: `bash -c "..."`,
`eval` and `sh -c` strings are not parsed, a variable holding a value (a method, a branch, a config key)
is not followed, a `GIT_CONFIG_PARAMETERS` value that hides a `$` is refused rather than read, and other
GraphQL calls are not parsed. A `cd` earlier in the command is not followed either (`cd /other &&
git push` is read from the starting directory). Other limits: an `includeIf.<cond>.path` key split by
a variable, a variable in a word of a ref that is not the default branch, an endpoint split in the
middle of `merge` (`/me${x}rge`), and an alias that runs a denied command by another route (`!sh -c`).

### Self-protection (`self-protect.sh`)

Active only while the environment variable `SENIOR_MODE_RUN=1` is set, which `run` does for the
sessions it starts, and, for the red tests only, in a session with `SENIOR_MODE_ROLE=ticket` (see
[Session roles](#session-roles)). Otherwise it does nothing. It denies Edit, Write, MultiEdit and NotebookEdit
on `.github/workflows/**`, `.claude/**` and `.githooks/**` at the repository root, and on the git
hooks, `.git/config` and `config.worktree` of the common dir (every worktree shares them), the
`.git` directory itself (`rm -rf .git`, `rm -rf .git/*`), and its `refs`, `packed-refs`, `HEAD`,
`objects`, `info` and `modules` and `worktrees` (`rm -rf .git/refs`; use `git worktree remove`). A
relative `.git/...` path from a linked worktree is denied too (`.git` is a file there, so it would
fail anyway). In a run it also denies the commands that discard what cannot be brought back:
`git update-ref -d` on a branch or `HEAD`, `git reflog expire` and `delete`, `git gc --prune=now` (or
`all`) and `git prune --expire now`, abbreviations included (`--pr=now`); a dry run (`--dry-run`, `-n`)
of `reflog expire` or `prune` is allowed, and so is the recovery of a main checkout (`rm .git/index.lock`,
`rm -rf .git/rebase-merge`), which is not one of the protected files; `git update-ref --stdin` with
`delete` lines is not read. A `cd` with a literal path earlier in the command is followed: a
relative path is checked from the starting directory and from where the `cd` went (`cd .git && rm -rf
hooks`); `cd`, `cd -` and `cd $dir` are not. Bash commands that obviously write
there: redirections, `tee`, `cp`, `mv`, `rm`, `touch`, `truncate`, `chmod`, `chown`, `chgrp`,
`install`, `ln`, `dd of=`, `sed -i`, `perl -i`, `git rm`, `git mv`, `git checkout` and
`git restore` on those paths, also behind `sudo`, `env`, `xargs`, `nice`, `doas` and the like. An agent therefore cannot weaken the checks, the hooks or the
protected-zone list (which lives in `.claude/senior-mode.json`). `.claude/agent-memory/**` stays
writable: the reviewer and architect agents keep their project memory there. The reason it gives tells the agent to
leave the change out and say in the pull request that a human must make it.

Like the Bash guard, it reads commands as written: a guardrail for honest mistakes, not a sandbox.

### Session roles

`SENIOR_MODE_ROLE` says what a session is for ([ADR 0017](../adr/0017-daemon-orchestration.md)): the
process that starts the session sets it (`serve`, or a human who wants the same limits), and the hooks
read it. Without it (a manual session) nothing below applies and the guards behave as before.

| Role | May | May not |
|---|---|---|
| `ticket` | Edit code, add tests of its own, commit, push, open the pull request | Post `senior-mode/review`; edit, move or delete a red test (below) |
| `test-author` | Write and commit the failing tests of an M ticket | Post `senior-mode/review` (it also edits no production code, by instruction) |
| `reviewer` | Post `senior-mode/review` | Edit files (the agent has no Edit or Write tool) |
| `integrator` | Merge pull requests as `serve` does | Post `senior-mode/review` |
| `framer` | Rewrite the idea it frames, file tickets, set their fields, label and comment ([framing](#framing-raw-ideas)) | Change a file of the repository, open a pull request, merge, post `senior-mode/review` |

Any role but `reviewer` is denied `senior-mode/review`, as a status with that context posted with
`gh api .../statuses/<sha>` (a write, or any `gh api graphql` that names it), or `curl` with a body to
a statuses endpoint. Reading statuses is allowed. A context left to a variable
(`-f context="$CTX"`) is denied too, since the guard cannot tell which status it sets.

**Red tests (M tickets, [#191](https://github.com/Sycatle/senior-mode/issues/191)).** A separate
`test-author` session writes and commits the failing tests, then `senior-mode red-tests record <n>`
lists them in `.git/senior-mode/runs/<n>/red-tests`. In a session with `SENIOR_MODE_ROLE=ticket`, on a
branch named `<type>/<n>-slug` with such a list, `self-protect.sh` (which then acts even outside a
run) denies Edit, Write, MultiEdit and NotebookEdit on a listed file, and the Bash commands that
write, move or delete one (redirections, `tee`, `rm`, `mv`, `cp`, `sed -i`, `truncate`, `git rm`,
`git mv`, `git checkout`, `git restore`, the same way as the self-protection above), a directory that
holds one included, and the list itself. The implementer may add tests of its own. A red test that is
wrong stays as it is, and the review checks that the red tests still pass unchanged. Under `serve` the
implementer reports it with the outcome `wrong-test: <finding>` ([#589](https://github.com/Sycatle/senior-mode/issues/589)):
`serve` starts the `test-author` session again on the same branch with the finding, once, adds the files it
changed to the red tests, then starts the implementer again. A second `wrong-test` on the same ticket gives
the ticket up: back in Backlog with `needs-human`, a person decides.

**Verified plan (M and L tickets, [#352](https://github.com/Sycatle/senior-mode/issues/352)).** The prompt of a ticket
session of size M or L asks, before any code (tests included), for a plan of at most 15 lines in the file
`$SENIOR_MODE_RUN_PLAN` (`.git/senior-mode/runs/<stamp>/<n>.plan`, `.git/senior-mode/serve/<n>.plan` under `serve`):
`plan 1:` and its lines. The architect agent checks it against the ticket's spec, its ADRs and the architecture
rules and answers `approve` or `revise` with reasons, as a line `architect 1: approve` or `architect 1: revise: <reasons>`.
After a `revise` the session writes one revised plan (`plan 2:`) and asks again. A second `revise` ends the session with
`plan-rejected: <the architect's last reasons>`: `run` and `serve` label the ticket `needs-human`, post a comment with both
plans and the architect's answers, set it back to Backlog and keep its branch and worktree; it is no failure, nothing goes to
Opus and the circuit breaker does not count it. A session that says `delivered` without a last answer `approve` in
the file, or after two `revise`, is a failed ticket (`no plan: ...`). An S ticket, and a batch, have no plan step. Under
`serve` the red tests of an M ticket are written before its plan, by the `test-author` session; the plan comes before the
implementer's code. The plan lives in the checkpoint block of the pull request too (below): `senior-mode checkpoint` copies the plan
file into it, and a session that delivers with no plan file (resumed in a new session, the file empty) is checked against the plan in the block;
the size is the one the serve process read from the board, so a ticket resumed by a restarted `serve` has no plan check.

**Session checkpoints ([#346](https://github.com/Sycatle/senior-mode/issues/346)).** The prompt of a ticket session (`run`, `serve`,
single ticket or batch) asks for `senior-mode checkpoint --done <t> --doing <t> --next <t> --assumption <t>` at each commit and before
it stops on a decision or a failure. The first one pushes the branch and opens the draft pull request of the ticket; each rewrites its
`<!-- senior-mode:checkpoint -->` block (done, doing, next, assumptions, plan) and nothing else. When the session delivers it fills
that pull request in from the template, keeping the block, and marks it ready (`serve` ignores a draft). A session resumed on the
branch (a decision reply, the reviewer's findings, a restart) gets the block in its briefing as `Resumed from checkpoint`, just before
the ticket (`senior-mode context`), instead of exploring the code again; the `decision:` comment on the ticket carries the block too.

Limits, as for the other guards: a guardrail for honest mistakes, not a sandbox. `bash -c "..."`,
`eval`, scripts, a variable that stands for a whole path or endpoint, `python -c` and an editor
started from Bash are not read, so a determined session can change a red test or post a status; the
branch protection and the review of the pull request are the backstop (a changed red test shows in
the diff). The ticket is read in the branch name of the session's directory: a `cd` to another worktree
in the same command is not followed. The roles are set by whoever starts the session: `serve` sets one on every session it starts
(`ticket`, `test-author`, `reviewer`, `integrator`), while `run` starts ticket sessions without a role, which still
review and set the status themselves as described in [Run](#run). A reviewer that runs as a subagent of the ticket session
shares its environment, so it cannot post the status once the role is `ticket`: that is the point
of the separate session.

**What `serve` does at each poll** ([spec 131](../specs/131-autonomy.md), ADRs 0017 to 0019). First it settles the
pull requests queued for auto-merge. Then, for the tickets In review (not `needs-human`, not draft), in `pick` order:
a pull request with `senior-mode/ci` success and no `senior-mode/review` gets a `reviewer` session (Opus, or `review.otherModel` when
the ticket ended on Opus: [`review.crossModel`](configuration.md), a detached
worktree of the head, removed afterwards); a review of changes requested resumes the ticket session on the same
branch, 2 rounds at most, then `needs-human` on the pull request and the ticket; a reviewer that ends without a
status is `needs-human` too. Then the integrator pass merges one pull request per poll: when `autonomy.merge` is on
(the default under `serve`), `senior-mode/ci`, `senior-mode/review` and `senior-mode/security` are `success`, no
protected zone is touched, nothing is `needs-human` and the pull request is [ready for its tickets](#ready-pull-request), it runs `gh pr merge --rebase --match-head-commit <head>`
(with `--auto` when the repository allows auto-merge, falling back to a direct merge) and sets Status Done only once
the pull request reads back as merged. A pull request behind its base is rebased on the server; when `git range-diff`
shows the same patches, check and publish run again on the new head and the review carries over, otherwise a new
review is requested. When the tree of the new head (`git rev-parse <head>^{tree}`) is that of a commit of the pull request
with `senior-mode/ci` success, check does not run: the status is carried over to the new head with a description naming the
tree and the commit, publish only adds the security status, and one comment on the pull request says which tree, which
commit and that no check ran. A conflict only in files of `serve.sharedPaths` (a `package.json` that two tickets each added a script to, a Markdown file, a lockfile) is resolved by `serve` without a session: it rebases the branch in a worktree, merges each file additively (`lib/additive.sh`), pushes with `--force-with-lease` on that branch only, says on the pull request which files it resolved mechanically, and checks and publishes the new head as after a server rebase; a conflict in any other file, an empty `serve.sharedPaths` or a merge that fails (the same script changed twice: the reason is logged) leaves the branch as it was. Any other conflict starts an Opus `integrator` session on `<branch>-r2` (`-r3` once more, then
`needs-human`), whose pull request supersedes and closes the old one. When the base changed a file the session sandbox
keeps read-only (`.claude/settings.json`, `.claude/settings.local.json`), `serve` rebases the branch itself on the next
free `-rN`: clean, it pushes it and opens the pull request with `Supersedes #<old>`, with no session; on a conflict it
leaves the rebase stopped for the integrator, and a conflict in a protected path is `needs-human`. A session that stops
on such a file is neither an environment problem nor a failure: its ticket goes back In review on its pull request. An M ticket without recorded red tests gets a
`test-author` session before its ticket session. A pull request that can never merge on its own (`autonomy.merge`
off, `github.protection` none, a protected zone, a pull request that is not ready) gets `needs-human` on itself and its ticket, a comment with the reason
and one [alert](#alerts), then is left alone and listed by `status` under "Decisions"; a blocker that a
later poll may lift (a status not green yet, an unknown merge state) is only logged and retried. The usage limit and
the breaker hold the launches, not the merges.

### Secrets guard (`guard-secrets.sh`)

Runs before every `Read`, `Grep`, `Glob` and Bash command, in any repository where the plugin is
enabled, during a run or not. It keeps secrets out of the conversation. It denies:

- `Read`, `Grep` and `Glob` on `.env` and `.env.*`, `*.pem`, `*.key`, `id_rsa*`, `id_ed25519*`, `id_ecdsa*`,
  `id_dsa*` and any `.ssh/id_*`, `*.p12`, `*.pfx`, `.npmrc`, `.netrc`, `.git-credentials`, `.pgpass`,
  `credentials*.json`, `service-account*.json`, `.aws/credentials`, `.docker/config.json`, kubeconfig
  (`.kube/config`, `kubeconfig*`), Terraform's `*.tfvars`, `*.tfstate` and `*.tfstate.backup`, `secrets.*`, and the
  globs of the [`secrets` key](configuration.md#keys-the-plugin-reads-today);
- Bash commands that print such a file (`cat`, `less`, `more`, `head`, `tail`, `grep`, `rg`, `source`,
  `.` and a few more), and ones that dump the environment: `printenv`, bare `env`, bare `set`,
  `export -p`, `declare -x`, `/proc/<pid>/environ`.

`.env.example`, `.env.sample`, `.env.template` (and `.env.local.example`), `*.tfvars.example`, the
`.example`, `.sample` and `.template` forms of `secrets.*`, source files named `secrets` (`secrets.ts`,
`secrets.py`...) and public keys (`*.pub`) are allowed. The deny message says why and what to do
instead: ask the human for the value you need, or read `.env.example` for the variable names.

It also keeps business and production data out (#433): a local database, a dump, a backup or an export.
Built in: `*.sqlite`, `*.sqlite3`, `*.db`, `*.dump`, `*.bak`, `*.mdb`, `*.accdb`; the
[`data` key](configuration.md#keys-the-plugin-reads-today) replaces that list (`*.sql` is not built in, for
the migrations: add your dump folders). `Read`, `Grep` with `output_mode: content`, the Bash readers above,
`sqlite3` and `duckdb` are denied on them; `Glob`, `Grep` listing files or counting, `ls` and `stat` stay
allowed, since a name, a size or a date is not content. The message points to the schema, the types or a
synthetic fixture written by hand.

The session greeting says that a secret seen by accident in a tool output is never repeated in a reply,
a file, a commit, an issue or a pull request: it is reported so a human rotates it.

It reads commands as written. It is a guardrail for honest mistakes, not a sandbox: `bash -c "..."`,
a script that reads the file, `cat *` or a variable that already holds a secret are not caught. Keep only
dev-only secrets on a machine where agents run; `setup` says so.

### Sessions without a human

A headless session (`claude -p`, a `run` session, a scheduled batch) cannot be asked anything. The
rule: a reversible choice takes the recommended option, and the report says so; an L spec, any ADR,
a missing branch protection or a protected zone is never accepted or touched: the document stays
`draft` or `proposed`, the issue or pull request gets `needs-human`, and that step stops with a
report. A headless session in a workspace Claude Code does not trust yet ignores the project's
`permissions.allow` in `.claude/settings.json` (its hooks and `env` still load): open the folder once
interactively and accept the trust prompt, or pass the permissions on the command line. `senior-mode run`
passes `--permission-mode bypassPermissions` and relies on the guard hooks.

A choice that is hard to reverse (a schema, a public interface, a deletion, a new dependency, security) that a
ticket session cannot settle from the code, the spec or the ADRs does not wait and is not guessed (#363). The
session commits its work in progress and ends with `decision: <question> | <recommended option> | <checkpoint>`
(`#n decision: ...` in a batch). `run` and `serve` post a comment (marked `<!-- senior-mode:decision -->`) with the
question, the recommended option and the checkpoint, label the ticket `needs-decision` and `needs-human` (the
alert and the webhook as for any question), set it back to Ready, keep its branch and worktree, and start another
ticket: it is no failure, nothing goes to Opus and the circuit breaker does not count it. A Ready ticket labelled
`needs-decision` is never picked. A reply on the ticket by a collaborator (`OWNER`, `MEMBER`, `COLLABORATOR`) after
that comment removes both labels at the next poll (the start of a `run`); the ticket is then picked again and its
session reads the reply as the decision, from the checkpoint and the commits already on the branch.

Before a session stops on a question (`decision:`, or `outgrown: needs a person` for a choice), it looks for the answer in what
the project already settled (#679). Its prompt carries the 10 newest lines of `docs/decisions.md` linked to the ticket (or to
each ticket of a batch) or to its epic, and the standing rules: an accepted ADR is superseded by a new ADR, never edited; a
reversible choice is the recommended option. A question that a line or a rule answers is applied, not asked; a session that
does stop says in its question what it checked.

`run` and `serve` start every session the same way on any machine (#348, #350):

- **Project settings only.** `--setting-sources project,local --strict-mcp-config`, plus `--mcp-config` with
  the project's `.mcp.json` when it has one. The owner's user `CLAUDE.md`, plugins, MCP servers and settings
  stay out, so a session does not answer in the owner's language or call the owner's tools. The plugin is
  loaded with `--plugin-dir`, since user settings no longer enable it, and the daily probe uses the same
  flags. Login credentials are not settings: they still work. `autonomy.userSettings: true` brings the
  user's configuration back; then the user or project settings must enable the plugin.
- **Trusted worktrees.** Before a session starts, its directory is marked trusted in Claude Code's
  `.claude.json` (`projects[<path>].hasTrustDialogAccepted`, in `CLAUDE_CONFIG_DIR` or the home
  directory). Trust is per path and not inherited, so each worktree gets its own entry, written once and
  atomically.

### Frame guard (`frame-guard.sh`)

Starting `/senior-mode:frame` marks the session as framing. While marked, edits outside `docs/` and
`.claude/agent-memory/` (the agents' project memory) are denied, subagents included. `docs/` of any
worktree of the repository counts, since a framing works in its own (`senior-mode frame start`).
Another senior-mode command or skill, the end of the session, or `senior-mode frame end` clears the
mark. Only in repositories with `.claude/senior-mode.json`.

### Proof hook (`proof.sh`)

In repositories with `.claude/senior-mode.json`:

- after an edit, the session is marked "edited"; after a successful `senior-mode check` or one of
  the configured check commands, it is marked "verified";
- when Claude, or the `implementer` agent, tries to finish while "edited", it is not blocked: it gets
  a reminder to run `senior-mode check` and read the output, or to say plainly the change is not
  verified (ADR 0034);
- before a conversation is compacted, the summary is told to keep the ticket, its spec, the
  decisions, the changed files and the verification state.

### Session greeting

At session start, a short router explains senior-mode. On a ticket branch (`<type>/<issue>-<slug>`)
it adds the ticket, its status, its spec and the first acceptance criteria. In a repository not yet
adopted, it suggests `/senior-mode:setup`.

## Run

`senior-mode run` ([ADR 0007](../adr/0007-hybrid-run-orchestration.md)) starts one headless Claude
session per ticket, each in its own worktree, with `SENIOR_MODE_RUN=1`. The `senior-mode run`
command, not a model, applies these bounds:

- **WIP:** `run` is bounded by `autonomy.parallel`, not by `wip`. It proves it is the caller with a
  random token, kept in its memory and in a `0600` file of the run's directory that it removes when it
  ends; `start` skips `wip` only when the two match. `SENIOR_MODE_RUN=1` set by hand does not: it
  only marks a session as unattended for the guards. This stops an accidental or hand-set bypass, not a
  process of the same user bent on it.
- **Alerts first:** before it looks at the board, `run` files the open high or critical alerts of
  GitHub's scanners as issues (see [GitHub's scanners](#githubs-scanners)).
- **Batch:** at most `autonomy.maxTickets` tickets (default 0: no cap), `autonomy.parallel` at a time
  (default 3), taken in the order of `senior-mode pick`.
- **Sessions in proportion to the risk** ([ADR 0034](../adr/0034-autonomous-by-default.md)): a ticket of size S or M whose
  Paths reach no protected zone is on the *light* path: one dev session that writes its own red tests first (no
  `test-author` session), a `reviewer` on Sonnet that requests changes only for a defect (wrong behaviour, a missing
  criterion, a security hole; style and nits are comments), and the questions it cannot settle from the code, the spec or the
  ADRs are its own: it applies the recommended option, writes it in the pull request under `Decided by the agent` and goes
  on. It stops with `decision:` only for a question of high or critical security, or when the work reaches a protected zone.
  A ticket of size L, a size that is not known, or Paths that may reach a protected zone is on the *full* path: an
  architect plan, a `test-author`, the full review and the `security` agent. The full `check` runs once, on the head
  that every bound lets merge; the sessions push after `check --changed`.
- **Collisions:** tickets whose board field Paths overlap never run at the same time, and a ticket
  with no Paths runs alone: nothing else starts while it runs. Two Paths overlap when a glob of one
  matches a path prefix of the other (`src/a/**` and `src/a/x.ts`), or is the same glob; a ticket
  that has to wait lets the next one start, in `pick` order, with one reservation (head of line): within a poll, a ticket
  whose Paths collide with an earlier ticket of the order that waited only for a collision does not start before it, so a
  ticket that waits on a running one is not starved by the ones behind it; a ticket passed over for any other reason (no
  slot, a ceiling, the slot kept for gardening) reserves nothing. A **blocked-by cycle** (two or more open tickets that wait on
  one another) cannot be scheduled: `serve` gives each of its tickets `needs-human` once, with the comment "blocked-by cycle:
  #a #b", and goes on with the others; the cycles said are kept in `cycles` under the serve directory. The check needs the field: a config
  from before it existed (no `Paths` in `project.fields`) runs tickets in parallel as before, until
  `senior-mode setup github` is rerun.
- **Batches:** `senior-mode pick` groups Ready S tickets whose Paths overlap, at most 3 per batch
  (and `limits.prLines` / 50, an S being about 50 lines); M and L tickets and tickets without Paths are
  never batched, nor is a `type:spike` ticket. `run` and `serve` start a batch as one session: one worktree (on the branch of its
  first ticket), every ticket In progress, a prompt that asks one commit and one `Closes #n` per
  ticket and one pull request, which one review covers. The session writes one outcome line per
  ticket (`#n delivered`, `#n outgrown: ...`, `#n blocked: ...`, `#n duplicate: ...`, `#n failed: ...`). A ticket that fails goes back alone
  (Backlog, `needs-human`, a comment) while the delivered ones are merged or left for a human with
  the pull request; when none is delivered, the session is tried again on Opus, then every ticket goes
  back. A batch counts as one slot of `autonomy.parallel`, and the Paths of all its tickets are
  compared with what runs next to it.
- **Retry on Opus:** a ticket that fails on Sonnet is tried once more on Opus, from the same worktree
  (`autonomy.escalate`, default true). A `models` row can set its own steps, a fallback after transient ends and a
  budget (sessions, cost, minutes): see [the model routing table](configuration.md#model-routing-table).
- **Circuit breaker:** after `autonomy.maxConsecutiveFailures` failed tickets in a row (default 3), or
  as soon as a ticket outgrows its size, no new ticket starts. A failed ticket goes back to Backlog
  with a comment that says why; its branch and worktree are kept. A session that ends `outgrown: needs a person: <what>`
  (a push it is denied, a choice between documented options) is not a failure: the ticket gets `needs-human`, goes back to
  Backlog and does not count for the breaker. Under `serve` the pause lasts
  `serve.breakerCooldown` (15 minutes), doubled at each further pause up to `serve.breakerMax` (4 hours);
  a merge, `serve --resume` or 24 hours without a pause start the count again. Only a ticket's own
  failure counts: transient and environment ends never do.
- **Red default branch after a merge:** two pull requests green on their own can fail together. After a merge, `serve`
  runs the checks on the new head of the default branch and publishes `senior-mode/ci` there. On a failure it holds every
  launch (the `main-red` environment hold, kept while the status is red on that head and lifted by a fix that lands on it) and
  files a P0 ticket in Backlog that names the failing check. A head that already has a `senior-mode/ci` status is not checked.
  When that head is the one merge `serve` just made and its parent passed, with `autonomy.revert` on (the default), `serve`
  reverts it instead of leaving it to the P0 ticket: a `revert/<issue>-pr<n>` pull request (`git revert` of the commits of the
  merge, its own check run first, `Reverts #n`, `Refs #<ticket>`, the failing check and the last 40 lines of its output, secret-scanned)
  goes through the usual review and merge; the ticket is reopened in Backlog with `needs-human` and the output in a comment, and one
  `revert` alert is sent. At most one revert is in flight, a revert that conflicts or fails its own check is not retried (the P0
  ticket is filed), and while the head is red no pull request merges but a revert. `autonomy.revert: false` keeps the ticket and the pause only.
- **Unknown environment failure:** a session that says `failed: environment: ...` with a cause `serve`
  has no pattern for (so no probe that could ever turn green) makes only its own ticket wait: the other
  Ready tickets keep launching. The same ticket is not launched again until something changed (the plugin
  version or SHA, or the head of the default branch) or you ran `senior-mode serve --resume`. Without a
  change it is tried again after 1, 2, 4... minutes (`serve.unknownBackoffMax`, 60 at most), and after
  `serve.unknownMaxAttempts` ends (3) in a row it is labelled `needs-human` with the last error output and
  left alone; the wait then lasts until a change or `--resume`, which also start the count again. The
  first end sends one `environment` alert, the stop one decision; the retries between them send nothing.
  A Ready ticket labelled `needs-human` is never launched by `serve`, by a retry or after `--resume`.
- **Session timeout:** a session still running after the timeout of its ticket's Size (`autonomy.sessionTimeoutBySize`:
  S 45, M 120, L 240 minutes; a scalar `autonomy.sessionTimeout`, at most 1440, set by the project applies to every
  Size) is killed: the signal reaches its process group, so what the session started in it
  stops too, but not a process that left the group. The ticket gets the `needs-human` label and a
  comment with the log path, counts as a failure for the circuit breaker, and is not retried on Opus:
  a stuck session is not failed work ([ADR 0014](../adr/0014-model-escalation-in-runs.md)). Its Status
  stays In progress; the label is the signal. A session script that dies without leaving its exit
  file (killed from outside) is noticed at the next poll, not at the timeout, and handled the same
  way with the reason `the session ended without leaving its exit code`; the poll never sleeps past
  the timeout. Background sessions are started with `setsid`, or with
  perl's `POSIX::setsid` where `setsid` is missing (macOS). With neither, `run` starts nothing and says
  so, even when tmux is installed: the docs session below is always a background session, and `run`
  could not stop it if it got stuck. A process that left the group on its own is the one thing `run`
  may not stop: it says so, and still labels and records the ticket.
  The docs session that follows merges is bounded by the same timeout and killed the same way. It has
  no ticket, so nothing is labelled: `run` says so on stderr and in its report, and records the outcome
  in `docs-outcome.json` next to the ticket records (`retro` does not read it). Its branch and worktree
  (`~/.local/share/senior-mode/worktrees/<repo>/run-docs-<stamp>`) are kept, and `run` ends normally.
- **The tmux server is serve's own:** when tmux is installed and no server runs, the first launch starts one with
  `setsid`, as the tmux session `senior-mode-run` and its `keeper` window, before the window of any ticket. The server
  is in no session's process group, so the processes a finished session left behind (killed at the next poll) never
  include it, and the other sessions' windows live on. Whatever its directory, a process named `tmux` is never killed
  as a leftover; a stray process of the same group in the worktree still is. Without tmux, sessions run in the
  background as before.
- **Window that does not start:** if tmux cannot start the window of a session (the first one or the
  retry on Opus), the ticket fails at once instead of waiting for the timeout: `needs-human`, a comment
  with the path of tmux's error output, a `failed` record, one failure for the circuit breaker.
- **Guards at the start** (with the `claude` CLI): `run` refuses to start unless the plugin is enabled
  for ticket sessions and its `hooks/hooks.json` is present. Ticket sessions run in fresh worktrees of
  the default branch, so only `enabledPlugins` in the user settings (`~/.claude/settings.json`, or
  `CLAUDE_CONFIG_DIR`), in the `.claude/settings.json` committed on the default branch and in the
  managed settings (`/etc/claude-code/managed-settings.json`, or the macOS equivalent, which win) count,
  not an untracked `settings.local.json`; a plugin loaded with `--plugin-dir` counts. Once a day it also
  runs a short probe session (Haiku), in a throwaway worktree of the default branch, asked to run
  `git -c core.hooksPath=... init` on a temporary directory, a command the Bash guard denies and that
  is harmless if it is not denied. If the deny does not show in the session's output, or the
  directory was created, `run` starts nothing and says so; the output is in
  `.git/senior-mode/probe.log`. The date of the last pass is in `.git/senior-mode/probe`. The probe is
  stopped after 5 minutes (`SENIOR_MODE_PROBE_TIMEOUT`, in seconds), on every platform: a probe that
  does not answer counts as failed. Where `setsid` exists it runs in a process group of its own, killed
  with everything it started on a timeout, Ctrl-C or TERM, which also remove its worktree. A failed
  probe is recorded in `.git/senior-mode/probe-failed`; for the next hour
  (`SENIOR_MODE_PROBE_RETRY`, in seconds) `run` refuses to start without starting another probe
  session, then probes again. Under another `agent.command` none of this runs: those hooks do
  not hold there anyway.
- **Proof:** a session counts as delivered only if a pull request is open for its branch, or for the ticket (a body line
  `Closes #<n>`, `Fixes`, `Resolves` or `Supersedes #<n>`: the fix may have gone to a `-r2` branch).
- **Superseded pull requests:** at each poll `serve` closes an open pull request that a trusted author's open pull request
  supersedes (`Supersedes #<n>`). In a chain only the newest stays open and the comment names it; a loop of claims
  closes nothing; the branch is kept. A pull request with reviews or comments is told the discussion continues on the
  newest.
- **Merge** ([ADR 0034](../adr/0034-autonomous-by-default.md), which supersedes ADR 0008 in part): on by default;
  `autonomy.merge: false` stops at the reviewed pull request. A pull request merges (`gh pr merge --rebase`) only when `senior-mode/ci`,
  `senior-mode/review` and `senior-mode/security` are all `success` on its head, it has no `needs-human` label, the
  server enforces protection (`github.protection` is `ruleset`) or senior-mode does (`local`, see
  [below](#audit-of-direct-pushes)), and none of its files matches a
  protected zone of the default branch: `run` checks that itself, it does not rely on the reviewer
  (`autonomy.mergeProtected` lifts that, [below](#protected-zones-and-mergeprotected)).
  The merge names the head it checked (`--match-head-commit`), so a later push is refused.
  Everything else waits for a human, and the report says why. The ticket session itself never
  merges: the Bash guard denies it any merge. When the pull request merges but the ticket's Status
  cannot be set Done, the report lists it under `Status not set to Done`, and `status` shows it as drift.
  A delivered ticket that waits for a human is set `In review` by `run` itself, whatever its session did:
  the report lists those it had to move under `Status set to In review`, and those it could not under
  `Status not set to In review`.
- **Hygiene:** `run` calls `senior-mode clean` when it starts, before it looks at the board, and when it
  ends if it ran tickets (see [Hygiene](#hygiene)). A failing `clean` is reported on stderr and does not
  stop the run.
- **Agent:** the headless CLI is `agent.command` (default `claude`), for the tickets and the docs
  session, scheduled or not. Another compatible CLI, such as syacode, can replace it, but senior-mode's
  hooks and guards do not hold under it until it implements them (Sycatle/syacode#13 to #18): use it
  only on a machine where that is acceptable.
- **End-to-end suites** share `e2e.slots` slots per machine (default 2): `check` runs the check named
  `e2e` through `senior-mode e2e-lock`, which exports the slot number as `SENIOR_MODE_E2E_SLOT`. The lock files live in `$XDG_RUNTIME_DIR/senior-mode-e2e`, else in
  a private `senior-mode-e2e-<uid>` directory of `$TMPDIR` (or `/tmp`); a directory that is a link, not yours or not
  mode 0700 is refused.

### Ready by rule

`senior-mode ready [--pr <n> | --touched <n> | --milestone <m>... | --optin | <n>...] [--dry-run]` takes the human out of the step between framing and delivery
(`serve` runs `ready --pr <n>` at each poll for the framing pull requests merged since the last poll, then `ready` for the tickets agents filed, then `ready --optin` for the tickets a person opted in; the time of the last poll that went well is kept in `.git/senior-mode/serve/ready-last`). It looks at Backlog tickets that are open, [trusted](#untrusted-external-input) and have
neither `needs-human` nor `needs-info`: with `--pr`, the tickets named (`#n`) in the body of the merged
framing pull request `n` (its branch must be `docs/...`); without it, the tickets an agent filed, that is
whose body ends with `filed-by: agent` (`issue create` adds it in an unattended session).

A person's own backlog (a plan filed after the framing pull request merged) is in neither set. `senior-mode ready --milestone "v1.1"`
or `senior-mode ready 12 15` opts those tickets in once: the choice is kept in the clone's serve dir (`ready-optin`, per machine, no
label and no config), and from then on `serve` sets each one Ready when it passes the rule below and its blocked-by issues are
closed. A milestone is open: tickets added to it later are covered. `needs-human` tickets stay out.

- **Definition of Ready**: acceptance criteria (a list under an `Acceptance criteria`, `Acceptance` or `Criteria` heading, any level, case-insensitive), Size,
  Priority and Paths (the text field of the board, globs separated by commas; a board without the field
  counts as no Paths). A ticket that passes is set Ready.
  A ticket can declare the tools its tests or its work need with a `Needs: git-filter-repo, jq` line in its body
  (words separated by commas or spaces); one that is not on this machine's PATH keeps the ticket out of Ready, with the
  tool named in the comment, and a session [checks them again](commands.md#the-senior-mode-script) at its start (`senior-mode preflight`).
- **Agent-filed tickets** also need size S (M when a [framing session](#framing-raw-ideas) filed it: its body ends with `framed-by: serve`), a Severity that is not high or critical, and Paths outside the
  `protected` zones of the default branch. The match is cautious: a Paths glob counts as in a zone when it, or a
  file name made from it, matches a protected glob, or when it shares its fixed directory start with one.
- **Anything else** gets the `needs-human` label and a comment that lists what is missing; it is not looked at
  again until a person fixes it and removes the label.

The check is mechanical: the [`ready` skill](skills.md) still judges what a script cannot (spec, open
questions, test seams).

#### Ready pull request

`senior-mode ready --pr <n>` on an open pull request that is no framing one (its branch is not `docs/...`)
says whether it is ready to merge on account of the tickets it closes (`Closes #n`, `Fixes #n`, `Resolves #n`
in its body), and exits 1 when it is not. `run` and `serve` apply the same rules before they merge. A pull
request that closes no ticket is held to neither. The size budget and the self-review table only **warn**
([ADR 0034](../adr/0034-autonomous-by-default.md)): each prints a `warning:` line, and the pull request is still ready
and still merges. The other rules below block.

- **One commit per ticket** (#297): a pull request that closes several tickets (a batch) needs each of them
  referenced (`Refs #n`, `Closes #n`) by at least one commit of the branch; the tickets with none are named.
  A single-ticket pull request is not held to it.
- **Size budget** (#303), a warning: the lines the pull request changes (additions and deletions; lockfiles, generated
  files and fixtures are left out, and the globs of `limits.diffExclude`; test lines weigh 0.5 and documentation
  lines 0.25 by default, [`limits.diffWeights`](configuration.md#keys-the-plugin-reads-today), #637) must not exceed the budget of the Size of its ticket,
  [`limits.diffLines`](configuration.md#keys-the-plugin-reads-today) (S 300, M 800, L 2000); a batch sums the budgets of its tickets.
  The warning says by how much it is over.
- **Self-review** (#356), a warning: before asking for review, the session runs the review checklist on its own diff and
  fills the "Self-review" table of the pull request template: one row per acceptance criterion of each ticket
  closed (the top-level bullets under the issue's "Acceptance criteria" (or `Acceptance`, `Criteria`) heading, numbered from 1), its first
  cell starting with `#<ticket>.<k>` (`<k>` alone for a single ticket), its last cell the evidence: a test name,
  or a command and its result. A missing row or an empty evidence (`-`, `TODO`, `n/a`) is named in the warning. A ticket with
  no acceptance criteria needs no row. It adds to the independent review, never replaces it (ADR 0019).
- **Red skeletons** (#311): `senior-mode start` turns each Given/When/Then criterion of the ticket into a failing test
  (see [`start`](commands.md#the-senior-mode-script)); a file of the pull request named after a closed ticket
  (`ticket-<n>`, `ticket_<n>`) that still says `not implemented`, or skips a test (`.skip(`, `.todo(`, `xit(`,
  `@pytest.mark.skip`, `t.Skip(`, `#[ignore]`, `todo!`), is named and the pull request is not ready.
- **Skill evals** (#368): a pull request that closes an improvement ticket (a ticket `retro` filed for a repeated
  failure cause: its body has a `retro-cause:` line) and changes a shipped skill or agent (`plugins/senior-mode/skills/**`,
  `plugins/senior-mode/agents/**`; a project's own `.claude/` ones are not held to it) needs an `## Eval` table in its body, one row per
  case: `| Case | Before | After |` with scores as `k/n` (runs graded ok out of runs). `evals/compare.sh <case> [runs] [base]`
  runs the targeted `evals/<case>/run.sh` with `claude -p` on the plugin of the base (`origin/main`) and on the
  branch, 3 runs each by default, and prints the table. Without a table (the cases found under `evals/` are named),
  with fewer than 2 runs on a side, or with an after score below the before score, the pull request is not ready.
- **Red tests** (#306), under `run` and `serve` only: a pull request that closes a `type:feature` or `type:bug` ticket needs a
  record for it, `red-tests` (the `test-author` session of an M ticket) or `red-verified` (`senior-mode red-tests verify <n>`):
  its added tests fail on the base and pass on the head, and every file the record lists is in the pull request.
  Docs, chore and untyped tickets are exempt. Without a record `serve` resumes the ticket session once to prove
  its tests, then labels the pull request `needs-human`; `check` also refuses, in these sessions, an added test case
  with no assertion (a warning elsewhere).
- **Spike** (#321): the pull request of a `type:spike` ticket may change files under `docs/` only (the note, an ADR,
  the framed tickets); any other file is named and the pull request is not ready.

Under `serve` a pull request that is not ready is not merged. A mechanical gap (no red-tests record, a ticket with no
commit, an unimplemented red skeleton) resumes the ticket session with the gap and the command that fixes it,
`autonomy.fixRounds` times (2); after that, or for any other reason, it gets `needs-human` with the numbers, like any
blocker that no later poll lifts. A ticket whose Size cannot be read is only logged and retried.

### Framing raw ideas

A collaborator can drop an idea, or meeting notes, in one Backlog issue and let `serve` split and frame it: no label, no
command. An issue is a raw idea when it is open, in Backlog, by a [trusted](#untrusted-external-input) author, has no
`Acceptance criteria` list (the [Definition of Ready](#ready-by-rule)), and carries none of `filed-by: agent`,
`framed-by: serve`, `needs-human`, `needs-info`, `needs-decision`, `later` (it parks an idea) or `epic`. A ticket that is well formed
is never framed.

When no Ready ticket is waiting for a slot and no framing runs, `serve` starts one session of the `framer` role on Opus, at medium
effort and a budget of 15 turns (the prompt), in a worktree of the base branch that it does not change. It reads the idea, `CLAUDE.md`, the file
tree and the titles of the open tickets, and finds Paths with targeted searches. It counts in the session slots, one at a
time, and ends with `framed: <what>`.

- **One S ticket**: the issue is rewritten in place (criteria, Size, Priority, Paths), ends with `framed-by: serve`, and `ready` sets it Ready.
- **Larger**: S or M tickets with criteria, Size, Priority, Paths and blocked-by links, as sub-issues of the original, which gets
  the `epic` label and one recap comment (tickets, order, what waits for an answer). The tickets that pass the Definition of Ready become Ready.
- **An open decision**: the clear parts are filed anyway. The questions go in one numbered comment on the epic that starts with
  `<!-- senior-mode:frame -->`, each with a recommended answer, and the tickets they concern carry `needs-decision`, which keeps them out of Ready.
  A reply by a collaborator after that comment starts a short session that writes the answers into those tickets (a question left
  unanswered takes the recommended option and says so), removes `needs-decision` and posts a new framing comment; `ready` then sets them Ready.
- **An epic whose sub-issues are all closed** is closed (only an epic with a framing comment; the `maintenance` epic is not).

A session that ends without having framed the issue (no criteria in it, not an epic; a reply with no new framing comment) leaves it
`needs-human` with a comment, so that it is not framed again at each poll.

### After a crash

GitHub is the source of truth and the serve directory a cache: at each poll, before it launches anything, `serve`
rebuilds its picture from both and repairs. Before it launches a session it writes `<n>.meta` (role, model, branch,
worktree) and marks the worktree, so a restarted `serve` knows what it left.

- A session that is still alive is taken over: it is tracked like one this `serve` started, until it ends.
- A session that ended with a verdict (`delivered`, `failed: ...`) while `serve` was down is read like any end: a
  delivered ticket goes In review, it does not go back to Ready.
- A session with no verdict and nothing alive, whose ticket is In progress without a `needs-human` label, goes back to
  Ready and is picked again, its worktree and branch kept. The recoveries of a ticket are counted in `<n>.recovered`:
  when the count reaches `autonomy.maxConsecutiveFailures`, the ticket gets `needs-human` instead (an
  [alert](#alerts)).
- A session that said `delivered` with commits on its branch and no pull request gets its branch pushed (never forced)
  and one pull request opened with `Closes #<n>`; a branch that has a pull request, open or not, is left alone.
- A ticket In review whose pull request merged while `serve` was down (or died before it set the Status) is Done at the
  next poll and its worktree is cleaned, with no `queued-<pr>` file needed.
- With the whole serve directory deleted, a ticket In progress whose worktree holds the marker and where nothing runs
  goes back to Ready; the tickets In review are read from GitHub.
- A `gh` call is cut after `serve.callTimeout` seconds; the first cut of a poll ends the calls to GitHub of that poll,
  which carries on with what needs none.

The state files of `serve` survive a power cut or a kill. Each is written whole to `<file>.tmp.<pid>`, synced and
moved into place, so a reader sees the old file or the new one; read-modify-write (the counts of `launches`, the
breaker, the hold) holds one `flock` on `state.lock`, which the kernel drops with its holder. A file that cannot be read
is not fatal: it is set aside as `<file>.corrupt-<epoch>` (kept 7 days, said once) and its default applies. At start,
the temporary files of a write that a kill cut are removed. A `serve.pid` whose process is not a `senior-mode` is
replaced; one that is refuses the second `serve`.

### Leases

Several machines can run `serve` on one board ([spec 327](../specs/327-parallelism-and-scale.md), section 8, ADR 0023). The authority
on who works a ticket is a ref, `refs/senior-mode/leases/ticket-<n>`, created through the REST API (`lib/lease.sh`): creating it fails
when it exists, so of two workers that poll at once exactly one wins. Before `serve` opens a ticket it claims that lease; Status becomes
In progress only after the claim. A ticket whose claim is lost is skipped, with the line `serve: #<n> is leased by <worker>`.

- The tickets with a valid lease of another worker count as running for the Paths of `pick`, so two tickets whose Paths overlap never
  run together, on one machine or on two. A lease is valid until its `expires` plus 30 seconds, in GitHub's time.
- A worker whose clock is off from GitHub's by more than a quarter of `serve.leaseTtl` claims nothing and says `clock`; no live lease
  is taken from another worker, and no ticket starts until the clock is right. `serve` also holds the launches of a poll when the leases
  cannot be read.
- The lease is released when the ticket ends (Done, closed or `needs-human`). The label `worker:<name>` is set at the claim and removed
  at the release; it is never read as authority, and `senior-mode status` repairs it and lists the leases with their worker and expiry.
- `serve.worker` names the worker (default the hostname). `serve.leaseTtl` (600) must be at least three `serve.interval`, or `serve`
  refuses to start.

Renewal, takeover of a dead worker's lease, fencing, and the leader and review leases are later parts of the same epic: for now a lease
that its worker lost stays in place until a person releases it.

### Reloading the config

`serve` reads the config of the default branch again at each poll, so a merged change of the autonomy settings (`autonomy.parallel`,
`autonomy.maxConsecutiveFailures`, the hourly limits, `serve.breakerMax`, `autonomy.minDiskMB`, `autonomy.maxWorktrees`, `autonomy.escalate`, `autonomy.merge`,
`protected` and the other numeric keys of the `serve` and `autonomy` blocks) is in force at the next poll, without a restart. The log says
`serve: config reloaded: <key> <old> -> <new>`. `SIGHUP` reloads at once instead of waiting for the poll. Nothing running is stopped: lowering
`autonomy.parallel` below the number of sessions that run only holds back new launches until fewer run; `serve.interval` applies at the next
sleep. A config that does not validate changes nothing and logs no reload: the last valid one stands (kept as `config.valid.json` with its commit, in `<git common dir>/senior-mode/`), with the plugin defaults when there is none yet (first start) plus the guard lists of the config (`protected`, `secrets`, `envGuard.forbidden`, from every layer that parses: they only tighten, and an entry that is not a string is dropped alone), and `serve` never stops for it. When no valid config was ever kept and a layer is **not JSON at all**, the repository's guards are unknown: `serve` holds with the cause `config` (no session starts, nothing merges, one alert, the daemon stays up) until the config parses, and `run` refuses with the layer named. It sends one `config` alert naming the key path and the error however many polls follow, and one `recovered` alert when a valid config is merged; no launch, merge or board action is skipped and the circuit breaker counts nothing. `status` says `config: last valid <sha>` meanwhile. A
value that validates but cannot be applied is said once and kept as it was. `status` says when the running settings differ from the default
branch's, with the keys.

### Best-of-N

A ticket whose pull request still has changes requested after its 2 fix rounds has failed once. With
`bestOf.n` set to 2 or 3 (the default is 1, which turns it off), `serve` then tries one more candidate instead of
calling a person: a new session starts from the base branch, on `<branch>-b2` in its own worktree
(`-b3` for a third), told what the first attempt got wrong and not to copy it. The candidates run one after
the other; each takes a slot and counts against `autonomy.sessionsPerHour`. The first candidate whose
review passes merges like any pull request, and the other pull requests of the ticket are closed with a
comment that names the winner. A candidate whose review fails is closed, with no fix rounds. When every
candidate has failed, the ticket is `needs-human` as before. A ticket that never failed runs once.

### The plugin snapshot

An update of the installed plugin rewrites the script bash is reading and the files a session loads, which changes a
session in the middle of a ticket. So `senior-mode serve` does not run from the installed plugin. At start it copies the
plugin to `.git/senior-mode/serve/plugin/<version>-<sha>/` (the version of `plugin.json` and a hash of the files), runs
the copy (`exec`) and gives it to every session as `--plugin-dir` (`SENIOR_MODE_PLUGIN_DIR`). `.git/senior-mode/serve/version`
names the copy in use. The same installed version restarted reuses its directory; a daemon already running from a copy
does not copy again. When the copy cannot be written (a full disk), `serve` does not start and says why.

A newer plugin version does not reach a running daemon by itself: at the start of a poll `serve` compares the installed
plugin (the directory it was started from, or the install path of `installed_plugins.json` for a plugin of the Claude Code
cache) with the copy it runs. A different one is copied and health-checked first: every script parses (`bash -n`),
`senior-mode --version` answers, and `check` is green on a scratch repository. When it is, `serve` launches nothing more,
waits for the running sessions (the ones still running after `serve.grace` are killed as at a stop, and their tickets
labelled `needs-human`), then runs again on the new copy, between two tickets; `version` names it. When it is not, the old
copy keeps running, one `environment` alert names the cause and the version kept, and the check is tried again every hour
(`plugin-switch` in the serve dir holds the version and the time of the next try; a retry that fails again alerts nothing).
The same version installed again changes nothing.

### The watchdog

At each poll `serve` looks at the activity of every live session: the worktree (`HEAD`, `git status`, the newest file
modification), its process group (the CPU time of its processes and the children that are neither a shell, `claude`
nor the slot wrapper) and the size of its log. A session is *hung* when it has written no output and changed no file of
its worktree: a process that only burns CPU, or a test suite that prints nothing and touches no file, is stalled too.
The process group shows life at startup only. A session blocked on stdin, a deadlocked dev server or a socket that never
answers is hung the same way.

- `autonomy.startupMinutes` (3): nothing at all moved since the launch.
- `autonomy.stallMinutes` (20): no output and no file change for that long. It is above the 10 minutes of the API client's request
  timeout, so a model waiting for a slow answer is not stopped.
- `autonomy.sessionTimeoutBySize` (S 45, M 120, L 240; `autonomy.sessionTimeout` replaces it for every Size when a project
  sets it): the absolute bound, even for a session that is still active.
- The same error three times (#360): the tool results of the session, read from the transcript `claude` writes while it works
  (`serve` gives each session an id with `--session-id`, kept in `<n>.sid`), hold three errors that are the same once
  normalized (lowercase, numbers and hashes replaced, spaces squeezed, the first 200 characters).
- `stuck.tokens` (S 5 million, M 10 million, L 20 million): the tokens of every kind, once per message of the transcript, above the
  figure of the ticket's Size. The defaults are generous (the sessions of this project's usage ledger used 0.1 to 2.5 million):
  recalibrate them from the token figures per Size of `senior-mode retro`. There is no `stuck.minutes`: the time rule is
  `autonomy.stallMinutes`.

The log says which signals were quiet. The session's process group gets `TERM`, then `KILL` after 2 seconds. The
**first** stop of a ticket's session (`<n>.resumed`) is an interruption, not a failure: the ticket goes back to Ready and
the session resumes on the same model after the transient backoff, with a fresh timer, told to continue from its worktree
and its pull request; nothing is counted. The **second** is the ticket's: `needs-human` with the log path, counted for
the circuit breaker, and a diagnosis in the comment, built from the transcript and the log with no model call: what the
sessions tried (the number of tool calls by tool, the last ones), their last errors with how many times each was seen, and
a hypothesis from the way they were stopped (a missing permission, tool or dependency, an unreachable service, a failing
check, a ticket larger than its Size). Without a transcript (another `agent.command` than `claude`) the diagnosis says so and
gives the end of the log. The timers belong to the running `serve`; one that starts again takes over a live session with a
fresh timer.

Every poll also removes what a session left behind: the processes of its group once it has ended (only when every one of
them runs inside its worktree, so that a reused group number is never signalled), and a git `index.lock` over 10 minutes
old with no `git` process in its repository.

### Resuming an interrupted session

`serve` gives every session an id when it launches it (`--session-id`, in `<n>.sid` and in the `session` field of `<n>.meta`, written
before the session runs). A session of a ticket or a test-author that is cut short (a transient error, the usage limit once it is
reset, the watchdog's first stop, a restart of `serve` that lost it) is not started again from scratch: `claude -p --resume <id>` runs
in its worktree, on its model and with its role, with the prompt "The session was interrupted by `<cause>`; continue where you
stopped." It counts for `autonomy.sessionsPerHour`, not for `autonomy.ticketsPerHour`. A ticket whose process group is still alive is
not launched at all.

When `--resume` cannot work, the ticket's next session starts again on the same branch, with its original prompt and a checkpoint
built from git and GitHub: the commits ahead of the base, the pull request with its statuses and review comments, `git status
--short` and the last 30 lines of the log of the interrupted session. It does so when `claude` says the conversation is not there
(`No conversation found`, a transcript that is gone or unreadable), when no id is known (another `agent.command`), and after two
resumes in a row that died at startup. A ticket's own end, delivered or failed, starts the count again.

### The chaos suite

`plugins/senior-mode/bin/tests/test-chaos.sh` runs `serve` against stubs of `gh`, `claude` and `tmux` (a stateful board,
pull requests and merges, a remote that is a bare repository) through the faults of a real night: the network down, 502s, a
signed-out `gh`, a failing startup, the usage limit, a full disk, a red `main`, state files cut in half, a hung or busy
session, an orphan process, a deleted state directory, a second daemon. Every case must end with each ticket Done or
`needs-human`, never a pull request merged twice or opened twice, no worktree left for a ticket that is not waiting for a
human, and no change at the polls after that. The sweep adds a `kill -9` at every point of a ticket's life: with
`SENIOR_MODE_TEST=1` and `SENIOR_MODE_FAULT=<name>[:<nth>]`, the code kills its own shell the `<nth>` time it passes the
`fault_point <name>` of that name (`after-meta`, `after-launch`, `after-exit-read`, `after-push`, `after-pr-create`,
`before-merge`, `after-merge`, `after-done`, `during-state-write`, `during-clean`). A fault point that is in the code and
not in the sweep fails the suite. Without `SENIOR_MODE_TEST=1` a fault point does nothing.

### The merge train

With `autonomy.merge` on and `autonomy.train` above 1 (default 3), `serve` does not rebase and recheck each approved pull request
alone ([spec 327 §4](../specs/327-parallelism-and-scale.md#4-the-local-merge-queue), [ADR 0023](../adr/0023-parallel-daemon-at-scale.md)).
A pull request is queueable when it passes the same bounds as a merge (the three statuses, no `needs-human`, not a draft, no protected
zone; a branch only behind its base counts) and its base is the base branch. With no train in flight, a poll takes up to
`autonomy.train` of them in `pick` order and, in a detached worktree of the head of the base branch, stacks them with `git rebase
--onto`: entry 1 on the base, entry 2 on entry 1, and so on. An entry that conflicts leaves the train and starts the integrator
(`<branch>-r2`); the others stay. The train is in `.git/senior-mode/serve/train` (`id`, `base`, the `entries` with pull request,
head, speculative commit and tree, the `phase` `building`, `checking` or `merging`, the `check` result).

`check` runs once, on the tip, in a worktree of its own under a slot (it waits for the next poll when all `autonomy.parallel`
slots are taken). Its result is kept by tree (`train-check-<tree>`): a train rebuilt because the base branch moved or an entry
changed, whose tip has the same tree, runs no check. A green tip moves the train to `merging`. A red base branch (`senior-mode/ci` failure on its head) forms no train: it is the
`main-red` hold, with its one alert. With `autonomy.train: 1` or `autonomy.merge: false` no train file is written.

A red tip is isolated: when the base branch is red too the queue says "main is red", holds as above and blames nobody; otherwise
`check` runs on the prefixes of the ordered entries, bisecting for the first red one (the prefix of the middle, then of what is left;
the tip is run again when no prefix is red). The entry that makes it is the culprit: the entries before it, green together, stay in the
train (`merging`), the ones after it are not blamed and form the next train, and the culprit (`evicted` in the train file) gets a
comment with the log of the combination, is kept out of the merges and the trains while its head is the one that broke them, and its
ticket session resumes with it as in a review round (two rounds with the reviewer's, then best-of or `needs-human`). A tip that is
red once and green on every prefix and on a second run is a flaky check: the train is rebuilt once; the same train again sends its
pull requests to `needs-human`.

### Session slots

Parallel sessions must not collide on a port, a database or a cache. `run` starts every ticket session
through `senior-mode slot -- <command>`, which gives it the lowest free slot of `1..autonomy.parallel`
(`SENIOR_MODE_SLOT=N`) and, when `.claude/senior-mode.json` has a [`slot`](configuration.md) command, runs
it in the session's worktree with `SENIOR_MODE_SLOT` set and exports its `KEY=VALUE` lines. For example
`"slot": "echo PORT=$((3000 + SENIOR_MODE_SLOT)); echo DATABASE_URL=postgres://localhost/app_$SENIOR_MODE_SLOT"`.
Two sessions of a repository never share a slot: each holds an `flock` on a file for as long as the session
or anything it started lives, so a crashed session frees its slot at once. When all slots are taken (a second
run, a session of your own) the next one waits. The lock files live next to those of `e2e-lock`, in
`$XDG_RUNTIME_DIR/senior-mode-slots` or a private `senior-mode-slots-<uid>` directory, with the same rules
(not a link, yours, mode 0700). A `slot` command that fails, or prints anything but `KEY=VALUE`, stops the
session before it starts, so it fails like any ticket. `run` needs `flock` (util-linux). A session you start
by hand gets a slot the same way: `senior-mode slot -- claude`.

The environment of a slot can also come from a committed template, `.senior-mode/slot.env`: `KEY=VALUE` lines (`#` and
blank lines skipped) with these tokens: `{{slot}}` (N), `{{port:BASE}}` (BASE + N), `{{repo}}`, `{{ticket}}` (from the
branch name, empty when it has none), `{{worktree}}`, `{{machine}}` (the worker name, `serve.worker`) and `{{slotdir}}`
(`~/.local/share/senior-mode/slots/<repo>-<hash>/N`, created on first use and kept between tickets). For example
`PORT={{port:3000}}`, `DATABASE_URL=postgres://localhost:5432/{{repo}}_s{{slot}}` and
`COMPOSE_PROJECT_NAME={{repo}}-s{{slot}}` give slots 1 and 2 the ports 3001 and 3002, the databases `repo_s1` and `repo_s2`
and two compose projects. The template is read first, the lines of the `slot` command override it. An unknown token, a
`SENIOR_MODE_` key, a name that is not an identifier, a newline in a value or a port outside 1..65535 (for any of the
slots) stops the session before it starts, naming the line. A slot whose `{{port:BASE}}` ports a foreign process
listens on is skipped (the log says which port); when every slot is skipped or taken the session waits and names the
port. Without a template or a `slot` command nothing changes.

`slotDown` and `slotUp` (optional shell commands, in `.claude/senior-mode.json`) give the slot an environment that has a
life cycle, for example a compose project or a database. They run in the worktree with the slot's environment: `slotDown`
then `slotUp` before the session, `slotDown` after it, whatever the exit; a SIGTERM to the slot goes to the session and
`slotDown` still runs last. A `slotUp` that fails stops the session before it starts, and the message names it. Write
`slotDown` so that it can run on nothing: a crash leaves at worst a stale environment, which the `slotDown` of the next
claim cleans first. `senior-mode setup repo` writes a `.senior-mode/slot.env` stub from what it finds (a `PORT` for a
node server, a per-slot `COMPOSE_PROJECT_NAME` and the `docker compose down -v` suggestion when a compose file exists, a
`DATABASE_URL` only when an `.env.example` declares one), writes nothing when it finds none of them, and never overwrites
an existing file.

### Usage bands

`serve` reads the usage windows of the subscription (`five_hour` and `seven_day`, kept in `usage.json` of the serve dir from the `rate_limit_event` lines of the sessions' streams) and slows down before the limit, so that part of it stays yours. With `B` = 100 minus [`autonomy.quotaReserve`](configuration.md) (80 by default; 10 less while a `claude` process of your user that `serve` did not start runs) and `u` the larger `used_percent` of the two windows:

| `u` | Band | What `serve` does |
| --- | --- | --- |
| under 0.6 `B` | `full` | `autonomy.parallel` sessions |
| 0.6 `B` to 0.85 `B` | `half` | half of `autonomy.parallel` (at least 1); no framing of raw ideas |
| 0.85 `B` to `B` | `nonew` | no new ticket; reviewers, the integrator and finishing sessions go on |
| `B` and over | `reserve` | nothing launches until the window resets: held, "usage reserve", with the reset time |

When the seven-day window is 15 points or more over the share of the week elapsed, the target is halved. A signal older than 15 minutes while sessions run is ignored and said once. With no usable signal `serve` keeps the reactive hold on the usage limit a session met, never exceeds `autonomy.parallel`, and logs "no usage signal" once an hour. `senior-mode status` prints the band, the window, the target and the reset time; the daily digest repeats it. The thresholds are first guesses that the proof of [#158](https://github.com/Sycatle/senior-mode/issues/158) measures.

### The cost ledger

`serve` keeps `ledger-YYYY-MM` in its directory: one JSON line per session, `{session, ticket, role, model, started, ended, input,
output, cacheCreate, cacheRead, usd, source}` (times in epoch seconds), appended when the session ends. `source` is `result` (the
`usage` and `total_cost_usd` that `claude` printed; `usd` is `null` when it reported no cost, and under a subscription it is the
API-equivalent cost) or `transcript` (the usage records of the session's transcript, summed once per message, with `usd` `null`:
the session was killed, timed out or was stopped by the watchdog, and left no result). A session id appears once: at every poll
`serve` also reads the run files again, so a crash or a stop loses no line and a second reading adds none, and the ledger deleted
is rebuilt from the sessions whose files are still there (the last session of each ticket). `usage.jsonl`, which `retro` reads,
is unchanged. The functions `ledger_running`, `ledger_sum` of `lib/ledger.sh` read it back for the budgets of the epic #328.

### Hygiene

`senior-mode clean [--dry-run] [--days N]` removes what is finished, so worktrees and branches do not
pile up. It runs by itself at the start and the end of a `run` and after the report of
`senior-mode status --fix`, and on demand. What is merged or closed comes from the pull request on
GitHub, never from git ancestry, so squash and rebase merges are handled.

- **Removed:** the worktrees, wherever they are (beside the repository, under `.git/senior-mode/worktrees`
  or in the data directory: they are read from `git worktree list`), and the local branches whose pull
  request is merged or closed, or whose ticket is closed and that has no pull request; the remote
  branches whose pull request was merged or closed more than N days ago, if their tip is still the
  head of that pull request; the run directories (`.git/senior-mode/runs/<stamp>`, with their logs,
  records and token files) and the `probe` and `probe.log` files with no activity for N days; then
  `git worktree prune`. N is `--days`, else `hygiene.days` (default 14). `retro` reads the run records,
  so a `--since` longer than N days sees fewer runs.
- **Kept, and listed with the reason** (the exit status stays 0): a worktree with uncommitted changes
  (untracked files count); a branch whose commits are on no remote branch, not in the default branch
  and not in its pull request (a merged pull request whose branch GitHub deleted still holds them);
  a locked worktree; a branch or remote branch of a ticket In progress on the board.
- **Never deleted, locally or on origin:** only the branches `start` and `frame start` make are
  candidates (`feat/<n>-...`, `fix/<n>-...`, `chore/<n>-...`, and `docs/<slug>` or `docs/run-<stamp>`:
  lower-case letters, digits and single hyphens, 40 characters at most). A `dev`, a `staging`, a
  `release/*` or a `docs/next.v2` whose pull request merged long ago is listed
  (`not a branch senior-mode makes`) and kept.
  So is the base of any pull request, open, closed or merged (deleting it would close the pull
  requests stacked on it), a protected branch (the list GitHub gives for the repository, rulesets
  included) and the default branch.
- **Never touched:** the main worktree, the current one and the branches they have checked out, a
  branch with an open pull request.
- **`--dry-run`** prints each line as `would remove ...` and changes nothing. A real run prints
  `removed ...`. If GitHub or the board cannot be read, `clean` stops before removing anything.
- **Before it decides, `clean` runs `git fetch --prune origin`**, also under `--dry-run`: it only moves
  the remote-tracking refs, never a branch or a work tree, and without it a tracking ref of a branch
  deleted on origin would make its commits look pushed. If the fetch fails (no ssh agent in a
  scheduled run), `clean` says so and treats "pushed" as unknown: a branch is then kept unless its
  commits are in the default branch or in its pull request. If the list of protected branches cannot
  be read, it says so and keeps every `docs/` branch (a ticket's branch stays a candidate).
- **What is lost with a removed worktree:** its ignored files (`node_modules`, `.env`, build output)
  go with it; `start` reinstalls the dependencies of a new one. Commits are not lost: a pull request
  closed without merging keeps its commits on GitHub at `refs/pull/<N>/head`, and
  `git fetch origin pull/<N>/head:<branch>` brings them back as a branch.

### Scheduled runs

Use `serve` when the machine stays on: it picks tickets as they become ready. Use `schedule` when the
machine cannot keep a daemon: it is the nightly batch, one `run` a day. Do not use both in one
repository: `schedule install` refuses while `serve` runs here, and `schedule status` says whether it
does.

`senior-mode schedule install [--at HH:MM] [--max N]` runs `senior-mode run` every day on the machine
you are on, with its own Claude login: no API key, no budget flag
([ADR 0012](../adr/0012-scheduled-runs-on-the-agent-machine.md)). The time is `--at`, else
`autonomy.schedule`, else `02:00`; `--max` is passed to `run`, which otherwise reads
`autonomy.maxTickets` (`0`, the default, is no cap).

- **systemd.** It writes `~/.config/systemd/user/senior-mode-run-<repo>.service` and `.timer`
  (`Persistent=true`: a run missed while the machine was off starts at the next boot) and enables the
  timer with `systemctl --user`. Without a user systemd, it adds one crontab line tagged
  `# senior-mode-run:<repo>` instead.
- **Login shell.** The command is `bash -lc`, so `claude` is found in `~/.local/bin` as in your
  terminal. Like `run`, it refuses to install as root.
- **Linger.** A user timer fires only while you have a session unless linger is on. Install warns when
  it is off; the fix is `sudo loginctl enable-linger $USER`.
- **Check it.** `senior-mode schedule status` prints the next trigger and the last result: from the
  journal (`journalctl --user -u senior-mode-run-<repo>`), or from `.git/senior-mode/schedule.log`
  for cron.
- **Undo it.** `senior-mode schedule remove` disables and deletes the units, or the tagged line.
  Install and remove can be repeated: they never duplicate or fail when nothing is there.

## Egress proxy

A sandboxed session reaches the network only through the egress proxy (`plugins/senior-mode/sandbox/egress-proxy.sh`, needs
`socat`; [ADR 0025](../adr/0025-sandboxed-sessions-and-steering.md)). It carries a `CONNECT` or an `http://` request to the
model API (`api.anthropic.com`, and the host of `ANTHROPIC_BASE_URL` when set), the registries of the project's preset
(`registry.npmjs.org`; `pypi.org`, `files.pythonhosted.org`; `crates.io`, `static.crates.io`; `proxy.golang.org`,
`sum.golang.org`) and the hosts of [`sandbox.allow`](configuration.md#keys-the-plugin-reads-today), and refuses the rest with a
403 that says why.

- The proxy resolves the name itself and connects to the address it checked. A name that resolves to a loopback, private,
  link-local (`169.254.0.0/16`) or runtime-bridge address is refused, allowlisted or not; so is an IP literal.
- A refusal is logged once per host and session in `<serve dir>/<n>.egress`, one `host<TAB>reason` line.
- `egress_decide <host>` (`lib/egress.sh`) prints `allow` or `refuse: <reason>`; `egress_start <n>` and `egress_stop <n>` run
  the proxy of a ticket. Starting it for a session is not wired yet.
- The sessions of a repository share one proxy (`egress_proxy_acquire <session>`, `egress_proxy_release <session>`): it starts with
  the first and stops after the last. [`sandbox.network`](configuration.md#keys-the-plugin-reads-today) decides what a container
  gets: `allowlist` (default) an internal network and the proxy variables (`sandbox_net_args`), `none` no network, `open` the
  bridge, no proxy, and `status` warns. The launch that passes these arguments lands with #385c.

### Credential broker

`broker_allow <session> <argv...>` ([#775](https://github.com/Sycatle/senior-mode/issues/775), [spec 328](../specs/328-safety-and-steering.md))
is the decision of the broker that will stand between a sandboxed session and GitHub: it decides, it runs nothing (the socket
is [#452](https://github.com/Sycatle/senior-mode/issues/452)). The session is a ticket; its context (ticket, branch, pull request,
role, base) is `<serve dir>/broker/<ticket>.ctx`. A verb runs only when it is listed and its target is the session's own:

- `gh issue view|list`; `gh issue comment` on its ticket; `gh pr create` with `--head` its branch and `--base` the base branch;
  `gh pr view|diff|checks|comment|edit` on its pull request (a `reviewer` may `view|diff` any); `gh api` with `GET` on
  `repos/<slug>/{issues,pulls,commits,statuses,check-runs,contents}`.
- `git push [-u] origin <branch>` of its branch: no force, no delete, no other ref, no tag.
- `senior-mode publish <sha>` where the sha is the tip of its branch, `item set <ticket> Status ...`, `issue create` with
  `--severity` and `--kind`, `red-tests record <ticket>`.
- A `reviewer` session also runs `senior-mode shots <its pull request>` (the `browser` agent's screenshots) and pushes the
  `senior-mode/shots` branch, `git push -q origin <sha>:refs/heads/senior-mode/shots` (or `git push origin senior-mode/shots`):
  no other pull request, no force, no delete, no other ref; a `ticket` or `security` session does neither.
- A `reviewer` session posts the status `senior-mode/review` and `senior-mode/security`, a `security` session
  `senior-mode/security`, each on a commit, with exactly one `context`; a `ticket` session posts neither (the rule of the
  [session roles](#session-roles)).
- [`sandbox.verbs`](configuration.md#keys-the-plugin-reads-today) adds read-only `gh` verbs.

Anything else, a `--repo` or `--hostname` option, a `GH_HOST` prefix, `--body-file` (a file of the daemon's machine) included, is
denied: exit 126, `denied: <verb> is not on the sandbox allowlist` on stderr, and one `deny` line in `<serve dir>/broker.log`
(`epoch session verb allow|deny exit`, the words of the verb joined by `:`). An allowed argv is returned with `GH_REPO=<slug>` first.

### Sandbox

`sandbox.mode` decides where a session runs: `auto` (default) in a container when a runtime (`podman` rootless first, then
`docker`) and a model credential file (`sandbox.credentialFile`, mode `0600`, the token of `claude setup-token`, never an API
key) exist, else on the host as today; `required` holds every launch (hold cause `sandbox`, "no model credential for
containers: run claude setup-token" or no runtime) while an approved pull request still merges; `off` never looks for a runtime.
The CLI has the pure decision (`sandbox_decide`) and the detection; starting the container and the hold in `serve` come
in later slices of the epic (#385).
`senior-mode status` shows the sandbox: the runtime and whether it is rootless, the image, the network, and the egress refusals and
broker denials of the last 24 hours.

## Other mechanisms

- **Git hooks.** `commit-msg` refuses a subject that is not a Conventional Commit. `pre-push` runs
  `check --changed`. Both work in any terminal, without Claude Code.
- **Permissions.** Setup adds to `.claude/settings.json` an allow-list (the `senior-mode` script,
  read-only `git` and `gh` commands) and a deny-list that mirrors the Bash guard.

## What is not automated yet

| Feature | State |
|---|---|
| Spec drift check in the check list | Planned, no milestone yet; today the reviewer checks it |
| Retry on Opus in `next` (it exists in `run`) | Not planned: in `next` you decide |
| Formatter after each edit, desktop notifications, auto-allowed check commands during a run | Planned in [spec §16](../specs/0001-senior-mode.md#hooks), no milestone yet |

A pull request merges once its statuses are green and no bound stops it (`autonomy.merge`, on by default; `false` leaves the merge
to a person). To go back to the previous process, see [Upgrading to 0.9.0](configuration.md#upgrading-to-090-autonomous-by-default).
