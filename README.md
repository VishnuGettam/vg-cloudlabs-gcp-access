# vg-cloudlabs-gcp-access

IAM role grants for Google Groups in the **vg-cloudlabs.in** organization, managed with Terraform and deployed by
GitHub Actions through Workload Identity Federation (no keys).

- **identity** repo decides *who* is in each group.
- **this** repo decides *what each group may do* on the `Sandbox-OU` folder and its projects.

`terraform.tfvars` is the **source of truth**. Changes go through a pull request – plan on the PR, apply after merge
with approval. For the step-by-step procedure, validations and troubleshooting see
**[access-RUNBOOK.md](access-RUNBOOK.md)**.

---

## Environment

| Item | Value |
| --- | --- |
| Organization | `vg-cloudlabs.in` – org ID `889349489199` |
| Folder | `Sandbox-OU` = `folders/825808304433` |
| Project | `alpha-dev-514516` (number `866498288421`) |
| Region (provider default) | `europe-west2` |
| State | `gs://alpha-dev-514516-tfstate-euw2/terraform/access/default.tfstate` |
| Pipeline identity | `svc-iam-acl-grantor@alpha-dev-514516.iam.gserviceaccount.com` |
| SA permissions | Folder IAM Admin + Project IAM Admin on `Sandbox-OU` – **no org-level access** |
| WIF provider | `projects/866498288421/locations/global/workloadIdentityPools/iac-github-pool/providers/github-provider` |
| Approval environment | `access-apply` |
| Required status check | `Plan access` |
| Terraform / provider | `~> 1.16` (CI pins `1.16.1`) / `hashicorp/google ~> 8.0` |
| Created by | `vg-cloudlabs-gcp-bootstrap` (SA, roles, state prefix, WIF binding) |

## Access design

| Group | Scope | Roles | Inherited by new projects? |
| --- | --- | --- | --- |
| `gcp-vg-cloudlabs-readers@vg-cloudlabs.in` | Folder `Sandbox-OU` | `roles/viewer`, `roles/resourcemanager.folderViewer` | Yes |
| `gcp-vg-cloudlabs-admins@vg-cloudlabs.in` | Folder `Sandbox-OU` | `roles/resourcemanager.folderViewer` | Yes |
| `gcp-vg-cloudlabs-admins@vg-cloudlabs.in` | Project `alpha-dev-514516` | `roles/editor` | No – per project |
| `gcp-vg-cloudlabs-admins@vg-cloudlabs.in` | Project `alpha-dev-514516` | `roles/admin` (existing grant, imported 2026-12-04) | No |

**Rule:** read-only roles on the folder; write and admin roles per project – so a new project in `Sandbox-OU` is
readable by readers immediately, but admins get write access only through a deliberate tfvars line.

> This table is a snapshot. The current state is always `terraform.tfvars`.

**Guardrails** (validated in `variables.tf`):

- members must be `group:<name>@vg-cloudlabs.in` – no individual users or external principals;
- `roles/owner` and `roles/editor` are blocked on folders;
- only `*_iam_member` resources are used – grants made outside this repo (bootstrap SAs, operator) are never touched.

## Repository layout

```text
.github/workflows/
  oidc-smoke-test.yml   read-only check: identity, state prefix, folder/project IAM read, plan = no changes
  terraform.yml         plan on every PR, apply on main behind access-apply
backend.tf / backend.hcl   GCS backend, prefix terraform/access
versions.tf / providers.tf
variables.tf               project_id, region, allowed_domain, folder_iam, project_iam (no defaults, validated)
iam.tf                     google_folder_iam_member / google_project_iam_member (for_each)
outputs.tf
terraform.tfvars(.example) folder_iam, project_iam
```

## Making a change

```powershell
git checkout main ; git pull
git checkout -b feat/<short-name>
# edit terraform.tfvars
terraform fmt -recursive
git add terraform.tfvars ; git commit -m "feat: <change>"
git push -u origin feat/<short-name>
gh pr create --fill --repo VishnuGettam/vg-cloudlabs-gcp-access
```

1. **PR** – `Plan access` runs and posts the plan as a comment
   (`gh pr view feat/<short-name> --comments --repo VishnuGettam/vg-cloudlabs-gcp-access`).
2. **Merge** – squash and merge.
3. **Approve** – Actions → *Terraform access* → run on `main` → **Review deployments** → `access-apply`.
   Skipped automatically if the plan has no changes.

| Change | Edit in `terraform.tfvars` | Expected plan |
| --- | --- | --- |
| New project in `Sandbox-OU` | readers: nothing (inherited); admins: add a block in `project_iam` | 1 to add |
| Another read role on the folder | add it under `folder_iam` | 1 to add |
| New group gets access | create it in the identity repo first, then add it here | 1 to add per grant |
| Remove a grant | delete the member or role line | 1 to destroy |
| Drop the legacy `roles/admin` grant | delete that line | 1 to destroy |

## Checks

```powershell
# what GCP has
gcloud resource-manager folders get-iam-policy 825808304433 --flatten="bindings[].members" `
  --filter="bindings.members:group:" --format="table(bindings.role,bindings.members)"
gcloud projects get-iam-policy alpha-dev-514516 --flatten="bindings[].members" `
  --filter="bindings.members:group:" --format="table(bindings.role,bindings.members)"

# what Terraform manages
terraform output

# pipeline health / drift (read-only, manual)
gh workflow run oidc-smoke-test.yml --repo VishnuGettam/vg-cloudlabs-gcp-access
```

## Local runs (break-glass only)

```powershell
gcloud auth application-default login                       # admin@vg-cloudlabs.in
gcloud auth application-default set-quota-project alpha-dev-514516
terraform init "-backend-config=backend.hcl"
terraform plan
```

If you see `invalid_rapt`, the Google Cloud session expired – log in again.

## Repository protection

- Ruleset `protect-main`: pull request required, no force pushes/deletions, required check **`Plan access`**.
- Environment `access-apply`: approval by `@VishnuGettam`, `main` only, no admin bypass.
- `CODEOWNERS`: `* @VishnuGettam`.

## Related repositories

| Repository | Role |
| --- | --- |
| `vg-cloudlabs-gcp-bootstrap` | APIs, state bucket, pipeline service accounts, WIF |
| `vg-cloudlabs-gcp-identity` | Google Groups and memberships – **who** |
| `vg-cloudlabs-gcp-access` (this repo) | Group → IAM roles on `Sandbox-OU` and its projects – **what they can do** |
