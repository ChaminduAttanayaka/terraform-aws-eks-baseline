provider "aws" {
  region = var.region
}

module "eks" {
  source = "../../"

  name               = var.name
  kubernetes_version = "1.31"
  az_count           = 3
  single_nat_gateway = false

  # Reach the API from your office or VPN only.
  endpoint_public_access = true
  public_access_cidrs    = var.admin_cidrs

  node_group = {
    instance_types = ["t3.large"]
    min_size       = 2
    desired_size   = 3
    max_size       = 6
  }

  fargate_profiles = {
    observability = { namespace = "observability" }
  }

  tags = {
    Environment = "demo"
    Owner       = "platform-team"
  }
}
