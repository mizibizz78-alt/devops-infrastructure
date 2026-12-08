variable "aws_region" {
  description = "AWS region where the DevOps infrastructure will be provisioned."
  type        = string
  default     = "eu-north-1"
}

variable "project_name" {
  description = "Project identifier used for resource naming and tagging."
  type        = string
  default     = "devops-e2e"

  validation {
    condition     = can(regex("^[a-z0-9-]+$", var.project_name))
    error_message = "project_name must contain only lowercase alphanumeric characters and hyphens."
  }
}

variable "environment" {
  description = "Infrastructure environment tag (e.g., lab, dev, prod)."
  type        = string
  default     = "lab"
}

variable "owner" {
  description = "Owner name or handle applied to AWS resource tags."
  type        = string
  default     = "devops-student"
}

variable "vpc_cidr" {
  description = "CIDR block for the dedicated VPC."
  type        = string
  default     = "10.20.0.0/16"

  validation {
    condition     = can(cidrhost(var.vpc_cidr, 0))
    error_message = "vpc_cidr must be a valid IPv4 CIDR block."
  }
}

variable "public_subnet_cidr" {
  description = "CIDR block for the public subnet."
  type        = string
  default     = "10.20.1.0/24"

  validation {
    condition     = can(cidrhost(var.public_subnet_cidr, 0))
    error_message = "public_subnet_cidr must be a valid IPv4 CIDR block."
  }
}

variable "availability_zone" {
  description = "Optional AWS Availability Zone for the public subnet. Defaults to the first available AZ in the region."
  type        = string
  default     = ""
}

variable "allowed_cidr" {
  description = "Your public IP address in /32 CIDR notation (e.g., 203.0.113.10/32). Never use 0.0.0.0/0."
  type        = string

  validation {
    condition     = can(cidrhost(var.allowed_cidr, 0)) && endswith(var.allowed_cidr, "/32") && var.allowed_cidr != "0.0.0.0/0"
    error_message = "allowed_cidr must be a single-host IPv4 /32 CIDR block (e.g. <YOUR_PUBLIC_IP>/32) and never 0.0.0.0/0."
  }
}

variable "instance_type" {
  description = "EC2 instance type for the DevOps server (AWS Free Plan eligible default: m7i-flex.large — 2 vCPU, 8 GiB RAM, x86_64)."
  type        = string
  default     = "m7i-flex.large"
}

variable "root_volume_size_gb" {
  description = "Size of the encrypted gp3 EBS root volume in GB (minimum 40 GB)."
  type        = number
  default     = 40

  validation {
    condition     = var.root_volume_size_gb >= 40 && var.root_volume_size_gb <= 500
    error_message = "root_volume_size_gb must be between 40 and 500 GB."
  }
}

variable "ssh_public_key_path" {
  description = "Local path to your SSH public key file (e.g., ~/.ssh/devops-e2e.pub). Generate locally with ssh-keygen."
  type        = string
  default     = "~/.ssh/devops-e2e.pub"
}

variable "ssh_private_key_path" {
  description = "Local path to the matching SSH private key (used only in informational SSH output commands; never read or uploaded)."
  type        = string
  default     = "~/.ssh/devops-e2e"
}

variable "enable_direct_jenkins_access" {
  description = "Allow direct inbound access to Jenkins port 8080 from allowed_cidr. Recommended false (access exclusively via SSH tunnel / open-lab.ps1)."
  type        = bool
  default     = false
}

variable "enable_direct_argocd_access" {
  description = "Allow direct inbound access to Argo CD HTTPS NodePort 30443 from allowed_cidr. Recommended false (access exclusively via SSH tunnel / open-lab.ps1)."
  type        = bool
  default     = false
}

variable "enable_direct_monitoring_access" {
  description = "Allow direct inbound access to Grafana NodePort 30300 from allowed_cidr. Recommended false (access exclusively via SSH tunnel / open-lab.ps1)."
  type        = bool
  default     = false
}

variable "enable_direct_ingress_access" {
  description = "Allow direct inbound HTTP/HTTPS (80/443) Ingress traffic from allowed_cidr. Recommended false unless an Ingress controller is explicitly exposed."
  type        = bool
  default     = false
}

variable "k3s_version" {
  description = "Pinned k3s release version installed during server bootstrap."
  type        = string
  default     = "v1.31.4+k3s1"
}

variable "helm_version" {
  description = "Pinned Helm v3 version installed during server bootstrap."
  type        = string
  default     = "v3.16.4"
}

variable "argocd_version" {
  description = "Pinned Argo CD version installed on k3s during server bootstrap."
  type        = string
  default     = "v2.13.3"
}

variable "extra_tags" {
  description = "Additional tags to merge onto all supported AWS resources."
  type        = map(string)
  default     = {}
}
