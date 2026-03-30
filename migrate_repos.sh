#!/usr/bin/env bash
# =============================================================================
# migrate_repos.sh — Migrate repositories from one GitHub organization to
#                    another using the GitHub API transfer endpoint.
#
# Usage:
#   ./migrate_repos.sh
#
# Configuration (edit the variables below or export them before running):
#   SOURCE_ORG  — origin organization name
#   TARGET_ORG  — destination organization name
#   TOKEN       — GitHub Personal Access Token (scopes: admin:org, repo)
#   DRY_RUN     — set to "true" to simulate actions without executing them
# =============================================================================

# ---------------------------------------------------------------------------
# Configuration
# ---------------------------------------------------------------------------
SOURCE_ORG="${SOURCE_ORG:-source-org}"
TARGET_ORG="${TARGET_ORG:-target-org}"
TOKEN="${TOKEN:-}"
DRY_RUN="${DRY_RUN:-false}"

# ---------------------------------------------------------------------------
# Validation
# ---------------------------------------------------------------------------
if [[ -z "$TOKEN" ]]; then
  echo "❌ ERROR: TOKEN is not set. Export it or edit this script before running."
  exit 1
fi

if ! command -v curl &>/dev/null; then
  echo "❌ ERROR: curl is required but not installed."
  exit 1
fi

if ! command -v jq &>/dev/null; then
  echo "❌ ERROR: jq is required but not installed."
  exit 1
fi

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
API="https://api.github.com"
AUTH_HEADER="Authorization: Bearer ${TOKEN}"
VERSION_HEADER="X-GitHub-Api-Version: 2022-11-28"
ACCEPT_HEADER="Accept: application/vnd.github+json"

# Perform a paginated GET and return all results as a JSON array.
# Usage: paginated_get <url_without_page_params>
paginated_get() {
  local base_url="$1"
  local page=1
  local all_results="[]"

  while true; do
    local url="${base_url}?per_page=100&page=${page}"
    local response
    response=$(curl -s -w "\n%{http_code}" \
      -H "$AUTH_HEADER" \
      -H "$VERSION_HEADER" \
      -H "$ACCEPT_HEADER" \
      "$url")

    local http_code
    http_code=$(echo "$response" | tail -n1)
    local body
    body=$(echo "$response" | sed '$d')

    if [[ "$http_code" != "200" ]]; then
      echo "❌ ERROR: GET $url returned HTTP $http_code" >&2
      echo "   Response: $body" >&2
      break
    fi

    local count
    count=$(echo "$body" | jq 'length')
    if [[ "$count" -eq 0 ]]; then
      break
    fi

    all_results=$(echo "$all_results $body" | jq -s '.[0] + .[1]')
    ((page++))
  done

  echo "$all_results"
}

# ---------------------------------------------------------------------------
# Counters
# ---------------------------------------------------------------------------
MIGRATED=0
SKIPPED=0
ERRORS=0

# ---------------------------------------------------------------------------
# Step 1 & 2 — Fetch repositories of both orgs
# ---------------------------------------------------------------------------
echo ""
echo "📋 Fetching repositories from SOURCE org: $SOURCE_ORG"
source_repos=$(paginated_get "${API}/orgs/${SOURCE_ORG}/repos")
source_count=$(echo "$source_repos" | jq 'length')
echo "   Found $source_count repositories in $SOURCE_ORG"

echo ""
echo "📋 Fetching repositories from TARGET org: $TARGET_ORG"
target_repos=$(paginated_get "${API}/orgs/${TARGET_ORG}/repos")
target_count=$(echo "$target_repos" | jq 'length')
echo "   Found $target_count repositories in $TARGET_ORG"

# Build a lookup set of target repo names for fast comparison.
target_repo_names=$(echo "$target_repos" | jq -r '.[].name')

# ---------------------------------------------------------------------------
# Step 3 & 4 — Transfer repositories that don't exist in target org
# ---------------------------------------------------------------------------
echo ""
echo "🚀 Processing repository migrations..."

while IFS= read -r repo_name; do
  if echo "$target_repo_names" | grep -qx "$repo_name"; then
    echo "⏭️  Skipping '$repo_name' (already exists in $TARGET_ORG)"
    ((SKIPPED++))
  else
    if [[ "$DRY_RUN" == "true" ]]; then
      echo "🔍 [DRY-RUN] Would transfer: $SOURCE_ORG/$repo_name → $TARGET_ORG"
      ((MIGRATED++))
    else
      transfer_body=$(jq -n --arg new_owner "$TARGET_ORG" '{"new_owner": $new_owner}')
      response=$(curl -s -w "\n%{http_code}" \
        -X POST \
        -H "$AUTH_HEADER" \
        -H "$VERSION_HEADER" \
        -H "$ACCEPT_HEADER" \
        -H "Content-Type: application/json" \
        -d "$transfer_body" \
        "${API}/repos/${SOURCE_ORG}/${repo_name}/transfer")

      http_code=$(echo "$response" | tail -n1)
      body=$(echo "$response" | sed '$d')

      if [[ "$http_code" == "202" ]]; then
        echo "✅ Transfer initiated: $SOURCE_ORG/$repo_name → $TARGET_ORG (HTTP 202 — async)"
        ((MIGRATED++))
      else
        echo "❌ Failed to transfer '$repo_name' (HTTP $http_code)"
        echo "   Response: $body"
        ((ERRORS++))
      fi
    fi
  fi
done < <(echo "$source_repos" | jq -r '.[].name')

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
echo ""
echo "📊 ============================================================"
echo "📊 SUMMARY"
echo "📊 ============================================================"
echo "   Source org  : $SOURCE_ORG"
echo "   Target org  : $TARGET_ORG"
if [[ "$DRY_RUN" == "true" ]]; then
  echo "   Mode        : DRY-RUN (no changes were made)"
else
  echo "   Mode        : LIVE"
fi
echo "   Repos migrated : $MIGRATED"
echo "   Repos skipped  : $SKIPPED"
echo "   Errors         : $ERRORS"
echo "📊 ============================================================"
