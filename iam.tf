locals {
  folder_bindings = {
    for b in flatten([
      for scope, roles in var.folder_iam : [
        for role, members in roles : [
          for m in members : { scope = scope, role = role, member = m }
        ]
      ]
    ]) : "${b.scope}|${b.role}|${b.member}" => b
  }

  project_bindings = {
    for b in flatten([
      for scope, roles in var.project_iam : [
        for role, members in roles : [
          for m in members : { scope = scope, role = role, member = m }
        ]
      ]
    ]) : "${b.scope}|${b.role}|${b.member}" => b
  }
}

resource "google_folder_iam_member" "this" {
  for_each = local.folder_bindings

  folder = each.value.scope
  role   = each.value.role
  member = each.value.member
}

resource "google_project_iam_member" "this" {
  for_each = local.project_bindings

  project = each.value.scope
  role    = each.value.role
  member  = each.value.member
}
