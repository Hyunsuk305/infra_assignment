# tflint 설정 (CLAUDE.md 4장 통과 조건). terraform 규칙 묶음을 전부(all) 켬 (12/11, 기본은 recommended)
# 조치하지 않은 경고는 docs/static-analysis.md에 이유를 적음
plugin "terraform" {
  enabled = true
  preset  = "all"
}
