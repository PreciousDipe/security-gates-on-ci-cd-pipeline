terraform {
  backend "s3" {
    bucket       = "security-gates-cicd-tfstate"
    key          = "namespace/networking/terraform.tfstate"
    region       = "us-east-1"
    use_lockfile = true
    encrypt      = true
  }
}
