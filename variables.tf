variable "project_id" {
  description = "Default project for the Google provider."
  type        = string
}

variable "region" {
  description = "Default region for the Google provider."
  type        = string
}

variable "allowed_domain" {
  description = "Only groups in this domain may receive roles, e.g. vg-cloudlabs.in."
  type        = string
}

variable "folder_iam" {
  description = "Folder → role → set of members. Inherited by every project in the folder."
  type        = map(map(set(string)))

  validation {
    condition     = alltrue([for f in keys(var.folder_iam) : can(regex("^folders/[0-9]+$", f))])
    error_message = "Folder keys must look like folders/<number>."
  }

  validation {
    condition = alltrue(flatten([
      for roles in values(var.folder_iam) : [for r in keys(roles) : !contains(["roles/owner", "roles/editor"], r)]
    ]))
    error_message = "roles/owner and roles/editor are not allowed on folders; grant them per project."
  }

  validation {
    condition = alltrue(flatten([
      for roles in values(var.folder_iam) : [
        for members in values(roles) : [
          for m in members : startswith(m, "group:") && endswith(m, "@${var.allowed_domain}")
        ]
      ]
    ]))
    error_message = "Folder members must be group:<name>@<allowed_domain>."
  }
}

variable "project_iam" {
  description = "Project ID → role → set of members. Use for roles that must not be inherited by new projects."
  type        = map(map(set(string)))

  validation {
    condition = alltrue(flatten([
      for roles in values(var.project_iam) : [
        for members in values(roles) : [
          for m in members : startswith(m, "group:") && endswith(m, "@${var.allowed_domain}")
        ]
      ]
    ]))
    error_message = "Project members must be group:<name>@<allowed_domain>."
  }
}
