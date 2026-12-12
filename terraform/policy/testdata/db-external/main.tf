# 위반 예시 ②: DB 티어 5432를 허용 출발지(app 티어, public 티어 백업, DB 티어 /32 복제) 밖에 엶

variable "admin_cidrs" {
  type = list(string)
}

variable "tier_cidrs" {
  type = object({ public = string, app = string, db = string })
}

locals {
  ingress = {
    db = [
      { port = "5432", cidrs = [var.tier_cidrs.app], desc = "postgres from app (허용)" },
      { port = "5432", cidrs = var.admin_cidrs, desc = "postgres from admin pc" },
      { port = "5432", cidrs = ["10.0.0.0/8"], desc = "postgres from wide range" },
      { port = "5000-6000", cidrs = [var.tier_cidrs.app, "0.0.0.0/0"], desc = "port range with world" },
    ]
  }
}
