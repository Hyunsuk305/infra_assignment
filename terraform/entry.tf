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
  # S4 개선: 출발지 제한 (LB 가상 라우터 haproxy의 출발지 검사). null이면 제한 없음
  cidrlist = var.entry_lb_restrict_source ? var.webhook_source_cidrs : null

  # 12/10 import 뒤 state 맞춤 (docs/provider-patch.md 7장). provider 0.7.0의 Read는
  #   - network_id: state에 이미 값이 있을 때만 읽어 채움 → import한 LB는 계속 빈 값 → ForceNew라 replace가 나옴
  #   - description: 아예 읽지 않음 → import한 LB는 빈 값
  # 실제 LB는 app 티어에서 정상 동작하므로 이 두 값의 차이만 무시. 새로 만들 때(Create)는 위 값이 그대로 쓰임
  # (ignore_changes는 이미 있는 자원의 변경 비교에만 적용). 대가: 이후 network_id를 바꿔도 LB를 다시 만들지 않음
  lifecycle {
    ignore_changes = [network_id, description]
  }
}
