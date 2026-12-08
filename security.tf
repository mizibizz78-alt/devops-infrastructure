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

# Optional HTTP/HTTPS Ingress access (k3s Traefik) restricted to operator IP (disabled by default)
resource "aws_vpc_security_group_ingress_rule" "http" {
  count             = var.enable_direct_ingress_access ? 1 : 0
  security_group_id = aws_security_group.devops_server.id
  description       = "HTTP Ingress access from operator public IP"
  cidr_ipv4         = var.allowed_cidr
  from_port         = 80
  to_port           = 80
  ip_protocol       = "tcp"
}

resource "aws_vpc_security_group_ingress_rule" "https" {
  count             = var.enable_direct_ingress_access ? 1 : 0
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

# Scoped outbound egress rules (HTTPS, HTTP apt mirrors, DNS, NTP) rather than unrestricted all-ports egress.
# Destination 0.0.0.0/0 is required because Ubuntu apt, GitHub, Docker Hub, and Helm CDNs use dynamic IP ranges.
resource "aws_vpc_security_group_egress_rule" "https_outbound" {
  security_group_id = aws_security_group.devops_server.id
  description       = "Allow outbound HTTPS (443) for package registries, GitHub, Docker Hub, and AWS APIs"
  # trivy:ignore:AWS-0104
  cidr_ipv4   = "0.0.0.0/0"
  from_port   = 443
  to_port     = 443
  ip_protocol = "tcp"
}

resource "aws_vpc_security_group_egress_rule" "http_outbound" {
  security_group_id = aws_security_group.devops_server.id
  description       = "Allow outbound HTTP (80) for Ubuntu/Debian APT repositories"
  # trivy:ignore:AWS-0104
  cidr_ipv4   = "0.0.0.0/0"
  from_port   = 80
  to_port     = 80
  ip_protocol = "tcp"
}

resource "aws_vpc_security_group_egress_rule" "dns_udp_outbound" {
  security_group_id = aws_security_group.devops_server.id
  description       = "Allow outbound DNS (UDP 53)"
  # trivy:ignore:AWS-0104
  cidr_ipv4   = "0.0.0.0/0"
  from_port   = 53
  to_port     = 53
  ip_protocol = "udp"
}

resource "aws_vpc_security_group_egress_rule" "dns_tcp_outbound" {
  security_group_id = aws_security_group.devops_server.id
  description       = "Allow outbound DNS (TCP 53)"
  # trivy:ignore:AWS-0104
  cidr_ipv4   = "0.0.0.0/0"
  from_port   = 53
  to_port     = 53
  ip_protocol = "tcp"
}

resource "aws_vpc_security_group_egress_rule" "ntp_outbound" {
  security_group_id = aws_security_group.devops_server.id
  description       = "Allow outbound NTP (UDP 123) for clock synchronization"
  # trivy:ignore:AWS-0104
  cidr_ipv4   = "0.0.0.0/0"
  from_port   = 123
  to_port     = 123
  ip_protocol = "udp"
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
