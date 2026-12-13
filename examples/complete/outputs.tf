output "cluster_name" {
  description = "Name of the EKS cluster."
  value       = module.eks.cluster_name
}

output "kubeconfig_command" {
  description = "Run this to configure kubectl."
  value       = module.eks.kubeconfig_command
}
