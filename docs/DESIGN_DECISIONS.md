# Design decisions

Why this template is shaped the way it is. Each entry states the alternative that was rejected, because the constraint is usually more interesting than the choice.

## One zone group, one Terragrunt module, one state

Every directory under `envs/cloudflare/zones/` is an isolated Terraform workspace with its own state.

The obvious alternative is a single state for the whole estate. It reads better in a diagram and is worse in every operational way: a one-record change plans against every zone you own, so the feedback loop grows with the size of the estate rather than the size of the change. Worse, a mistake anywhere in the config puts every zone in the same apply. DNS mistakes are measured in propagation time, so blast radius matters more than convenience.

The cost is real and worth stating: cross-zone logic is impossible. The module can only reason about domains inside the same `domains` map. This shows up concretely in the DMARC report authorization below, where the receiving zone must be in the same group for the record to be created automatically.

## `ignore_changes` only on TXT

Cloudflare reformats long TXT values — DKIM keys in particular — into 255-character chunks. Terraform sees the reformatted value and reports drift forever. `ignore_changes = [content]` silences it.

Applying that to every record type, as this repo originally did, is a trap. The four auto-generated TXT records (Google site verification, DKIM, SPF, DMARC) had keys that did not include their value, so a new SPF policy or a rotated DKIM key produced no plan at all. The config said one thing, the zone served another, and nothing failed. A/CNAME/MX records happened to escape only because their value was part of the `for_each` key, so a change was a replace rather than an in-place update.

So the resource is split: `cloudflare_dns_record.this` applies content changes, `cloudflare_dns_record.txt` tolerates Cloudflare's formatting. Suppression is scoped to the one type that actually drifts. Note the interaction with the next decision: `ignore_changes` does not apply across a replace, so putting the value in the key is what makes TXT updates land at all.

## Record keys are `{domain}__{type}__{name}__{hash}`

`for_each` needs stable, unique keys. The original scheme built them by string concatenation with `replace(value, ".", "_")`, which makes `1.2.3.4` and `1_2_3_4` the same key. Two records collapse into one map entry, and Terraform does not warn: maps deduplicate silently. One of the records simply never exists.

The value and priority are hashed (`sha256`, first 12 characters) instead. Domain, type, and name stay in clear text so plans remain readable — full hashes would trade a silent bug for an unreadable one, which is a bad deal when the plan output is the last review step before touching production DNS.

Because the value is in the key, changing a value moves a record's address, and an upgrade that changes the scheme moves all of them. `make moves` generates `moved` blocks for that, matching state to configuration by what each record is rather than by recomputing the previous key format — there have been several formats, and a wrong reconstruction moves a record onto the wrong address. Declarative `moved` blocks are preferred over `terraform state mv` because the moves then appear in a plan, get reviewed in a pull request, and apply through the same pipeline as everything else, including from CI where nobody has local state access.

Keys are also built in exactly one place. Previously eight separate map constructors each formatted their own key; a scheme that must be applied identically in eight places will eventually be applied differently in one of them.

## `prevent_destroy` on the zone

Deleting a Cloudflare zone deletes every record in it, and there is no undo. A typo in a `domains` key, or a `terraform destroy` aimed at the wrong workspace, is enough.

`prevent_destroy` makes those apply-time failures instead. The intended way to stop managing a domain is `remove-domain` in the state operations workflow, which drops it from state and leaves Cloudflare untouched. That asymmetry is deliberate: forgetting a domain should be easy, deleting one should require intent.

## Plan defaults via `coalesce`, never conditionals

Pro and Business zones get Polish, Mirage, and the managed WAF ruleset by default. The implementation is `coalesce(user_value, plan_default)` per setting, so a user value always wins and the default only fills a gap.

The alternative — branching on the plan and picking a whole settings block — makes "I set `polish = "off"` on a Pro zone" ambiguous. With `coalesce`, an explicitly configured value is never second-guessed. `rocket_loader` stays off even on plans that support it, because it breaks some JavaScript; a default that can break a site should be opt-in.

The mechanism has one requirement, and for its first four releases it was not met: the variable has to default to `null`. `polish`, `mirage`, `rocket_loader` and `waf_managed_enabled` each carried a real default in `variables.tf`, so `coalesce` never saw a gap, the `plan_defaults` map was never read, and every Pro zone was planned with the free-plan settings while the README said otherwise. Nothing failed — a wrong value applies exactly as cleanly as a right one. The four are `null` now, and the settings available on every plan are the mirror image: their defaults live in `variables.tf` only, and `main.tf` no longer restates them. Whichever file owns a default, exactly one file does, and a test asserts the value the documentation promises.

## DMARC report authorization lives in the receiving zone

When a domain sends aggregate reports to a mailbox in a different organizational domain, RFC 7489 §7.1 requires the *receiving* zone to authorize it: `shop.com` with `rua=mailto:dmarc@acme.com` needs `shop.com._report._dmarc.acme.com TXT "v=DMARC1"` published in `acme.com`. Publishing anything on `shop.com` authorizes nobody. This is the common way the feature looks configured and collects nothing.

The module creates that record when the receiving zone is in the same `domains` map, choosing the longest managed suffix — a delegated child zone is authoritative over its parent — and keeping intermediate labels. When the mailbox is somewhere else, it creates nothing and fails nothing; the requirement appears in the `dmarc_external_authorizations_required` output and as a PR comment. Report vendors publish a wildcard on their side, so failing there would be wrong, and staying silent would recreate the exact problem the feature exists to solve.

Two related judgments:

- **Do not duplicate the receiving zone into another group to make the automation trigger.** Two states managing one Cloudflare zone is a worse failure than a manual TXT record. The output exists precisely so the record can be added by hand in the group that owns the zone.
- **Organizational domains are approximated.** RFC 7489 compares org-domains, which requires the Public Suffix List; Terraform cannot read it. Nesting is used instead, and the error direction is chosen deliberately. Siblings (`a.shop.com` → `dmarc@b.shop.com`) produce a spurious checklist entry, which is harmless. The dangerous direction — a public-suffix parent like `shop.co.uk` → `dmarc@co.uk` looking internal — is blocked by requiring the parent to be a managed zone, since a public suffix can never be a zone in a Cloudflare account.

## Provider version: loose constraint, committed lock

`versions.tf` allows `~> 5.0`, and each zone commits a `.terraform.lock.hcl` pinning the exact build. The constraint says what the module is compatible with; the lock says what actually ran.

Without the lock — it was previously gitignored — the same commit resolved to whatever the newest 5.x happened to be that day. Two runs a month apart could plan differently with no diff to explain it, which turns a provider regression into a hunt through your own code. Lock files carry per-platform hashes, so `make lock` records linux (CI) and both macOS architectures; a lock missing the CI platform fails `init` on the runner.

The module directory deliberately has no lock. Lock files belong to root modules; a lock inside a reusable module is ignored by consumers and only rots.

Keeping the lock current is split between two mechanisms, because neither covers both halves. Dependabot owns the constraint in `versions.tf` and will propose `~> 6.0` when a major appears; it will not move the lock from 5.23.0 to 5.24.0, since it only rewrites a lock as a side effect of changing a manifest, and nothing in the manifest changes. The monthly `Provider lock` workflow owns that half: it runs `init -upgrade` plus `providers lock` per zone and opens a pull request when the resolved build moves. Monthly rather than weekly on purpose — a provider patch that lands seven days earlier changes nothing here, while action deprecations do have a deadline, which is why Dependabot stays weekly. It also validates the zones itself, because pull requests opened with `GITHUB_TOKEN` do not trigger workflows and an unchecked lock bump is exactly the change you want checked.

## Tool versions live in `mise.toml`

Terraform, Terragrunt, tflint, pre-commit, shellcheck and jq are pinned in one file at the repository root, and that file is read by two consumers: `mise install` on a laptop and the `setup-iac` action on every job, through `jdx/mise-action`. This is the third home the pins have had. They began as env strings in four workflows, where Terragrunt 1.1.4 sat unnoticed for two weeks and then had to be edited in four places by hand; they moved to input defaults on one action in 2.6.0, which fixed the drift between workflows but left laptops running whatever `brew` had installed. A version that differs between a laptop and CI is a difference nobody sees until a plan disagrees.

Two things keep it one place. The Version pins check fails a workflow that declares `TERRAFORM_VERSION`, `TFLINT_VERSION` or any other key the file owns, fails the action if it grows a version default again, and requires exact `X.Y.Z` pins — `latest` in `mise.toml` would let laptops and CI drift by the day. And since no Dependabot ecosystem reads `mise.toml`, the monthly Tool versions workflow moves the pins to the newest releases with `mise latest` and opens a pull request, exercising the new versions inside the workflow because a pull request opened with `GITHUB_TOKEN` starts none. Trivy used to be the one exception, pinned in a workflow env for its scanning action; that broke the refresh the first time Trivy moved, because `GITHUB_TOKEN` may not push edits to `.github/workflows/`. It moved to `mise.toml` like everything else, and has since given way to zizmor, which the Workflow audit job in Validate installs from the same file.

Both scripts behind this — the check and the refresh — were on the "exercised by hand" list until this change; they have fixture suites now, 19 and 16 cases, with mutations for every rule.

The pin is also where a broken release gets stopped. Terraform 1.16.0 honours only the first of several `import` blocks aimed at one `for_each` resource and plans the rest as create, with no error and no `action_reason`; the first real zone adoption would have recreated six of eight live records over themselves, and only the adoption guard stood in the way. `terraform-import-blocks.sh` reproduces that in a plan with three `random_id` instances and runs both on every pull request and against every version the Tool versions workflow proposes — so the pin cannot move back onto a release that drops imports.

## What is verified, and what is not

Worth stating plainly, because the gap is not obvious from a green badge.

**Verified by tests that run on every pull request.** The module's logic, through 29 `terraform test` cases — 25 plan-only, and 4 that apply against a mocked provider: record keying and collisions, the TXT split, `apex_ip` and Google Workspace expansion, SPF assembly, variable validation, every branch of DMARC report authorization, and — since the plan defaults turned out to reach nothing — the zone, all fourteen zone settings and the three rulesets, including the plan gate that keeps a paid setting off a free zone. The four apply cases check what a plan cannot — every `zone_id` is "known after apply" until then — so they pin each record, setting and ruleset to the zone its key names, put the DMARC authorization record in the receiving zone rather than the sending one, and confirm `dns_record_ids` covers every key `dns_records` resolved. The provider is mocked and each zone is given a fixed ID; this proves the module's own wiring and nothing about what Cloudflare accepts. Each zone's configuration, through `terragrunt validate`. The plan and apply *decision* logic — exit codes, the `NO_CHANGES` marker, a missing artifact — through 11 cases that stub the Terragrunt call, so they need no account. Those three faults are the ones this pipeline actually shipped, and they were unreachable by any test while the logic lived inside `deploy.yml`. The routing of the three state operations, through 11 more cases with `terragrunt` and `curl` stubbed and per-zone state that `state rm` actually mutates — the operations with no undo, and the ones that had never been run when they were found broken. The moved-block generator, through 23 cases that feed it state and plan fixtures over its `STATE_JSON_FILE` / `PLAN_JSON_FILE` hooks: matching on every one of the five fields it compares, the apex and TXT special cases, the collision refusal, the stale `moved.tf` removal, and orphan reporting. A wrong match there writes a valid file that moves a record onto another record's address and passes review as a normal change, which is why the hooks were put in — and then never used, until now. And zone detection itself, through 24 cases against a throwaway git repository: both modes, every shared path, a deleted zone, a new zone, and the shape of the `GITHUB_OUTPUT` heredoc. Two of those cases failed on the first run — the composite action was missing from the shared paths, so a Dependabot bump of `setup-terraform` would have validated zero zones, and a deleted zone directory was still put in the matrix. And the import-block generator behind `make imports`, through 31 cases over its fixture hooks — the step that lets a domain already serving mail be adopted without an apply that recreates its records. One thing those fixtures got wrong until a real zone was read: Cloudflare returns TXT content quoted, and the configuration does not, so no TXT record matched itself. Fixtures written from the configuration's point of view cannot catch a disagreement with the API's — the API has to be read at least once. And the adoption-plan guard, through 21 cases over hand-written `show -json` documents: imports and same-value settings pass, and a create, update, replace or delete of anything else is refused by address — the one gate between a wrong mirror and an apply on a zone that serves mail.

**Checked by hand, not by the pipeline.** `make mutants` breaks the module 49 ways — one edit at a time, each one a fault some test case exists to catch — and reports any that the suite fails to notice. Twice now it has found a hole in a suite that looked complete: a case that passed with the fix reverted, and six boolean settings that a single plan cannot tell apart, one of which was reading its neighbour's field unnoticed. It stays out of CI deliberately. Its mutations are anchored to the text of `main.tf`, `variables.tf` and `outputs.tf`, so the pipeline would go red for a rename, which teaches everyone to ignore it; a stale anchor is reported as a failure of the harness instead.

**Verified against a live zone, once, on 2026-09-04.** In a private instance of this template — the shape the README's Quick start describes — the Adopt zone workflow brought `aismbtools.com` under management: the zone and all eight live records imported, the eleven zone settings written with the values the zone already had, `Apply complete! Resources: 8 imported, 11 added, 0 changed, 0 destroyed`, and a fresh snapshot of the zone afterwards byte-identical to the one taken before. A Deploy run on the merged configuration then planned `No changes`. State lived in R2 through the S3 backend with its lock file; both worked. So the module's output is accepted by Cloudflare for a free zone: the zone, DNS records of every type it carries, and the settings available on every plan.

Three things that run found, none of them in the module. Terraform 1.16.0 honours only the first of several `import` blocks aimed at one `for_each` resource — the guard refused the plan, the pin moved to 1.15.9 until 1.16.1 fixed it, and a test keeps every proposed version off a release that drops imports. Cloudflare returns TXT content quoted, which no fixture had anticipated. And a template repository that holds real credentials will try to apply its example zones on the next merge: with the five values present in this public repository, Deploy planned and attempted to create `acme-corp.io` and its siblings, stopped only by a token scoped to one zone. The values are gone from this repository, `main` is protected, and the README now says both: an instance deletes the example zones before credentials go in, and the template never holds any.

**Still not verified.** Pro and Business resources — Polish, Mirage, the managed WAF, custom firewall rules — the zone was on the free plan. DMARC report authorization across two managed zones, which needs two. Creating a zone from nothing, and every destroy path, `prevent_destroy` included. Locking under contention.


## State in Cloudflare R2, through the S3 backend

GitHub has no built-in Terraform state store — GitLab does, which is why a GitLab version of this setup never needed one — so state has to live somewhere the runner can reach on every run. The first design used Terraform Cloud. It was replaced with an R2 bucket before the first real apply, for one reason: it removes a vendor. The repository manages Cloudflare, its credentials are Cloudflare tokens, and R2 is S3-compatible, so Terraform's S3 backend reaches it with a set of `skip_*` flags and an endpoint. One object per zone, `zones/<zone>/terraform.tfstate`; locking through the backend's native lock file, which relies on conditional writes that R2 supports.

The cost is the S3 backend's AWS-flavoured names: the R2 API token's key and secret are read from `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY`. The GitHub secrets are named `R2_ACCESS_KEY_ID` and `R2_SECRET_ACCESS_KEY` and mapped in each job, so the workflow files say what they hold.

## Credentials: scoped secrets, not OIDC

State lives in R2, so no state file or cloud credential is stored in the repository, and `terraform.tfstate` never appears in a diff. Cloudflare is reached with a scoped API token (Zone Read, DNS Edit, Zone Settings Edit on the managed zones) from GitHub Secrets; the bucket with an R2 API token scoped to that bucket.

This is deliberately not described as OIDC. Neither the Cloudflare provider nor R2 accepts GitHub's OIDC tokens, so claiming keyless authentication would be false — and anyone evaluating this repo will open the workflow and see the secrets. The workflows no longer request `id-token: write`; it was reserved for a Terraform Cloud feature that no longer applies.

The repository is public, so the pair "credentials in GitHub Secrets, configuration in git" holds only while no secret is ever committed. `gitleaks` runs in the hygiene hooks over the whole tree, locally and on every pull request; it was proved against a planted Cloudflare API token and a planted R2 secret before it was trusted.

What is enforced instead: applies run only from `main`, behind a GitHub Environment with required reviewers; state operations run behind the same gate; and PRs from forks get validation without any secrets, which is why the checks that need credentials are scoped to same-repository pull requests.
