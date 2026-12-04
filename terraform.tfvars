project_id     = "alpha-dev-514516"
region         = "europe-west2"
allowed_domain = "vg-cloudlabs.in"

# Inherited by every project in Sandbox-OU, including new ones
folder_iam = {
  "folders/825808304433" = {
    "roles/viewer" = ["group:gcp-vg-cloudlabs-readers@vg-cloudlabs.in"]
    "roles/resourcemanager.folderViewer" = [
      "group:gcp-vg-cloudlabs-readers@vg-cloudlabs.in",
      "group:gcp-vg-cloudlabs-admins@vg-cloudlabs.in",
    ]
  }
}

# Per project: added deliberately for each project
project_iam = {
  "alpha-dev-514516" = {
    "roles/editor" = ["group:gcp-vg-cloudlabs-admins@vg-cloudlabs.in"]
    "roles/admin"  = ["group:gcp-vg-cloudlabs-admins@vg-cloudlabs.in"] # existing grant, imported
  }
}
