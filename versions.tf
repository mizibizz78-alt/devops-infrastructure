terraform {
  required_version = ">= 1.9.0, < 2.0.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.80"
    }
  }

  # For team / production usage, migrate state to an encrypted S3 bucket with native locking.
  # Keep local state out of Git (enforced by .gitignore).
  # backend "s3" {
  #   bucket       = "your-terraform-state-bucket"
  #   key          = "devops-project/terraform.tfstate"
  #   region       = "eu-north-1"
  #   encrypt      = true
  #   use_lockfile = true
  # }
}
