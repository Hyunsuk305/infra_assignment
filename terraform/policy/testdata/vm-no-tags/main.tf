# 위반 예시 ③: VM에 tags(project, env, role)가 없거나 일부 빠짐

locals {
  tags = {
    project = "hookbook"
  }
}

resource "cloudstack_instance" "no_tags" {
  name = "no-tags"
}

resource "cloudstack_instance" "no_role" {
  name = "no-role"
  tags = merge(local.tags, { env = "dev" })
}

resource "cloudstack_instance" "ok" {
  name = "ok"
  tags = merge(local.tags, { env = "dev", role = "app" })
}
