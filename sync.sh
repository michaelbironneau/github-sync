#!/usr/bin/env bash
set -euo pipefail

ISSUES_DIR=".issues"
mkdir -p "$ISSUES_DIR"

echo "Fetching open issues..."

gh issue list --state open --json number,title,body,labels,assignees,createdAt --limit 200 | \
  jq -c '.[]' | \
  while IFS= read -r issue; do
    number=$(echo "$issue" | jq -r '.number')
    title=$(echo "$issue"   | jq -r '.title')
    body=$(echo "$issue"    | jq -r '.body // ""')
    labels=$(echo "$issue"  | jq -r '[.labels[].name] | join(", ")')
    assignees=$(echo "$issue" | jq -r '[.assignees[].login] | join(", ")')
    created=$(echo "$issue" | jq -r '.createdAt')

    file="$ISSUES_DIR/${number}.md"

    cat > "$file" <<EOF
# ${title}

| Field     | Value |
|-----------|-------|
| Issue     | #${number} |
| Created   | ${created} |
| Labels    | ${labels:-—} |
| Assignees | ${assignees:-—} |

---

${body}
EOF

    echo "  Wrote $file"
  done

echo "Done."
