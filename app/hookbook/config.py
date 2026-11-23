"""환경 변수 설정 (PLAN.md 4.9). 시크릿은 환경 변수로만 받습니다."""

import os
from collections.abc import Mapping
from dataclasses import dataclass


def parse_secrets(raw: str) -> dict[str, str]:
    """'k2:<값>,k1:<값>' → {'k2': ..., 'k1': ...}"""
    secrets: dict[str, str] = {}
    for item in raw.split(","):
        item = item.strip()
        if not item:
            continue
        key_id, sep, value = item.partition(":")
        if not sep or not key_id.strip() or not value.strip():
            raise ValueError("WEBHOOK_SECRETS 형식은 'k2:<값>,k1:<값>' 입니다")
        secrets[key_id.strip()] = value.strip()
    if not secrets:
        raise ValueError("WEBHOOK_SECRETS가 비어 있습니다")
    return secrets


def _require(env: Mapping[str, str], name: str) -> str:
    value = env.get(name, "").strip()
    if not value or value == "CHANGE_ME" or value.endswith(":CHANGE_ME"):
        raise ValueError(f"환경 변수 {name}를 설정하세요 (CHANGE_ME 그대로는 사용 불가)")
    return value


@dataclass(frozen=True)
class Settings:
    node_name: str
    db_hosts: str
    db_port: int
    db_name: str
    db_user: str
    db_password: str
    webhook_secrets: dict[str, str]
    admin_api_key: str
    processing_mode: str
    verify_with_pg: bool
    mock_pg_base_url: str
    timestamp_tolerance: int = 300

    @classmethod
    def from_env(cls, env: Mapping[str, str] = os.environ) -> Settings:
        mode = env.get("PROCESSING_MODE", "async")
        if mode not in ("sync", "async"):
            raise ValueError("PROCESSING_MODE는 sync 또는 async 입니다")
        return cls(
            node_name=env.get("NODE_NAME", "app-local"),
            db_hosts=env.get("DB_HOSTS", "db-1,db-2"),
            db_port=int(env.get("DB_PORT", "5432")),
            db_name=env.get("DB_NAME", "hookbook"),
            db_user=env.get("DB_USER", "hb_app"),
            db_password=_require(env, "DB_PASSWORD"),
            webhook_secrets=parse_secrets(_require(env, "WEBHOOK_SECRETS")),
            admin_api_key=_require(env, "ADMIN_API_KEY"),
            processing_mode=mode,
            verify_with_pg=env.get("VERIFY_WITH_PG", "false").lower() == "true",
            mock_pg_base_url=env.get("MOCK_PG_BASE_URL", "https://bastion:8443").rstrip("/"),
        )
