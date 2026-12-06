# 인증은 환경 변수로만 받습니다 (코드·tfvars에 넣지 않음). terraform/smoke와 같은 방식.
#   CLOUDSTACK_API_URL, CLOUDSTACK_API_KEY, CLOUDSTACK_SECRET_KEY
provider "cloudstack" {}
