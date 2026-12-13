# S1 1210-225034-lb-drop

| 항목 | 값 |
|---|---|
| 진입점 방식 | lb (Terraform entry_mode) |
| 장애 | app-1 drop, 90초 유지 후 복구 |
| 배경 부하 | k6 30 RPS |
| probe | 0.2초마다 1건, 총 853건 |
| probe 응답 코드 | 0: 5건, 200: 848건 (0 = 연결 실패·시간 초과) |
| 응답한 앱 노드 (X-Served-By) | (응답 없음) 5건, app-1 848건 |
| 첫 실패 | 22:51:03.730 |
| 다시 성공 | 22:51:07.746 |
| 마지막 실패 | 22:51:14.765 |
| **중단 시간 (첫 실패 → 다시 성공)** | **4.0초** |

## 타임라인 (VM 시각, date +%T.%3N)
| 시각 | 사건 |
|---|---|
| 22:50:31.457 | bastion: k6 30 RPS + probe 시작 |
| 22:51:02.577 | app-1: 장애 주입 시작 (drop) |
| 22:51:04.019 | app-1: 장애 주입 완료 |
| 22:52:35.755 | app-1: 복구 시작 (사람 조치 가정) |
| 22:52:37.227 | app-1: 복구 명령 완료 |
| 22:53:53.252 | bastion: 측정 끝 |
| 22:51:03.730 | probe: 첫 실패 (code 0) |
| 22:51:07.746 | probe: 다시 성공 (served_by app-1) |

## k6 요약
```
run_id=s1-lb-1210-225030 target=https://10.0.1.72/webhooks/payments
target_rps  achieved_rps  p95_ms  first_try_fail_rate
        30          29.6  1856.2  0.022565742714996447
total: requests=5880 rps=30.9 p95_ms=1856.2 first_try_fail_rate=0.022565742714996447 retries=252 gave_up=50

```

- 원본: `1210-225034-lb-drop.csv` (probe 전체), k6 `*-summary.json`
- 실패가 장애 구간 뒤에도 띄엄띄엄 남으면 LB가 죽은 app-1로 계속 보내는 것(헬스체크 없음)일 수 있음 → docs/measure.md "LB 헬스체크"

## 한계 (2026-12-12 추가)
- 이 측정에서는 대사(Mock PG·k6가 보낸 건수와 DB 저장 건수 대조)를 하지 않았음 → **유실 0건은 확인되지 않음**.
- k6 요약의 `gave_up=50`: k6가 같은 event_id로 3회만 재시도하고 포기한 웹훅 수. 이 중 DB에 저장된 건수는 확인하지 않았고, 12/12 재생성으로 DB가 지워져 지금은 확인할 수 없음.
- 유실은 `scripts/s1.ps1 -Mode lb -Fault drop -WithBurst` 재측정(Mock PG burst + 대사 API)으로 확인함.

메모: app-2의 .env에 NODE_NAME=app-1로 잘못 넣어서, served_by의 app-1에는 app-2가 응답한 것도 섞여 있다.
측정 당시 app-2 응답도 app-1로 찍혔다. 중단 시간·대사 결과에는 영향 없음.
