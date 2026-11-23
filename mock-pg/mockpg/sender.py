"""웹훅 발송과 재시도 (PLAN.md 5.3)"""

import asyncio
import hashlib
import hmac
import itertools
import logging
import time

import httpx

from .store import Store

log = logging.getLogger("mockpg.sender")

# 첫 시도가 실패하면 아래 간격으로 재시도 20회 (합계 약 15분). 2026-11-23 사용자 확정.
RETRY_DELAYS = [1, 2, 4, 8, 16, 32] + [60] * 14


def sign(secret: str, timestamp: str, body: bytes) -> str:
    return hmac.new(secret.encode(), timestamp.encode() + b"." + body, hashlib.sha256).hexdigest()


def signed_headers(key_id: str, secret: str, body: bytes) -> dict[str, str]:
    ts = str(int(time.time()))  # 시도할 때마다 새 타임스탬프 (±300초 검사 통과용)
    return {
        "Content-Type": "application/json",
        "X-HB-Timestamp": ts,
        "X-HB-Key-Id": key_id,
        "X-HB-Signature": sign(secret, ts, body),
    }


class Sender:
    def __init__(self, store: Store, urls: list[str], key_id: str, secret: str) -> None:
        self.store = store
        self.urls = urls
        self.key_id = key_id
        self.secret = secret
        self.client = httpx.AsyncClient(timeout=5)
        self.limit = asyncio.Semaphore(200)
        self._next_url = itertools.cycle(range(len(urls)))
        self._tasks: set[asyncio.Task] = set()

    def next_url(self) -> str:
        # 대상이 여러 개면 돌아가며 보냄 (로컬 api×2 분산용. VM에서는 VIP 1개)
        return self.urls[next(self._next_url)]

    def url_for(self, first: int, attempts: int) -> str:
        # 재시도는 이벤트마다 다음 대상으로 넘김. 공용 순번만 쓰면 동시에 재시도하는
        # 이벤트끼리 순번이 맞물려 한 이벤트가 멈춘 노드로만 계속 갈 수 있음
        return self.urls[(first + attempts) % len(self.urls)]

    def submit(self, event_id: str, body: bytes, attempts_done: int = 0) -> None:
        task = asyncio.create_task(self._deliver(event_id, body, attempts_done))
        self._tasks.add(task)
        task.add_done_callback(self._tasks.discard)

    async def post(self, body: bytes, headers: dict[str, str],
                   url: str | None = None) -> tuple[int | None, str | None]:
        try:
            async with self.limit:
                r = await self.client.post(url or self.next_url(), content=body, headers=headers)
            return r.status_code, None
        except httpx.HTTPError as e:
            return None, f"{type(e).__name__}: {e}"

    async def _deliver(self, event_id: str, body: bytes, attempts: int) -> None:
        first = next(self._next_url)  # 첫 시도 대상은 공용 순번으로 분산
        while True:
            code, error = await self.post(body, signed_headers(self.key_id, self.secret, body),
                                          self.url_for(first, attempts))
            attempts += 1
            if code is not None and 200 <= code < 300:
                self.store.mark(event_id, "delivered", attempts, code, None)
                return
            if attempts > len(RETRY_DELAYS):
                self.store.mark(event_id, "failed", attempts, code, error)
                log.warning("최종 실패 %s (시도 %d회)", event_id, attempts)
                return
            self.store.mark(event_id, "retrying", attempts, code, error)
            await asyncio.sleep(RETRY_DELAYS[attempts - 1])

    async def close(self) -> None:
        for task in self._tasks:
            task.cancel()
        await self.client.aclose()
