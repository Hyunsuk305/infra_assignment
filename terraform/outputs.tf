output "bastion_public_ip" {
  description = "bastion 공인 IP (SSH 22, Grafana 3000, 가상 쇼핑몰 8080)"
  value       = cloudstack_ipaddress.bastion.ip_address
}

output "entry_public_ip" {
  description = "진입점 공인 IP (443)"
  value       = cloudstack_ipaddress.app.ip_address
}

output "entry_mode" {
  description = "현재 진입점 방식"
  value       = var.entry_mode
}

output "private_ips" {
  description = "VM별 사설 IP"
  value = merge(
    { bastion = cloudstack_instance.bastion.ip_address, "db-1" = cloudstack_instance.db.ip_address },
    { for i, vm in cloudstack_instance.app : "app-${i + 1}" => vm.ip_address },
  )
}

output "ssh_config" {
  description = "~/.ssh/config에 붙여 넣을 예시 (bastion 경유 ProxyJump)"
  value = join("\n", concat(
    [
      "Host hb-bastion",
      "  HostName ${cloudstack_ipaddress.bastion.ip_address}",
      "  User ${var.ssh_user}",
      "",
    ],
    flatten([
      for name, ip in merge(
        { "db-1" = cloudstack_instance.db.ip_address },
        { for i, vm in cloudstack_instance.app : "app-${i + 1}" => vm.ip_address },
        ) : [
        "Host hb-${name}",
        "  HostName ${ip}",
        "  User ${var.ssh_user}",
        "  ProxyJump hb-bastion",
        "",
      ]
    ]),
  ))
}
