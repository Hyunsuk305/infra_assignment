# 데이터 디스크. 포맷·마운트는 Phase 4 스크립트에서 합니다 (디스크가 VM 생성 뒤에 붙기 때문).

resource "cloudstack_disk" "bastion_backup" {
  name               = "${var.name_prefix}-bastion-backup"
  disk_offering      = var.bastion_disk_offering
  attach             = true
  virtual_machine_id = cloudstack_instance.bastion.id
  zone               = var.zone
  tags               = merge(local.tags, { role = "backup" })
}

resource "cloudstack_disk" "db_data" {
  name               = "${var.name_prefix}-db-1-data"
  disk_offering      = var.db_disk_offering
  attach             = true
  virtual_machine_id = cloudstack_instance.db.id
  zone               = var.zone
  tags               = merge(local.tags, { role = "db-data" })
}
