# evidence — 보고서 캡처 원본

보고서(docs/REPORT.md)의 그림 원본이다. 보고서의 그림은 이 파일들을 가리킨다.
한 항목에 캡처가 여러 장이면 `-1`, `-2` …를 붙였다.

| 폴더 | 내용 | 보고서 절 |
|---|---|---|
| 02-terraform | 할당량, plan, 서비스 동작, 이미지 반입, ACL 수정, 재생성(destroy·apply·마지막 plan) | 3장, 5장 |
| 03-static | GitHub Actions CI 첫 실행, tflint·Trivy 결과 | 6.5 |
| 04-load | k6·Grafana 개선 전후, 병목 (요약 json/txt 포함) | 7.2 |
| 05-failover | DB 페일오버, 대사, 복귀, 복제 모드 비교 | 7.3, 7.4 |
| 06-backup | 백업·복구 1차·2차 | 7.5 |
| 07-slo | 알림 규칙 | 7.6 |
| 08-scenario | S1 개선 전후, S4 전 과정 | 8장 |
| 09-security | gitignore, DB 권한, 감사 로그, 401, gitleaks, egress | 6장 |
| 10-ai | AI가 틀린 사례 증거 | 9.3 |
| 11-app | 로컬 검증, 관리자 화면, pytest·ruff, Prometheus Targets | 1.2, 5.6 |
| 99-appendix | 본문에 넣지 않은 캡처를 주제별로 묶은 그림 (원본은 위 폴더들) | 부록 |

가린 값: PC 사용자 이름(경로·프롬프트), 학교 클라우드 공인 IP(10.0.1.x)·VPN 주소, 클라우드 자원 id(uuid).
VPC 사설 IP(10.10.x.x)는 보고서 본문에도 나오므로 가리지 않았다.
