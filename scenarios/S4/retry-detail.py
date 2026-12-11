"""S4 키 교체 중 재시도된 정상 웹훅을 Mock PG 기록으로 나눔 (scenarios/S4/1211/results.md).

Mock PG는 시도마다 기록하지 않고 마지막 시도만 남김 (store.mark가 attempts·last_code·updated_at을 덮어씀).
그래서 여기서 나오는 값은: 결제 생성 시각(= 첫 시도), 시도 수, 마지막 응답 코드, 전달 완료 시각.
중간 시도 시각은 재시도 간격(1, 2, 4, 8...초)으로 계산한 추정값 (Mock PG 재시작으로 끊긴 경우 실제와 다름).
중간 응답 코드는 app VM의 HAProxy 로그로 확인.

PC PowerShell:
  Get-Content scenarios\\S4\\retry-detail.py | ssh hb-bastion "cd /srv/hookbook && docker compose exec -T mock-pg python - RUN1 RUN2"
"""

import sqlite3
import sys
from datetime import datetime, timedelta, timezone

KST = timezone(timedelta(hours=9))
RETRY_DELAYS = [1, 2, 4, 8, 16, 32] + [60] * 14  # mock-pg/mockpg/sender.py와 같음
# 1211 타임라인의 키 교체 단계 (KST 시:분:초)
STEPS = [
    ("20:03:33", "① app 재배포 (k2·k1)"),
    ("20:04:17", "② Mock PG 재시작 (k2로 서명)"),
    ("20:04:25", "③ app 재배포 (k1 제거)"),
    ("20:05:08", "③ 이후"),
]


def hms(t: float) -> str:
    return datetime.fromtimestamp(t, KST).strftime("%H:%M:%S")


def step_of(t: float) -> str:
    label = "키 교체 시작 전"
    for start, name in STEPS:
        if hms(t) >= start:
            label = name
    return label


runs = sys.argv[1:]
if not runs:
    sys.exit("run_id를 인자로 주세요")
db = sqlite3.connect("/data/mockpg.sqlite3")
rows = db.execute(
    f"SELECT run_id, event_id, attempts, last_code, created_at, updated_at FROM payments "
    f"WHERE run_id IN ({','.join('?' * len(runs))}) AND attempts > 1 ORDER BY created_at",
    runs,
).fetchall()
print("| run | event_id | 시도 수 | 마지막 응답 | 결제 생성(첫 시도) | 추정 재시도 시각 | 전달 완료 | 첫 시도 때 단계 |")
print("|---|---|---|---|---|---|---|---|")
for run_id, event_id, attempts, code, created, updated in rows:
    retry_times, t = [], created
    for d in RETRY_DELAYS[: attempts - 1]:
        t += d
        retry_times.append(hms(t))
    print(f"| {run_id[-4:]} | {event_id} | {attempts} | {code} | {hms(created)} | "
          f"{', '.join(retry_times)} | {hms(updated)} | {step_of(created)} |")
print(f"\n재시도된 이벤트 {len(rows)}건")
