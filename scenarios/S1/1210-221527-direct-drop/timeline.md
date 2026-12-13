# S1 1210-221527-direct-drop

| 항목 | 값 |
|---|---|
| 진입점 방식 | direct (Terraform entry_mode) |
| 장애 | app-1 drop, 90초 유지 후 복구 |
| 배경 부하 | k6 30 RPS |
| probe | 0.2초마다 1건, 총 476건 |
| probe 응답 코드 | 0: 47건, 200: 429건 (0 = 연결 실패·시간 초과) |
| 응답한 앱 노드 (X-Served-By) | (응답 없음) 47건, app-1 429건 |
| 첫 실패 | 22:15:56.835 |
| 다시 성공 | 22:17:30.998 |
| 마지막 실패 | 22:17:28.996 |
| **중단 시간 (첫 실패 → 다시 성공)** | **94.2초** |

## 타임라인 (VM 시각, date +%T.%3N)
| 시각 | 사건 |
|---|---|
| 22:15:24.531 | bastion: k6 30 RPS + probe 시작 |
| 22:15:55.688 | app-1: 장애 주입 시작 (drop) |
| 22:15:57.552 | app-1: 장애 주입 완료 |
| 22:17:29.250 | app-1: 복구 시작 (사람 조치 가정) |
| 22:17:30.692 | app-1: 복구 명령 완료 |
| 22:18:46.680 | bastion: 측정 끝 |
| 22:15:56.835 | probe: 첫 실패 (code 0) |
| 22:17:30.998 | probe: 다시 성공 (served_by app-1) |

## k6 요약
```
run_id=s1-direct-1210-221523 target=https://10.0.1.72/webhooks/payments
target_rps  achieved_rps  p95_ms  first_try_fail_rate
        30          17.1  10000.7  0.08923076923076922
total: requests=4071 rps=21.4 p95_ms=10000.7 first_try_fail_rate=0.08923076923076922 retries=821 gave_up=240

```

- 원본: `1210-221527-direct-drop.csv` (probe 전체), k6 `*-summary.json`
- 실패가 장애 구간 뒤에도 띄엄띄엄 남으면 LB가 죽은 app-1로 계속 보내는 것(헬스체크 없음)일 수 있음 → docs/measure.md "LB 헬스체크"

메모: app-2의 .env에 NODE_NAME=app-1로 잘못 넣어서, served_by의 app-1에는 app-2가 응답한 것도 섞여 있다.
측정 당시 app-2 응답도 app-1로 찍혔다. 중단 시간·대사 결과에는 영향 없음.
