# github-org-migration

Bash automation scripts to migrate a GitHub organization to another existing GitHub Enterprise Cloud organization.

---

## 📦 Repository structure

```
/
├── README.md          # This file — full documentation
├── invite_users.sh    # Script 1: invite users and replicate teams
└── migrate_repos.sh   # Script 2: migrate repositories
```

---

## ✅ Prerequisites

- **`curl`** — for API calls
- **`jq`** — for JSON parsing (`apt install jq` / `brew install jq`)
- A **GitHub Personal Access Token (PAT)** with the following scopes:
  - `admin:org` — to list/invite members and manage teams
  - `repo` — to transfer repositories
  - *Fine-grained PATs:* Organization permissions **Members** (Read/Write) and **Administration** (Read/Write); Repository permission **Administration** (Read/Write)

---

## ⚙️ Configuration

All scripts share the same configuration variables. You can either edit them
directly at the top of each script, or export them in your shell before running:

```bash
export SOURCE_ORG="source-org"    # Origin organization
export TARGET_ORG="target-org"    # Destination organization
export TOKEN="ghp_xxxxxxxxxxxx"   # Personal Access Token
export DRY_RUN="false"            # Set to "true" to simulate (no real changes)
```

---

## 🚀 Usage

### Make scripts executable (first time only)

```bash
chmod +x invite_users.sh migrate_repos.sh
```

### Script 1 — Invite users and replicate teams (`invite_users.sh`)

```bash
./invite_users.sh
```

What it does:

1. Fetches all members of the source org (paginated, 100 per page).
2. Fetches all members of the target org (paginated, 100 per page).
3. Compares both lists and invites users that are missing in the target.
4. Fetches all teams from the source org.
5. Creates missing teams in the target org.
6. Fetches members of each team in the source org.
7. Assigns those members to the corresponding team in the target org.
8. Prints a final summary.

### Script 2 — Migrate repositories (`migrate_repos.sh`)

```bash
./migrate_repos.sh
```

What it does:

1. Fetches all repositories from the source org (paginated, 100 per page).
2. Fetches all repositories from the target org (paginated, 100 per page).
3. Compares both lists and transfers only repositories that don't exist in the target.
4. Uses the GitHub transfer API (`POST /repos/{owner}/{repo}/transfer`), which returns HTTP 202 (asynchronous).
5. Prints a final summary with transferred, skipped, and errored repositories.

---

## 🔍 Dry-run mode

Both scripts support a **dry-run mode** that logs all intended actions without executing them. No API write operations are performed.

```bash
DRY_RUN=true ./invite_users.sh
DRY_RUN=true ./migrate_repos.sh
```

Output lines prefixed with `🔍 [DRY-RUN]` indicate actions that *would* be taken in live mode.

---

## ⚠️ Important warnings

- **Test first.** Before running against your full organization, test with a single repository or user in a non-production environment.
- **Repository transfers are asynchronous.** The API returns HTTP 202 immediately; the actual transfer happens in the background. Large repositories (especially those with Git LFS objects) may take longer.
- **Invitation emails.** Users will receive an email invitation to join the target organization. They need to accept it to gain access.
- **Team permissions.** Team permissions on specific repositories are not migrated by these scripts. You will need to reassign repository permissions to teams manually or with additional automation.
- **SAML/SSO organizations.** If your target org enforces SAML SSO, invited users must authorize their PAT/session via SSO before they can interact with the org. The invitation process itself is not affected.
- **GitHub Packages / Docker images.** Container images stored in `ghcr.io` are **not transferred** with the repository. They must be migrated manually.
- **Actions artifacts.** Workflow artifacts have a limited retention period (90 days by default) and are **not transferred**.
- **Rate limits.** If you have many repositories or users, the scripts may hit the GitHub API rate limit (5,000 requests/hour for authenticated requests). Add `sleep` calls between iterations if needed.