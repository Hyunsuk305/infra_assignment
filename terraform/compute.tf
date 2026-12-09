# VM: bastion(Medium), app-1..N(Small), db-1·db-2(Medium). 사설 IP는 고정해서 스크립트·설정에서 씁니다.
#   bastion 10.10.1.10, app-N 10.10.2.(10+N), db-1 10.10.3.11, db-2 10.10.3.12

# cloud-init user-data: 주석 줄을 빼고 gzip → base64 (docs/vm-mtu.md)
#   새 VM은 처음 부팅 때 NIC MTU가 1500이고, VM↔가상 라우터 경로는 1450이라 1450보다 큰 패킷이 사라짐(블랙홀, SCOPE.md 2.4).
#   MTU 1450 설정(bootcmd)이 user-data 안에 있으므로, user-data 응답 자체가 패킷 하나에 들어가야 받을 수 있음.
#   provider 0.7.0은 이미 base64인 값을 그대로 넘기고(getUserData), cloud-init은 gzip user-data를 자동으로 풂.
#   "#!"(셔뱅)과 "#cloud-config"는 주석이 아니므로 남김.
locals {
  user_data_max_bytes = 1000 # gzip 크기 상한. HTTP 헤더(약 300B)를 더해도 MTU 1450 패킷 하나(본문 약 1398B)에 들어가게

  vm_cloud_init = merge(
    { bastion = "docker" },
    { for i in range(var.app_count) : "app-${i + 1}" => "docker" },
    { for name, _ in local.db_nodes : name => "db" },
  )
  user_data = {
    for name, tpl in local.vm_cloud_init : name => base64gzip(join("\n", [
      for line in split("\n", templatefile("${path.module}/cloud-init/${tpl}.yaml.tftpl", { hostname = name, ssh_user = var.ssh_user })) :
      line if !(trimspace(line) == "#" || startswith(trimspace(line), "# "))
    ]))
  }
}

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
  user_data        = local.user_data["bastion"]
  expunge          = true # destroy 때 휴지통에 남기지 않고 바로 삭제 (할당량 반환)
  tags             = merge(local.tags, { role = "bastion" })

  lifecycle {
    precondition {
      condition     = length(local.user_data["bastion"]) * 3 / 4 <= local.user_data_max_bytes
      error_message = "gzip한 user-data가 ${local.user_data_max_bytes}바이트를 넘어 MTU 1500인 첫 부팅에서 받지 못할 수 있습니다 (docs/vm-mtu.md)."
    }
  }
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
  user_data        = local.user_data["app-${count.index + 1}"]
  expunge          = true
  tags             = merge(local.tags, { role = "app" })

  lifecycle {
    precondition {
      condition     = length(local.user_data["app-${count.index + 1}"]) * 3 / 4 <= local.user_data_max_bytes
      error_message = "gzip한 user-data가 ${local.user_data_max_bytes}바이트를 넘어 MTU 1500인 첫 부팅에서 받지 못할 수 있습니다 (docs/vm-mtu.md)."
    }
  }
}

# DB 2대: db-1(처음 Primary), db-2(스트리밍 복제본). 같은 크기·같은 데이터 디스크
locals {
  db_nodes = {
    "db-1" = 11 # 10.10.3.11
    "db-2" = 12 # 10.10.3.12
  }
}

resource "cloudstack_instance" "db" {
  for_each = local.db_nodes

  name             = "${var.name_prefix}-${each.key}"
  service_offering = var.service_offering_medium
  template         = var.template
  zone             = var.zone
  network_id       = cloudstack_network.tier["db"].id
  ip_address       = cidrhost(var.tier_cidrs.db, each.value)
  keypair          = cloudstack_ssh_keypair.this.name
  user_data        = local.user_data[each.key]
  expunge          = true
  tags             = merge(local.tags, { role = "db" })

  lifecycle {
    precondition {
      condition     = length(local.user_data[each.key]) * 3 / 4 <= local.user_data_max_bytes
      error_message = "gzip한 user-data가 ${local.user_data_max_bytes}바이트를 넘어 MTU 1500인 첫 부팅에서 받지 못할 수 있습니다 (docs/vm-mtu.md)."
    }
  }
}

# 기존 db-1(단일 자원)을 for_each의 "db-1"로 옮김 → db-1은 다시 만들지 않음
moved {
  from = cloudstack_instance.db
  to   = cloudstack_instance.db["db-1"]
}
