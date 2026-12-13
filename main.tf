data "aws_partition" "current" {}

data "aws_availability_zones" "available" {
  state = "available"

  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

locals {
  azs       = slice(data.aws_availability_zones.available.names, 0, var.az_count)
  partition = data.aws_partition.current.partition

  # /16 VPC -> /20 private subnets (4,091 IPs each, room for many pods with the VPC CNI)
  # and /24 public subnets carved from the top of the range.
  private_subnet_cidrs = [for i in range(var.az_count) : cidrsubnet(var.vpc_cidr, 4, i)]
  public_subnet_cidrs  = [for i in range(var.az_count) : cidrsubnet(var.vpc_cidr, 8, 240 + i)]

  nat_gateway_count = var.single_nat_gateway ? 1 : var.az_count

  tags = merge(var.tags, {
    "terraform-module" = "terraform-aws-eks-baseline"
    "eks-cluster"      = var.name
  })
}

