# S1 1212-215059-lb-drop

| 항목 | 값 |
|---|---|
| 진입점 방식 | lb (Terraform entry_mode) |
| 장애 | app-1 drop, 90초 유지 후 복구 |
| 배경 부하 | k6 30 RPS |
| probe | 0.2초마다 1건, 총 838건 |
| probe 응답 코드 | 0: 5건, 200: 833건 (0 = 연결 실패·시간 초과) |
| 응답한 앱 노드 (X-Served-By) | (응답 없음) 5건, app-1 490건, app-3 343건 |
| 첫 실패 | 21:51:27 |
| 다시 성공 | 21:51:33 |
| 마지막 실패 | 21:51:35 |
| **중단 시간 (첫 실패 → 다시 성공)** | **6.0초** |

## 타임라인 (VM 시각 HH:mm:ss. 중단 시간은 probe의 밀리초 기록으로 계산)
| 시각 | 사건 |
|---|---|
| 21:50:54 | bastion: k6 30 RPS + probe 시작 |
| 21:50:55 | bastion: Mock PG burst 시작 (2건/초 × 180초 = 360건, run run-20261212-215054-1dff) — 숫자는 스크립트 출력 버그로 빠져 있던 것을 results.md(360건)로 고침 |
| 21:51:26 | app-1: 장애 주입 시작 (drop) |
| 21:51:28 | app-1: 장애 주입 완료 |
| 21:53:00 | app-1: 복구 시작 (사람 조치 가정) |
| 21:53:01 | app-1: 복구 명령 완료 |
| 21:54:17 | bastion: 측정 끝 (k6·probe) |
| 21:54:18 | bastion: Mock PG 재시도 끝 (대기 0) |
| 21:51:27 | probe: 첫 실패 (code 0) |
| 21:51:33 | probe: 다시 성공 (served_by app-3) |

## k6 요약
```
run_id=s1-lb-1212-215053 target=https://10.0.1.72/webhooks/payments
target_rps  achieved_rps  p95_ms  first_try_fail_rate
        30          29.9    31.1  0.016558041218953674
total: requests=5851 rps=30.8 p95_ms=31.1 first_try_fail_rate=0.016558041218953674 retries=174 gave_up=32 register_failed=0

```

- 원본: `1212-215059-lb-drop.csv` (probe 전체), k6 `*-summary.json`
- k6 `gave_up`은 k6가 같은 event_id로 3회만 재시도하고 포기한 건수 (Mock PG는 최대 20회, 약 15분). 유실 여부는 results.md 대사로 판단
- 실패가 장애 구간 뒤에도 띄엄띄엄 남으면 LB가 죽은 app-1로 계속 보내는 것(헬스체크 없음)일 수 있음 → docs/measure.md "LB 헬스체크"

메모: app-2의 .env에 NODE_NAME=app-1로 잘못 넣어서, served_by의 app-1에는 app-2가 응답한 것도 섞여 있다.
측정 당시 app-2 응답도 app-1로 찍혔다. 중단 시간·대사 결과에는 영향 없음.
