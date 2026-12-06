# VPC 1개 + 티어 3개 (public / app / db). 각 티어는 acl.tf의 자기 ACL을 씁니다.

locals {
  tags = {
    project = "hookbook"
    env     = "dev"
  }
}

resource "cloudstack_vpc" "this" {
  name         = "${var.name_prefix}-vpc"
  cidr         = var.vpc_cidr
  vpc_offering = var.vpc_offering
  zone         = var.zone
  tags         = local.tags
}

resource "cloudstack_network" "tier" {
  for_each = var.tier_cidrs

  name             = "${var.name_prefix}-${each.key}"
  cidr             = each.value
  gateway          = cidrhost(each.value, 1)
  network_offering = var.network_offering
  vpc_id           = cloudstack_vpc.this.id
  acl_id           = cloudstack_network_acl.tier[each.key].id
  zone             = var.zone
  tags             = merge(local.tags, { tier = each.key })
}
