variable "account_id" {
  description = "Cloudflare account ID (32-character hex string)."
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{32}$", var.account_id))
    error_message = "account_id must be a 32-character lowercase hex string."
  }
}

variable "domains" {
  description = "Map of domain name → domain configuration."
  type = map(object({
    plan = optional(string, "free")

    # DNS records
    records = optional(list(object({
      type     = string
      name     = string
      value    = string
      ttl      = optional(number, 1)
      proxied  = optional(bool, false)
      priority = optional(number, null)
      comment  = optional(string, null)
    })), [])

    # Zone-level settings to override defaults
    settings = optional(object({
      # Available on all plans
      ssl                      = optional(string, "strict")
      min_tls_version          = optional(string, "1.2")
      always_use_https         = optional(bool, true)
      automatic_https_rewrites = optional(bool, true)
      always_online            = optional(bool, false)
      ipv6                     = optional(bool, true)
      brotli                   = optional(bool, true)
      early_hints              = optional(bool, true)
      cache_level              = optional(string, "aggressive") # aggressive | basic | simplified
      security_level           = optional(string, "medium")     # off | essentially_off | low | medium | high | under_attack
      max_upload               = optional(number, 100)          # MB; 100 on free, up to 500 on Pro+

      # Pro+ only (ignored on free plan). null, not a value: these fall back
      # to the plan defaults in main.tf, and a default here would win the
      # coalesce and leave every Pro zone on the free-plan settings.
      polish        = optional(string, null) # off | lossless | lossy; Pro+ default lossless
      mirage        = optional(bool, null)   # mobile image optimization; Pro+ default true
      rocket_loader = optional(bool, null)   # async JS loading; opt-in on every plan
    }), {})

    # Shortcut: auto-creates proxied A records for @ and www pointing to the same IP
    apex_ip = optional(string, null)

    # Convenience: auto-add Google Workspace MX + SPF + DMARC
    google_workspace = optional(bool, false)

    # Extra SPF includes (appended when google_workspace = true)
    spf_includes = optional(list(string), [])

    # SPF enforcement: ~all (softfail) | -all (fail) | ?all (neutral)
    spf_policy = optional(string, "~all")

    # DMARC policy: none (monitor) → quarantine → reject
    # Recommended: start with "none", move to "reject" once DKIM is set up
    dmarc_policy = optional(string, "none")

    # Where aggregate DMARC reports are sent. Defaults to dmarc@<domain>.
    # A mailbox outside this domain needs an authorization record in the
    # receiving zone (RFC 7489 §7.1) — see the README.
    dmarc_rua = optional(string, null)

    # Google Search Console domain verification token (the part after "google-site-verification=")
    google_site_verification = optional(string, null)

    # Google Workspace DKIM public key (from GWS Admin > Apps > Gmail > Authenticate email)
    # Paste only the key value (p=...), the full record is built automatically
    google_dkim_key = optional(string, null)

    # DNSSEC. null leaves it unmanaged; true signs the zone; false turns
    # signing off. It is three-valued on purpose: turning DNSSEC off is its own
    # deliberate state, not what happens when the line is deleted — see the
    # README before changing a true to anything else.
    dnssec = optional(bool, null)

    # 301 redirect entire zone to another domain
    redirect_to = optional(string, null)

    # WAF: Cloudflare Managed Ruleset (Pro+ only)
    # When enabled, activates the Cloudflare Managed Ruleset on the zone.
    # null defers to the plan default (on for Pro+); false opts out explicitly.
    waf_managed_enabled = optional(bool, null)

    # WAF: custom firewall rules (Pro+ only)
    # Each rule: { expression, description, action, enabled }
    # action: block | challenge | js_challenge | managed_challenge | log | skip
    firewall_rules = optional(list(object({
      expression  = string
      description = optional(string, "")
      action      = optional(string, "block")
      enabled     = optional(bool, true)
    })), [])
  }))

  validation {
    condition = alltrue([
      for name, cfg in var.domains :
      contains(["free", "pro", "business", "enterprise"], cfg.plan)
    ])
    error_message = "plan must be one of: free, pro, business, enterprise."
  }

  validation {
    condition = alltrue(flatten([
      for name, cfg in var.domains : [
        for r in cfg.records :
        contains(["A", "AAAA", "CNAME", "MX", "TXT", "NS", "SRV", "CAA", "PTR"], r.type)
      ]
    ]))
    error_message = "record type must be one of: A, AAAA, CNAME, MX, TXT, NS, SRV, CAA, PTR."
  }

  validation {
    condition = alltrue([
      for name, cfg in var.domains :
      contains(["none", "quarantine", "reject"], cfg.dmarc_policy)
    ])
    error_message = "dmarc_policy must be one of: none, quarantine, reject."
  }

  validation {
    condition = alltrue([
      for name, cfg in var.domains :
      contains(["~all", "-all", "?all"], cfg.spf_policy)
    ])
    error_message = "spf_policy must be one of: ~all, -all, ?all."
  }

  validation {
    condition = alltrue([
      for name, cfg in var.domains :
      cfg.dmarc_rua == null || can(regex("^[^@[:space:]]+@[^@[:space:]]+\\.[^@[:space:]]+$", trimspace(trimprefix(lower(trimspace(coalesce(cfg.dmarc_rua, ""))), "mailto:"))))
    ])
    error_message = "dmarc_rua must be a single email address, with or without the mailto: prefix."
  }
}
