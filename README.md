# Sidegate

Sidegate is a personal "private Chrome extension store" pipeline. Every day,
GitHub Actions checks the upstream GitHub repos of open-source extensions you
curate. When a new version appears, it runs static scans plus an AI
security/privacy review, and only versions that pass are built and committed
back to this repo.

Your Mac does a low-frequency `git pull` of the approved artifacts, and
Chrome loads them via developer-mode *Load unpacked*. Versions that do not
pass never touch your machine: the pipeline opens a GitHub Issue with a
review report and waits for you.

Four actors, one communication channel — this git repository:

- **GitHub Actions** — the cloud reviewer, and the only writer: it commits
  approved builds, reports, and version bookkeeping into the repo.
- **The sidegate repo** — the single source of truth everything else reads.
- **Your Mac** — the courier: a launchd job pulls approved artifacts once a
  day; it runs no review logic.
- **Chrome** — the consumer: loads `dist/<name>/` folders as unpacked
  extensions and picks up new files on its next restart.
- **You** — only involved when a version is held as `pending_review`.

There is no real-time link between the actors; everything flows through git
push/pull. Any part can be down (laptop off, CI failing, you ignoring an
Issue) without affecting the others — things catch up naturally.

## What this is not

- An AI review is **not a guarantee**. It raises the bar dramatically against
  lazy or opportunistic malware, but a patient attacker who stages a benign
  scaffold across releases and activates it later can defeat diff-based
  review. Treat verdicts as a strong filter, not a proof.
- This is **not a Google product** and not an extension distribution channel.
  It automates what you could do by hand: reading upstream diffs and loading
  unpacked builds in developer mode, for your own use.

## Reusing this repo (zero to running)

1. **Create your own private repo.**

   - On this repo's GitHub page, click **Use this template → Create a new
     repository**.
   - Set visibility to **Private** — this matters. Your instance will
     accumulate review reports, Issues, and the list of extensions you run,
     which is private information.
   - Open the new repo's **Actions** tab once; if GitHub shows an *Enable
     workflows* prompt (common on freshly generated repos), click it —
     otherwise neither the schedule nor manual runs will work.

   If the *Use this template* button is missing, the source repo has not
   been marked as a template (*Settings → General → Template repository*);
   in that case just create a new private repo and push a copy of these
   files. Actions quota is not a concern: the free plan's 2000 private-repo
   minutes/month vastly exceed this pipeline's few minutes per day.

2. **Pick a review engine.** Set `reviewer.engine` in `extensions.yaml`:

   All engines are single-shot: one API call that reviews the inlined
   material package (diff, permission diff, new endpoints, scan results).

   | Engine | Actions Secret | Billing |
   |---|---|---|
   | `gemini-api` (default) | `GEMINI_API_KEY` — free from Google AI Studio | API metered; free tier is enough for this pipeline |
   | `anthropic-api` | `ANTHROPIC_API_KEY` | API metered |
   | `openai-api` | `OPENAI_API_KEY` — also covers any OpenAI-compatible provider (see below) | API metered |

   You are not limited to these providers. The `openai-api` engine is a
   universal adapter: nearly every provider speaks the OpenAI-compatible
   protocol, so setting `reviewer.openai_base_url` + `reviewer.openai_model`
   in `extensions.yaml` (and putting that provider's key in the
   `OPENAI_API_KEY` secret) covers, for example:

   | Provider | `openai_base_url` |
   |---|---|
   | DeepSeek | `https://api.deepseek.com/v1` |
   | Grok (xAI) | `https://api.x.ai/v1` |
   | Gemini | `https://generativelanguage.googleapis.com/v1beta/openai` |
   | Anthropic | `https://api.anthropic.com/v1` |

   (Gemini and Anthropic also have dedicated native adapters, which avoid
   any compatibility-layer quirks.) Anything truly different just needs one
   small adapter honoring the contract
   `scripts/review/<engine>.sh <material-dir>` → `verdict.json`.

   Optional: set `reviewer.second_opinion` to a second engine; the gate
   takes the stricter of the two verdicts.

3. **Configure the Secret.** For the default engine, create a free API key
   in [Google AI Studio](https://aistudio.google.com/), then add it in the
   repo under *Settings → Secrets and variables → Actions → New repository
   secret* with the name `GEMINI_API_KEY`.

   For the other engines create `ANTHROPIC_API_KEY` or `OPENAI_API_KEY` from
   the provider's console instead. Only add the secret your chosen engine
   needs — each secret is injected exclusively into its own engine's
   workflow step.

4. **Onboard your first extension.** Edit `extensions.yaml` (an annotated
   example entry is included, commented out):

   - `name` — folder name under `dist/`; never rename it later.
   - `repo` — upstream GitHub `owner/name`.
   - `track` — `releases` (follow published releases/tags) or
     `branch:<name>` (follow a branch head).
   - `build` — shell command run in the upstream checkout (use lockfile-strict
     commands like `npm ci && npm run build`); empty means no build step.
   - `build_output` — path inside the upstream repo where the built,
     loadable extension (its `manifest.json`) ends up.
   - leave `approved_version`/`approved_commit` empty and `status: active`.

   Then trigger the workflow manually (*Actions → check-extensions → Run
   workflow*) and let it finish:

   - The first run is a **full review** of the entire tree — read the report
     in `reports/<name>/` yourself before trusting it.
   - If the verdict is `review`, follow the approval steps in the Issue it
     opens.
   - After a pass (or your approval), CI commits the build to
     `dist/<name>/`.

5. **Set up your Mac.**

   ```
   git clone git@github.com:<you>/<your-sidegate>.git ~/sidegate
   cp ~/sidegate/local/com.user.sidegate-sync.plist ~/Library/LaunchAgents/
   launchctl load ~/Library/LaunchAgents/com.user.sidegate-sync.plist
   ```

   Then in Chrome: `chrome://extensions` → enable *Developer mode* → *Load
   unpacked* → select `~/sidegate/dist/<name>/`. You do this once per
   extension; updates arrive by pull afterwards.

6. **Optional: instant push alerts.** Pick a long random ntfy topic, set
   `reviewer.notify.ntfy_topic` in `extensions.yaml`, and subscribe to the
   topic in the ntfy mobile app. You will get a high-priority push within a
   minute when a version is blocked as `fail`. To use Telegram/Slack/Discord
   instead, replace the single `push()` function in `scripts/notify.sh`.

7. **Verify the setup** against the acceptance checklist at the bottom.

## Daily use

**Unattended.** CI runs once a day (cron in
`.github/workflows/check-extensions.yml`, UTC). Each run ends one of three
ways:

- **No upstream news** — the run exits silently.
- **Clean update** — scanned, reviewed, built, committed. At your next login
  `sync.sh` pulls and pops *"X updated to Y, restart Chrome"*. Chrome reloads
  unpacked extensions from disk on its next natural restart; in a hurry, hit
  reload on `chrome://extensions`.
- **Held update** — a `needs-review` Issue opens (GitHub emails you), and
  `sync.sh` reminds you at every login. `dist/` keeps the approved old
  version the whole time.

**When a `needs-review` Issue arrives**, read the linked report in
`reports/` and the upstream diff, then choose:

- **Approve** — `scripts/approve.sh <name>`. It reads the pending version's
  SHA from the report, updates the ledger (`approved_commit`,
  `approved_version`, `status: active`), commits and pushes. The next run
  detects the ledger is ahead of `versions.json` and lands the build without
  re-review. Close the Issue.
- **Reject** — `scripts/reject.sh <name>`. It adds the version to
  the entry's `skip` list, sets `status: active`, commits and pushes. That
  version is never offered again; the next release will be. Close the Issue.

Both are just conveniences over editing `extensions.yaml` yourself — the
same field changes by hand work identically. The script asks for
confirmation and does nothing until you answer; reading the report first is
still on you.

## Adding, removing, switching

- **Add an extension** — append a ledger entry to `extensions.yaml` (see
  step 4 above), run the workflow, then load the new `dist/<name>/` once in
  Chrome.
- **Remove an extension** — delete its ledger entry and its `dist/<name>/`
  folder, commit, and remove it from Chrome.
- **Switch review engines** — change `reviewer.engine` in `extensions.yaml`
  and add the new engine's Secret. The gate and workflow need no changes;
  that is the point of the adapter contract.
- **Revoked or expired API key** — the review step fails with an auth error
  and GitHub emails you a workflow-failure notice. Fix: create a new key at
  the provider and update the corresponding secret.

## Troubleshooting

- **sync.sh reports a conflict** — your local clone has commits or edits.
  The local side must never write; inspect with `git -C ~/sidegate status`,
  stash or reset your changes, and pull again.
- **CI build failure** — usually the upstream changed its build; adjust
  `build`/`build_output` in the ledger. GitHub's own failure email covers
  crashed runs and dead API keys.
- **"Engine output could not be parsed" in a report** — the AI returned
  garbage or timed out. By design this degrades to a `review` verdict: dist
  is untouched, an Issue opens, nothing crashes. Re-run the workflow or
  review manually.

## Security model

- **One-way writes.** `dist/`, `versions.json`, and the ledger's
  `approved_*`/`status` fields are written only by the Actions bot. Humans
  edit only: entry add/remove, `reviewer` config, and approvals. The local
  machine only pulls (`--ff-only` enforces this).
- **Version anchoring by commit SHA**, never tag names — tags can be
  repointed upstream.
- **Permission hard rule.** Any expansion of `permissions`,
  `host_permissions`, or `content_scripts.matches` forces manual review; no
  AI verdict can override it.
- **Secrets isolation.** Each engine's credential is injected only into its
  own workflow step, never workflow-level `env:`. No key ever enters the
  repo contents.
- **Zero telemetry.** Apart from GitHub itself and your explicitly
  configured ntfy topic, nothing phones anywhere.
- **Why your instance must stay private:** reports, Issues, and the ledger
  reveal exactly which extensions (and versions) you run — valuable
  targeting data. The code is MIT; the instance is personal.

## Acceptance checklist

- Clean upstream release → same-day CI commit; local pull pops an
  update notification; a report exists in `reports/<name>/`.
- Release that expands permissions → `dist/` and `versions.json`
  unchanged, Issue + email arrive, report shows the permission diff;
  after manual approval the next run lands it.
- Garbage/timeout from the AI → treated as `review`, Issue opens,
  pipeline survives.
- Switching `reviewer.engine` → only the adapter and Secret change.
- Uncommitted local changes → `sync.sh` refuses to merge and notifies.
- A `fail` verdict reaches your phone via ntfy within a minute (if
  configured).
