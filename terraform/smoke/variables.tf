# 연결 시험용 변수. 실제 값은 terraform.tfvars(커밋 금지)에 적습니다.
# 예시는 terraform.tfvars.example

variable "zone" {
  description = "CloudStack zone 이름"
  type        = string
}

variable "template" {
  description = "VM 템플릿(OS 이미지) 이름"
  type        = string
}

variable "service_offering" {
  description = "VM compute offering 이름 (예: Small)"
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

variable "vpn_cidr" {
  description = "SSH(22)를 허용할 내 VPN 대역 (CIDR)"
  type        = string

  validation {
    condition     = can(cidrnetmask(var.vpn_cidr)) && var.vpn_cidr != "0.0.0.0/0"
    error_message = "vpn_cidr는 올바른 CIDR이어야 하고 0.0.0.0/0(전체 허용)은 안 됩니다."
  }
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

variable "name_prefix" {
  description = "자원 이름 앞에 붙일 말"
  type        = string
  default     = "hb-smoke"
}

variable "vpc_cidr" {
  description = "VPC 전체 대역"
  type        = string
  default     = "10.10.0.0/16"
}

variable "tier_cidr" {
  description = "티어(서브넷) 대역. vpc_cidr 안이어야 함"
  type        = string
  default     = "10.10.1.0/24"
}
