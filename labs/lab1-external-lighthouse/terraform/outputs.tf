output "lighthouse1_public_ip" {
  description = "Lighthouse1 public IP (SSH and Nebula)"
  value       = aws_eip.lighthouse1.public_ip
}

output "opsbox1_public_ip" {
  description = "OpsBox1 public IP (SSH and Nebula) - operator entry point"
  value       = aws_eip.opsbox1.public_ip
}

output "relay_public_ip" {
  description = "Relay public IP (SSH)"
  value       = aws_eip.relay.public_ip
}

output "isolated1_public_ip" {
  description = "Isolated1 public IP (SSH)"
  value       = aws_instance.isolated1.public_ip
}

output "isolated2_public_ip" {
  description = "Isolated2 public IP (SSH)"
  value       = aws_instance.isolated2.public_ip
}

output "secret1_public_ip" {
  description = "Secret1 public IP (SSH only)"
  value       = aws_instance.secret1.public_ip
}

output "ssh_commands" {
  description = "SSH commands for each host"
  value = <<-EOF
  
  # SSH to each host:
  ssh -i ${var.ssh_private_key_path} ubuntu@${aws_eip.lighthouse1.public_ip}  # lighthouse1
  ssh -i ${var.ssh_private_key_path} ubuntu@${aws_eip.opsbox1.public_ip}  # opsbox1 (operator entry)
  ssh -i ${var.ssh_private_key_path} ubuntu@${aws_eip.relay.public_ip}        # relay
  ssh -i ${var.ssh_private_key_path} ubuntu@${aws_instance.isolated1.public_ip}  # isolated1
  ssh -i ${var.ssh_private_key_path} ubuntu@${aws_instance.isolated2.public_ip}  # isolated2
  ssh -i ${var.ssh_private_key_path} ubuntu@${aws_instance.secret1.public_ip}    # secret1
  
  EOF
}

output "nebula_ips" {
  description = "Nebula overlay IP assignments"
  value = <<-EOF
  
  Nebula Overlay Network: 10.50.10.0/24
  
  lighthouse1: 10.50.10.5
  opsbox1:     10.50.10.6 (operator entry - has TUN!)
  relay:       10.50.10.10
  isolated1:   10.50.10.20
  isolated2:   10.50.10.21
  secret1:     192.168.100.30 (via unsafe_routes through isolated1)
  
  EOF
}

output "demo_commands" {
  description = "Demo commands to prove Nebula works"
  value = <<-EOF
  
  ============================================================
  DEMO: Reaching SECRET1 via Nebula (after Ansible completes)
  ============================================================
  
  # 1. SSH to isolated1
  ssh -i ${var.ssh_private_key_path} ubuntu@${aws_instance.isolated1.public_ip}
  
  # 2. From isolated1, reach secret1 via Nebula unsafe_routes
  curl http://192.168.100.30
  # Expected: "SECRET1 - You reached the target!"
  
  # 3. From isolated1, ping isolated2 via Nebula mesh
  ping -c 3 10.50.10.21
  
  # 4. SSH to isolated2 via Nebula
  ssh ubuntu@10.50.10.21
  
  # 5. From isolated2, try to reach secret1 (SHOULD FAIL!)
  curl --connect-timeout 5 http://192.168.100.30
  # Expected: Timeout (cert doesn't have subnets permission)
  
  ============================================================
  
  EOF
}
