"""DB 접속 (PLAN.md 4.6).

SQLAlchemy URL 대신 `creator`로 libpq 접속 문자열을 넘깁니다.
host=db-1,db-2 + target_session_attrs=read-write 이면 쓰기 가능한(Primary) 쪽에 붙습니다.
"""

import psycopg
from psycopg.conninfo import make_conninfo
from sqlalchemy import Engine, create_engine

from .config import Settings


def build_conninfo(s: Settings) -> str:
    hosts = [h.strip() for h in s.db_hosts.split(",") if h.strip()]
    return make_conninfo(
        host=",".join(hosts),
        port=",".join([str(s.db_port)] * len(hosts)),
        dbname=s.db_name,
        user=s.db_user,
        password=s.db_password,
        target_session_attrs="read-write",
        connect_timeout=3,
        application_name=f"hookbook-{s.node_name}",
    )


def make_engine(s: Settings) -> Engine:
    conninfo = build_conninfo(s)
    return create_engine(
        "postgresql+psycopg://",
        creator=lambda: psycopg.connect(conninfo),
        pool_pre_ping=True,  # 페일오버 뒤 끊긴 커넥션을 쓰기 전에 걸러냄
        pool_size=10,
        max_overflow=10,
    )
