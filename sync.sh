#!/usr/bin/env bash
set -euo pipefail

STATUSES=("Backlog" "Ready")
ISSUES_DIR=".issues"
mkdir -p "$ISSUES_DIR"
rm ${ISSUES_DIR}/*

# ── Auto-detect current repo ──────────────────────────────────────────────────
REPO=$(gh repo view --json nameWithOwner -q .nameWithOwner)
OWNER=$(echo "$REPO" | cut -d'/' -f1)
REPO_NAME=$(echo "$REPO" | cut -d'/' -f2)
echo "Repo: ${OWNER}/${REPO_NAME}"

# ── Build jq status filter regex ─────────────────────────────────────────────
joined=$(IFS='|'; echo "${STATUSES[*]}")
STATUS_FILTER="^(${joined})$"

# ── Query: discover all projects linked to this repo ─────────────────────────
PROJECTS_QUERY='
query($owner: String!, $repo: String!) {
  repository(owner: $owner, name: $repo) {
    projectsV2(first: 20) {
      nodes {
        number
        title
        owner {
          ... on Organization { login }
          ... on User         { login }
        }
      }
    }
  }
}'

# ── Query: paginate items within a single project ────────────────────────────
ITEMS_QUERY='
query($login: String!, $number: Int!, $cursor: String!) {
  repositoryOwner(login: $login) {
    ... on ProjectV2Owner {
      projectV2(number: $number) {
        items(first: 100, after: $cursor) {
          pageInfo { hasNextPage endCursor }
          nodes {
            status: fieldValueByName(name: "Status") {
              ... on ProjectV2ItemFieldSingleSelectValue { name }
            }
            content {
              ... on Issue {
                number title body createdAt state
                repository { nameWithOwner }
                labels(first:    20) { nodes { name  } }
                assignees(first: 20) { nodes { login } }
              }
            }
          }
        }
      }
    }
  }
}'

# Same query but without the cursor argument (first page)
ITEMS_QUERY_FIRST='
query($login: String!, $number: Int!) {
  repositoryOwner(login: $login) {
    ... on ProjectV2Owner {
      projectV2(number: $number) {
        items(first: 100) {
          pageInfo { hasNextPage endCursor }
          nodes {
            status: fieldValueByName(name: "Status") {
              ... on ProjectV2ItemFieldSingleSelectValue { name }
            }
            content {
              ... on Issue {
                number title body createdAt state
                repository { nameWithOwner }
                labels(first:    20) { nodes { name  } }
                assignees(first: 20) { nodes { login } }
              }
            }
          }
        }
      }
    }
  }
}'

# ── Process items from one API response ──────────────────────────────────────
process_items() {
  local response="$1"
  echo "$response" | jq -c \
    --arg filter "$STATUS_FILTER" \
    --arg repo   "${OWNER}/${REPO_NAME}" '
    .data.repositoryOwner.projectV2.items.nodes[]
    | select(
        .content.number != null and
        .content.state  == "OPEN" and
        .content.repository.nameWithOwner == $repo and
        (.status.name // "" | test($filter))
      )
    | .content + { status: .status.name }
  ' | while IFS= read -r issue; do
    local number title body status labels assignees created file
    number=$(echo "$issue"    | jq -r '.number')
    title=$(echo "$issue"     | jq -r '.title')
    body=$(echo "$issue"      | jq -r '.body // ""')
    status=$(echo "$issue"    | jq -r '.status')
    labels=$(echo "$issue"    | jq -r '[.labels.nodes[].name]     | join(", ")')
    assignees=$(echo "$issue" | jq -r '[.assignees.nodes[].login] | join(", ")')
    created=$(echo "$issue"   | jq -r '.createdAt')
    file="${ISSUES_DIR}/${number}.md"

    cat > "$file" <<EOF
# ${title}

| Field     | Value |
|-----------|-------|
| Issue     | #${number} |
| Status    | ${status} |
| Created   | ${created} |
| Labels    | ${labels:-—} |
| Assignees | ${assignees:-—} |

---

${body}
EOF
    echo "    Wrote ${file}  [${status}]"
    (( TOTAL++ )) || true
  done
}

# ── Main ──────────────────────────────────────────────────────────────────────
echo "Discovering linked projects..."
projects=$(gh api graphql \
  -f query="$PROJECTS_QUERY" \
  -f owner="$OWNER" \
  -f repo="$REPO_NAME" \
  | jq '.data.repository.projectsV2.nodes')

project_count=$(echo "$projects" | jq 'length')
echo "Found ${project_count} project(s)"

TOTAL=0

for i in $(seq 0 $(( project_count - 1 ))); do
  proj=$(echo "$projects" | jq -c ".[$i]")
  proj_num=$(echo "$proj"   | jq -r '.number')
  proj_title=$(echo "$proj" | jq -r '.title')
  proj_owner=$(echo "$proj" | jq -r '.owner.login')

  echo "  Scanning: \"${proj_title}\" (#${proj_num}, owner: ${proj_owner})"

  # First page — no cursor
  response=$(gh api graphql \
    -f query="$ITEMS_QUERY_FIRST" \
    -f login="$proj_owner" \
    -F number="$proj_num")
  process_items "$response"

  # Subsequent pages
  while [[ $(echo "$response" | jq -r '.data.repositoryOwner.projectV2.items.pageInfo.hasNextPage') == "true" ]]; do
    cursor=$(echo "$response" | jq -r '.data.repositoryOwner.projectV2.items.pageInfo.endCursor')
    response=$(gh api graphql \
      -f query="$ITEMS_QUERY" \
      -f login="$proj_owner" \
      -F number="$proj_num" \
      -f cursor="$cursor")
    process_items "$response"
  done
done

echo "Done — ${TOTAL} issue(s) written to ${ISSUES_DIR}/"
