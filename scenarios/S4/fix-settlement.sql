-- S4 정산 보정 (docs/SCOPE.md 5장 S4 대응 ④). hb_admin으로, Primary DB에서 한 트랜잭션으로 실행
-- 입력: 임시 테이블 s4_forged(event_id) — 대사에서 "Mock PG에 없는 결제"로 확인된 event_id
--       scripts/s4.ps1 -Phase fix가 이 파일 앞에 BEGIN과 s4_forged 생성·입력을 붙여 보냄
-- 동작: 위조 이벤트를 rejected로 바꾸고, 영향받은 (가맹점, 정산일)의 정산을 처리 완료 이벤트 기준으로 다시 계산
--       (정산일·합계 계산식은 app/hookbook/processing.py, admin.py SETTLEMENT_MISMATCH_SQL과 같음)

CREATE TEMP TABLE s4_affected ON COMMIT DROP AS
SELECT DISTINCT merchant_id, (occurred_at AT TIME ZONE 'Asia/Seoul')::date AS settle_date
  FROM payment_events
 WHERE event_id IN (SELECT event_id FROM s4_forged) AND status = 'processed';

UPDATE payment_events
   SET status = 'rejected', reject_reason = 's4_forged_fix', processed_at = now()
 WHERE event_id IN (SELECT event_id FROM s4_forged) AND status = 'processed';

-- 남은 처리 완료 이벤트로 다시 계산
UPDATE settlements s
   SET total_amount   = c.total,
       approved_count = c.approved,
       canceled_count = c.canceled,
       updated_at     = now()
  FROM (
    SELECT a.merchant_id, a.settle_date,
           sum(CASE WHEN e.event_type = 'payment.approved' THEN e.amount ELSE -e.amount END) AS total,
           count(*) FILTER (WHERE e.event_type = 'payment.approved') AS approved,
           count(*) FILTER (WHERE e.event_type = 'payment.canceled') AS canceled
      FROM s4_affected a
      JOIN payment_events e
        ON e.status = 'processed' AND e.merchant_id = a.merchant_id
       AND (e.occurred_at AT TIME ZONE 'Asia/Seoul')::date = a.settle_date
     GROUP BY 1, 2
  ) c
 WHERE s.merchant_id = c.merchant_id AND s.settle_date = c.settle_date;

-- 위조 이벤트만 있던 (가맹점, 정산일)은 정산 행 자체를 지움 (처리 완료 이벤트가 없으면 정산 행도 없어야 함)
DELETE FROM settlements s
 USING s4_affected a
 WHERE s.merchant_id = a.merchant_id AND s.settle_date = a.settle_date
   AND NOT EXISTS (
     SELECT 1 FROM payment_events e
      WHERE e.status = 'processed' AND e.merchant_id = a.merchant_id
        AND (e.occurred_at AT TIME ZONE 'Asia/Seoul')::date = a.settle_date);

SELECT 'fixed_events', count(*) FROM payment_events WHERE reject_reason = 's4_forged_fix';

COMMIT;
