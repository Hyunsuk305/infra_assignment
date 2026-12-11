# 실제 값은 terraform.tfvars(커밋 금지)에 적습니다. 예시는 terraform.tfvars.example

# --- CloudStack 이름들 (콘솔에 보이는 정확한 이름) ---
variable "zone" {
  description = "CloudStack zone 이름"
  type        = string
}

variable "template" {
  description = "VM 템플릿(OS 이미지) 이름. Ubuntu 계열 (cloud-init 사용)"
  type        = string
}

variable "service_offering_small" {
  description = "Small compute offering 이름 (app-1, app-2)"
  type        = string
}

variable "service_offering_medium" {
  description = "Medium compute offering 이름 (bastion, db-1)"
  type        = string
}

variable "bastion_disk_offering" {
  description = "bastion 데이터 디스크(백업 저장소) disk offering 이름"
  type        = string
}

variable "db_disk_offering" {
  description = "db-1 데이터 디스크 disk offering 이름"
  type        = string
}

variable "vpc_offering" {
  description = "VPC offering 이름"
  type        = string
}

variable "network_offering" {
  description = "VPC 티어용 network offering 이름"
  type        = string
}

# --- 접근 제어 ---
variable "admin_cidrs" {
  description = "관리 접속 출발지 (VPN 연결한 내 PC). bastion 22, 진입점 443"
  type        = list(string)

  validation {
    condition     = length(var.admin_cidrs) > 0 && alltrue([for c in var.admin_cidrs : can(cidrnetmask(c)) && c != "0.0.0.0/0"])
    error_message = "admin_cidrs는 올바른 CIDR 목록이어야 하고 0.0.0.0/0(전체 허용)은 안 됩니다."
  }
}

variable "webhook_source_cidrs" {
  description = "진입점 443으로 웹훅을 보낼 수 있는 대역 (Mock PG가 있는 public 티어)"
  type        = list(string)
  default     = ["10.10.1.0/24"]

  validation {
    condition     = alltrue([for c in var.webhook_source_cidrs : can(cidrnetmask(c)) && c != "0.0.0.0/0"])
    error_message = "webhook_source_cidrs는 올바른 CIDR 목록이어야 하고 0.0.0.0/0은 안 됩니다."
  }
}

variable "bootstrap_egress_open" {
  description = "true면 모든 티어에서 외부로 나가는 통신 허용 (설치 중에만). 설치가 끝나면 false로 바꿔 다시 apply"
  type        = bool
  default     = false
}

variable "ssh_public_key_path" {
  description = "VM에 넣을 SSH 공개키 파일 경로 (.pub)"
  type        = string

  validation {
    # 개인키를 실수로 올리지 않도록 .pub 파일만 허용
    condition     = endswith(var.ssh_public_key_path, ".pub")
    error_message = "공개키(.pub) 파일 경로만 넣으세요. 개인키는 절대 올리지 않습니다."
  }
}

variable "ssh_user" {
  description = "템플릿의 기본 SSH 사용자 (outputs의 SSH 설정 예시에 사용)"
  type        = string
  default     = "ubuntu"
}

# --- 구성 ---
variable "app_count" {
  description = "app VM 수 (확장 시연: 2 → 3 plan)"
  type        = number
  default     = 2

  validation {
    condition     = var.app_count >= 1 && var.app_count <= 5
    error_message = "app_count는 1~5 사이여야 합니다."
  }
}

variable "entry_mode" {
  description = "진입점 방식. direct = 앱 공인 IP 443을 app-1로 포트 포워딩, lb = CloudStack 로드 밸런서로 모든 app에 분산"
  type        = string
  default     = "direct"

  validation {
    condition     = contains(["direct", "lb"], var.entry_mode)
    error_message = "entry_mode는 \"direct\" 또는 \"lb\"만 됩니다."
  }
}

variable "entry_lb_restrict_source" {
  description = <<-EOT
    entry_mode = "lb"일 때 LB 규칙 cidrlist로 443 출발지를 webhook_source_cidrs(bastion 티어)만 허용 (S4 개선, 12/11).
    LB가 출발지를 가상 라우터 주소로 바꿔 HAProxy 허용 목록이 의미가 없으므로 LB 앞단에서 제한.
    바꾸면 LB 규칙을 지우고 다시 만듦(cidrlist ForceNew) → 수 초 중단. 관리자 화면은 bastion 터널로 접속 (docs/SCOPE.md 2.2)
  EOT
  type        = bool
  default     = false
}

# --- 네트워크 대역 ---
variable "name_prefix" {
  description = "자원 이름 앞에 붙일 말"
  type        = string
  default     = "hb"
}

variable "vpc_cidr" {
  description = "VPC 전체 대역"
  type        = string
  default     = "10.10.0.0/16"
}

variable "tier_cidrs" {
  description = "티어별 대역. vpc_cidr 안이어야 함"
  type = object({
    public = string
    app    = string
    db     = string
  })
  default = {
    public = "10.10.1.0/24"
    app    = "10.10.2.0/24"
    db     = "10.10.3.0/24"
  }

  validation {
    condition     = alltrue([for c in values(var.tier_cidrs) : can(cidrnetmask(c))])
    error_message = "tier_cidrs의 값은 모두 올바른 CIDR이어야 합니다."
  }
}
