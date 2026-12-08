output "vpc_id" {
  description = "ID of the dedicated VPC."
  value       = aws_vpc.main.id
}

output "public_subnet_id" {
  description = "ID of the public subnet."
  value       = aws_subnet.public.id
}

output "security_group_id" {
  description = "ID of the DevOps server Security Group."
  value       = aws_security_group.devops_server.id
}

output "instance_id" {
  description = "EC2 instance ID."
  value       = aws_instance.devops_server.id
}

output "ubuntu_ami_id" {
  description = "Resolved Ubuntu 24.04 LTS AMI ID."
  value       = data.aws_ami.ubuntu_24_04.id
}

output "server_public_ip" {
  description = "Public IPv4 address of the DevOps EC2 instance."
  value       = aws_instance.devops_server.public_ip
}

output "server_public_dns" {
  description = "Public DNS hostname of the DevOps EC2 instance."
  value       = aws_instance.devops_server.public_dns
}

output "ssh_command" {
  description = "SSH command to connect to the DevOps server."
  value       = "ssh -i ${var.ssh_private_key_path} ubuntu@${aws_instance.devops_server.public_ip}"
}

output "ssh_tunnel_command" {
  description = "Recommended SSH tunnel forwarding Jenkins (8080), Argo CD (8443), and Grafana (3000) securely over SSH."
  value       = "ssh -i ${var.ssh_private_key_path} -L 8080:127.0.0.1:8080 -L 8443:127.0.0.1:30443 -L 3000:127.0.0.1:30300 ubuntu@${aws_instance.devops_server.public_ip}"
}

output "service_endpoints" {
  description = "Direct service endpoints (accessible only from allowed_cidr when enabled)."
  value = {
    jenkins_url = "http://${aws_instance.devops_server.public_ip}:8080"
    argocd_url  = "https://${aws_instance.devops_server.public_ip}:30443"
    app_dev_url = "http://${aws_instance.devops_server.public_ip}:30080"
    app_qa_url  = "http://${aws_instance.devops_server.public_ip}:30081"
    app_prd_url = "http://${aws_instance.devops_server.public_ip}:30082"
  }
}
