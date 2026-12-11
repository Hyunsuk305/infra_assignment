# S4 타임라인 (1211)

시각은 PC 시각(HH:mm:ss). 알림 시각은 Prometheus activeAt을 PC 시간대로 바꾼 값

| 시각 | 단계 | 내용 |
|---|---|---|
| 19:59:27 | leak | 연습 저장소(C:\Users\thdgu\AppData\Local\Temp\hb-s4-practice)에 DUMMY-LEAK- 웹훅 키 커밋 (유출) |
| 19:59:28 | leak | gitleaks 탐지 1건: generic-api-key mockpg.env:2 (보고서 gitleaks-practice.json, 값은 가림) |
| 19:59:34 | before | 개선 전 구성 배포 시작: 키 k1(유출된 키) 하나, VERIFY_WITH_PG=false |
| 20:00:30 | before | 개선 전 구성 배포 완료 (Terraform entry_lb_restrict_source=false 상태여야 함) |
| 20:00:33 | attack (before) | 공격 시작 |
| 20:00:35 | attack (before) | bastion에서 잘못된 서명 30건 → 응답 401x30 / 유출 키 위조 20건 → 응답 200x20 |
| 20:00:36 | attack (before) | PC(VPN)에서 유출 키 위조 5건 → https://10.0.1.72 응답 200x5 |
| 20:00:46 | attack (before) | 위조 25건 중 DB 저장 25, 정산 반영(processed) 25, 거부(rejected) 0, 대기 0 |
| 20:01:07 | attack (before) | 알림: 없음 |
| 20:01:07 | attack (before) | 정상 결제 69건: 전달 69, 재시도 0, 실패 0, 대기 0 |
| 20:01:54 | detect | 대사: before 공격 이후 처리 완료 145건 중 Mock PG에 없는 결제 25건 (위조로 판정) |
| 20:01:58 | fix | 정산 보정 SQL 실행 (위조 25건) |
| 20:02:04 | fix | 보정 완료: fixed_events/25 / 정산 불일치 0 |
| 20:02:08 | verify | VERIFY_WITH_PG=true 배포 시작 |
| 20:02:52 | verify | VERIFY_WITH_PG=true 배포 완료 |
| 20:02:57 | attack (verify) | 공격 시작 |
| 20:02:59 | attack (verify) | bastion에서 잘못된 서명 30건 → 응답 401x30 / 유출 키 위조 20건 → 응답 200x20 |
| 20:03:00 | attack (verify) | PC(VPN)에서 유출 키 위조 5건 → https://10.0.1.72 응답 200x5 |
| 20:03:10 | attack (verify) | 위조 25건 중 DB 저장 25, 정산 반영(processed) 0, 거부(rejected) 25, 대기 0 |
| 20:03:30 | attack (verify) | 알림: 없음 |
| 20:03:30 | attack (verify) | 정상 결제 67건: 전달 66, 재시도 0, 실패 0, 대기 1 |
| 20:03:33 | rotate | 키 교체 시작 (정상 결제 2건/초 계속 발송, run run-20261211-200326-1192) |
| 20:04:17 | rotate | ① app이 k2·k1 둘 다 받음 |
| 20:04:25 | rotate | ② Mock PG가 k2로 서명 (발송 다시 시작, run run-20261211-200419-f75e) |
| 20:05:08 | rotate | ③ app에서 k1(유출 키) 제거 |
| 20:05:39 | rotate | 키 교체 직후 집계: 정상 결제 245건: 전달 245, 재시도 발생 12, 최종 실패 0, 대기 0 (run: run-20261211-200326-1192, run-20261211-200419-f75e) — 5분 뒤 -Phase rotate-check로 최종 집계 |
| 20:05:52 | rotate-check | 키 교체 최종 집계: 정상 결제 271건: 전달 270, 재시도 발생 12, 최종 실패 0, 대기 1 (run: run-20261211-200326-1192, run-20261211-200419-f75e) |
| 20:08:55 | rotate-check | 키 교체 최종 집계: 정상 결제 636건: 전달 636, 재시도 발생 12, 최종 실패 0, 대기 0 (run: run-20261211-200326-1192, run-20261211-200419-f75e) |
| 20:09:05 | attack (rotated) | 공격 시작 |
| 20:09:07 | attack (rotated) | bastion에서 잘못된 서명 30건 → 응답 401x30 / 유출 키 위조 20건 → 응답 401x20 |
| 20:09:07 | attack (rotated) | PC(VPN)에서 유출 키 위조 5건 → https://10.0.1.72 응답 401x5 |
| 20:09:17 | attack (rotated) | 위조 25건 중 DB 저장 0, 정산 반영(processed) 0, 거부(rejected) 0, 대기 0 |
| 20:09:38 | attack (rotated) | 알림: 없음 |
| 20:09:38 | attack (rotated) | 정상 결제 65건: 전달 65, 재시도 0, 실패 0, 대기 0 |
| 20:10:19 | note | plan 시작 |
| 20:11:56 | note | apply 시작 (LB 재생성, cidrlist=10.10.1.0/24) |
| 20:12:11 | note | apply 완료 |
| 20:14:53 | attack (restricted) | 공격 시작 |
| 20:14:55 | attack (restricted) | bastion에서 잘못된 서명 30건 → 응답 401x30 / 유출 키 위조 20건 → 응답 401x20 |
| 20:14:55 | attack (restricted) | PC(VPN)에서 유출 키 위조 5건 → https://10.0.1.72 응답 연결실패x5 |
| 20:15:05 | attack (restricted) | 위조 25건 중 DB 저장 0, 정산 반영(processed) 0, 거부(rejected) 0, 대기 0 |
| 20:15:26 | attack (restricted) | 알림: BadSignatureSpike firing 20:14:57, ForgedEventRejected firing 20:13:57 |
| 20:15:26 | attack (restricted) | 정상 결제 65건: 전달 65, 재시도 0, 실패 0, 대기 0 |
| 20:34:09 | attack (redeploy) | 공격 시작 |
| 20:34:10 | attack (redeploy) | bastion에서 잘못된 서명 30건 → 응답 401x30 / 유출 키 위조 20건 → 응답 401x20 |
| 20:34:11 | attack (redeploy) | PC(VPN)에서 유출 키 위조 5건 → https://10.0.1.72 응답 연결실패x5 |
| 20:34:21 | attack (redeploy) | 위조 25건 중 DB 저장 0, 정산 반영(processed) 0, 거부(rejected) 0, 대기 0 |
| 20:34:41 | attack (redeploy) | 알림: BadSignatureSpike firing 20:34:12 |
| 20:34:42 | attack (redeploy) | 정상 결제 66건: 전달 66, 재시도 0, 실패 0, 대기 0 |
