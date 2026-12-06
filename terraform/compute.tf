# VM: bastion(Medium), app-1..N(Small), db-1(Medium). 사설 IP는 고정해서 스크립트·설정에서 씁니다.
#   bastion 10.10.1.10, app-N 10.10.2.(10+N), db-1 10.10.3.11

resource "cloudstack_ssh_keypair" "this" {
  name       = "${var.name_prefix}-key"
  public_key = file(pathexpand(var.ssh_public_key_path))
}

resource "cloudstack_instance" "bastion" {
  name             = "${var.name_prefix}-bastion"
  service_offering = var.service_offering_medium
  template         = var.template
  zone             = var.zone
  network_id       = cloudstack_network.tier["public"].id
  ip_address       = cidrhost(var.tier_cidrs.public, 10)
  keypair          = cloudstack_ssh_keypair.this.name
  user_data        = templatefile("${path.module}/cloud-init/docker.yaml.tftpl", { hostname = "bastion", ssh_user = var.ssh_user })
  expunge          = true # destroy 때 휴지통에 남기지 않고 바로 삭제 (할당량 반환)
  tags             = merge(local.tags, { role = "bastion" })
}

resource "cloudstack_instance" "app" {
  count = var.app_count

  name             = "${var.name_prefix}-app-${count.index + 1}"
  service_offering = var.service_offering_small
  template         = var.template
  zone             = var.zone
  network_id       = cloudstack_network.tier["app"].id
  ip_address       = cidrhost(var.tier_cidrs.app, 11 + count.index)
  keypair          = cloudstack_ssh_keypair.this.name
  user_data        = templatefile("${path.module}/cloud-init/docker.yaml.tftpl", { hostname = "app-${count.index + 1}", ssh_user = var.ssh_user })
  expunge          = true
  tags             = merge(local.tags, { role = "app" })
}

resource "cloudstack_instance" "db" {
  name             = "${var.name_prefix}-db-1"
  service_offering = var.service_offering_medium
  template         = var.template
  zone             = var.zone
  network_id       = cloudstack_network.tier["db"].id
  ip_address       = cidrhost(var.tier_cidrs.db, 11)
  keypair          = cloudstack_ssh_keypair.this.name
  user_data        = templatefile("${path.module}/cloud-init/db.yaml.tftpl", { hostname = "db-1", ssh_user = var.ssh_user })
  expunge          = true
  tags             = merge(local.tags, { role = "db" })
}
