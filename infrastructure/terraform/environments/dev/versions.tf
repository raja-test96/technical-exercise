terraform {
  required_version = ">= 1.10.0" # S3 native state locking (use_lockfile)

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }

  # Partial configuration: bucket comes from -backend-config (keeps the account ID out of git).
  #   terraform init -backend-config="bucket=<state bucket from bootstrap output>"
  backend "s3" {
    key          = "wiz-exercise/dev/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region
  default_tags {
    tags = {
      Project     = var.project
      Environment = "dev"
      ManagedBy   = "terraform"
      Repository  = "raja-test96/wiz-technical-exercise"
      Purpose     = "wiz-technical-exercise-intentionally-vulnerable-lab"
    }
  }
}
