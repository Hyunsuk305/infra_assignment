"""S1 측정용 probe (bastion에서 실행, 표준 라이브러리만 사용 — VM에 pip을 쓸 수 없음).

0.2초마다 서명된 웹훅 1건을 진입점으로 보내고 결과를 CSV로 남깁니다.
  python3 /srv/hookbook/s1/probe.py --seconds 240 --out /srv/hookbook/s1-results/<run>.csv
CSV: time(HH:MM:SS.mmm), epoch, code(0 = 연결 실패/시간 초과), served_by(X-Served-By), ms, event_id
서명 키·진입점은 /srv/hookbook/.env의 MOCKPG_KEY_ID, MOCKPG_SECRET, ENTRY_PUBLIC_IP
보내기 전에 결제를 Mock PG(--mockpg)에 등록 → VERIFY_WITH_PG=true에서도 거부(ForgedEventRejected 오탐) 없음
"""

import argparse
import csv
import hashlib
import hmac
import json
import re
import ssl
import time
import urllib.error
import urllib.request
from datetime import datetime


def env_get(path: str, key: str) -> str:
    value = ""
    with open(path, encoding="utf-8") as f:
        for line in f:
            if line.startswith(key + "="):
                value = re.sub(r"\s+#.*$", "", line[len(key) + 1 :]).strip()
    return value


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--seconds", type=float, required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--interval", type=float, default=0.2)
    ap.add_argument("--env", default="/srv/hookbook/.env")
    ap.add_argument("--mockpg", default="http://127.0.0.1:8080", help="빈 값이면 등록 안 함")
    a = ap.parse_args()

    secret = env_get(a.env, "MOCKPG_SECRET")
    key_id = env_get(a.env, "MOCKPG_KEY_ID") or "k1"
    url = f"https://{env_get(a.env, 'ENTRY_PUBLIC_IP')}/webhooks/payments"
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE  # 자체 서명 인증서 (측정용 probe)
    run = datetime.now().strftime("s1p%m%d%H%M%S")

    end = time.time() + a.seconds
    i = 0
    with open(a.out, "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["time", "epoch", "code", "served_by", "ms", "event_id"])
        while time.time() < end:
            i += 1
            event_id = f"{run}-{i}"
            body = json.dumps({
                "event_id": event_id, "event_type": "payment.approved", "merchant_id": "m-0001",
                "order_id": f"ord-{event_id}", "amount": 1000, "currency": "KRW",
                "occurred_at": datetime.now().astimezone().isoformat(),
            }).encode()
            if a.mockpg:
                register(a.mockpg, event_id, run)
            ts = str(int(time.time()))
            sig = hmac.new(secret.encode(), ts.encode() + b"." + body, hashlib.sha256).hexdigest()
            req = urllib.request.Request(url, data=body, method="POST", headers={
                "Content-Type": "application/json", "X-HB-Timestamp": ts,
                "X-HB-Key-Id": key_id, "X-HB-Signature": sig,
            })
            started = time.time()
            code, served = 0, ""
            try:
                with urllib.request.urlopen(req, timeout=2, context=ctx) as r:
                    code, served = r.status, r.headers.get("X-Served-By", "")
            except urllib.error.HTTPError as e:
                code, served = e.code, e.headers.get("X-Served-By", "")
            except Exception:  # noqa: BLE001 - 연결 실패·시간 초과는 code 0으로 기록
                code = 0
            w.writerow([datetime.fromtimestamp(started).strftime("%H:%M:%S.%f")[:-3], f"{started:.3f}",
                        code, served, int((time.time() - started) * 1000), event_id])
            f.flush()
            time.sleep(max(0.0, a.interval - (time.time() - started)))


def register(base: str, event_id: str, run: str) -> None:
    # 실패해도 측정은 계속 (그 건은 재확인에서 거부될 수 있음)
    req = urllib.request.Request(f"{base}/api/payments", method="POST",
                                 headers={"Content-Type": "application/json"},
                                 data=json.dumps({"event_id": event_id, "merchant_id": "m-0001",
                                                  "amount": 1000, "run_id": run}).encode())
    try:
        urllib.request.urlopen(req, timeout=2).close()
    except Exception as e:  # noqa: BLE001
        print(f"register 실패 {event_id}: {e}", flush=True)  # probe 로그(<run>-probe.log)에 남음


if __name__ == "__main__":
    main()
