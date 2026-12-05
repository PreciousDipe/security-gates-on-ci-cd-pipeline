#!/usr/bin/env bash

set -euo pipefail

cat > terraform.tfvars <<'EOF'
region      = "us-east-1"
environment = "namespace"

cluster_name       = "eks-microservice-platform"
kubernetes_version = "1.37"
support_type       = "STANDARD"

endpoint_public_access = true
public_access_cidrs    = ["0.0.0.0/0"]

# 3 x t3.medium = 51 pods, 6 vCPU: staging + prod + add-ons, with room for one canary (EC2 On-Demand quota must be >= 6)
node_groups = {
  general = {
    instance_types = ["t3.medium"]
    capacity_type  = "ON_DEMAND"
    ami_type       = "AL2023_x86_64_STANDARD"
    disk_size      = 50
    min_size       = 3
    max_size       = 3
    desired_size   = 3
  }
}

enable_network_policy = true

# GitHub Actions role from the github-oidc layer; never list the identity that creates the cluster
admin_principal_arns = ["arn:aws:iam::970869661367:role/github-actions-security-gates"]

enable_aws_load_balancer_controller  = true
aws_load_balancer_controller_version = "v3.5.0"
EOF

echo "Generated terraform.tfvars for eks:"
cat terraform.tfvars
