# 티어별 Network ACL. 여기 적지 않은 트래픽은 막힙니다.
#
#   public : 관리 PC(admin_cidrs) → 22 (화면은 SSH 터널, docs/SCOPE.md 2.5), app 티어 → 8080(Mock PG API: 대사, VERIFY_WITH_PG)
#   app    : 관리 PC·웹훅 대역 → 443(진입점), public 티어 → 22, 9100, 8000, 8001, 8405
#   db     : app 티어 → 5432, public 티어 → 22, 5432(백업), 9100, db-1↔db-2 → 5432(복제)
#   공통   : VPC 안(vpc_cidr) → ICMP 전체 (ping, Path MTU Discovery)
#   egress : VPC 안은 항상 허용(ICMP 포함). 외부는 bootstrap_egress_open = true일 때만
#   맨 끝  : 900 egress deny all, 910 ingress deny all (CloudStack 기본 허용을 막음)

locals {
  pub = [var.tier_cidrs.public]

  ingress = {
    public = [
      { port = "22", cidrs = var.admin_cidrs, desc = "ssh from admin" },
      # app이 Mock PG API를 부름 (대사, S4 VERIFY_WITH_PG). 공인 IP 포트 포워딩은 없음
      { port = "8080", cidrs = [var.tier_cidrs.app], desc = "mock pg api from app" },
    ]
    app = [
      # 443을 출발지별로 나눔: CIDR 두 개를 한 규칙에 묶었을 때 bastion 쪽만 적용되지 않음 (12/7 시험)
      { port = "443", cidrs = var.admin_cidrs, desc = "entry https from admin" },
      { port = "22", cidrs = local.pub, desc = "ssh from bastion" },
      { port = "9100", cidrs = local.pub, desc = "node_exporter" },
      { port = "8000", cidrs = local.pub, desc = "api metrics" },
      { port = "8001", cidrs = local.pub, desc = "worker metrics" },
      { port = "8405", cidrs = local.pub, desc = "haproxy metrics" },
      # num: 다른 규칙 번호가 밀리지 않도록 직접 지정 (10번 바로 뒤)
      { port = "443", cidrs = var.webhook_source_cidrs, desc = "entry https from webhook", num = 15 },
    ]
    db = [
      { port = "5432", cidrs = [var.tier_cidrs.app], desc = "postgres from app" },
      { port = "22", cidrs = local.pub, desc = "ssh from bastion" },
      { port = "5432", cidrs = local.pub, desc = "postgres backup from bastion" },
      { port = "9100", cidrs = local.pub, desc = "node_exporter" },
      # db-1 <-> db-2 스트리밍 복제 (규칙당 CIDR 하나, SCOPE.md 2.4)
      { port = "5432", cidrs = ["${cidrhost(var.tier_cidrs.db, local.db_nodes["db-1"])}/32"], desc = "replication from db-1" },
      { port = "5432", cidrs = ["${cidrhost(var.tier_cidrs.db, local.db_nodes["db-2"])}/32"], desc = "replication from db-2" },
    ]
  }

  # 모든 티어 공통 egress
  egress_common = concat(
    [{ protocol = "all", port = null, cidrs = [var.vpc_cidr], desc = "inside vpc" }],
    var.bootstrap_egress_open ? [{ protocol = "all", port = null, cidrs = ["0.0.0.0/0"], desc = "bootstrap only" }] : [],
  )

  egress = {
    # Mock PG·k6가 앱 공인 IP(진입점)로 웹훅을 보냄
    public = concat(local.egress_common, [
      { protocol = "tcp", port = "443", cidrs = ["${cloudstack_ipaddress.app.ip_address}/32"], desc = "webhook to entry" },
    ])
    app = local.egress_common
    db  = local.egress_common
  }
}

resource "cloudstack_network_acl" "tier" {
  for_each = var.tier_cidrs

  name        = "${var.name_prefix}-${each.key}-acl"
  description = "${each.key} tier"
  vpc_id      = cloudstack_vpc.this.id
}

resource "cloudstack_network_acl_ruleset" "tier" {
  for_each = var.tier_cidrs

  acl_id = cloudstack_network_acl.tier[each.key].id

  dynamic "rule" {
    for_each = local.ingress[each.key]
    content {
      rule_number  = try(rule.value.num, 10 + rule.key * 10)
      description  = rule.value.desc
      action       = "allow"
      traffic_type = "ingress"
      protocol     = "tcp"
      port         = rule.value.port
      cidr_list    = rule.value.cidrs
    }
  }

  # PMTUD의 "Fragmentation Needed"(type 3 code 4)를 받으려면 ICMP ingress가 필요
  rule {
    rule_number  = 400
    description  = "icmp inside vpc (ping, pmtud)"
    action       = "allow"
    traffic_type = "ingress"
    protocol     = "icmp"
    icmp_type    = -1
    icmp_code    = -1
    cidr_list    = [var.vpc_cidr]
  }

  dynamic "rule" {
    for_each = local.egress[each.key]
    content {
      rule_number  = 500 + rule.key * 10
      description  = rule.value.desc
      action       = "allow"
      traffic_type = "egress"
      protocol     = rule.value.protocol
      port         = rule.value.port
      cidr_list    = rule.value.cidrs
    }
  }

  # 맨 끝: 위에서 허용하지 않은 트래픽은 모두 거부.
  # CloudStack은 규칙에 안 걸린 egress를 기본 허용하므로 명시적 deny가 필요합니다.
  # 번호 순서: ingress allow 10~390 < ICMP 400 < egress allow 500~890 < deny 900·910
  rule {
    rule_number  = 900
    description  = "deny all other egress"
    action       = "deny"
    traffic_type = "egress"
    protocol     = "all"
    cidr_list    = ["0.0.0.0/0"]
  }

  rule {
    rule_number  = 910
    description  = "deny all other ingress"
    action       = "deny"
    traffic_type = "ingress"
    protocol     = "all"
    cidr_list    = ["0.0.0.0/0"]
  }

  lifecycle {
    precondition {
      condition     = length(local.ingress[each.key]) <= 39 && length(local.egress[each.key]) <= 39
      error_message = "allow 규칙 번호가 ICMP(400)·deny(900) 번호와 겹칩니다. ingress·egress allow는 티어마다 39개 이하여야 합니다."
    }
  }
}
