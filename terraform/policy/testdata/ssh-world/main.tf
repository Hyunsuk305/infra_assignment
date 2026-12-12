# 위반 예시 ①: ACL 22번(SSH)을 0.0.0.0/0에 엶 (conftest가 실패해야 함)

variable "ssh_cidrs" {
  type    = list(string)
  default = ["0.0.0.0/0"] # 기본값이 전체 허용
}

locals {
  ingress = {
    public = [
      { port = "22", cidrs = ["0.0.0.0/0"], desc = "ssh from anywhere" },
      { port = "22", cidrs = var.ssh_cidrs, desc = "ssh from variable" },
    ]
  }
}

resource "cloudstack_network_acl_rule" "extra" {
  acl_id = "acl-id"

  rule {
    action       = "allow"
    traffic_type = "ingress"
    protocol     = "all" # 모든 포트 = 22 포함
    cidr_list    = ["0.0.0.0/0"]
  }
}
