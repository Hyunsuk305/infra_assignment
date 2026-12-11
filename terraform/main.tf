# 진입 파일 (tflint terraform_standard_module_structure: 모듈마다 main.tf). 12/11 providers.tf에서 이름만 바꿈
# 파일 구성: versions.tf(버전) · network.tf(VPC·티어) · acl.tf(Network ACL) · compute.tf(VM) · storage.tf(디스크)
#            entry.tf(공인 IP·진입점) · variables.tf · outputs.tf
# 인증은 환경 변수로만 받습니다 (코드·tfvars에 넣지 않음). terraform/smoke와 같은 방식.
#   CLOUDSTACK_API_URL, CLOUDSTACK_API_KEY, CLOUDSTACK_SECRET_KEY
provider "cloudstack" {}
