// 웹훅 부하 테스트 (docs/PLAN.md 9장 M1·M3·M6). bastion에서 tests/k6/run.sh로 실행합니다.
//   - 진입점 https://<ENTRY>/webhooks/payments 로 HMAC 서명된 웹훅을 단계별 RPS로 보냄
//   - event_id = {RUN_ID}-{VU}-{ITER} (대사용), 2xx가 아니면 같은 event_id로 최대 3회 재시도
//   - 단계별 지표는 stage 태그(목표 RPS)로 나눠서 요약 파일에 저장
//   - 웹훅을 보내기 전에 결제를 Mock PG에 등록 (실제 PG처럼 "결제 생성 → 웹훅"). VERIFY_WITH_PG=true에서
//     워커의 재확인이 통과하도록. 등록 요청은 kind:register 태그라 웹훅 지표(kind:webhook)에 섞이지 않음
// 환경 변수: TARGET, KEY_ID, SECRET(필수), MOCKPG_URL(비우면 등록 안 함), RUN_ID, STAGES("10:180,50:180,..." = RPS:초), OUT_DIR
import http from 'k6/http';
import crypto from 'k6/crypto';
import exec from 'k6/execution';
import { sleep } from 'k6';
import { Counter, Rate } from 'k6/metrics';

const TARGET = __ENV.TARGET;
const KEY_ID = __ENV.KEY_ID || 'k1';
const SECRET = __ENV.SECRET;
const RUN_ID = __ENV.RUN_ID || `run${Date.now()}`;
const OUT_DIR = __ENV.OUT_DIR || '/results';
const MOCKPG_URL = __ENV.MOCKPG_URL || '';
// 기본: PLAN.md M1 — 10 → 50 → 100 → 150 RPS, 단계별 3분
const STAGES = (__ENV.STAGES || '10:180,50:180,100:180,150:180').split(',').map((s) => {
  const [rps, sec] = s.split(':').map(Number);
  return { rps, sec };
});
if (!TARGET || !SECRET) throw new Error('TARGET, SECRET 환경 변수가 필요합니다');

const firstTryFailed = new Rate('hb_first_try_failed'); // 재시도 전 기준 실패율 (SLI: 수신 성공률)
const retries = new Counter('hb_retries');
const gaveUp = new Counter('hb_gave_up'); // 4번 모두 실패 (유실 후보)
const registerFailed = new Counter('hb_register_failed'); // Mock PG 등록 실패 (그 결제는 재확인에서 거부될 수 있음)

// 단계마다 즉시 RPS를 바꾸고(0초 램프) 그 RPS를 유지
const rampStages = [];
for (const st of STAGES) {
  rampStages.push({ target: st.rps, duration: '1s' });
  rampStages.push({ target: st.rps, duration: `${st.sec - 1}s` });
}
const maxRps = Math.max(...STAGES.map((s) => s.rps));

const thresholds = {
  // PLAN.md 9장 (2026-12-12 확정, SLO와 같음): p95 < 300ms, 실패율 < 0.1%. 단계별 값도 요약에 나오도록 태그별 기준을 둠
  'http_req_duration{kind:webhook}': ['p(95)<300'],
  'http_reqs{kind:webhook}': ['count>=0'], // 전체 웹훅 수·RPS (등록 요청 제외)
  hb_first_try_failed: ['rate<0.001'],
};
for (const st of STAGES) {
  thresholds[`http_req_duration{stage:${st.rps}}`] = ['p(95)<300'];
  thresholds[`hb_first_try_failed{stage:${st.rps}}`] = ['rate<0.001'];
  thresholds[`http_reqs{stage:${st.rps},attempt:0}`] = ['count>=0']; // 재시도 제외한 새 웹훅 수
}

export const options = {
  insecureSkipTLSVerify: true, // 진입점은 자체 서명 인증서 (docs/SCOPE.md 2.5)
  discardResponseBodies: true,
  summaryTrendStats: ['avg', 'p(50)', 'p(95)', 'p(99)', 'max'],
  scenarios: {
    webhooks: {
      executor: 'ramping-arrival-rate',
      startRate: STAGES[0].rps,
      timeUnit: '1s',
      preAllocatedVUs: Math.max(50, maxRps),
      // 낮은 RPS(예: 5)에서도 maxVUs >= preAllocatedVUs 가 되게
      maxVUs: Math.max(50, maxRps) * 4,
      stages: rampStages,
    },
  },
  thresholds,
};

// 지금 몇 번째 단계인지 (시작 후 경과 시간으로 계산)
function currentStage() {
  let t = (Date.now() - exec.scenario.startTime) / 1000;
  for (const st of STAGES) {
    if (t < st.sec) return st.rps;
    t -= st.sec;
  }
  return STAGES[STAGES.length - 1].rps;
}

export default function () {
  const stage = String(currentStage());
  const n = exec.vu.idInTest;
  const it = exec.vu.iterationInScenario;
  const eventId = `${RUN_ID}-${n}-${it}`;
  const body = JSON.stringify({
    event_id: eventId,
    event_type: 'payment.approved',
    merchant_id: `m-${String((it % 50) + 1).padStart(4, '0')}`, // 더미 가맹점 m-0001 ~ m-0050
    order_id: `ord-${RUN_ID}-${n}-${it}`,
    amount: 1000 + (it % 100) * 100,
    currency: 'KRW',
    occurred_at: new Date().toISOString(),
  });
  if (MOCKPG_URL) register(eventId, JSON.parse(body));

  for (let attempt = 0; attempt < 4; attempt++) {
    const ts = String(Math.floor(Date.now() / 1000));
    const res = http.post(TARGET, body, {
      headers: {
        'Content-Type': 'application/json',
        'X-HB-Timestamp': ts,
        'X-HB-Key-Id': KEY_ID,
        'X-HB-Signature': crypto.hmac('sha256', SECRET, `${ts}.${body}`, 'hex'),
      },
      tags: { stage, attempt: String(attempt), kind: 'webhook' },
      timeout: '10s',
    });
    const ok = res.status >= 200 && res.status < 300;
    if (attempt === 0) firstTryFailed.add(!ok, { stage });
    if (ok) return;
    if (attempt < 3) {
      retries.add(1, { stage });
      sleep(0.5 * 2 ** attempt); // 0.5, 1, 2초 뒤 재시도
    }
  }
  gaveUp.add(1, { stage });
}

function register(eventId, p) {
  const res = http.post(`${MOCKPG_URL}/api/payments`, JSON.stringify({
    event_id: eventId, merchant_id: p.merchant_id, amount: p.amount, event_type: p.event_type, run_id: RUN_ID,
  }), { headers: { 'Content-Type': 'application/json' }, tags: { kind: 'register' }, timeout: '5s' });
  if (res.status !== 200) registerFailed.add(1);
}

// 결과 요약: 전체 + 단계별 RPS, p95, 재시도 전 실패율 → OUT_DIR/<RUN_ID>-summary.json, .txt
export function handleSummary(data) {
  const m = data.metrics;
  const val = (name, key) => (m[name] && m[name].values[key] !== undefined ? m[name].values[key] : null);
  const rows = STAGES.map((st) => {
    const count = val(`http_reqs{stage:${st.rps},attempt:0}`, 'count');
    return {
      target_rps: st.rps,
      seconds: st.sec,
      achieved_rps: count === null ? null : +(count / st.sec).toFixed(1),
      p95_ms: round(val(`http_req_duration{stage:${st.rps}}`, 'p(95)')),
      first_try_fail_rate: val(`hb_first_try_failed{stage:${st.rps}}`, 'rate'),
    };
  });
  const summary = {
    run_id: RUN_ID,
    target: TARGET,
    finished_at: new Date().toISOString(),
    total: {
      requests: val('http_reqs{kind:webhook}', 'count'),
      rps: round(val('http_reqs{kind:webhook}', 'rate')),
      p95_ms: round(val('http_req_duration{kind:webhook}', 'p(95)')),
      first_try_fail_rate: val('hb_first_try_failed', 'rate'),
      retries: val('hb_retries', 'count') || 0,
      gave_up: val('hb_gave_up', 'count') || 0,
      register_failed: MOCKPG_URL ? val('hb_register_failed', 'count') || 0 : null,
    },
    stages: rows,
  };
  const lines = [
    `run_id=${RUN_ID} target=${TARGET}`,
    'target_rps  achieved_rps  p95_ms  first_try_fail_rate',
    ...rows.map((r) => `${pad(r.target_rps, 10)}  ${pad(r.achieved_rps, 12)}  ${pad(r.p95_ms, 6)}  ${r.first_try_fail_rate}`),
    `total: requests=${summary.total.requests} rps=${summary.total.rps} p95_ms=${summary.total.p95_ms} ` +
      `first_try_fail_rate=${summary.total.first_try_fail_rate} retries=${summary.total.retries} gave_up=${summary.total.gave_up} ` +
      `register_failed=${summary.total.register_failed}`,
  ];
  const text = lines.join('\n') + '\n';
  return {
    stdout: text,
    [`${OUT_DIR}/${RUN_ID}-summary.json`]: JSON.stringify(summary, null, 2),
    [`${OUT_DIR}/${RUN_ID}-summary.txt`]: text,
    [`${OUT_DIR}/${RUN_ID}-k6-raw.json`]: JSON.stringify(data),
  };
}

function round(v) {
  return v === null ? null : Math.round(v * 10) / 10;
}
function pad(v, n) {
  return String(v).padStart(n);
}
