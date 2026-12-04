# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/).

## [Unreleased]

## [2.13.1] - 2026-12-04

The pre-commit hooks, looked at the way the workflows were: one ran a different shellcheck than the pin said, and two could not pass on any checkout — in the half of the hooks CI skips, so nothing had reported either.

### Fixed

- **The shellcheck hook ran a different shellcheck than `mise.toml` pins.** The hook came from `shellcheck-py`, which carried its own revision and has no 0.12 build, so the hygiene job checked scripts with 0.11 while the pin said 0.12 — the five pipefail warnings 0.12 raises were never raised in CI. The hook now runs the binary `mise.toml` installs, as the gitleaks hook does, and the second pin is gone
- **`make hooks-run` could not pass on any checkout.** `terragrunt_validate` ran in every directory holding an `.hcl` file — the repository root, `envs/cloudflare`, the module's tests — and failed where there is no `terragrunt.hcl`; in the zones it asked for the R2 backend and an account ID. `terraform_validate` ran in zone directories, which are not Terraform roots. CI skips both hooks, so nothing reported it. The first is now limited to `terragrunt.hcl` files and given the two variables Validate sets, the second leaves `envs/` to it; both still fail on a broken zone file and a broken module

## [2.13.0] - 2026-12-04

A review of the pipelines against this year's GitHub Actions compromises — `trivy-action` in March, `actions-cool` in May, `codfish/semantic-release-action` in June, all through version tags that were moved — found the workflows exposed in the same way, a security scan that scanned nothing here, and one more state operation that reported success without doing its work. The module gains opt-in DNSSEC, built so that deleting a line cannot switch signing off.

### Added

- **DNSSEC, opt-in.** `dnssec = true` signs a zone and the `dnssec_ds_records` output lists the DS record to publish at the registrar; `dnssec = false` turns signing off; leaving it out leaves the zone alone. The resource cannot be destroyed: the provider turns signing off on destroy, and with a DS record still at the registrar that makes the whole domain fail validation — so deleting the line fails the plan rather than doing it. The README has the order for turning it off. Not exercised against a live zone

### Security

- **Actions are pinned to commit SHAs.** Every `uses:` named a tag (`actions/checkout@v7`, `jdx/mise-action@v5`), and those two run in the jobs that hold the Cloudflare token and the state keys. Dependabot keeps the pins and their version comments current. Turn on *Settings → Actions → General → Require actions to be pinned to a full-length commit SHA* to keep it that way
- **The refresh workflows no longer hand a token to the binaries they download.** Tool versions and Provider lock checked out with `PROVIDER_LOCK_TOKEN`, left it in `.git/config`, and then installed and ran the newest release of every tool — within two days of its publication, going by the pins. Each is now two jobs: the first has a read-only token and produces a patch; the second holds the token, runs nothing downloaded, and applies the patch through `apply-refresh-patch.sh`, which refuses any file but `mise.toml` or a zone lock
- **No checkout leaves its token behind**, the two pushing jobs excepted, and no workflow expands `inputs.*` or `matrix.zone` inside a `run:` block any more — they arrive as environment variables. `pull-requests: write` is granted to the one job that comments
- Dependabot waits seven days before proposing a release instead of its default three, and workflows reference the composite action as `$/.github/actions/setup-iac` — the commit that is running, not whatever the workspace holds

### Changed

- **zizmor replaces Trivy, as a gate.** The Security workflow ran `trivy config` and reported clean. It ran 204 checks, every one for AWS, Azure or Google, and never read a workflow file, though its header said it did. It is gone, with the Trivy pin. `Workflow audit` in Validate runs zizmor over the workflows, the composite action and `dependabot.yml`, and `Validate complete` requires it

- **Planning no longer holds the token that can change DNS.** Preflight and plan jobs in Deploy and Adopt zone run in a `plan` environment, apply stays in `production`; the README now puts the secrets in the environments — a read-only Cloudflare token in `plan`, the writing one in `production`. Repository-level secrets keep working unchanged, which is the only option for a private repository on GitHub Free. Validate was being handed `CLOUDFLARE_API_TOKEN` on pull requests and never needed it; it is gone from there
- **Tool binaries are pinned by checksum.** `mise.toml` pinned versions; `mise.lock` now pins the bytes for linux-x64 and macos-arm64, and CI installs with `--locked`. The Tool versions refresh rewrites the lock on every run and proposes it with the pins; a lock that changes although no pin moved gets a pull request that says so, since that is what a release with replaced assets looks like
- **State operations reject names that are not names.** `zone`, `domain` and `from_zone` come from a form and reach a path, a URL query and a regular expression; `../elsewhere` and `acme.io&account.id=…` now fail before anything runs

- **The refresh jobs save no cache.** The Terraform plugin cache is written when a job ends, with whatever the job left in it, under a key Deploy restores — and Provider lock ends with a provider build nobody has reviewed in it. `setup-iac` takes `save-cache: "false"` and both refresh jobs pass it

### Fixed

- **`remove-domain` reported success when it could not read state.** `state list` was piped into `grep` with its errors discarded, so an expired token looked like a domain that was not there: nothing removed, exit 0. In `move-domain` the same miss skipped the removal and went on to import into the target, leaving the domain in two states. A state that cannot be read now fails the operation before anything is touched

## [2.12.0] - 2026-10-03

Every script in `.github/scripts` now has a fixture suite, and the last two each turned up a check that reported success without checking. Deploy gained a way to look before it leaps: a plan-only run, and no apply from any branch but `main` — first used on the private instance, where it showed the plan was blocked by an expired Cloudflare token rather than by anything in the configuration, and skipped apply as intended.

### Added

- **Deploy can plan without applying.** A manual run takes `plan_only`: it plans every zone against real state, shows the plan in the run summary, and skips apply. And apply now runs only from `main`. A private instance on GitHub Free cannot protect the `production` environment, so a manual run on a branch — to see what merging it would do — applied that branch's code with nothing in the way; previewing a template sync meant handing the zone's credentials to a laptop instead
- Fixture suites for the last two scripts on the "exercised by hand" list: 21 cases for `refresh-locks.sh` (platform hash count, hash-only churn reverted, version moves, a zone with no lock yet, Terragrunt failing) and 21 for `dmarc-checklist.sh` (table rows, delegation warnings, skipped and failed zones). Both run in `Script logic`

### Fixed

- **A zone whose plan failed was reported as needing no DMARC authorization.** `dmarc-checklist.sh` skipped it with a warning in the log, and if nothing else turned up it wrote "No external DMARC authorizations required" and posted no comment. The comment now lists such zones under "Not checked"; the check stays advisory
- **`refresh-locks.sh` passed its platform check when no lock was written.** The hash count came back empty, the integer test errored inside an `if` — which `set -e` ignores — and the run then died on an unrelated `sed` error. It now fails with a message that names the zone
- **Terragrunt used OpenTofu on laptops that have it.** Terragrunt prefers `tofu` when both are on `PATH`, so a Homebrew OpenTofu silently replaced the pinned Terraform locally while CI, which has none, used Terraform. `mise.toml` now sets `TG_TF_PATH = "terraform"`, and the refresh's unknown-pin check reads only the `[tools]` section

## [2.11.0] - 2026-10-03

The October run of the version-keeping machinery failed where nothing had looked: the monthly tool refresh could not push the Trivy bump, its pull requests waited for a manual approval, and two pins had no updater at all. All four are closed, and the tools it was trying to move — Terraform back on 1.16 among them — are now on their newest releases.

### Fixed

- **Trivy is pinned in `mise.toml`, and the Tool versions refresh no longer edits workflows.** The October run failed at push: it had bumped `TRIVY_VERSION` in `security.yml`, and `GITHUB_TOKEN` may not create or update a workflow file. Every check before the push had passed. The Security workflow now installs Trivy from `mise.toml` and runs the CLI instead of `aquasecurity/trivy-action`; the pins check rejects `TRIVY_VERSION` in a workflow, and the refresh test fails if a refresh touches `.github/workflows/`
- **`gitleaks` is refreshed by `Tool versions`**, and the refresh fails on any `mise.toml` pin it does not know. gitleaks was pinned without being added to the refresh list, so it never moved and nothing said so
- **Dependabot watches the composite actions too.** With `directory: /` it read `.github/workflows` only, so `jdx/mise-action` in `setup-iac` stayed on v2 — the Node 20 deprecation warning on every run — with v5 out and nothing proposing it. `.github/actions/*` is now listed

### Changed

- **Tools moved to the newest releases** through the first `Tool versions` pull request: Terraform 1.15.9 → 1.16.5, Terragrunt 1.1.4 → 1.1.6, shellcheck 0.10.0 → 0.11.0, jq 1.8.1 → 1.8.2, Trivy 0.74.0 → 0.75.0. Terraform is back on 1.16: 1.16.1 fixed the dropped `import` blocks that kept the pin on 1.15.9 ([hashicorp/terraform#39068](https://github.com/hashicorp/terraform/issues/39068)), and `terraform-import-blocks.sh` passed against 1.16.5 in the refresh run
- **The `Tool versions` pull request gets its checks without a manual approval.** Opened with `GITHUB_TOKEN`, its Validate run sat in `action_required` until a maintainer approved it, and the required `Validate complete` check blocked the merge. It now pushes and opens the pull request with `PROVIDER_LOCK_TOKEN` when that secret is set — the PAT the provider lock refresh already uses; no `workflows` scope is needed, since the refresh only edits `mise.toml`
- **The `Provider lock` pull request can now get the normal checks.** A pull request opened with `GITHUB_TOKEN` starts no workflows, so it carried no checks and, once `main` moved, could not be brought up to date by anyone but a human. With a `PROVIDER_LOCK_TOKEN` secret (a PAT with contents and pull-requests write) the branch is pushed and the pull request opened as that user, and the checks run. Without the secret nothing changes except a warning in the run and a line in the pull request body saying so

## [2.10.0] - 2026-09-05

The template's apply half has now run for real, once, against a live zone that serves mail — in a private instance, the way the README says to use it — and imported everything without changing anything. Getting there replaced the state backend, moved tool versions into one file, added a secret scanner, built the adoption workflow with its guard, and found a Terraform release that drops import blocks. It also found what happens when a template repository holds real credentials: it tries to apply its examples.

### Added

- **Verified against a live zone.** In a private instance of this template, Adopt zone imported `aismbtools.com` and its eight records and wrote its eleven settings with their existing values — `8 imported, 11 added, 0 changed, 0 destroyed` — with the zone byte-identical before and after, and Deploy then planned `No changes`. State in R2 with the lock file. The design notes' "not verified" section is rewritten around what that run proved and what it did not
- Deploy can be run by hand (`workflow_dispatch`): the same plan → approval → apply, for a repository whose pushes start no workflow, or to re-deploy `main` without a new commit
- README: the template repository must never hold credentials, and an instance deletes the example zones before they go in. Learned the hard way: with the five values present here, Deploy planned `64 to add` for the example zones and attempted to create `acme-corp.io`, stopped only by a token scoped to one zone. The values are gone from this repository and `main` is protected
- **`gitleaks` in the hygiene hooks**, pinned in `mise.toml` and run over the whole tree by pre-commit, locally and in the `File hygiene` job. The repository is public and its credentials live in GitHub Secrets; that pair is safe only while no secret is ever committed, and `detect-private-key` cannot tell an API token from a string. Proved on a planted Cloudflare API token and an R2 secret: both caught. `.gitleaks.toml` allowlists the tool caches, whose provider README shows example keys
- **Adopt zone workflow** (`workflow_dispatch`: zone, domain). Brings a zone that already exists in Cloudflare under management in one run: imports the zone, generates `import` blocks for every live record with `make imports`, plans, and then a guard reads the plan and refuses to go on unless it contains imports and zone settings written with their current value only — a record that would be created, changed, replaced or deleted fails the run by address. Apply sits behind the `production` environment, reusing the plan and apply scripts Deploy uses. `imports.tf` travels as an artifact and never enters the repository. Meant to run from the branch holding the mirror configuration, before it merges, so Deploy then finds no changes. The guard has 21 fixture cases and runs in `Script logic`
- Fixture suites for the two scripts that keep versions honest, both previously on the "exercised by hand" list: 19 cases for `check-version-pins.sh` (every rule, each failure naming its file) and 16 for `refresh-tools.sh` with `mise` and `gh` stubbed (the rewrite hits only its line, keeps a `v` prefix, sorts by version not by date, ignores pre-releases, and runs the pins check on the result). Mutation-tested: 15 faults, all red

### Changed

- **Adopt zone runs twice by design.** A new `apply` input, off by default: the first run imports the zone into state, plans, runs the guard and stops, so the plan can be read; the second run, with `apply` on, repeats that and applies. Found by following the README's own Quick start into a private repository: GitHub Free allows no environment protection and no branch protection on private repositories (creating the `production` rule fails with HTTP 422), so `environment: production` paused nothing there. The environment stays on the apply job for plans that support it; the flag is the gate that needs no plan feature. README says so
- **Tool versions are declared in `mise.toml`**, and nowhere else. `mise install` gives a laptop the exact Terraform, Terragrunt, tflint, pre-commit, shellcheck and jq that CI runs; the `setup-iac` action installs from the same file through `jdx/mise-action`, replacing `hashicorp/setup-terraform`, `terraform-linters/setup-tflint`, `actions/setup-python` + `pip install pre-commit`, and the hand-written `install-terragrunt.sh`. `TFLINT_VERSION` and `PRE_COMMIT_VERSION` leave the workflows. The Version pins check now enforces the single source — a workflow that pins one of these tools, a version default on the action, a missing or floating pin in `mise.toml` — and the Tool versions workflow bumps `mise.toml` with `mise latest` instead of rewriting action defaults. Trivy stays a workflow env pin, since its scanning action installs it
- **State moves from Terraform Cloud to a Cloudflare R2 bucket**, through Terraform's S3 backend. GitHub has no built-in state store, and R2 keeps the state with the vendor the repository already manages, S3-compatible, on a free tier — one vendor fewer. One object per zone, `zones/<zone>/terraform.tfstate`, locked with the backend's native lock file. The GitHub configuration changes: `TF_API_TOKEN` and `TF_CLOUD_ORGANIZATION` are gone; `R2_ACCESS_KEY_ID` and `R2_SECRET_ACCESS_KEY` (secrets) and `R2_BUCKET` (variable) take their place, and `Preflight` checks for all five. Zone directories lose their `TF_WORKSPACE` block: `terragrunt.hcl` is now two `include` blocks. Anyone with existing Terraform Cloud state migrates it with `terraform init -migrate-state` after setting the new variables; this repository had none
- The workflows no longer request `id-token: write`, which was reserved for a Terraform Cloud OIDC feature that no longer applies

### Fixed

- **Terraform pinned to 1.15.9; 1.16.0 drops import blocks silently.** With several `import` blocks aimed at instances of one `for_each` resource, Terraform 1.16.0 imports the first and plans the rest as `create` — no error, no `action_reason`, the provider is never asked about them. Found on the first real adoption of a live zone: `make imports` wrote eight correct blocks, the plan showed `2 to import, 17 to add`, and the adoption guard refused. Reproduced with three `random_id` instances on 1.16.0 (`1 to import, 2 to add`) against 1.15.9 and 1.14.3 (`3 to import`). The pin moves to 1.15.9, and `terraform-import-blocks.sh` — a plan-only reproduction, no account needed — runs in `Module tests` and against every version the Tool versions workflow proposes, so a return to a broken release goes red instead of quietly recreating records
- **No TXT record could ever match itself in `make moves` or `make imports`.** Cloudflare returns TXT content quoted — `"v=spf1 include:icloud.com ~all"` — and splits long values into quoted 255-character chunks, while the configuration holds the bare string. Both matchers compared the two forms literally, so every SPF, DKIM and verification record on a live zone would have been reported as unmanaged and about to be created, and the first apply would have tried to create duplicates of the records that carry the domain's mail. Found on the first real zone snapshot, not by a test: the fixtures had been written the way the configuration looks, not the way Cloudflare answers. TXT content is now compared in its bare form on both sides; other types are compared as they are
- The fixtures now carry Cloudflare's quoting — three cases in the import suite and one in the moved-block suite, including a DKIM key returned as two chunks

## [2.9.0] - 2026-09-02

Built for one domain that serves mail today. Adopting it needs every live record imported under the address the module gives it, before an apply that would otherwise try to recreate them; `make imports` does that, and the import step no longer claims the records will sort themselves out.

### Added

- `make imports zone=<zone>`: adopts records that already exist in Cloudflare. `import-domain` brings in the zone only; the records are live, so the next apply would try to create them and Cloudflare would reject the duplicates — which, on a domain that serves mail, is the wrong moment to learn the configuration does not match. The generator reads the live records, matches each to the address the configuration gives it on the same five fields `make moves` uses, and writes `imports.tf`. It reports live records the configuration does not describe, configured records that do not exist yet, refuses two live copies of one record, and skips what is already in state. 31 cases over `STATE_JSON_FILE` / `PLAN_JSON_FILE` / `LIVE_JSON_FILE` fixtures, in the `Script logic` job; 14 mutations, all red
- README: the steps for bringing an existing zone under management, ending in a plan that shows imports and nothing else

### Changed

- `import-domain` no longer says that records "will sync on next apply". They will not — an apply would try to create them — so it now says to run `make imports` first

## [2.8.0] - 2026-09-02

The module is now applied in tests, against a mocked provider, which is where the references between resources become visible: every `zone_id` is unknown until then. What Cloudflare itself accepts remains the one thing no test here can say.

### Added

- 4 `terraform test` cases that apply the module against a mocked Cloudflare provider. A plan cannot check the references between resources — every `zone_id` is "known after apply" — so a record attached to the wrong zone, a DMARC authorization record published in the sending zone instead of the receiving one, or a `dns_record_ids` output missing its TXT half all plan cleanly. The four cases pin each record, setting and ruleset to the zone its key names and check the outputs are complete. Each zone is given a fixed 32-hex ID through `override_resource`, because `cloudflare_ruleset` validates `zone_id` and the mock's generated IDs do not pass. No account and no API: this proves the module's wiring, not what Cloudflare accepts, and `docs/DESIGN_DECISIONS.md` still says so
- Six wiring mutations in `make mutants`, one per fault above; 49 in total, all red

## [2.7.1] - 2026-09-02

Zone detection, the quietest decision in the pipeline, examined and found wrong twice. A pull request that touched only the tool pins validated zero zones and passed; a deleted zone was still scheduled. Both are covered now, and with them the last of the three coverage gaps agreed for this release line.

### Fixed

- **A change to the `setup-iac` action validated zero zones.** `SHARED_PATHS` in `detect-zones.sh` predates the composite action and did not cover `.github/actions/`, so a pull request touching only the tool pins — the kind Dependabot opens for `hashicorp/setup-terraform` and `actions/cache`, and Dependabot's pull requests do trigger workflows — selected no zones, reported `any_changes=false`, and passed `Validate complete` without a single `terragrunt validate`. The path is covered now
- **A deleted zone directory was put in the Validate matrix.** `git diff --name-only` lists removed files too, so removing a zone produced a `Validate / <zone>` job against a directory that no longer exists. Zones are now filtered to directories that are present at the head commit

### Added

- 24 cases for `detect-zones.sh`, which decides what enters the Validate and Deploy matrices. A zone it leaves out is neither validated nor deployed, and nothing reports that, since an empty matrix is a legitimate outcome. The cases run the script against a throwaway git repository: both modes, every shared path, several files in one zone, a new zone, a deleted zone, a zone with no domains, and the single-line JSON that `GITHUB_OUTPUT` requires. The two fixes above are the two cases that failed first. Runs in the `Script logic` job

## [2.7.0] - 2026-09-02

The plan defaults, documented since 2.0, had never reached a single zone: four variables carried values where the fallback needed `null`, and nothing asserted what the documentation promised. Eighteen of the module's twenty resources and the moved-block generator now have tests, and the tests have a harness that breaks the code on purpose to check they notice.

### Fixed

- **Plan-based defaults never applied.** `plan = "pro"` is documented to turn on Polish, Mirage and the Cloudflare Managed WAF with no further configuration. It turned on none of them: `settings.polish`, `settings.mirage`, `settings.rocket_loader` and `waf_managed_enabled` carried defaults in `variables.tf`, so `coalesce(user_value, plan_default)` always found a value in its first argument and the `plan_defaults` map was dead code. Every Pro, Business and Enterprise zone was planned with `polish = "off"`, `mirage = "off"` and no managed WAF ruleset, matching neither the README nor `docs/DESIGN_DECISIONS.md`. Those four variables now default to `null`, which is what makes the fallback reachable; an explicit value, `false` included, still wins

### Changed

- The eleven zone settings available on every plan no longer re-declare their defaults in `main.tf`. `variables.tf` fills them before the module runs, so the `coalesce` fallback there was unreachable too — harmless while the two agreed, and silently won by `variables.tf` if they ever diverged

### Added

- 10 plan-only cases covering the zone, the fourteen zone settings and the three rulesets — the eighteen of the module's twenty resources that no test touched, the other two being the record resources the existing 15 cases already assert on. They cover plan defaults per plan tier, override precedence, the Pro+ gate that keeps paid settings off a free zone, the boolean-to-`on`/`off` mapping, and the redirect and firewall rulesets. Proved by mutation: 43 deliberate faults, including every one of the 30 ways one boolean setting could read another's field, all turn the suite red
- `make mutants` runs those 43 faults on demand. It lives beside the suite it mutates rather than in a workflow: the mutations are anchored to the text of `main.tf` and `variables.tf`, so a rename would turn the pipeline red without anything being broken, and an anchor that stops matching is reported as a failure here instead — that is the signal the harness has fallen behind the module
- 23 cases for `plan-state-moves.sh`, the generator behind `make moves`. It matches every record in state to its new address on five fields and writes `moved.tf`; a wrong match does not fail, it writes a valid file that moves a record onto another record's address and passes plan, review and apply as a normal change. The script had `STATE_JSON_FILE` / `PLAN_JSON_FILE` fixture hooks documented as "Testing hooks" since it was written, and nothing had ever used them. Proved by mutation: eleven faults — each field dropped from the match, the apex mapping, the TXT resource, the collision refusal, the stale-file removal, the no-op filter, orphan reporting — all turn the suite red. Runs in the `Script logic` job
- `docs/PIPELINES.md`: the six workflows, the gate each one enforces, and two diagrams — what a zone directory is generated from, and where Deploy refuses to continue. This existed only as a published page written against v2.1.0, which was stale within a day of being written; documentation that duplicates the repository drifts where nobody sees it, so it lives in git now, in a diff someone reviews

## [2.6.0] - 2026-09-02

The two operations nobody had ever run turned out to be broken, and the setup steps nobody could test were consolidated behind something that is tested. Both halves of the same observation: code that no pull request exercises does not stay correct by being read.

### Changed

- Terraform and Terragrunt are pinned in one place. They were declared as `env` in four workflows and installed by thirteen hand-written steps; a `setup-iac` composite action now owns both versions as input defaults and does the install and the plugin cache. Beyond removing the duplication, this shrinks what cannot be tested: seven of those steps lived in Deploy and State Operations, which no pull request exercises, and they are now seven `uses:` lines calling an action that Validate runs three times on every pull request
- `Version pins` now fails if a workflow reintroduces `TERRAFORM_VERSION` or `TERRAGRUNT_VERSION`, since such a pin would win for its own jobs and drift away unnoticed, and `Tool versions` rewrites the action's defaults for those two

### Fixed

- **`move-domain` tore state in half.** `ZONES_DIR` was relative and `tg_init` leaves the process inside a zone directory, so after the source state had been emptied the target directory no longer resolved: the operation aborted with `Zone directory not found`, having removed the domain from one state and imported it into neither. Paths are absolute now
- **`remove-domain` left every DNS record behind.** It matched state addresses on `"domain"`, which covers the zone, its fifteen settings and its rulesets — but records are keyed `domain__type__name__hash`, so none of them matched. The operation removed part of a domain and reported that it had removed all of it. Both key shapes are matched now
- Both faults were in operations that touch state, have no undo, and had never been run

### Added

- 11 cases covering the state operation routing, with `terragrunt` and `curl` stubbed and per-zone state that `state rm` actually mutates — a shared list would have let the broken move look correct

## [2.5.0] - 2026-09-02

The deploy path, examined. Its decision logic moved somewhere a test can reach it and got eleven cases; what those cases cannot reach is now written down rather than implied to work.

### Added

- The plan and apply decision logic is now testable, and tested. It moved out of `deploy.yml` into `plan-zone.sh` and `apply-zone.sh`, and 11 cases exercise it with a stubbed Terragrunt: exit codes 0, 2 and 1, the `NO_CHANGES` marker, stale artifacts from an earlier run, and an apply that finds neither file. That last case is the fault this pipeline actually shipped — a missing artifact read as "no changes", reporting success while the plan had failed outright. The faults were all shell logic, so none of them need a Cloudflare account to reproduce; none were reachable by a test while the logic lived inside the workflow
- `docs/DESIGN_DECISIONS.md` now states what is verified and what is not. `terragrunt apply` has never run in this repository: every Deploy run so far had no credentials, so `plan` failed and the apply step exited zero on the absent artifact. The decision logic is covered now; the provider interaction is not, and the document says so and says what would close it

## [2.4.0] - 2026-09-02

The last gap in version coverage. Every pinned version in this repository now has something that will tell you when it moves — no exceptions left.

### Added

- `Tool versions` workflow — monthly, it moves `TERRAFORM_VERSION`, `TERRAGRUNT_VERSION`, `TFLINT_VERSION`, `TRIVY_VERSION` and `PRE_COMMIT_VERSION` to the newest release each project has published, and opens a pull request when anything moved. These are plain env strings, so no Dependabot ecosystem reaches them; the `Version pins` check keeps the workflows agreeing with each other but cannot know a newer release exists. Each pin keeps its own prefix style, the module tests and every zone are run against the new versions inside the workflow, and the run fails rather than committing if the rewrite left the pins disagreeing

## [2.3.0] - 2026-09-01

Enforcement, not new rules. The pre-commit hooks had been configured since 1.0 and run by nobody but whoever remembered `make hooks`; now they run where they cannot be skipped, and Validate can actually see the files they guard.

### Added

- `File hygiene` job in Validate — the pre-commit hooks were local-only, so anyone who never ran `make hooks` bypassed every one of them, and nothing checked for private keys, oversized files or trailing whitespace at all. The job runs the hooks that CI did not already cover; the Terraform and Terragrunt ones stay skipped, since `fmt`, `tflint` and `validate` already run as their own steps

### Changed

- Validate no longer filters by path. The filter listed the Terraform directories, so a pull request touching only a template, the README or `dependabot.yml` ran no checks whatsoever — which is exactly the set of files the new hygiene job exists to guard. Zone validation is still skipped internally for zones that did not change

## [2.2.0] - 2026-09-01

Housekeeping, all of it in CI. The theme is versions that nothing was watching: after this, every pinned version in the repository is either updated by a robot or checked for agreement by a job.

### Added

- Dependabot now watches `.pre-commit-config.yaml`. The `github-actions` and `terraform` ecosystems did not cover it, which left the three pinned hook revisions as the only versions in the repository with nothing watching them — a stale hook stops enforcing a rule without ever failing. Grouped into one pull request, since no CI job runs pre-commit
- `Version pins` check in Validate — `TERRAFORM_VERSION` and `TERRAGRUNT_VERSION` are plain env strings repeated across four workflows, which Dependabot cannot see and no job noticed disagreeing. The check compares every `*_VERSION` pin across the workflows and fails when one of them is out of step, naming the file and line

### Changed

- Terraform 1.15.8 → 1.16.0 in CI
- Pre-commit hooks: `pre-commit-terraform` v1.96.1 → v1.109.0, `pre-commit-hooks` v5.0.0 → v6.0.0, `shellcheck-py` v0.10.0.1 → v0.11.0.1 — the first pull request the new Dependabot coverage produced
- The README stack table no longer restates the exact versions CI pins; it names where they live. Restating a version that another file owns is what left the table claiming a provider build that had not been locked for a month

## [2.1.0] - 2026-09-01

Nothing about the configuration changes: `variables.auto.tfvars` and the module interface are the same as 2.0.0. What is new is a supported way through the 2.0.0 state migration, and a provider lock refresh that actually works — it had been failing on every run since the first one, in three separate ways, without anyone being told.

### Added

- `make moves zone=<zone>` — generates a `moved.tf` for records whose address changed, matching state to configuration by zone, type, name, content, and priority rather than by reconstructing an old key format. The 2.0.0 key change becomes a reviewable set of `moved` blocks instead of a destroy-and-create of every record, which for MX and the SPF/DKIM/DMARC TXT records was a gap in mail delivery
- Records present in state but absent from the configuration are reported separately, since they are destroyed rather than moved
- `make moves` refuses to write anything when two records in state resolve to the same target address, rather than emitting a `moved.tf` that would merge them and lose one
- `dns_records` is now exposed through the Terragrunt-generated root outputs, not just the module

### Changed

- Cloudflare provider 5.23.0 → 5.24.0 in the zone locks; the `~> 5.0` constraint is unchanged
- Terragrunt 1.1.3 → 1.1.4 in CI

### Fixed

- **README facts that had drifted from the repository.** The stack table named the locked provider build, which the monthly lock refresh moves without touching the README, so it now points at the lock files instead of restating them; `plan-state-moves.sh` and `refresh-locks.sh` were missing from the structure listing; and the key-change section told the reader to run `terraform state mv` by hand without mentioning that `make moves` writes those blocks for them
- **The `Provider lock` workflow could never open its pull request twice.** The refreshed lock branch was pushed with a bare `--force-with-lease`, which resolves the lease base through the configured refspec — and `actions/checkout` configures `main` only. The first run passed because pushing a branch the remote does not have satisfies the lease trivially; from the second run on, git found no base for the existing branch and rejected the push with `stale info`, before the pull request step was ever reached. The base is now named explicitly, so a create still works, a re-push forces, and a concurrent push to the branch is still refused
- **Provider locks were being written for one platform only.** `make lock`, `make lock-upgrade`, and the `Provider lock` workflow all ran `terraform providers lock -platform=...` inside the zone directory. Terragrunt 1.x copies the unit into `.terragrunt-cache` and generates the `.tf` files there, so that directory holds no configuration, the command locked nothing, and the committed lock kept only the `h1:` hash that `init` had recorded for the machine that ran it — three platform hashes became one, with no error anywhere. They now go through `terragrunt run --`, and the refresh script fails when a lock ends up with fewer `h1:` hashes than platforms rather than committing it
- **`gh pr create` failures were reported as a missing pull request.** Its stderr was discarded and any failure fell through to `gh pr edit`, which then said `no pull requests found for branch` whatever the real cause was — masking, in the first monthly run, that Actions lacked permission to create pull requests in the repository. The step now asks whether the pull request exists and lets errors surface

## [2.0.0] - 2026-08-14

Configuration syntax is unchanged — existing `variables.auto.tfvars` files keep working. What breaks is where records live in state, and which Terragrunt runs them.

### Breaking

- **Record addresses changed.** Keys are now `{domain}__{type}__{name}__{hash12}`, where the hash covers the value and priority. The first apply on existing state destroys and recreates every DNS record. Either `terraform state mv` each address onto its new key (the new `dns_records` output lists them), or accept the recreate on a zone that can afford brief churn.
- **TXT records moved to their own resource.** They are planned under `cloudflare_dns_record.txt` instead of `cloudflare_dns_record.this`, so their addresses change even before the key scheme is considered.
- **Terragrunt 1.0 or newer is required.** Terragrunt 1.0 removed the `--terragrunt-` flag prefix and renamed `hclfmt` to `hcl fmt`. Every workflow, script, and Makefile target was migrated; 0.x no longer works with this repo.
- **Zones can no longer be destroyed by Terraform.** `cloudflare_zone` carries `prevent_destroy`, so removing a domain from `domains` — or a `terraform destroy` — now fails on apply. Use the `remove-domain` state operation to stop managing a domain without deleting it in Cloudflare.

### Added

- `dmarc_rua` — aggregate report mailbox, defaulting to `dmarc@<domain>`; the `mailto:` prefix and case are normalized, and the address is validated
- `spf_policy` (`~all` | `-all` | `?all`) with validation
- Automatic `_report._dmarc` authorization records when the report mailbox lives in another zone managed by the same module (RFC 7489 §7.1). The record is created in the receiving zone, choosing the longest managed suffix and preserving intermediate labels
- `dmarc_external_authorizations_required` output — records that must be published in zones this module does not manage, surfaced as a pull request comment on same-repository pull requests
- `dmarc_report_delegation_warnings` output — a managed child zone holding an authorization record without NS delegation from its managed parent
- `dns_records` output — the record inventory as the module resolved it, known at plan time
- `terraform test` suite: 15 plan-only cases covering record keying and collisions, the TXT split, `apex_ip` and Google Workspace expansion, SPF assembly, variable validation, and every branch of DMARC report authorization
- `make test`, `make lock`, `make lock-upgrade`
- `LICENSE` (MIT), which the README badge had been pointing at all along
- `docs/DESIGN_DECISIONS.md`, and a `## Why this exists` section in the README

### Changed

- Zone `.terraform.lock.hcl` files are committed and pin `cloudflare/cloudflare` 5.23.0 with hashes for linux and macOS. They were previously gitignored, so every run resolved to whatever the newest 5.x was that day
- Terraform 1.9.8 → 1.15.8 in CI
- Deploy now stops at a preflight job when `TF_CLOUD_ORGANIZATION`, `CLOUDFLARE_ACCOUNT_ID`, `TF_API_TOKEN`, or `CLOUDFLARE_API_TOKEN` are missing, listing what is absent instead of running against nothing
- Changes to the module, the shared Terragrunt HCL, or CI now validate every zone; previously only zone directories triggered zone validation
- Dependabot (weekly, actions grouped into one pull request), a monthly `Provider lock` workflow that moves the locks within the constraint, and a monthly Trivy scan reporting to code scanning rather than blocking pull requests
- `tflint` pinned instead of tracking `latest`
- README states the credential model accurately: scoped API tokens in GitHub Secrets, not OIDC

### Fixed

- **`ignore_changes` scoped to TXT.** It previously applied to every record type. Combined with keys that omitted the value, updates to the auto-generated Google site verification, DKIM, SPF, and DMARC records were silently ignored — the plan was empty and the zone kept serving the old value
- **Key collisions.** Keys were built with `replace(value, ".", "_")`, so `1.2.3.4` and `1_2_3_4` produced the same key and one record vanished without an error
- **Deploy reported success when `terragrunt plan` failed.** The pipe to `tee` discarded the exit code, "no changes" was inferred by grepping the log, and Apply read a missing artifact as an empty plan. Plan now uses `-detailed-exitcode` with `PIPESTATUS` and always uploads either a plan or a `NO_CHANGES` marker
- **Plan files were written into `.terragrunt-cache`** under Terragrunt 1.x, leaving nothing to upload or read; `-out` is now absolute
- **`detect-zones.sh` wrote multiline JSON to `$GITHUB_OUTPUT`**, which failed with `Invalid format` on every Validate and Deploy run
- **`.tflint.hcl` referenced a plugin that does not exist** (`tflint-ruleset-cloudflare`), so `tflint --init` returned 404 and failed the job
- **An empty `TF_CLOUD_ORGANIZATION` broke `terragrunt validate`** on pull requests; validation now runs against a local backend, which needs no organization

## [1.2.0] - 2026-04-13

### Added
- `apex_ip` shortcut — auto-creates proxied A records for `@` and `www` in one line
- `google_site_verification` shortcut — auto-creates Google Search Console TXT record
- `google_dkim_key` shortcut — auto-creates `google._domainkey` TXT record
- `dmarc_policy` parameter (`none` | `quarantine` | `reject`) with validation
- `common.sh` — shared structured logging for all CI scripts (`log_info`, `log_success`, `log_warning`, `log_error`, `log_section`)
- Makefile with convenience commands for local development

### Changed
- Google Workspace MX simplified from 5 records to single `smtp.google.com` (per current Google recommendation)
- All CI scripts and workflow inline steps now use structured logging with emoji, ANSI colors, and timestamps
- README updated with badges, Google Workspace parameter table, and simplified examples

## [1.1.0] - 2026-04-09

### Added
- Pro+ plan support with automatic plan-based defaults (polish, mirage, WAF managed ruleset)
- `waf_managed_enabled` flag to opt out of WAF on Pro+ plans
- `firewall_rules` — custom Cloudflare firewall rules (Pro+ only)
- `spf_includes` — extra SPF includes appended to the auto-generated SPF record
- `cloudflare_ruleset` for WAF managed ruleset and custom firewall rules

### Changed
- Updated `cloudflare_ruleset` to provider v5 attribute syntax
- Removed read-only `plan` field from zone resource

## [1.0.0] - 2026-04-09

### Added
- Initial release
- Multi-zone Terraform + Terragrunt structure
- `dns-zone` reusable module with `cloudflare_zone`, `cloudflare_dns_record`, `cloudflare_zone_setting`
- `google_workspace = true` auto-generates MX, SPF, DMARC, mail/calendar CNAME records
- `redirect_to` — 301 redirect ruleset for entire zone
- GitHub Actions workflows: `validate` (PR), `deploy` (plan + apply), `state-ops` (manual)
- Terraform Cloud backend with remote state
- Pre-commit hooks: `terraform_fmt`, `terraform_validate`, `terraform_tflint`, `terragrunt_fmt`, shellcheck
- `CODEOWNERS` for required reviews on infrastructure changes

[Unreleased]: https://github.com/gennadiygrinenko/cloudflare-dns-iac-template/compare/v2.13.1...HEAD
[2.13.1]: https://github.com/gennadiygrinenko/cloudflare-dns-iac-template/compare/v2.13.0...v2.13.1
[2.13.0]: https://github.com/gennadiygrinenko/cloudflare-dns-iac-template/compare/v2.12.0...v2.13.0
[2.12.0]: https://github.com/gennadiygrinenko/cloudflare-dns-iac-template/compare/v2.11.0...v2.12.0
[2.11.0]: https://github.com/gennadiygrinenko/cloudflare-dns-iac-template/compare/v2.10.0...v2.11.0
[2.10.0]: https://github.com/gennadiygrinenko/cloudflare-dns-iac-template/compare/v2.9.0...v2.10.0
[2.9.0]: https://github.com/gennadiygrinenko/cloudflare-dns-iac-template/compare/v2.8.0...v2.9.0
[2.8.0]: https://github.com/gennadiygrinenko/cloudflare-dns-iac-template/compare/v2.7.1...v2.8.0
[2.7.1]: https://github.com/gennadiygrinenko/cloudflare-dns-iac-template/compare/v2.7.0...v2.7.1
[2.7.0]: https://github.com/gennadiygrinenko/cloudflare-dns-iac-template/compare/v2.6.0...v2.7.0
[2.6.0]: https://github.com/gennadiygrinenko/cloudflare-dns-iac-template/compare/v2.5.0...v2.6.0
[2.5.0]: https://github.com/gennadiygrinenko/cloudflare-dns-iac-template/compare/v2.4.0...v2.5.0
[2.4.0]: https://github.com/gennadiygrinenko/cloudflare-dns-iac-template/compare/v2.3.0...v2.4.0
[2.3.0]: https://github.com/gennadiygrinenko/cloudflare-dns-iac-template/compare/v2.2.0...v2.3.0
[2.2.0]: https://github.com/gennadiygrinenko/cloudflare-dns-iac-template/compare/v2.1.0...v2.2.0
[2.1.0]: https://github.com/gennadiygrinenko/cloudflare-dns-iac-template/compare/v2.0.0...v2.1.0
[2.0.0]: https://github.com/gennadiygrinenko/cloudflare-dns-iac-template/compare/v1.2.0...v2.0.0
[1.2.0]: https://github.com/gennadiygrinenko/cloudflare-dns-iac-template/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/gennadiygrinenko/cloudflare-dns-iac-template/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/gennadiygrinenko/cloudflare-dns-iac-template/releases/tag/v1.0.0
