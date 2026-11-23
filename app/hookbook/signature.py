"""웹훅 서명 (PLAN.md 4.2): hex(HMAC_SHA256(secret[key_id], "{timestamp}.{raw_body}"))"""

import hashlib
import hmac
from collections.abc import Mapping


def sign(secret: str, timestamp: str, body: bytes) -> str:
    return hmac.new(secret.encode(), timestamp.encode() + b"." + body, hashlib.sha256).hexdigest()


def check_signature(
    headers: Mapping[str, str],
    body: bytes,
    secrets: Mapping[str, str],
    now: float,
    tolerance: int,
) -> tuple[str | None, str | None]:
    """검증 순서 1~3. 실패하면 (지표 label, key_id), 성공하면 (None, key_id)."""
    ts = headers.get("x-hb-timestamp")
    key_id = headers.get("x-hb-key-id")
    sig = headers.get("x-hb-signature")
    # 1. 헤더 존재, key_id 허용 목록
    if not ts or not key_id or not sig or key_id not in secrets:
        return "bad_signature", key_id
    # 2. 타임스탬프 ±tolerance초 (재전송 공격 차단)
    try:
        ts_value = int(ts)
    except ValueError:
        return "bad_signature", key_id
    if abs(now - ts_value) > tolerance:
        return "stale", key_id
    # 3. HMAC 비교 (파싱 전 raw body 기준, 상수 시간 비교)
    expected = sign(secrets[key_id], ts, body)
    if not hmac.compare_digest(expected.encode(), sig.strip().lower().encode()):
        return "bad_signature", key_id
    return None, key_id
