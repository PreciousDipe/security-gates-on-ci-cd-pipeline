variable "region" {
  description = "AWS region to deploy into"
  type        = string
  default     = "us-east-1"
}

variable "environment" {
  description = "Environment name. The cluster VPC is shared by all environments"
  type        = string
  default     = "namespace"
  validation {
    condition     = var.environment == "namespace"
    error_message = "environment must be namespace for the cluster networking layer."
  }
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC"
  type        = string
}

variable "az_count" {
  description = "Number of availability zones to spread subnets across"
  type        = number
  default     = 2
}

variable "public_subnet_cidrs" {
  description = "CIDR blocks for public subnets (load balancers, NAT), one per AZ"
  type        = list(string)
}

variable "private_subnet_cidrs" {
  description = "CIDR blocks for private subnets (nodes and pod IPs), one per AZ"
  type        = list(string)
}

variable "enable_nat_gateway" {
  description = "Whether to provision a NAT Gateway for private subnet egress (required: nodes pull images through it)"
  type        = bool
  default     = true
}

variable "parent_zone_name" {
  description = "Existing public Route 53 hosted zone of the root domain, e.g. example.com (empty = no DNS)"
  type        = string
  default     = ""
}

variable "dns_zone_name" {
  description = "Subdomain inside parent_zone_name for the platform; apps get <namespace>.<dns_zone_name>"
  type        = string
  default     = ""
}

variable "name_prefix" {
  description = "Prefix for resource names, e.g. platform-project-vpc"
  type        = string
  default     = "platform-project"
}
