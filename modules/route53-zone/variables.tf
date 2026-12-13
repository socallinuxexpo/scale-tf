variable "name" {
  description = "Zone apex, without trailing dot (e.g. socallinuxexpo.org)."
  type        = string
}

variable "comment" {
  description = "Hosted zone comment."
  type        = string
  default     = ""
}

variable "records" {
  description = <<-EOT
    Map of "<label> <TYPE>" => record. Use "@" as the label for the apex.
    Plain records set `records` (and optionally `ttl`, default 300).
    Alias records set `alias = { name = ..., zone_id = ... }`; zone_id
    defaults to this zone (for aliases to other names in the same zone).
    TXT values are written without the surrounding quotes; to split a value
    longer than 255 characters into several strings, join them with \"\".
  EOT
  type = map(object({
    ttl     = optional(number, 300)
    records = optional(list(string))
    alias = optional(object({
      name                   = string
      zone_id                = optional(string)
      evaluate_target_health = optional(bool, false)
    }))
  }))
  default = {}

  validation {
    condition     = alltrue([for k in keys(var.records) : can(regex("^\\S+ [A-Z]+$", k))])
    error_message = "Record keys must look like \"<label> <TYPE>\", e.g. \"www A\" or \"@ MX\"."
  }

  validation {
    condition     = alltrue([for v in values(var.records) : (v.records == null) != (v.alias == null)])
    error_message = "Each record needs exactly one of `records` or `alias`."
  }
}
