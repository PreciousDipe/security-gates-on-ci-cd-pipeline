output "vpc_id" {
  description = "ID of the VPC"
  value       = module.networking.vpc_id
}

output "vpc_cidr_block" {
  description = "CIDR block of the VPC"
  value       = module.networking.vpc_cidr_block
}

output "public_subnet_ids" {
  description = "Map of AZ to public subnet ID"
  value       = module.networking.public_subnet_ids
}

output "private_subnet_ids" {
  description = "Map of AZ to private subnet ID"
  value       = module.networking.private_subnet_ids
}

output "public_subnet_cidrs" {
  description = "CIDR blocks of the public subnets"
  value       = var.public_subnet_cidrs
}

output "dns_zone_name" {
  description = "Subdomain the platform uses for app hostnames (null when not configured)"
  value       = var.parent_zone_name == "" ? null : var.dns_zone_name
}

output "dns_zone_id" {
  description = "ID of the existing Route 53 hosted zone the app records are written to"
  value       = one(data.aws_route53_zone.parent[*].zone_id)
}

output "dns_zone_arn" {
  description = "ARN of the existing Route 53 hosted zone the app records are written to"
  value       = one(data.aws_route53_zone.parent[*].arn)
}
