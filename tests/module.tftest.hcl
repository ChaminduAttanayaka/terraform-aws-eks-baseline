# Runs against mocked AWS and TLS providers: no AWS account or credentials are used.
# terraform test

mock_provider "aws" {
  mock_data "aws_availability_zones" {
    defaults = {
      names = ["ap-southeast-1a", "ap-southeast-1b", "ap-southeast-1c"]
    }
  }

  mock_data "aws_partition" {
    defaults = {
      partition = "aws"
    }
  }

  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
    }
  }

  mock_data "aws_region" {
    defaults = {
      name = "ap-southeast-1"
    }
  }

  mock_resource "aws_eks_cluster" {
    defaults = {
      arn      = "arn:aws:eks:ap-southeast-1:123456789012:cluster/test"
      endpoint = "https://EXAMPLE.gr7.ap-southeast-1.eks.amazonaws.com"
      identity = [{
        oidc = [{
          issuer = "https://oidc.eks.ap-southeast-1.amazonaws.com/id/EXAMPLE"
        }]
      }]
      certificate_authority = [{
        data = "dGVzdA=="
      }]
    }
  }

  # The AWS provider validates ARN formats even with mocks, so give ARN attributes real shapes.
  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/mock-role"
    }
  }

  mock_resource "aws_kms_key" {
    defaults = {
      arn = "arn:aws:kms:ap-southeast-1:123456789012:key/11111111-2222-3333-4444-555555555555"
    }
  }

  mock_resource "aws_cloudwatch_log_group" {
    defaults = {
      arn = "arn:aws:logs:ap-southeast-1:123456789012:log-group:mock"
    }
  }

  mock_resource "aws_iam_openid_connect_provider" {
    defaults = {
      arn = "arn:aws:iam::123456789012:oidc-provider/oidc.eks.ap-southeast-1.amazonaws.com/id/EXAMPLE"
    }
  }
}

mock_provider "tls" {
  mock_data "tls_certificate" {
    defaults = {
      certificates = [{
        sha1_fingerprint = "9e99a48a9960b14926bb7f3b02e22da2b0ab7280"
      }]
    }
  }
}

variables {
  name = "test"
}

run "secure_defaults" {
  command = apply

  assert {
    condition     = aws_eks_cluster.this.vpc_config[0].endpoint_public_access == false
    error_message = "The API endpoint must be private by default."
  }

  assert {
    condition     = aws_eks_cluster.this.vpc_config[0].endpoint_private_access == true
    error_message = "Private endpoint access must be enabled."
  }

  assert {
    condition     = contains(tolist(aws_eks_cluster.this.encryption_config[0].resources), "secrets")
    error_message = "Kubernetes secrets must be envelope-encrypted with KMS."
  }

  assert {
    condition     = aws_kms_key.this.enable_key_rotation == true
    error_message = "KMS key rotation must be enabled."
  }

  assert {
    condition     = length(aws_subnet.private) == 2 && length(aws_subnet.public) == 2
    error_message = "Expected two private and two public subnets by default."
  }

  assert {
    condition     = aws_subnet.private[0].cidr_block == "10.0.0.0/20" && aws_subnet.private[1].cidr_block == "10.0.16.0/20"
    error_message = "Private subnets should be /20 blocks from the start of the VPC range."
  }

  assert {
    condition     = aws_subnet.public[0].cidr_block == "10.0.240.0/24"
    error_message = "Public subnets should be /24 blocks from the top of the VPC range."
  }

  assert {
    condition     = length(aws_nat_gateway.this) == 1
    error_message = "A single shared NAT gateway is the default."
  }

  assert {
    condition     = length(aws_flow_log.this) == 1
    error_message = "VPC flow logs must be on by default."
  }

  assert {
    condition     = length(aws_eks_fargate_profile.this) == 0 && length(aws_iam_role.fargate) == 0
    error_message = "No Fargate resources should exist when no profiles are requested."
  }

  assert {
    condition     = aws_subnet.private[0].tags["kubernetes.io/role/internal-elb"] == "1"
    error_message = "Private subnets need the internal-elb tag for the AWS Load Balancer Controller."
  }

  assert {
    condition     = length(aws_eks_addon.ebs_csi) == 1 && aws_eks_addon.ebs_csi[0].service_account_role_arn == aws_iam_role.ebs_csi[0].arn
    error_message = "The EBS CSI add-on must use its own IRSA role."
  }
}

run "highly_available_nat_across_three_azs" {
  command = apply

  variables {
    az_count           = 3
    single_nat_gateway = false
  }

  assert {
    condition     = length(aws_nat_gateway.this) == 3
    error_message = "Expected one NAT gateway per Availability Zone."
  }

  assert {
    condition     = length(aws_subnet.private) == 3
    error_message = "Expected three private subnets."
  }
}

run "fargate_profile" {
  command = apply

  variables {
    fargate_profiles = {
      observability = { namespace = "observability" }
    }
  }

  assert {
    condition     = length(aws_eks_fargate_profile.this) == 1 && length(aws_iam_role.fargate) == 1
    error_message = "A Fargate profile and its pod execution role should be created."
  }
}

run "ebs_csi_can_be_disabled" {
  command = apply

  variables {
    enable_ebs_csi_driver = false
  }

  assert {
    condition     = length(aws_eks_addon.ebs_csi) == 0 && length(aws_iam_role.ebs_csi) == 0
    error_message = "No EBS CSI resources should exist when the driver is disabled."
  }
}

run "public_endpoint_needs_allow_list" {
  command = plan

  variables {
    endpoint_public_access = true
    public_access_cidrs    = []
  }

  expect_failures = [aws_eks_cluster.this]
}

run "rejects_world_open_endpoint" {
  command = plan

  variables {
    endpoint_public_access = true
    public_access_cidrs    = ["0.0.0.0/0"]
  }

  expect_failures = [var.public_access_cidrs]
}

run "rejects_single_az" {
  command = plan

  variables {
    az_count = 1
  }

  expect_failures = [var.az_count]
}

run "rejects_bad_node_sizes" {
  command = plan

  variables {
    node_group = {
      min_size     = 3
      desired_size = 1
      max_size     = 2
    }
  }

  expect_failures = [var.node_group]
}
