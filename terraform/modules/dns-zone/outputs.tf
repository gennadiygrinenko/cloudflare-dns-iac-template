output "zone_ids" {
  description = "Map of domain name → Cloudflare zone ID."
  value       = { for domain, zone in cloudflare_zone.this : domain => zone.id }
}

output "zone_name_servers" {
  description = "Map of domain name → list of Cloudflare nameservers."
  value       = { for domain, zone in cloudflare_zone.this : domain => zone.name_servers }
}

output "dmarc_external_authorizations_required" {
  description = "Domains whose DMARC rua mailbox lives in a zone this module does not manage. Each entry must be published by whoever owns that zone, or aggregate reports are silently dropped (RFC 7489 §7.1). Vendors such as EasyDMARC or dmarcian publish a wildcard themselves — the list is a checklist, not an error."
  value = {
    for domain, rua in local.dmarc_rua_domain :
    domain => {
      fqdn    = "${domain}._report._dmarc.${rua}"
      type    = "TXT"
      content = "v=DMARC1"
      note    = "Publish in the zone that owns ${rua}, not in ${domain}."
    }
    if !local.dmarc_rua_internal[domain] && local.dmarc_rua_zone[domain] == null
  }
}

output "dmarc_report_delegation_warnings" {
  description = "Authorization records placed in a managed child zone whose managed parent has no NS delegation for it. Without delegation the parent stays authoritative and the record is never served."
  value = {
    for domain, zone in local.dmarc_rua_zone :
    domain => "Zone ${zone} has no NS delegation from ${local.dmarc_report_parent[domain]} in this config; ${domain}._report._dmarc would not resolve."
    if zone != null && !local.dmarc_rua_internal[domain] && !local.dmarc_report_delegated[domain]
  }
}

output "dnssec_ds_records" {
  description = "Map of domain name → the DS record to publish at the registrar, for zones with dnssec = true. Until it is published there, the zone is signed but nothing validates it. Cloudflare Registrar publishes it by itself."
  value       = { for domain, dnssec in cloudflare_zone_dnssec.this : domain => dnssec.ds if var.domains[domain].dnssec }
}

output "dns_records" {
  description = "Map of record key → the record as this module resolved it, before Cloudflare sees it. Known at plan time, so it is what you read when planning a `state mv` after a key change, or when checking what a shortcut expanded to."
  value = {
    for key, rec in local.all_records :
    key => {
      domain   = rec.domain
      resource = rec.type == "TXT" ? "cloudflare_dns_record.txt" : "cloudflare_dns_record.this"
      type     = rec.type
      name     = rec.name
      value    = rec.value
      priority = rec.priority
    }
  }
}

output "dns_record_ids" {
  description = "Map of record key → Cloudflare DNS record ID."
  value = merge(
    { for key, rec in cloudflare_dns_record.this : key => rec.id },
    { for key, rec in cloudflare_dns_record.txt : key => rec.id },
  )
}
