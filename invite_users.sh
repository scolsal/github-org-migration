#!/usr/bin/env bash
# =============================================================================
# invite_users.sh — Invite users and replicate teams from one GitHub org
#                   to another GitHub organization.
#
# Usage:
#   ./invite_users.sh
#
# Configuration (edit the variables below or export them before running):
#   SOURCE_ORG  — origin organization name
#   TARGET_ORG  — destination organization name
#   TOKEN       — GitHub Personal Access Token (scopes: admin:org)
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

# Perform a POST/PUT request and return the HTTP status code.
# Usage: api_request <method> <url> <json_body>
api_request() {
  local method="$1"
  local url="$2"
  local body="$3"

  local http_code
  http_code=$(curl -s -o /dev/null -w "%{http_code}" \
    -X "$method" \
    -H "$AUTH_HEADER" \
    -H "$VERSION_HEADER" \
    -H "$ACCEPT_HEADER" \
    -H "Content-Type: application/json" \
    -d "$body" \
    "$url")

  echo "$http_code"
}

# ---------------------------------------------------------------------------
# Counters
# ---------------------------------------------------------------------------
INVITED=0
SKIPPED=0
TEAMS_CREATED=0
MEMBERS_ASSIGNED=0

# ---------------------------------------------------------------------------
# Step 1 & 2 — Fetch members of both orgs
# ---------------------------------------------------------------------------
echo ""
echo "📋 Fetching members of SOURCE org: $SOURCE_ORG"
source_members=$(paginated_get "${API}/orgs/${SOURCE_ORG}/members")
source_count=$(echo "$source_members" | jq 'length')
echo "   Found $source_count members in $SOURCE_ORG"

echo ""
echo "📋 Fetching members of TARGET org: $TARGET_ORG"
target_members=$(paginated_get "${API}/orgs/${TARGET_ORG}/members")
target_count=$(echo "$target_members" | jq 'length')
echo "   Found $target_count members in $TARGET_ORG"

# Build a lookup set of target member logins for fast comparison.
target_logins=$(echo "$target_members" | jq -r '.[].login')

# ---------------------------------------------------------------------------
# Step 3 & 4 — Invite missing users
# ---------------------------------------------------------------------------
echo ""
echo "🚀 Processing user invitations..."

while IFS= read -r login; do
  if echo "$target_logins" | grep -qx "$login"; then
    echo "⏭️  Skipping $login (already in $TARGET_ORG)"
    ((SKIPPED++))
  else
    if [[ "$DRY_RUN" == "true" ]]; then
      echo "🔍 [DRY-RUN] Would invite: $login"
      ((INVITED++))
    else
      invitation_body=$(jq -n --arg login "$login" '{"invitee_id": null, "login": $login, "role": "direct_member"}')
      http_code=$(api_request "POST" "${API}/orgs/${TARGET_ORG}/invitations" "$invitation_body")
      if [[ "$http_code" == "201" ]]; then
        echo "✅ Invited $login to $TARGET_ORG"
        ((INVITED++))
      else
        echo "❌ Failed to invite $login (HTTP $http_code)"
      fi
    fi
  fi
done < <(echo "$source_members" | jq -r '.[].login')

# ---------------------------------------------------------------------------
# Step 5 — Fetch teams from source org
# ---------------------------------------------------------------------------
echo ""
echo "📋 Fetching teams from SOURCE org: $SOURCE_ORG"
source_teams=$(paginated_get "${API}/orgs/${SOURCE_ORG}/teams")
source_teams_count=$(echo "$source_teams" | jq 'length')
echo "   Found $source_teams_count teams in $SOURCE_ORG"

# ---------------------------------------------------------------------------
# Step 6 & 7 & 8 — Create teams in target org and assign members
# ---------------------------------------------------------------------------
echo ""
echo "🚀 Processing teams..."

while IFS= read -r team_json; do
  team_name=$(echo "$team_json" | jq -r '.name')
  team_slug=$(echo "$team_json" | jq -r '.slug')
  team_desc=$(echo "$team_json" | jq -r '.description // ""')
  team_privacy=$(echo "$team_json" | jq -r '.privacy')

  echo ""
  echo "📋 Team: $team_name (slug: $team_slug)"

  # Check if team already exists in target org
  check_code=$(curl -s -o /dev/null -w "%{http_code}" \
    -H "$AUTH_HEADER" \
    -H "$VERSION_HEADER" \
    -H "$ACCEPT_HEADER" \
    "${API}/orgs/${TARGET_ORG}/teams/${team_slug}")

  if [[ "$check_code" == "200" ]]; then
    echo "⏭️  Team '$team_name' already exists in $TARGET_ORG, skipping creation"
  else
    if [[ "$DRY_RUN" == "true" ]]; then
      echo "🔍 [DRY-RUN] Would create team: $team_name"
      ((TEAMS_CREATED++))
    else
      create_body=$(jq -n \
        --arg name "$team_name" \
        --arg description "$team_desc" \
        --arg privacy "$team_privacy" \
        '{"name": $name, "description": $description, "privacy": $privacy}')
      http_code=$(api_request "POST" "${API}/orgs/${TARGET_ORG}/teams" "$create_body")
      if [[ "$http_code" == "201" ]]; then
        echo "✅ Created team '$team_name' in $TARGET_ORG"
        ((TEAMS_CREATED++))
      else
        echo "❌ Failed to create team '$team_name' (HTTP $http_code)"
      fi
    fi
  fi

  # Fetch members of this team in source org
  echo "   Fetching members of team '$team_name' in $SOURCE_ORG..."
  team_members=$(paginated_get "${API}/orgs/${SOURCE_ORG}/teams/${team_slug}/members")
  team_members_count=$(echo "$team_members" | jq 'length')
  echo "   Found $team_members_count members in team '$team_name'"

  # Assign each member to the team in target org
  while IFS= read -r member_login; do
    if [[ "$DRY_RUN" == "true" ]]; then
      echo "🔍 [DRY-RUN] Would add '$member_login' to team '$team_name' in $TARGET_ORG"
      ((MEMBERS_ASSIGNED++))
    else
      http_code=$(api_request "PUT" \
        "${API}/orgs/${TARGET_ORG}/teams/${team_slug}/memberships/${member_login}" \
        '{"role": "member"}')
      if [[ "$http_code" == "200" ]]; then
        echo "✅ Added '$member_login' to team '$team_name' in $TARGET_ORG"
        ((MEMBERS_ASSIGNED++))
      else
        echo "❌ Failed to add '$member_login' to team '$team_name' (HTTP $http_code)"
      fi
    fi
  done < <(echo "$team_members" | jq -r '.[].login')

done < <(echo "$source_teams" | jq -c '.[]')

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
echo "   Users invited    : $INVITED"
echo "   Users skipped    : $SKIPPED"
echo "   Teams created    : $TEAMS_CREATED"
echo "   Members assigned : $MEMBERS_ASSIGNED"
echo "📊 ============================================================"
