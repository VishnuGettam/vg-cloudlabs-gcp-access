output "folder_grants" {
  description = "Folder grants managed by this repo."
  value       = sort(keys(local.folder_bindings))
}

output "project_grants" {
  description = "Project grants managed by this repo."
  value       = sort(keys(local.project_bindings))
}
