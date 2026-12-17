# Azure Cloud Operations: Terraform CI/CD, Patching, Monitoring and Governance

---

## 🎬 Watch Me Build This Lab!

_Walkthrough video coming soon._

---

## 📖 Project Overview

Most cloud labs build something once. This one is about **running and changing** what is already deployed, which is most of a cloud or systems engineer's day.

The lab stands up a small Azure workload (one Windows server, one Linux server) and then works through five realistic tickets against it. **No change was made by hand.** Every change was written in Terraform, opened as a pull request, planned automatically by GitHub Actions, approved, and applied by the pipeline.

**Skills demonstrated:**

- **Terraform CI/CD with GitHub Actions**: plan on every pull request, apply on merge behind a manual approval gate
- **OIDC federated credentials**: GitHub signs in to Azure with short-lived tokens, so no client secret is stored anywhere
- **Remote state** in Azure Storage with locking, authenticated with Entra ID
- **Azure Monitor**: Azure Monitor Agent, data collection rules, Log Analytics, log search alerts, action groups
- **Azure Update Manager**: maintenance windows defined in code, compliance reporting with Resource Graph
- **Azure Automation**: an alert-triggered PowerShell 7.2 runbook running under a managed identity
- **Drift detection**: a scheduled `terraform plan -detailed-exitcode` that opens a GitHub issue when Azure no longer matches the code
- **Least-privilege RBAC**: a custom role assigned to an Entra group at the narrowest scope
- **Azure Policy**: tag enforcement with a Deny effect

| Ticket | Request | Delivered by |
| --- | --- | --- |
| **CHG-1001** | Put servers on a weekly patch window | PR #3 |
| **INC-2047** | The C: drive keeps filling up; alert and auto-fix | PR #4, #5 |
| **SEC-0318** | Someone opened RDP in the portal; detect drift daily | PR #6, #9 |
| **REQ-5512** | App team needs access to their server | PR #10 |
| **FIN-0907** | Finance can't tell who owns what; enforce tags | PR #11 |

> **Status:** all seven parts are complete. Two optional hands-on tests were not run: the fill-the-disk test in Part 4 and the test-user sign-in in Part 6. Both are called out in their sections. The environment has been torn down.

![Every ticket delivered through a pull request and applied by the pipeline](screenshots/00-apply-history-every-ticket-via-pr.png)
*Apply history: each run is a merged pull request named after its ticket. Every run is green.*

---

## 🏗️ Architecture Diagram

```mermaid
flowchart LR
    dev([Engineer]) -->|pull request| gh

    subgraph gh[GitHub Actions]
        plan[terraform-plan<br/>runs on every PR]
        apply[terraform-apply<br/>on merge, needs approval]
        drift[drift-detection<br/>daily 6 AM ET]
    end

    gh -->|OIDC token, no secret| entra[Microsoft Entra ID<br/>app: gh-day2ops-oidc]
    entra --> azure

    subgraph azure[Azure, Central US]
        subgraph state[rg-tfstate-syed]
            tfstate[(Terraform state<br/>blob, locked)]
        end
        subgraph lab[rg-lab-day2ops-syed]
            win[vm-win-app01<br/>Windows Server 2022]
            lnx[vm-lnx-web01<br/>Ubuntu 24.04]
            law[Log Analytics<br/>AMA + DCRs]
            alert[Low-disk alert<br/>+ action group]
            rb[Automation runbook<br/>Clear-TempFiles]
            um[Update Manager<br/>mc-weekly-sat-0200]
            pol[Azure Policy<br/>require tags]
        end
    end

    win --> law
    lnx --> law
    law --> alert
    alert -->|webhook| rb
    alert -->|email| dev
    rb -->|Run Command| win
    um -.->|patches| win
    um -.->|patches| lnx
    drift -.->|opens issue on drift| gh
```

GitHub never holds an Azure secret. Each workflow exchanges a short-lived OIDC token for access, and each one presents a different subject (pull request, `production` environment or `main` branch), so each has its own federated credential. Inside Azure, the alert loop closes without anyone stepping in: low free space fires an alert, the action group emails on-call and calls a webhook, and the runbook cleans the VM.

---

## ✅ Prerequisites

- [ ] Azure subscription where you are **Owner** (needed to create role assignments)
- [ ] GitHub account and a **public** repository. On a free plan, environment approval gates and branch protection only work on public repos
- [ ] Azure CLI, Terraform 1.6+, Git and VS Code
- [ ] Budget: B- or D-series VMs for a few hours at a time. Deallocate the VMs between sessions
- [ ] Time: about 3 sessions of 2–3 hours

---

## 🏷️ Naming Conventions Used

| Resource | Name |
| --- | --- |
| Lab resource group | `rg-lab-day2ops-syed` |
| State resource group | `rg-tfstate-syed` |
| State storage account / container / key | `sttfstatesyed30019` / `tfstate` / `day2ops.tfstate` |
| Pipeline app registration | `gh-day2ops-oidc` |
| Windows VM | `vm-win-app01` (computer name `winapp01`, kept under 15 characters) |
| Linux VM | `vm-lnx-web01` |
| Network | `vnet-day2ops`, `snet-servers`, `nsg-servers` |
| Log Analytics workspace | `law-day2ops-syed` |
| Maintenance configuration | `mc-weekly-sat-0200` |
| Automation account / runbook | `aa-day2ops-syed` / `Clear-TempFiles` |
| Action group / alert | `ag-day2ops` / `alert-low-disk-app01` |
| Entra group / custom role | `grp-app-team-operators` / `VM Operator - Day2Ops` |
| Branches | Named after the ticket, e.g. `chg-1001-patching`, `sec-0318-drift-detection` |

Every taggable resource carries the same tags from a single `locals` block: `owner`, `env`, `costcenter`, `app`.

---

## 🪜 Project Steps

### Repository layout

```
azure-day2-ops-lab/
├── .github/workflows/
│   ├── terraform-plan.yml      # runs on pull request, posts the plan as a comment
│   ├── terraform-apply.yml     # runs on merge to main, waits for approval
│   └── drift-detection.yml     # runs daily, opens an issue on drift
├── bootstrap/
│   └── vm-operator-role.json   # custom role, created once by an Owner
├── infra/
│   ├── providers.tf            # azurerm backend with OIDC + Entra auth
│   ├── main.tf                 # network, NSG, both VMs
│   ├── monitoring.tf           # Log Analytics, agents, DCRs, alert, action group
│   ├── patching.tf             # maintenance configuration + assignments
│   ├── automation.tf           # Automation account, runbook, webhook
│   ├── access.tf               # app team role assignments
│   ├── policy.tf               # require-tag policy
│   ├── variables.tf
│   └── outputs.tf
└── runbooks/
    └── Clear-TempFiles.ps1
```

---

### Part 1 — Terraform Pipeline with GitHub Actions and OIDC

**Step 1 — Bootstrap remote state (once, from a laptop).** Terraform can't store its state in a storage account that doesn't exist yet, so the state account and the lab resource group are created with the Azure CLI first.

```bash
az group create -n rg-tfstate-syed -l centralus
az storage account create -n $SA -g rg-tfstate-syed --sku Standard_LRS \
  --min-tls-version TLS1_2 --allow-blob-public-access false
az storage container create -n tfstate --account-name $SA --auth-mode login
```

![Bootstrap resource groups](screenshots/01-bootstrap-resource-groups.png)
*The lab and state resource groups in Central US.*

**Step 2 — Create the pipeline identity.** An app registration with **federated credentials and no client secret**. It gets only what it needs, scoped to the lab resource group:

| Role | Scope | Why |
| --- | --- | --- |
| Contributor | Lab resource group | Create and change resources |
| Role Based Access Control Administrator | Lab resource group | Assign roles (Parts 4 and 6), but not create role definitions |
| Resource Policy Contributor | Lab resource group | Assign policies (Part 7) |
| Storage Blob Data Contributor | State storage account | Read and write the state file |

![Federated credentials](screenshots/03-federated-credentials.png)
*One federated credential per workflow subject: pull request, `production` environment and `main` branch.*

> **Gotcha:** this repository's OIDC subject includes the owner's and repo's numeric IDs (`repo:salmanshah4@<id>/azure-day2-ops-lab@<id>:environment:production`). Credentials built in the plain `repo:owner/repo:...` format were rejected with `AADSTS700213`. See Troubleshooting below.

**Step 3 — GitHub setup.** Repository secrets for the IDs and inputs, a `production` environment with a required reviewer, and branch protection on `main` requiring a PR and the `plan` check.

![Repository secrets](screenshots/02-github-repo-secrets.png)
*`AZURE_CLIENT_ID`, `AZURE_TENANT_ID`, `AZURE_SUBSCRIPTION_ID`, `TF_VAR_ADMIN_PASSWORD`, `TF_VAR_MY_IP` and, from Part 4, `TF_VAR_ALERT_EMAIL`.*

**Step 4 — Backend and workflows.** The backend uses `use_oidc = true` and `use_azuread_auth = true`, so even the state file is accessed with Entra ID, not storage keys. The plan workflow passes the plan output to the comment step through an **environment variable** rather than pasting it into the script (see Troubleshooting below for why).

![First apply with approval](screenshots/04-first-apply-with-approval.png)
*The first green apply: approved through the `production` environment gate.*

**Result:** OIDC sign-in, locked remote state and the approval gate all work. From here on, nothing is applied from a laptop.

---

### Part 2 — Deploy the Workload Through the Pipeline

A Windows Server 2022 VM and an Ubuntu 24.04 VM, with monitoring and patch settings in place from day one, delivered as **PR #1**.

- NSG rules allow RDP and SSH **from one IP only**. They're written inline in the NSG, which Part 5's drift detection depends on
- Both VMs use `patch_mode = "AutomaticByPlatform"` and periodic assessment, which Update Manager needs in Part 3
- Azure Monitor Agent on both VMs. A Windows DCR collects C: free space, CPU, memory and System errors. A Linux DCR collects auth and syslog warnings and above

![PR #1 plan comment](screenshots/05-pr1-plan-comment.png)
*The plan posted automatically on the pull request: only additions, nothing changed or destroyed.*

![Workload apply](screenshots/06-workload-apply-success.png)
*The VM size was changed in a follow-up PR (#2) for regional capacity, not edited in the portal.*

![Perf data](screenshots/07-perf-data-winapp01.png)
*`Perf` data arriving from `winapp01`: free disk space, CPU and memory. Agent, rule and association all wired up.*

**Result:** both servers are running and reporting to Log Analytics.

---

### Part 3 — Ticket CHG-1001: Put Servers on a Patch Schedule

> *"Security needs every server on a weekly patch window: Saturday 2:00 AM Eastern, Critical and Security updates only, reboot only if required. Send a compliance report after the first run."*

**Step 1 — Patch policy as code** (`infra/patching.tf`, **PR #3**): a maintenance configuration with the window, classifications and reboot rule, plus one assignment per VM.

![PR #3](screenshots/08-pr3-patching-check-passed.png)

![Schedule assigned](screenshots/09-schedule-assigned-both-vms.png)
*Both VMs: Customer Managed Schedules, periodic assessment on, `mc-weekly-sat-0200` attached.*

**Step 2 — Measure the starting point** with a Resource Graph query across every VM:

```kusto
patchassessmentresources
| where type =~ "microsoft.compute/virtualmachines/patchassessmentresults"
| extend vm = tostring(split(id, "/")[8])
| project vm,
          status   = tostring(properties.status),
          critical = toint(properties.availablePatchCountByClassification.critical),
          security = toint(properties.availablePatchCountByClassification.security),
          other    = toint(properties.availablePatchCountByClassification.other)
```

![Update Manager before](screenshots/10-update-manager-before.png)
*Before: 41 pending updates on Linux, 4 on Windows.*

| | ![Before, Windows](screenshots/12-compliance-before-win.png) | ![Before, Linux](screenshots/13-compliance-before-lnx.png) |
| --- | --- | --- |

**Step 3 — Test before the window.** A one-time update run, so the first scheduled window isn't the first test.

![One-time update](screenshots/14-one-time-update-succeeded.png)
*Windows 3/3 and Linux 44/44 installed, 0 errors. Counts differ from the assessment because new updates were released in between.*

**Step 4 — Report.**

| VM | Before: security | Before: other | Installed | After: security | After: other |
| --- | --- | --- | --- | --- | --- |
| vm-win-app01 | 2 | 0 | 3/3 | **0** | 0 |
| vm-lnx-web01 | 26 | 15 | 44/44 | **0** | **0** |

| | ![After, Windows](screenshots/15-compliance-after-win.png) | ![After, Linux](screenshots/16-compliance-after-lnx.png) |
| --- | --- | --- |

> The baseline run installed **all** classifications to reach a clean starting point. The recurring Saturday window installs **Critical and Security only**, as the ticket asked.

**Result:** CHG-1001 closed. 28 outstanding security updates down to 0, and a recurring schedule defined in code.

---

### Part 4 — Ticket INC-2047: The C: Drive Keeps Filling Up

> *"vm-win-app01 ran out of space twice this month from temp files. Alert us sooner, and fix it automatically if you can."*

**The flow:** a log search alert on C: free space → an action group that **emails on-call** and **calls a webhook** → an Automation runbook (`runbooks/Clear-TempFiles.ps1`) that signs in with its **managed identity** and cleans the VM through **Run Command**.

- The runbook's identity has **Virtual Machine Contributor on this one VM only**
- The webhook URL is a secret, and Terraform keeps it in state. That's one more reason state lives in a locked-down storage account, never in Git
- `disk_free_threshold` is a variable (default **15%**), so it can be tuned through a PR

![PR #4](screenshots/17-pr4-disk-alert-check-passed.png)
*Delivered as PR #4: Automation account, runbook, webhook, role assignment, action group and alert.*

![C: baseline](screenshots/18-c-drive-baseline.png)
*C: was 84.4% free. A test threshold of 81% was applied through PR #5, then set back to 15% in PR #6.*

> **Not tested end to end:** everything was deployed and the action group's confirmation email arrived, but the fill-the-disk test (create a 10 GB file, watch the alert fire and the runbook clean it up) was not run.

**Result:** the alert, action group, webhook and runbook are deployed through the pipeline. The alert path was confirmed by email; the automatic remediation was not exercised.

---

### Part 5 — Ticket SEC-0318: Someone Opened RDP in the Portal

> *"Defender flagged RDP open to the internet on the lab NSG. Nobody has a PR for it. Find out how this happened, fix it, and make sure we hear about the next one within a day."*

**Step 1 — Daily drift check** (`.github/workflows/drift-detection.yml`, **PR #6**). It runs `terraform plan -detailed-exitcode` every morning. Exit code `0` means Azure matches the code, `2` opens a GitHub issue with the plan, and `1` fails the run.

**Step 2 — Simulate the incident.** An inbound rule `temp-troubleshooting` was added in the portal: TCP 3389 from **Any**.

**Step 3 — Caught.** The next drift run opened an issue showing Terraform wanted to remove the rule.

![Drift issue](screenshots/20-drift-issue-opened.png)
*Issue #8, opened automatically by the drift workflow.*

**Step 4 — Tune out a false positive.** The same run also flagged the runbook for **replacement**: Azure reports PowerShell 7.2 runbooks back as `PowerShell`, which Terraform read as drift. Left alone, every daily run would open an issue and every apply would recreate the runbook. The fix:

```hcl
lifecycle {
  ignore_changes = [runbook_type]
}
```

**Step 5 — Revert through the pipeline** (**PR #9**). The plan showed only the NSG change. Merging and applying removed the rule.

![NSG after revert](screenshots/21-nsg-after-revert.png)
*Only the two approved rules remain, both restricted to one IP.*

![Clean drift run](screenshots/22-drift-run-clean.png)
*Follow-up drift run: clean.*

> **Why the rules are inline:** drift is only caught because the NSG's rules are `security_rule` blocks inside `azurerm_network_security_group`. If the rules were separate `azurerm_network_security_rule` resources, Terraform would ignore a rule it never created, and the check would stay green.

**Result:** SEC-0318 closed. The change was detected automatically, reverted through a PR, and the false positive was tuned so future alerts mean something.

---

### Part 6 — Ticket REQ-5512: App Team Needs Access to Their Server

> *"The app team wants to view, start, and restart vm-win-app01 and read its logs. They asked for Contributor on the resource group."*

Contributor was declined: it would have let them delete the VM, edit the NSG and change everything in the resource group.

**Step 1 — Group.** Entra security group `grp-app-team-operators`. Access goes to a group, not to individuals.

**Step 2 — Custom role** (`bootstrap/vm-operator-role.json`): read, instance view, start and restart only. It was created by an Owner from the CLI. The pipeline's RBAC Administrator role can **assign** roles but not **define** them, which is least privilege working as designed.

**Step 3 — Assign through a PR** (`infra/access.tf`, **PR #10**): the custom role on `vm-win-app01` only, plus Log Analytics Reader on the workspace.

![Role assignments](screenshots/23-app-team-role-assignments.png)
*Verified with `az role assignment list`: each role is scoped to a single resource.*

> **Not tested end to end:** access was verified from the assignments; signing in as a test user to confirm restart works and delete is denied was not done.

**Result:** REQ-5512 closed with the narrowest access that meets the request, and the PR as the approval record.

---

### Part 7 — Ticket FIN-0907: Finance Can't Tell Who Owns What

> *"Half the resources on last month's bill have no owner. Tag everything with owner and cost center, and stop people from creating untagged resources."*

**Step 1 — Find the gaps.** A Resource Graph query for resources missing `owner` or `costcenter` returned **nothing**: every resource was already tagged from code since Part 2. The resource group itself, created by hand in Part 1, was tagged with the CLI.

**Step 2 — Enforce** (`infra/policy.tf`, **PR #11**): the built-in **Require a tag on resources** policy, assigned once per tag with a Deny effect.

> **Fix first, then enforce.** Turning on a Deny policy while resources are still untagged can block your own pipeline the next time it touches them.

**Step 3 — Prove it.**

![Untagged blocked](screenshots/24-untagged-disk-blocked.png)
*An untagged disk is refused with `RequestDisallowedByPolicy` by both assignments.*

![Tagged allowed](screenshots/25-tagged-disk-allowed.png)
*The same disk with both tags is created, then deleted.*

**Result:** FIN-0907 closed. Untagged resources can no longer be created in the lab resource group.

---

## 🛠️ Troubleshooting

### Pipeline and authentication

| Issue | Cause | Resolution |
| --- | --- | --- |
| Every push produced a failed run listed by **file path** instead of workflow name | An empty `drift-detection.yml` (created early as a placeholder) and an apply file with broken YAML | Removed the empty file until Part 5; rewrote the apply workflow. An invalid workflow is always listed by its path |
| _"Please run 'az login' to setup account"_ during `terraform init` | Secrets were named `APP_ID`, `TENANT_ID`, `SUBSCRIPTION_ID`, but the workflow read `AZURE_*`. Missing secrets resolve to empty strings, so Terraform fell back to the Azure CLI | Recreated the secrets with the exact names |
| _"invalid character in host name"_, then _"no such host"_ | The placeholder, then an example, storage account name left in `providers.tf` | Used the real name from `az storage account list` |
| `AADSTS70025`: client has no configured federated identity credentials | The credentials were never created | Created one per workflow subject |
| `AADSTS700213`: no matching federated identity record | GitHub sent a subject with numeric owner and repo IDs (`repo:owner@id/repo@id:...`) | Copied the exact subject from the error into new credentials |
| A fix didn't take effect on **Re-run** | Re-run replays the original commit | Started a fresh run with **Run workflow** |
| `403 AuthorizationPermissionMismatch` on `terraform init` (local destroy) | A data-plane role was granted seconds earlier; Owner alone gives no blob access | Waited for the role to take effect |

![Wrong secret names](screenshots/t02-az-login-wrong-secret-names.png)
*Terraform falling back to the Azure CLI because the secrets resolved to empty values.*

![AADSTS700213](screenshots/t05-aadsts700213.png)
*The subject GitHub actually sent, including the numeric IDs.*

### Terraform and workflow code

| Issue | Cause | Resolution |
| --- | --- | --- |
| `terraform fmt -check` failed on the first PR | Editing the storage account name broke the alignment | Ran `terraform fmt`. CI caught it before it reached Azure |
| _SyntaxError: Unexpected identifier 'RunPowerShellScript'_ in the plan comment step | The plan text was pasted into a JavaScript template literal, and the runbook's PowerShell backtick (line continuation) ended the literal | Passed the plan through an `env:` variable and read it with `process.env`. Plan output is data, not code |
| _Duplicate variable declaration_ | `disk_free_threshold` was added a second time instead of edited | Kept a single declaration |
| Drift reported the runbook as needing replacement | Azure reports `PowerShell72` back as `PowerShell` | `lifecycle { ignore_changes = [runbook_type] }` |

![Backtick syntax error](screenshots/t07-plan-comment-backtick.png)
*A PowerShell backtick in the plan output broke the JavaScript that posts the comment.*

### Git workflow

| Issue | Cause | Resolution |
| --- | --- | --- |
| _"There isn't anything to compare"_ when opening a PR | The commit landed on local `main` because the branch wasn't created first | Created the branch from the current commit, pushed it, then reset `main` to `origin/main` |
| `git push` failed: _src refspec does not match any_ | Pushed to a branch name that didn't exist locally | `git checkout -b <branch>` before committing |

### Azure

| Issue | Cause | Resolution |
| --- | --- | --- |
| VM size unavailable in the region | Capacity | Changed `vm_size` through a PR (#2) |
| `curl ifconfig.me` returned an IPv6 address | The VNet and NSG rules are IPv4 | `curl -4 ifconfig.me` |

---

## 🧹 Cleanup

Torn down in this order, because each step depends on the one before it:

1. **Started both VMs.** Azure can refuse to remove extensions from a deallocated VM.
2. **`terraform destroy`** from a laptop, after granting the signed-in user Storage Blob Data Contributor on the state account.
3. **Removed what Terraform didn't create:** the custom role definition, the Entra group and the `gh-day2ops-oidc` app registration.
4. **Deleted the resource groups**, with the state resource group **last**.
5. **Disabled the workflows** in GitHub so the daily drift check doesn't fail against a deleted identity.

Verification:

- [x] `az group list` no longer shows `rg-lab-day2ops-syed` or `rg-tfstate-syed`
- [x] App registration, group and custom role deleted
- [x] Workflows disabled

---

## 💡 Key Takeaways

- **The pull request is the change record.** Every ticket maps to a PR with an automatic plan and an approval, and the Actions history shows the whole lab at a glance.
- **OIDC beats stored secrets,** but the subject must match exactly. Read it from the error message rather than guessing the format.
- **Least privilege shows up as friction.** The pipeline could assign roles but not create them, and the runbook could touch one VM. Both are deliberate.
- **Drift detection only helps if it's quiet.** A single provider false positive would have opened an issue every day; one `ignore_changes` line fixed it. Inline NSG rules are what make portal changes visible at all.
- **Test before the scheduled run.** A one-time patch run before the first maintenance window, and a compliance query before and after, turn "it should work" into numbers.
- **Fix first, then enforce.** Check compliance before turning on a Deny policy, so the policy doesn't block your own deployments.
- **Treat tool output as data.** Plan text pasted into a script broke the pipeline the first time it contained a backtick.

---

**Author:** Syed Shah · [github.com/salmanshah4](https://github.com/salmanshah4)
**Lab:** Azure Cloud Operations: Terraform CI/CD, Patching, Monitoring and Governance
**Difficulty:** Intermediate
**Time to Complete:** about 3 sessions of 2–3 hours
