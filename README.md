# cloudflare-dns-iac-template

[![Validate](https://github.com/gennadiygrinenko/cloudflare-dns-iac-template/actions/workflows/validate.yml/badge.svg)](https://github.com/gennadiygrinenko/cloudflare-dns-iac-template/actions/workflows/validate.yml)
[![Deploy](https://github.com/gennadiygrinenko/cloudflare-dns-iac-template/actions/workflows/deploy.yml/badge.svg)](https://github.com/gennadiygrinenko/cloudflare-dns-iac-template/actions/workflows/deploy.yml)
[![Terraform](https://img.shields.io/badge/terraform-%3E%3D1.9-blueviolet?logo=terraform)](https://www.terraform.io/)
[![License](https://img.shields.io/badge/license-MIT-green)](LICENSE)

> Terraform + Terragrunt + GitHub Actions template for managing Cloudflare DNS across multiple zones: isolated state per zone group, module logic covered by `terraform test`, and safety rails around the changes that DNS cannot undo.

## Why this exists

DNS is the infrastructure with the worst ratio of change size to blast radius. One wrong record takes down mail or the site, propagation makes the mistake outlive the fix, and there is no undo. It is also the layer most often edited by hand in a dashboard, because each individual change looks too small to deserve a pull request.

This template is the smallest setup that makes DNS reviewable without making it tedious. Domains are declared as data in `variables.auto.tfvars`; the module turns that into zones, records, settings, redirects, and WAF rules. Google Workspace mail is one flag rather than a dozen hand-copied records, and the parts that are easy to get subtly wrong — SPF syntax, DMARC report authorization on the receiving zone, DKIM drift — are handled or surfaced explicitly rather than left to the reader.

It is aimed at whoever owns a handful to a few dozen domains: an in-house platform or ops engineer, a consultancy managing client estates, a team that inherited domains across several accounts. The difference from dropping `cloudflare_dns_record` resources into one file is mostly what happens after the happy path — isolated state per zone group so one change plans in seconds and one mistake cannot reach every domain, `prevent_destroy` because DNS has no undo, keys that cannot silently collide, and drift suppression scoped to the one record type that actually drifts. The reasoning behind each of those is in [docs/DESIGN_DECISIONS.md](docs/DESIGN_DECISIONS.md).

## Features

- **Multi-zone structure** — each logical group of domains is an isolated Terraform workspace
- **DRY config** — Terragrunt code generation; zone dirs contain only `variables.auto.tfvars`
- **GitHub Actions CI/CD** — validate on PR, plan + apply on merge to `main` with required approvals
- **State in Cloudflare R2** — remote state through Terraform's S3 backend, in a bucket with the vendor the repo already talks to; no state file or credential lives in the repo, and no third vendor is involved
- **Google Workspace auto-records** — set `google_workspace = true` to auto-generate MX, SPF, DMARC, DKIM, CNAME records
- **Apex shortcut** — set `apex_ip` to auto-create proxied `@` and `www` A records in one line
- **Domain redirect** — set `redirect_to` for a 301 redirect ruleset
- **Plan-based defaults** — set `plan = "pro"` to automatically enable polish, mirage, and WAF managed ruleset; override anything via `settings`
- **WAF & firewall rules** — Pro+ domains get Cloudflare Managed WAF and support custom `firewall_rules`
- **Cloudflare provider v5** — uses the latest provider with `cloudflare_dns_record` and `cloudflare_zone_setting`

## Stack

| Tool | Version |
|---|---|
| Terraform | pinned in `mise.toml` (module accepts >= 1.9) |
| Terragrunt | pinned in `mise.toml` (1.x — the CLI renamed its flags in 1.0) |
| tflint, pre-commit, shellcheck, jq | pinned in `mise.toml` |
| Cloudflare provider | ~> 5.0 (exact build pinned in each zone's `.terraform.lock.hcl`) |
| GitHub Actions | — |
| Cloudflare R2 (state) | free tier, S3-compatible |

## Repository structure

```
.
├── .github/
│   ├── actions/
│   │   └── setup-iac/            # Composite: installs the pinned Terraform + Terragrunt
│   ├── scripts/
│   │   ├── check-version-pins.sh # Fail when a tool is pinned outside mise.toml
│   │   ├── common.sh             # Shared logging utilities (log_info, log_success, etc.)
│   │   ├── detect-zones.sh       # Detect changed/all zones for CI matrix
│   │   ├── dmarc-checklist.sh    # DMARC authorizations we cannot publish ourselves
│   │   ├── apply-zone.sh         # Apply the plan a zone's plan step left behind
│   │   ├── apply-refresh-patch.sh # Stage a refresh job's patch, refusing unexpected files
│   │   ├── check-adoption-plan.sh # Refuse an adoption plan that would change anything
│   │   ├── plan-record-imports.sh # Generate imports.tf for records already in Cloudflare
│   │   ├── plan-state-moves.sh   # Generate moved.tf for records whose address changed
│   │   ├── plan-zone.sh          # Plan one zone, leaving a plan file or a marker
│   │   ├── refresh-locks.sh      # Move zone locks to the newest allowed provider
│   │   ├── refresh-tools.sh      # Move tool pins to the newest releases
│   │   ├── state-ops.sh          # Import / remove / move domain state ops
│   │   └── tests/                # Shell tests for the deploy and state-op logic
│   ├── dependabot.yml            # Action, provider and pre-commit updates
│   └── workflows/
│       ├── validate.yml          # PR: validate changed zones in parallel
│       ├── deploy.yml            # main: plan → apply (with approval gate)
│       ├── provider-lock.yml     # Monthly: refresh provider lock, open a PR
│       ├── tool-versions.yml     # Monthly: refresh tool pins, open a PR
│       ├── state-ops.yml         # Manual: import/remove/move domain
│       └── adopt-zone.yml        # Manual: adopt a live zone, imports only
├── docs/
│   ├── DESIGN_DECISIONS.md       # Why the module is shaped this way
│   └── PIPELINES.md              # What each workflow decides, and where it refuses to continue
├── envs/cloudflare/
│   ├── backend.hcl               # R2 state backend (shared)
│   ├── zones.hcl                 # Provider + module wiring (shared)
│   └── zones/
│       ├── acme/                 # Example zone
│       │   ├── .terraform.lock.hcl
│       │   ├── terragrunt.hcl
│       │   └── variables.auto.tfvars
│       └── example/              # Minimal zone example
├── mise.toml                     # Tool versions — the one place they are declared
├── mise.lock                     # Checksums of those tools, per platform (written by the refresh)
└── terraform/modules/dns-zone/   # Reusable Terraform module
    ├── main.tf
    ├── variables.tf
    ├── outputs.tf
    ├── versions.tf
    └── tests/                    # terraform test — plan-only, no credentials
```

## Quick start

### 1. Fork / clone

```bash
git clone https://github.com/your-username/cloudflare-dns-iac-template.git
cd cloudflare-dns-iac-template
```

### 2. Create the state bucket in R2

1. Cloudflare dashboard → **R2 Object Storage** → **Create bucket**; name it, e.g. `cloudflare-dns-state`, location *Automatic*
2. **R2 → Manage R2 API Tokens → Create API token**: permission *Object Read & Write*, scoped to that bucket only. Copy the **Access Key ID** and **Secret Access Key** — the secret is shown once

GitHub has no built-in Terraform state store, so state needs a home outside the runner. R2 keeps it with the vendor this repo already manages; Terraform reaches it through the S3 backend, one object per zone (`zones/<zone>/terraform.tfstate`), with the backend's native lock file for locking.

### 3. Configure GitHub variables

In your GitHub repository → **Settings → Secrets and variables → Actions → Variables**:

| Name | Description |
|---|---|
| `CLOUDFLARE_ACCOUNT_ID` | Your Cloudflare account ID (32-char hex); also forms the R2 endpoint |
| `R2_BUCKET` | Name of the state bucket |

### 4. Set up the two environments and their secrets

Planning and applying run in different environments so that the token able to change DNS is only present where a reviewer has let it be. In **Settings → Environments** create both, and add the three secrets **to each environment** — not at repository level:

| Secret | In `plan` | In `production` |
|---|---|---|
| `CLOUDFLARE_API_TOKEN` | A **read-only** token: Zone Read, DNS Read, Zone Settings Read on the zones you manage | The token that writes: Zone Read, DNS Edit, Zone Settings Edit |
| `R2_ACCESS_KEY_ID` | Access Key ID of the R2 API token | the same |
| `R2_SECRET_ACCESS_KEY` | Secret Access Key of the R2 API token | the same |

- **`production`**: add required reviewers. Apply, and every State Operation, waits for them.
- **`plan`**: no protection rules. Plan jobs run on every push to `main` and on manual runs from any branch — which is the point of the read-only token.

The R2 keys are the same in both because a plan takes the state lock, and Adopt zone imports into state before it plans.

Until both variables and all three secrets are visible to it, the Deploy workflow stops at its preflight job and says so in the run summary: plan and apply are skipped rather than run against nothing. Validate needs none of them — pull requests work in a fresh fork.

**On GitHub Free all of this works for public repositories only.** A private repository on the Free plan cannot configure environments, so it has neither environment secrets nor required reviewers. There, put the three secrets at repository level with the token that writes: the workflows run unchanged, without the read-only split, and nothing pauses Deploy between merge and apply — treat the pull request review as the approval. Adopt zone keeps its own gate, the `apply` flag, which needs no plan feature.

### 5. Add your domains

Two rules first, both learned the hard way:

- **This template repository must never hold credentials.** Fork or copy it into your own repository — private is fine — and put the secrets there. With credentials present, Deploy treats the example zones like any other and tries to create `acme-corp.io` on the next merge.
- **Delete the example zones** (`envs/cloudflare/zones/acme`, `example`) in your copy before the credentials go in, for the same reason.

Then copy an existing zone directory and edit `variables.auto.tfvars`:

```bash
cp -r envs/cloudflare/zones/example envs/cloudflare/zones/my-company
# Edit envs/cloudflare/zones/my-company/variables.auto.tfvars (add your domains)
```

### 6. Create a pull request

Push to a feature branch. The `validate` workflow will run automatically. On merge to `main`, the `deploy` workflow runs plan → waits for approval → applies.

The apply half of that pipeline has run for real once, on 2026-09-04, against a live zone that serves mail: imports only, nothing changed, and a Deploy afterwards planned no changes. What that did and did not prove is in [what is verified, and what is not](docs/DESIGN_DECISIONS.md#what-is-verified-and-what-is-not). The workflows themselves, and the gate each one enforces, are in [docs/PIPELINES.md](docs/PIPELINES.md).

## Domain configuration reference

### Free plan (minimal)

```hcl
domains = {
  "example.com" = {
    plan    = "free"   # free | pro | business | enterprise
    apex_ip = "1.2.3.4"  # auto-creates proxied A records for @ and www

    # Google Workspace: auto-adds MX (smtp.google.com), SPF, DMARC, mail/calendar CNAMEs
    google_workspace         = true
    google_site_verification = "abc123xyz"          # Google Search Console token
    google_dkim_key          = "MIIBIjANBgkq..."    # from GWS Admin > Gmail > Authenticate email
    spf_includes             = ["sendgrid.net"]      # extra SPF includes
    dmarc_policy             = "reject"              # none | quarantine | reject

    records = [
      # Only records that aren't covered by shortcuts above
      { type = "A",     name = "staging", value = "1.2.3.4", proxied = false, ttl = 300 },
      { type = "TXT",   name = "@",       value = "some-other-verification" },
    ]
  }

  "old-brand.com" = {
    plan        = "free"
    apex_ip     = "1.2.3.4"             # auto-creates @ and www
    redirect_to = "https://example.com" # 301 redirect entire domain
  }
}
```

### Pro plan (automatic defaults)

Setting `plan = "pro"` automatically enables:
- `polish = "lossless"` — image compression
- `mirage = true` — mobile image optimization
- `waf_managed = true` — Cloudflare Managed WAF ruleset

```hcl
domains = {
  "shop.com" = {
    plan             = "pro"
    apex_ip          = "1.2.3.4"    # auto-creates @ and www
    google_workspace = true
    dmarc_policy     = "quarantine"

    # All Pro defaults apply automatically — no extra config needed.
    # Override specific settings if required:
    # settings = {
    #   polish         = "lossy"    # off | lossless | lossy
    #   mirage         = false
    #   rocket_loader  = true       # async JS loading (off by default — can break JS)
    #   security_level = "high"     # off | essentially_off | low | medium | high | under_attack
    #   cache_level    = "aggressive" # aggressive | basic | simplified
    #   max_upload     = 200        # MB; up to 500 on Pro+
    # }

    # Disable WAF if not needed:
    # waf_managed_enabled = false

    # Custom firewall rules (Pro+ only):
    firewall_rules = [
      {
        expression  = "(ip.geoip.country eq \"CN\" or ip.geoip.country eq \"RU\")"
        description = "Challenge high-risk countries"
        action      = "managed_challenge"  # block | challenge | js_challenge | managed_challenge | log | skip
      },
    ]

    records = [
      { type = "A", name = "api", value = "1.2.3.4", proxied = true },
    ]
  }
}
```

### Google Workspace auto-records

When `google_workspace = true`, the following DNS records are created automatically:

| Type | Name | Value |
|------|------|-------|
| MX | `@` | `smtp.google.com` (priority 1) |
| CNAME | `mail` | `ghs.googlehosted.com` |
| CNAME | `calendar` | `ghs.googlehosted.com` |
| TXT | `@` | `v=spf1 include:_spf.google.com [spf_includes] <spf_policy>` |
| TXT | `_dmarc` | `v=DMARC1; p=<dmarc_policy>; rua=mailto:<dmarc_rua>` |

Optional parameters:

| Parameter | Type | Description |
|-----------|------|-------------|
| `spf_includes` | `list(string)` | Extra SPF includes, e.g. `["sendgrid.net", "mailchimp.com"]` |
| `spf_policy` | `string` | `~all` (default, softfail) \| `-all` (fail) \| `?all` (neutral) |
| `dmarc_policy` | `string` | `none` (default) → `quarantine` → `reject` |
| `dmarc_rua` | `string` | Aggregate report mailbox. Defaults to `dmarc@<domain>`; `mailto:` and case are normalized |
| `google_site_verification` | `string` | Token from Google Search Console (the part after `google-site-verification=`) |
| `google_dkim_key` | `string` | DKIM public key from GWS Admin → Apps → Gmail → Authenticate email |

### DMARC reports to another domain

Per RFC 7489 §7.1, sending reports to a mailbox outside the publishing domain requires the **receiving** zone to authorize it. For `shop.com` with `rua=mailto:dmarc@acme.com`, receivers look up `shop.com._report._dmarc.acme.com TXT "v=DMARC1"` — a record in `acme.com`, not in `shop.com`. Publishing it on the sender does nothing.

The module handles the three cases:

1. **Mailbox in the same domain tree** (the default `dmarc@<domain>`, or `dmarc@reports.<domain>`) — nothing to authorize.
2. **Mailbox in another zone in this same `domains` map** — the authorization record is created for you, in the zone that owns the mailbox. The longest managed suffix wins, since a delegated child zone is authoritative over its parent, and intermediate labels are kept: with `reports.acme.com` managed, `shop.com` → `dmarc@a.reports.acme.com` creates `shop.com._report._dmarc.a` in `reports.acme.com`.
3. **Mailbox anywhere else** — nothing is created and nothing fails. The entry appears in the `dmarc_external_authorizations_required` output instead. Report vendors (EasyDMARC, dmarcian, Valimail) publish a wildcard on their side, so this is a checklist to verify, not an error.

Do **not** copy the receiving domain into a second zone group to get case 2. Two Terragrunt stacks with the same domain means two states fighting over one Cloudflare zone. If publisher and mailbox live in different groups, take the output and add a plain TXT record in the group that actually owns the receiving zone.

Two limits worth knowing, both deliberate:

- Org-domain comparison needs the Public Suffix List, which Terraform cannot read, so nesting is used as an approximation. `a.shop.com` → `dmarc@b.shop.com` is one org-domain but neither is a suffix of the other, so it lands in the checklist even though no record is needed. A harmless extra line. The reverse (a parent that is a public suffix, like `shop.co.uk` → `dmarc@co.uk`) would be the dangerous direction, so the parent case additionally requires the parent to be a zone in this `domains` map.
- The mirror case — a `domains` key that is itself a public suffix, making its subdomains look internal — is a known non-goal. It requires owning a PSL entry.

A managed child zone only answers if its parent delegates to it. If the parent is in the same `domains` map and has no `NS` record for the child, the case-2 record would be written into a zone nobody queries; that shows up in the `dmarc_report_delegation_warnings` output. Delegation configured outside this module is invisible here and is not reported.

### DNSSEC

```hcl
"acme-corp.io" = {
  dnssec = true
}
```

`dnssec` has three values, and the difference between the last two matters:

| Value | What the module does |
|---|---|
| omitted | Nothing. DNSSEC stays however the zone has it |
| `true` | Signs the zone. The `dnssec_ds_records` output then holds the DS record to publish **at your registrar** — until it is there, nothing validates the signatures. Cloudflare Registrar publishes it by itself |
| `false` | Turns signing off |

**Turning it off is the step that can take the domain down.** While a DS record is still at the registrar, a zone that is no longer signed fails validation, and resolvers that validate answer SERVFAIL for every name in it. So, in this order:

1. Remove the DS record at the registrar.
2. Wait for the DS record's TTL to run out at the parent zone — check with `dig DS acme-corp.io`.
3. Only then change `dnssec = true` to `dnssec = false`.

Deleting the line instead does not turn it off: the resource cannot be destroyed, and the plan fails saying so. That is deliberate — the provider turns signing off when the resource is destroyed, and a deleted line should not be able to do that. To stop managing DNSSEC without changing it, remove the resource from state.

Set `dnssec` after a zone has been adopted, not in the mirror configuration: Adopt zone refuses a plan that creates anything but zone settings.

Not verified against a live zone: this repository has no Cloudflare account behind it. In particular, the API reports a zone as `pending` between signing and the DS record appearing, and whether the plan shows a change during that window is untested.

### MTA-STS and TLS reporting

Neither has a shortcut, because neither needs one. A TLS-RPT record is an ordinary TXT record:

```hcl
records = [
  { type = "TXT", name = "_smtp._tls", value = "v=TLSRPTv1; rua=mailto:tls-reports@acme-corp.io" },
]
```

MTA-STS is the same for its `_mta-sts` TXT record, but it also needs a policy file served over HTTPS from `mta-sts.<domain>`, and serving files is outside what a DNS module does.

### DNS record keys

Each record is keyed as `{domain}__{type}__{name}__{hash12}`, where `hash12` is the first 12 hex characters of `sha256(value:priority)`. Domain, type, and name stay readable in plans; the hash is there so two payloads that only differ by `.` vs `_` cannot collide and silently drop a record.

The key includes the value, so changing a record's content or priority is a replace, not an in-place update. That is how SPF, DMARC, DKIM, and Google site verification updates apply: those four auto-TXT records used to have stable keys with `ignore_changes = [content]` on every record, so Terraform ignored the new value. `ignore_changes` is now only on TXT, and it does not apply across a replace.

Existing state from before this key scheme will destroy and recreate every DNS record on first apply (TXT also move to `cloudflare_dns_record.txt`). On a live estate that is an outage for MX and the mail TXT records, so generate `moved` blocks first — see [Migrating state after a key change](#migrating-state-after-a-key-change).

### All available settings

```hcl
settings = {
  # Available on all plans
  ssl                      = "strict"      # off | flexible | full | strict
  min_tls_version          = "1.2"         # 1.0 | 1.1 | 1.2 | 1.3
  always_use_https         = true
  automatic_https_rewrites = true
  always_online            = false         # serve cached page when origin is down
  ipv6                     = true
  brotli                   = true
  early_hints              = true
  cache_level              = "aggressive"  # aggressive | basic | simplified
  security_level           = "medium"      # off | essentially_off | low | medium | high | under_attack
  max_upload               = 100           # MB; 100 on free, up to 500 on Pro+

  # Pro+ only (ignored on free plan). Leave one out and the plan default
  # applies: lossless and mirage on for Pro+, rocket_loader off everywhere.
  polish        = "lossless"  # off | lossless | lossy
  mirage        = true        # mobile image optimization
  rocket_loader = false       # async JS loading (opt-in — can break some JS)
}
```

Every setting above the Pro+ block takes the value shown when omitted. The Pro+
three and `waf_managed_enabled` are the exception: omitted means "use the plan
default", which is why setting one explicitly — `waf_managed_enabled = false`
on a Pro zone, say — is how you opt out.

## Migrating state after a key change

Record addresses contain a hash of the value, and TXT records live in their own resource. If an upgrade changes either, a plan reads as destroy-and-create for every record. That is harmless for an A record and an outage for MX and the SPF/DKIM/DMARC TXT records.

`make moves zone=<zone>` closes that gap. It reads the current state, matches each record to its new address by what the record *is* — zone, type, name, content, priority — and writes `moved.tf` into the zone directory:

```hcl
moved {
  from = module.dns_zone.cloudflare_dns_record.this["example.com__txt__@__spf__0"]
  to   = module.dns_zone.cloudflare_dns_record.txt["example.com__txt__@__3d1c0d3023a0"]
}
```

Commit that file, and the moves appear in the normal plan as `has moved to` with no destroys. Apply through the usual pipeline, then delete the file in a follow-up change — `moved` blocks are only needed once.

Matching never reconstructs old key formats, because there have been several. A record in state with no counterpart in the configuration is reported separately: it is not moved, and it will be destroyed on apply. If two records in state resolve to the same target address, nothing is written at all — merging them would lose one.

## State operations (manual)

This module does not delete a Cloudflare zone: `cloudflare_zone` has `prevent_destroy`, so removing a domain from `domains` or running `terraform destroy` will fail on apply. DNS has no undo. To drop a domain from state without touching Cloudflare, use `remove-domain` below (or `make remove`).

Use the **State Operations** workflow in the GitHub Actions UI:

| Operation | Description |
|---|---|
| `import-domain` | Import an existing Cloudflare zone into Terraform state |
| `remove-domain` | Remove a domain from state (does not delete from Cloudflare) |
| `move-domain` | Move a domain from one zone to another |

### Bringing an existing zone under management

`import-domain` adopts the zone only. Its records already exist in Cloudflare, so an apply that tried to create them would be rejected as duplicates — and on a domain that serves mail, the apply is the last place to discover a difference between the configuration and the live zone. The **Adopt zone** workflow does the whole adoption behind one gate:

1. On a branch, describe the domain in `variables.auto.tfvars` **as it is today**: every record, and `settings` set to the zone's current values, since the module otherwise applies its own defaults. Open the pull request; Validate checks the configuration.
2. **Actions → Adopt zone → Run workflow**, choosing that branch, with the zone directory and the domain, and **apply** left off. The workflow imports the zone into state, generates `import` blocks for every live record, plans, and then refuses to continue unless the plan contains imports only — plus zone settings written with the value they already have. A record that would be created, changed, replaced or deleted fails the run and is named; fix the configuration, not the plan. Read the summary.
3. Run it again with **apply** checked. Where your GitHub plan supports environment protection, the `production` reviewers are asked as well. The apply imports everything; the run summary lists what state now holds.
4. Merge the branch. Deploy plans **no changes** for the zone.

`imports.tf` is generated on the runner and never enters the repository. The same steps run locally as `make import`, `make imports`, `make plan` — with `TG_BACKEND=local` if you want a throwaway state — but the workflow is the path that carries the guard and the approval.

## Local development

```bash
# Install the exact tool versions CI runs (mise reads mise.toml)
brew install mise
mise install          # asks once to trust mise.toml; then `terraform version` in this
                      # directory is CI's version, and brew's again outside it
# Without mise: install the versions listed in mise.toml by hand.

# Set environment variables
export CLOUDFLARE_API_TOKEN=your-token
export CLOUDFLARE_ACCOUNT_ID=your-account-id
export R2_BUCKET=cloudflare-dns-state
export AWS_ACCESS_KEY_ID=r2-access-key-id          # the S3 backend reads AWS_* names
export AWS_SECRET_ACCESS_KEY=r2-secret-access-key

# Install pre-commit hooks
make hooks

# Format all files
make fmt

# Run module logic tests (no Cloudflare account needed)
make test

# Break the module on purpose 52 ways and check the tests notice
make mutants

# Work on a zone
make init  zone=acme
make plan  zone=acme
make apply zone=acme

# Provider version
make lock         zone=acme   # refresh lock hashes (all platforms)
make lock-upgrade zone=acme   # move to the newest provider allowed by versions.tf

# State operations
make import zone=acme domain=acme-corp.io
make remove zone=acme domain=acme-corp.io
make move   zone=acme domain=acme-corp.io from_zone=legacy

# Show all available commands
make help
```

## License

MIT
