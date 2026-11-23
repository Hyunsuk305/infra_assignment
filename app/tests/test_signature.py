"""DB 없이 도는 단위 테스트"""

import pytest

from hookbook.config import parse_secrets
from hookbook.signature import check_signature, sign

SECRETS = {"k1": "s1"}
NOW = 1_800_000_000


def headers(ts=NOW, key_id="k1", body=b"{}", secret="s1"):
    return {
        "x-hb-timestamp": str(ts),
        "x-hb-key-id": key_id,
        "x-hb-signature": sign(secret, str(ts), body),
    }


def test_valid_signature():
    assert check_signature(headers(), b"{}", SECRETS, NOW, 300) == (None, "k1")


def test_signature_over_raw_body():
    # 같은 JSON이라도 바이트가 다르면(공백 추가) 서명이 맞지 않아야 함
    assert check_signature(headers(), b"{ }", SECRETS, NOW, 300)[0] == "bad_signature"


def test_timestamp_boundary():
    assert check_signature(headers(ts=NOW - 300), b"{}", SECRETS, NOW, 300)[0] is None
    assert check_signature(headers(ts=NOW - 301), b"{}", SECRETS, NOW, 300)[0] == "stale"
    assert check_signature(headers(ts=NOW + 301), b"{}", SECRETS, NOW, 300)[0] == "stale"


def test_non_numeric_timestamp():
    h = headers()
    h["x-hb-timestamp"] = "abc"
    assert check_signature(h, b"{}", SECRETS, NOW, 300)[0] == "bad_signature"


def test_parse_secrets():
    assert parse_secrets("k2:b, k1:a") == {"k2": "b", "k1": "a"}
    with pytest.raises(ValueError):
        parse_secrets("k1")
    with pytest.raises(ValueError):
        parse_secrets("")
