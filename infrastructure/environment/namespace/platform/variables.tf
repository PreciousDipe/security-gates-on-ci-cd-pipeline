variable "region" {
  description = "AWS region to deploy into"
  type        = string
  default     = "us-east-1"
}

variable "environment" {
  description = "Environment name of this layer (the namespaces themselves come from var.environments)"
  type        = string
  default     = "namespace"
  validation {
    condition     = var.environment == "namespace"
    error_message = "environment must be namespace for the platform layer."
  }
}

variable "state_bucket" {
  description = "S3 bucket holding the Terraform state files (used to read upstream layers)"
  type        = string
  default     = "security-gates-cicd-tfstate"
}

variable "environments" {
  description = "Environment namespaces with their resource quotas and container defaults"
  type = map(object({
    resource_quota  = map(string)
    default_request = optional(map(string), { cpu = "100m", memory = "128Mi" })
    default_limit   = optional(map(string), { cpu = "500m", memory = "512Mi" })
  }))
}

variable "pod_security_level" {
  description = "Pod Security Admission level enforced in environment namespaces"
  type        = string
  default     = "baseline"
}

variable "isolate_namespaces" {
  description = "Block traffic between environment namespaces with a NetworkPolicy"
  type        = bool
  default     = true
}

variable "acme_email" {
  description = "Email registered with Let's Encrypt (certificate expiry notices)"
  type        = string
  default     = ""
}
