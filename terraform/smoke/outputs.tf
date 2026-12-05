output "public_ip" {
  description = "SSH 접속용 공인 IP (VPN 연결 상태에서만 22번 허용)"
  value       = cloudstack_ipaddress.public.ip_address
}

output "vm_private_ip" {
  description = "티어 안에서 VM의 사설 IP"
  value       = cloudstack_instance.vm.ip_address
}
