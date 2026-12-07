# 공인 IP 2개
#   bastion IP : 22 → bastion (8080·3000·9090은 SSH 터널로 접속, docs/SCOPE.md 2.5)
#   앱 IP      : 443 → entry_mode="direct"면 app-1만 (포트 포워딩)
#                       entry_mode="lb"면 모든 app (CloudStack 로드 밸런서)

resource "cloudstack_ipaddress" "bastion" {
  vpc_id = cloudstack_vpc.this.id
  zone   = var.zone
  tags   = merge(local.tags, { role = "bastion" })
}

resource "cloudstack_port_forward" "bastion" {
  ip_address_id = cloudstack_ipaddress.bastion.id

  dynamic "forward" {
    for_each = [22]
    content {
      protocol           = "tcp"
      private_port       = forward.value
      public_port        = forward.value
      virtual_machine_id = cloudstack_instance.bastion.id
    }
  }
}

resource "cloudstack_ipaddress" "app" {
  vpc_id = cloudstack_vpc.this.id
  zone   = var.zone
  tags   = merge(local.tags, { role = "entry" })
}

resource "cloudstack_port_forward" "entry" {
  count = var.entry_mode == "direct" ? 1 : 0

  ip_address_id = cloudstack_ipaddress.app.id

  forward {
    protocol           = "tcp"
    private_port       = 443
    public_port        = 443
    virtual_machine_id = cloudstack_instance.app[0].id
  }
}

resource "cloudstack_loadbalancer_rule" "entry" {
  count = var.entry_mode == "lb" ? 1 : 0

  name          = "${var.name_prefix}-entry"
  description   = "https entry to all app VMs"
  ip_address_id = cloudstack_ipaddress.app.id
  network_id    = cloudstack_network.tier["app"].id
  algorithm     = "roundrobin"
  public_port   = 443
  private_port  = 443
  member_ids    = cloudstack_instance.app[*].id
}
