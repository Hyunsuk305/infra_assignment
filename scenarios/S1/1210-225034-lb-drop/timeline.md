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