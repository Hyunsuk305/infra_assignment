# Phase 3-0 연결 시험 (docs/SCOPE.md 6장): VM 1대를 만들고 SSH 접속을 확인한 뒤 destroy 합니다.
#
#   공인 IP:22 ──(포트 포워딩)──> VM:22      ACL: 22번은 vpn_cidr에서만 허용

locals {
  tags = {
    project = "hookbook"
    purpose = "smoke"
  }
}

resource "cloudstack_vpc" "this" {
  name         = "${var.name_prefix}-vpc"
  cidr         = var.vpc_cidr
  vpc_offering = var.vpc_offering
  zone         = var.zone
  tags         = local.tags
}

# 티어 전용 ACL. 여기 적지 않은 트래픽은 막힙니다.
resource "cloudstack_network_acl" "tier" {
  name        = "${var.name_prefix}-acl"
  description = "SSH from VPN only"
  vpc_id      = cloudstack_vpc.this.id
}

resource "cloudstack_network_acl_ruleset" "tier" {
  acl_id = cloudstack_network_acl.tier.id

  rule {
    rule_number  = 10
    description  = "ssh from vpn"
    action       = "allow"
    traffic_type = "ingress"
    protocol     = "tcp"
    cidr_list    = [var.vpn_cidr]
    port         = "22"
  }
}

resource "cloudstack_network" "tier" {
  name             = "${var.name_prefix}-tier"
  cidr             = var.tier_cidr
  gateway          = cidrhost(var.tier_cidr, 1)
  network_offering = var.network_offering
  vpc_id           = cloudstack_vpc.this.id
  acl_id           = cloudstack_network_acl.tier.id
  zone             = var.zone
  tags             = local.tags
}

resource "cloudstack_ssh_keypair" "this" {
  name       = "${var.name_prefix}-key"
  public_key = file(pathexpand(var.ssh_public_key_path))
}

resource "cloudstack_instance" "vm" {
  name             = "${var.name_prefix}-vm"
  service_offering = var.service_offering
  template         = var.template
  zone             = var.zone
  network_id       = cloudstack_network.tier.id
  keypair          = cloudstack_ssh_keypair.this.name
  expunge          = true # destroy 때 휴지통에 남기지 않고 바로 삭제 (할당량 반환)
  tags             = local.tags
}

resource "cloudstack_ipaddress" "public" {
  vpc_id = cloudstack_vpc.this.id
  zone   = var.zone
  tags   = local.tags
}

resource "cloudstack_port_forward" "ssh" {
  ip_address_id = cloudstack_ipaddress.public.id

  forward {
    protocol           = "tcp"
    private_port       = 22
    public_port        = 22
    virtual_machine_id = cloudstack_instance.vm.id
  }
}
