# terraform-aws-eks-baseline

[![ci](https://github.com/ChaminduAttanayaka/terraform-aws-eks-baseline/actions/workflows/ci.yml/badge.svg)](https://github.com/ChaminduAttanayaka/terraform-aws-eks-baseline/actions/workflows/ci.yml)

A Terraform module that builds a production-style Amazon EKS baseline in one apply: a multi-AZ VPC, a KMS-encrypted EKS cluster with a private API endpoint by default, a managed node group, optional Fargate profiles, IRSA, and the core EKS add-ons.

The module uses plain `aws_*` resources rather than wrapping community modules, so every networking, IAM and encryption decision is visible in the code.

## Architecture

```mermaid
flowchart TB
    subgraph VPC["VPC (default 10.0.0.0/16)"]
      subgraph PUB["Public subnets /24, one per AZ"]
        IGW[Internet gateway]
        NAT[NAT gateway: one shared, or one per AZ]
      end
      subgraph PRIV["Private subnets /20, one per AZ"]
        NG[Managed node group]
        FG[Fargate profiles, optional]
      end
      FL[VPC flow logs] --> CWL[(CloudWatch Logs, KMS encrypted)]
    end
    CP[EKS control plane: private endpoint by default] --> PRIV
    CP --> LOGS[(Control plane logs: api, audit, authenticator)]
    KMS[[KMS key with rotation]] -->|envelope encryption| CP
    KMS --> CWL
    KMS --> LOGS
    CP --> OIDC[IAM OIDC provider for IRSA]
    OIDC --> EBS[EBS CSI driver role]
    CP --> ADD[Add-ons: vpc-cni, kube-proxy, coredns, pod identity agent, EBS CSI]
    NG --> NAT
    NAT --> IGW
```

## Security defaults

| Control | Default |
| --- | --- |
| Kubernetes API endpoint | Private only. Public access needs an explicit CIDR allow list, and `0.0.0.0/0` is rejected. |
| Kubernetes secrets | Envelope encrypted with a customer-managed KMS key, rotation on |
| Control plane logs | `api`, `audit` and `authenticator` sent to an encrypted log group with retention |
| VPC flow logs | On, to an encrypted log group |
| Default security group | Locked down (no rules) |
| Nodes | Private subnets only, SSM access instead of SSH |
| Add-on permissions | EBS CSI driver gets its own IRSA role scoped to its service account |
| Access management | EKS access entries (`API_AND_CONFIG_MAP`), cluster creator gets admin at bootstrap |

## Usage

```hcl
module "eks" {
  source = "github.com/ChaminduAttanayaka/terraform-aws-eks-baseline?ref=main"

  name               = "platform-dev"
  kubernetes_version = "1.31"
  az_count           = 3
  single_nat_gateway = false

  endpoint_public_access = true
  public_access_cidrs    = ["203.0.113.0/24"] # office or VPN range

  node_group = {
    instance_types = ["t3.large"]
    min_size       = 2
    desired_size   = 3
    max_size       = 6
  }

  fargate_profiles = {
    observability = { namespace = "observability" }
  }

  tags = { Environment = "dev" }
}
```

Pin `ref` to a release tag (for example `?ref=v1.0.0`) once one is published, so module upgrades are deliberate.

Then configure `kubectl`:

```bash
$(terraform output -raw kubeconfig_command)
kubectl get nodes
```

A full example is in [`examples/complete`](examples/complete).

## Testing

Every push and pull request runs:

| Check | Tool |
| --- | --- |
| Formatting | `terraform fmt -check` |
| Syntax and types | `terraform validate` for the module and the example |
| Behaviour | `terraform test` with mocked AWS and TLS providers (no AWS account needed) |
| Lint | `tflint` with the AWS ruleset |
| Security | Trivy misconfiguration scan, failing on HIGH and CRITICAL findings |

The tests in [`tests/module.tftest.hcl`](tests/module.tftest.hcl) apply the module against mocked providers and check the security defaults, subnet layout, NAT modes, Fargate and EBS CSI toggles, and that unsafe inputs (an open endpoint, one AZ, bad node sizes) are rejected.

Run them locally:

```bash
terraform init
terraform test
```

Mocked tests prove the module's logic, not AWS behaviour. Apply the example in a sandbox account before using the module for real workloads.

## Cost note

A default apply creates billable resources: the EKS control plane, two `t3.medium` nodes, one NAT gateway and a KMS key. Run `terraform destroy` when you are done experimenting.

## Inputs

| Name | Description | Type | Default |
| --- | --- | --- | --- |
| `name` | Name of the EKS cluster. Also used as a prefix for the VPC, IAM roles and other resources. | `string` | n/a (required) |
| `kubernetes_version` | Kubernetes version for the EKS control plane. | `string` | `"1.31"` |
| `vpc_cidr` | CIDR block for the VPC. Public and private subnets are carved from it automatically. | `string` | `"10.0.0.0/16"` |
| `az_count` | Number of Availability Zones to spread subnets and nodes across. | `number` | `2` |
| `single_nat_gateway` | Use one shared NAT gateway (cheaper) instead of one per Availability Zone (highly available). | `bool` | `true` |
| `endpoint_public_access` | Expose the Kubernetes API endpoint publicly. When true, restrict it with public_access_cidrs. | `bool` | `false` |
| `public_access_cidrs` | CIDR blocks allowed to reach the public API endpoint. Required when endpoint_public_access is true. | `list(string)` | `[]` |
| `cluster_log_types` | Control plane log types to send to CloudWatch Logs. | `list(string)` | `["api", "audit", "authenticator"]` |
| `log_retention_days` | Retention in days for the control plane and VPC flow log groups. | `number` | `30` |
| `enable_flow_logs` | Send VPC flow logs to CloudWatch Logs. | `bool` | `true` |
| `node_group` | Settings for the managed node group. | `object` | `{}` |
| `fargate_profiles` | Fargate profiles to create, keyed by profile name. Pods in the namespace (and matching labels) run on Fargate. | `map(object)` | `{}` |
| `enable_ebs_csi_driver` | Install the Amazon EBS CSI driver add-on with its own IRSA role. | `bool` | `true` |
| `tags` | Tags applied to every resource. | `map(string)` | `{}` |

## Outputs

| Name | Description |
| --- | --- |
| `cluster_name` | Name of the EKS cluster. |
| `cluster_arn` | ARN of the EKS cluster. |
| `cluster_endpoint` | Endpoint of the Kubernetes API server. |
| `cluster_certificate_authority_data` | Base64-encoded certificate authority data for the cluster. |
| `cluster_security_group_id` | Security group EKS created for the control plane and managed nodes. |
| `oidc_provider_arn` | ARN of the IAM OIDC provider, for creating more IRSA roles. |
| `oidc_issuer_url` | OIDC issuer URL of the cluster. |
| `vpc_id` | ID of the VPC. |
| `private_subnet_ids` | IDs of the private subnets (nodes, pods and internal load balancers). |
| `public_subnet_ids` | IDs of the public subnets (NAT gateways and internet-facing load balancers). |
| `node_role_arn` | ARN of the IAM role used by the managed node group. |
| `kms_key_arn` | ARN of the KMS key used for secrets and log encryption. |
| `kubeconfig_command` | Command that writes a kubeconfig entry for this cluster. |

## License

[MIT](LICENSE)
