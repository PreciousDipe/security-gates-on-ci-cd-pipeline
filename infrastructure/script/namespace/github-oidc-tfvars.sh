#!/usr/bin/env bash

set -euo pipefail

cat > terraform.tfvars <<'EOF'
region      = "us-east-1"
environment = "namespace"

github_repository    = "PreciousDipe/security-gates-on-ci-cd-pipeline"
github_owner_id      = 45766007
github_repository_id = 1481200841
github_environments  = ["staging", "production"]
github_branches      = ["production", "staging"]
role_name            = "github-actions-security-gates"
create_oidc_provider = false
EOF

echo "Generated terraform.tfvars for github-oidc:"
cat terraform.tfvars
