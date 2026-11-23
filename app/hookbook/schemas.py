from typing import Literal

from pydantic import AwareDatetime, BaseModel, Field, StrictInt


class PaymentEvent(BaseModel):
    """웹훅 본문 (PLAN.md 4.2)"""

    event_id: str = Field(min_length=1, max_length=100)
    event_type: Literal["payment.approved", "payment.canceled"]
    merchant_id: str = Field(min_length=1, max_length=64)
    order_id: str = Field(min_length=1, max_length=64)
    amount: StrictInt = Field(gt=0, le=2_147_483_647)  # DB 컬럼이 INTEGER
    currency: Literal["KRW"] = "KRW"
    occurred_at: AwareDatetime  # 시간대가 없는 시각은 거부
