# Access stack – Runbook (generic)

Operator runbook for an **access repository**: IAM roles granted to Google Groups on a folder and on the projects
inside it, managed with Terraform and deployed by GitHub Actions through Workload Identity Federation (WIF).

> This runbook is **generic**. Values in angle brackets are placeholders – replace them with your own.
> See [Placeholders](#placeholders). Run commands from the **repository root**.

---

## Contents

- [What this stack does](#what-this-stack-does)
- [Placeholders](#placeholders)
- [Prerequisites (from the bootstrap and identity repos)](#prerequisites-from-the-bootstrap-and-identity-repos)
- [Repository layout](#repository-layout)
- [Design rules](#design-rules)
- [Phase 1 – Operator authentication](#phase-1--operator-authentication)
- [Phase 2 – Inventory existing grants](#phase-2--inventory-existing-grants)
- [Phase 3 – Decide the access design](#phase-3--decide-the-access-design)
- [Phase 4 – Describe grants in tfvars](#phase-4--describe-grants-in-tfvars)
- [Phase 5 – Import existing grants, plan and apply](#phase-5--import-existing-grants-plan-and-apply)
- [Phase 6 – GitHub repository and variables](#phase-6--github-repository-and-variables)
- [Phase 7 – OIDC smoke test](#phase-7--oidc-smoke-test)
- [Phase 8 – Protect main and approval environment](#phase-8--protect-main-and-approval-environment)
- [Phase 9 – First change through a pull request](#phase-9--first-change-through-a-pull-request)
- [Day-2 changes](#day-2-changes)
- [Pipeline behaviour](#pipeline-behaviour)
- [Troubleshooting](#troubleshooting)
- [Do not](#do-not)

---

## What this stack does

| Resource | Terraform type | Keyed by |
| --- | --- | --- |
| Folder grant | `google_folder_iam_member.this` | `<folder_id>\|<role>\|<member>` |
| Project grant | `google_project_iam_member.this` | `<project_id>\|<role>\|<member>` |

- **Source of truth:** `terraform.tfvars` (`folder_iam`, `project_iam`).
- **Principals are groups only.** Who is in a group is decided by the **identity** repository.
- **Additive only:** `*_iam_member` resources add or remove exactly one grant and never touch grants made elsewhere.
- **Scope:** the folder `<folder_id>` and projects inside it. **No organization-level grants.**

## Placeholders

| Placeholder | Meaning | How to find it |
| --- | --- | --- |
| `<domain>` | Cloud Identity / Workspace domain | – |
| `<operator_email>` | Admin used for the first run | – |
| `<org_id>` | Organization ID | `gcloud organizations list` |
| `<folder_id>` / `<folder_number>` | Folder that scopes the grants (`folders/<number>`) / its number | `gcloud resource-manager folders list --organization=<org_id>` |
| `<gcp_projectid>` / `<gcp_project_number>` | Project hosting state/quota; first managed project | `gcloud projects describe <gcp_projectid>` |
| `<region>` | Default provider region | – |
| `<bucket_name>` | Shared state bucket (bootstrap `core/`) | bootstrap `core` output |
| `<access_sa_email>` | Access pipeline SA: `<access_sa_id>@<gcp_projectid>.iam.gserviceaccount.com` | bootstrap `service-accounts` output |
| `<wif_provider>` | `projects/<gcp_project_number>/locations/global/workloadIdentityPools/<pool_id>/providers/<provider_id>` | bootstrap `workload-identity` output |
| `<github_owner>` / `<access_repo>` | GitHub owner and repository name | – |
| `<approval_env>` | GitHub environment gating apply, e.g. `access-apply` | – |
| `<reader_group>` / `<admin_group>` | Group emails from the identity repo | identity `groups` output |
| `<role>` | IAM role, e.g. `roles/viewer` | `gcloud iam roles describe <role>` |
| `<tf_version>` | Terraform version pinned in CI (must satisfy `~> 1.16`) | – |

## Prerequisites (from the bootstrap and identity repos)

| Prerequisite | Validate | Expected |
| --- | --- | --- |
| Access SA exists | `gcloud iam service-accounts describe <access_sa_email>` | found |
| Folder IAM rights | `gcloud resource-manager folders get-iam-policy <folder_number> --flatten="bindings[].members" --filter="bindings.members:<access_sa_email>" --format="table(bindings.role)"` | `roles/resourcemanager.folderIamAdmin`, `roles/resourcemanager.projectIamAdmin` |
| State prefix access | `gcloud storage buckets get-iam-policy gs://<bucket_name> --format=json` | `roles/storage.objectAdmin` with condition on `…/objects/terraform/access/` |
| WIF binding for this repo | `gcloud iam service-accounts get-iam-policy <access_sa_email>` | `roles/iam.workloadIdentityUser` → `principalSet://…/attribute.repository/<github_owner>/<access_repo>` |
| Groups exist | `gcloud identity groups describe <reader_group>` (and each other group) | found |
| Target projects sit in the folder | `gcloud projects describe <gcp_projectid> --format="value(parent.type,parent.id)"` | `folder <folder_number>` |

> Project IAM Admin is granted **on the folder**, so the access SA can manage IAM on every project **inside**
> `<folder_id>` – and on nothing outside it. A project outside the folder fails with `403`.

## Repository layout

```text
<access_repo>/
├── .github/workflows/
│   ├── oidc-smoke-test.yml     read-only: identity, state, IAM read on folder/project, plan = no changes
│   └── terraform.yml           plan on every PR, apply on main behind <approval_env>
├── backend.tf                  backend "gcs" {}
├── backend.hcl                 bucket = "<bucket_name>", prefix = "terraform/access"
├── versions.tf                 terraform ~> 1.16, google ~> 8.0
├── providers.tf                project, region
├── variables.tf                project_id, region, allowed_domain, folder_iam, project_iam (no defaults, validated)
├── iam.tf                      flatten folder_iam / project_iam → *_iam_member (for_each)
├── outputs.tf                  folder and project grants
├── terraform.tfvars / terraform.tfvars.example
├── access-RUNBOOK.md  README.md
└── .gitignore  .gitattributes  CODEOWNERS
```

`imports.tf` exists **only** during the first import (Phase 5) and is deleted afterwards.

## Design rules

| Rule | Why |
| --- | --- |
| **Read-only roles on the folder** (e.g. `roles/viewer`, `roles/resourcemanager.folderViewer`) | Inherited by every current and future project – safe for viewers |
| **Write/admin roles per project** (e.g. `roles/editor`) | A new project gets write access only through a deliberate tfvars line |
| `roles/owner` and `roles/editor` blocked on folders (validation) | Prevents silent write access to every future project |
| Members must be `group:<name>@<domain>` (validation) | No individual users, no external principals |
| Only `*_iam_member` resources | `*_iam_binding` / `*_iam_policy` can remove other grants – including the pipeline's own |
| Every value in tfvars, no defaults | A missing value stops the plan |

Data shape:

```hcl
folder_iam = {
  "<folder_id>" = {
    "<role>" = ["group:<group_email>", "group:<group_email>"]
  }
}
project_iam = {
  "<gcp_projectid>" = {
    "<role>" = ["group:<group_email>"]
  }
}
```

---

## Phase 1 – Operator authentication

```powershell
gcloud auth login <operator_email>
gcloud auth application-default login
gcloud auth application-default set-quota-project <gcp_projectid>
```

**Validate**

```powershell
gcloud config list                                   # account = <operator_email>
gcloud auth application-default print-access-token   # returns a token
```

> `invalid_grant … invalid_rapt` → the session expired (Google Cloud session control). Re-run the logins.

## Phase 2 – Inventory existing grants

```powershell
gcloud resource-manager folders get-iam-policy <folder_number> --flatten="bindings[].members" `
  --filter="bindings.members:group:" --format="table(bindings.role,bindings.members)"

gcloud projects get-iam-policy <gcp_projectid> --flatten="bindings[].members" `
  --filter="bindings.members:group:" --format="table(bindings.role,bindings.members)"
```

For every unfamiliar role:

```powershell
gcloud iam roles describe <role> --format="yaml(title,description,stage,includedPermissions.len())"
```

Every existing group grant is either **imported** (kept) or **imported and then removed in a follow-up PR** –
never deleted by hand.

## Phase 3 – Decide the access design

| Group | Folder `<folder_id>` | Per project |
| --- | --- | --- |
| `<reader_group>` | `roles/viewer`, `roles/resourcemanager.folderViewer` | – (inherited) |
| `<admin_group>` | `roles/resourcemanager.folderViewer` | `roles/editor` on each project they manage |

Inheritance: a folder grant applies to **every project in the folder, including future ones**. A project grant
applies to that project only.

## Phase 4 – Describe grants in tfvars

```hcl
project_id     = "<gcp_projectid>"
region         = "<region>"
allowed_domain = "<domain>"

folder_iam = {
  "<folder_id>" = {
    "roles/viewer"                       = ["group:<reader_group>"]
    "roles/resourcemanager.folderViewer" = ["group:<reader_group>", "group:<admin_group>"]
  }
}

project_iam = {
  "<gcp_projectid>" = {
    "roles/editor" = ["group:<admin_group>"]
    # "<existing_role>" = ["group:<group_email>"]   # existing grant from Phase 2 – imported
  }
}
```

`backend.hcl`:

```hcl
bucket = "<bucket_name>"
prefix = "terraform/access"
```

## Phase 5 – Import existing grants, plan and apply

Temporary `imports.tf` – one block per existing grant. The ID is **scope, role and member separated by single spaces**:

```hcl
import {
  to = google_project_iam_member.this["<gcp_projectid>|<role>|group:<group_email>"]
  id = "<gcp_projectid> <role> group:<group_email>"
}

import {
  to = google_folder_iam_member.this["<folder_id>|<role>|group:<group_email>"]
  id = "<folder_id> <role> group:<group_email>"
}
```

```powershell
terraform init "-backend-config=backend.hcl"
terraform fmt -recursive
terraform validate
terraform plan -out tfplan
```

**Validate the plan before applying**

| Plan shows | Meaning |
| --- | --- |
| `N to import, M to add, 0 to change, 0 to destroy` | Imports for existing grants, adds for new ones – expected |
| `to add` on a grant you meant to import | Import `to` key doesn't match `<scope>\|<role>\|<member>` exactly |
| validation error on a folder role | `roles/owner` / `roles/editor` on a folder – move it to `project_iam` |
| validation error on a member | Not `group:` or not in `<domain>` |
| any `to destroy` | **Stop** – check tfvars |

```powershell
terraform apply tfplan
Remove-Item tfplan, imports.tf -ErrorAction SilentlyContinue
terraform plan                                   # must say: No changes
gcloud storage ls gs://<bucket_name>/terraform/access/
```

**Validate:** re-run the Phase 2 inventory – every grant in tfvars is present on the folder or project.

## Phase 6 – GitHub repository and variables

Commit `.gitignore` and `.gitattributes` **before** `git add -A`, otherwise `.terraform/` (including the provider
binary, > 100 MB) gets staged.

```powershell
git remote -v                                   # must be <github_owner>/<access_repo> – exact name
git check-ignore -v .terraform/terraform.tfstate tfplan          # each path prints an ignore rule
git check-ignore -v terraform.tfvars backend.hcl .terraform.lock.hcl   # prints nothing
git add -A ; git status                         # no .terraform/, *.tfstate, tfplan, imports.tf
git commit -m "feat(access): group IAM grants under Terraform"
git push -u origin main

gh variable set GCP_WIF_PROVIDER --repo <github_owner>/<access_repo> --body "<wif_provider>"
gh variable set GCP_SA_EMAIL     --repo <github_owner>/<access_repo> --body "<access_sa_email>"
gh variable list --repo <github_owner>/<access_repo>
```

> Pushing to `main` runs `terraform.yml`: `Plan access` should pass with **no changes** and the apply job is skipped.
> The smoke test does **not** run on push – it is manual.

## Phase 7 – OIDC smoke test

```powershell
gh workflow run oidc-smoke-test.yml --repo <github_owner>/<access_repo>
Start-Sleep -Seconds 10
$run = gh run list --workflow=oidc-smoke-test.yml --repo <github_owner>/<access_repo> --limit 1 --json databaseId --jq ".[0].databaseId"
gh run watch $run --repo <github_owner>/<access_repo> --exit-status
gh run view  $run --repo <github_owner>/<access_repo> --log-failed      # only if red
```

| Step | Expected |
| --- | --- |
| Show active identity | `Active SA : <access_sa_email>` |
| Check state bucket access | lists `terraform/access/default.tfstate` |
| Check IAM read access | folder and project group grants printed |
| fmt / validate | pass |
| Plan | *no changes* |

## Phase 8 – Protect main and approval environment

| Setting | Value |
| --- | --- |
| Ruleset `protect-main` | Default branch; restrict deletions; block force pushes; require a pull request (0 approvals for a single maintainer) |
| Required status check | `Plan access` (add after its first PR run) |
| Environment `<approval_env>` | Required reviewer: maintainer; admin bypass **off**; deployment branches: `main` only |

**Validate:** a direct `git push` to `main` is rejected; the environment shows 2 protection rules.

> GitHub Free enforces rulesets / required reviewers only on **public** repositories; private repos need Pro/Team.

## Phase 9 – First change through a pull request

```powershell
git checkout main ; git pull
git checkout -b feat/<short-name>
# edit terraform.tfvars
terraform fmt -recursive
git add terraform.tfvars ; git commit -m "feat: <change>"
git push -u origin feat/<short-name>
gh pr create --fill --repo <github_owner>/<access_repo>
gh pr view feat/<short-name> --comments --repo <github_owner>/<access_repo>
gh pr merge feat/<short-name> --squash --delete-branch --repo <github_owner>/<access_repo>
# Actions → Terraform access → run on main → Review deployments → Approve and deploy
```

**Validate:** the Phase 2 inventory shows the new grant.

---

## Day-2 changes

All changes: **edit `terraform.tfvars` → PR → read plan comment → merge → approve**.

| Change | Edit | Expected plan |
| --- | --- | --- |
| New project in the folder | Readers: nothing (inherited). Admins: add a block in `project_iam` | 1 to add per grant |
| Another read role on the folder | add it under `folder_iam` | 1 to add |
| Write role for a group on one project | add it under that project in `project_iam` | 1 to add |
| New group gets access | create the group in the **identity** repo first, then add it here | 1 to add per grant |
| Remove a grant | delete the member or role line | 1 to destroy (that grant only) |
| Move a project out of the folder | remove its `project_iam` block first | grants destroyed; SA loses rights there |

## Pipeline behaviour

| Event | `terraform.yml` |
| --- | --- |
| Every pull request to `main` | fmt-check, validate, plan; plan posted as PR comment + job summary; never applies |
| Push to `main` touching `*.tf`, `terraform.tfvars`, `backend.hcl`, lock file or the workflow | re-plan; if changes → save plan, **Apply** waits for approval in `<approval_env>`; if no changes → apply skipped |
| `workflow_dispatch` | manual run of the same flow |

`oidc-smoke-test.yml` – manual, read-only health/drift check. Both workflows share one concurrency group.

## Troubleshooting

| Symptom | Cause / fix |
| --- | --- |
| `invalid_grant … invalid_rapt` | Session control expired the login – re-authenticate |
| `No positional arguments are expected` | Quote dotted flags in PowerShell: `"-backend-config=backend.hcl"` |
| `.terraform/` / provider `.exe` staged in Git | `.gitignore` not committed yet – `git restore --staged .terraform`, add `.gitignore` |
| Validation: role not allowed on folders | Grant `roles/owner` / `roles/editor` per project instead |
| Validation: member format | Use `group:<name>@<domain>` – no users, no external domains |
| `403` setting folder or project IAM | Project outside `<folder_id>`, or SA lacks Folder/Project IAM Admin on the folder |
| `403` on state | Backend prefix not under `terraform/access/` |
| Grant fails: principal not found | Create the group in the identity repo first |
| Import adds instead of importing | `to` key ≠ `<scope>\|<role>\|<member>`; ID must use single spaces |
| `getAccessToken denied` | Repo name differs from the WIF binding |
| CI `fmt -check` exit 3 | `terraform fmt -recursive`, commit |
| PR stuck *waiting for status* | No `paths:` on the `pull_request` trigger |
| Smoke test "has no runs" after push | It is manual – run it with `gh workflow run` |
| Plan wants to remove a grant nobody removed | Grant was changed in the console – restore tfvars or let the apply correct it |

## Do not

- Grant roles to individual users or external domains.
- Put `roles/owner` or `roles/editor` on a folder.
- Use `*_iam_binding` or `*_iam_policy` resources.
- Grant organization-level roles (the access SA cannot, by design).
- Edit managed grants in the console.
- Create service-account keys – pipelines use OIDC only.
- Commit `*.tfstate*`, `tfplan`, `.terraform/` or a leftover `imports.tf`.
