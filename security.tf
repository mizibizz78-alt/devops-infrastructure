resource "aws_key_pair" "devops" {
  key_name   = "${local.name_prefix}-key"
  public_key = trimspace(file(pathexpand(var.ssh_public_key_path)))

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-key"
  })
}

resource "aws_security_group" "devops_server" {
  name        = "${local.name_prefix}-sg"
  description = "Least-privilege security group for the DevOps EC2 server (restricted to allowed_cidr)"
  vpc_id      = aws_vpc.main.id

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-sg"
  })
}

# SSH access restricted strictly to the operator's IP
resource "aws_vpc_security_group_ingress_rule" "ssh" {
  security_group_id = aws_security_group.devops_server.id
  description       = "SSH access from operator public IP"
  cidr_ipv4         = var.allowed_cidr
  from_port         = 22
  to_port           = 22
  ip_protocol       = "tcp"
}

# Jenkins Web UI (optional direct access; SSH tunnel is preferred when disabled)
resource "aws_vpc_security_group_ingress_rule" "jenkins" {
  count             = var.enable_direct_jenkins_access ? 1 : 0
  security_group_id = aws_security_group.devops_server.id
  description       = "Jenkins UI access from operator public IP"
  cidr_ipv4         = var.allowed_cidr
  from_port         = 8080
  to_port           = 8080
  ip_protocol       = "tcp"
}

# Argo CD HTTPS NodePort (optional direct access; SSH tunnel is preferred when disabled)
resource "aws_vpc_security_group_ingress_rule" "argocd" {
  count             = var.enable_direct_argocd_access ? 1 : 0
  security_group_id = aws_security_group.devops_server.id
  description       = "Argo CD HTTPS UI access from operator public IP"
  cidr_ipv4         = var.allowed_cidr
  from_port         = 30443
  to_port           = 30443
  ip_protocol       = "tcp"
}

# Application NodePorts: DEV (30080), QA (30081), PRD (30082)
resource "aws_vpc_security_group_ingress_rule" "app_nodeports" {
  security_group_id = aws_security_group.devops_server.id
  description       = "Application DEV/QA/PRD NodePort access from operator public IP"
  cidr_ipv4         = var.allowed_cidr
  from_port         = 30080
  to_port           = 30082
  ip_protocol       = "tcp"
}

# Optional HTTP/HTTPS Ingress access (k3s Traefik) restricted to operator IP
resource "aws_vpc_security_group_ingress_rule" "http" {
  security_group_id = aws_security_group.devops_server.id
  description       = "HTTP Ingress access from operator public IP"
  cidr_ipv4         = var.allowed_cidr
  from_port         = 80
  to_port           = 80
  ip_protocol       = "tcp"
}

resource "aws_vpc_security_group_ingress_rule" "https" {
  security_group_id = aws_security_group.devops_server.id
  description       = "HTTPS Ingress access from operator public IP"
  cidr_ipv4         = var.allowed_cidr
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"
}

# Optional Grafana NodePort access
resource "aws_vpc_security_group_ingress_rule" "grafana" {
  count             = var.enable_direct_monitoring_access ? 1 : 0
  security_group_id = aws_security_group.devops_server.id
  description       = "Grafana UI access from operator public IP"
  cidr_ipv4         = var.allowed_cidr
  from_port         = 30300
  to_port           = 30300
  ip_protocol       = "tcp"
}

# Outbound internet access for OS packages, container images, GitHub, and Docker Hub
resource "aws_vpc_security_group_egress_rule" "all_outbound" {
  security_group_id = aws_security_group.devops_server.id
  description       = "Allow all outbound IPv4 traffic for package updates, GitHub, and Docker Hub"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}

# Least-privilege IAM Role for the EC2 instance (supports AWS SSM Session Manager + read-only self-tags)
data "aws_iam_policy_document" "ec2_assume_role" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "ec2_role" {
  name               = "${local.name_prefix}-ec2-role"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume_role.json
  description        = "Least-privilege IAM role for the DevOps EC2 instance"

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-ec2-role"
  })
}

resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.ec2_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

data "aws_iam_policy_document" "ec2_least_privilege" {
  statement {
    sid       = "ReadOwnInstanceMetadataTags"
    effect    = "Allow"
    actions   = ["ec2:DescribeTags"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "ec2_least_privilege" {
  name   = "${local.name_prefix}-ec2-least-privilege"
  role   = aws_iam_role.ec2_role.id
  policy = data.aws_iam_policy_document.ec2_least_privilege.json
}

resource "aws_iam_instance_profile" "ec2_profile" {
  name = "${local.name_prefix}-ec2-profile"
  role = aws_iam_role.ec2_role.name

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-ec2-profile"
  })
}
