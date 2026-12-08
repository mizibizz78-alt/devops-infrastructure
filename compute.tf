data "aws_ami" "ubuntu_24_04" {
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
}

resource "aws_instance" "devops_server" {
  ami                         = data.aws_ami.ubuntu_24_04.id
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.public.id
  vpc_security_group_ids      = [aws_security_group.devops_server.id]
  key_name                    = aws_key_pair.devops.key_name
  iam_instance_profile        = aws_iam_instance_profile.ec2_profile.name
  associate_public_ip_address = true

  # Enforce IMDSv2 and restrict metadata hop limit to 1 so containers cannot query host IMDS
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
    instance_metadata_tags      = "enabled"
  }

  root_block_device {
    volume_size           = var.root_volume_size_gb
    volume_type           = "gp3"
    encrypted             = true
    delete_on_termination = true

    tags = merge(local.common_tags, {
      Name = "${local.name_prefix}-root-ebs"
    })
  }

  # Zero credentials are passed in User Data; only non-sensitive version pins.
  # scripts/bootstrap.sh remains valid standalone bash with default fallbacks.
  user_data = <<-EOF
    #!/usr/bin/env bash
    export K3S_VERSION="${var.k3s_version}"
    export HELM_VERSION="${var.helm_version}"
    export ARGOCD_VERSION="${var.argocd_version}"
    ${file("${path.module}/scripts/bootstrap.sh")}
  EOF

  user_data_replace_on_change = false

  # Prevent accidental EC2 replacement when the instance is stopped (AWS clears
  # associate_public_ip_address while stopped), when Canonical publishes a newer
  # Ubuntu 24.04 AMI, or when bootstrap.sh is updated post-provisioning.
  lifecycle {
    ignore_changes = [
      ami,
      associate_public_ip_address,
      user_data,
    ]
  }

  tags = merge(local.common_tags, {
    Name = "${local.name_prefix}-server"
    Role = "ci-cd-k3s-host"
  })
}
