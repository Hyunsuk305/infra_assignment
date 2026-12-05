terraform {
  required_version = ">= 1.9"

  required_providers {
    cloudstack = {
      source  = "cloudstack/cloudstack"
      version = "~> 0.7.0"
    }
  }
}

# 인증은 환경 변수로만 받습니다 (코드·tfvars에 넣지 않음).
#   CLOUDSTACK_API_URL, CLOUDSTACK_API_KEY, CLOUDSTACK_SECRET_KEY
provider "cloudstack" {}
