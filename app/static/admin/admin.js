// HookBook 관리자 대시보드 (PLAN.md 5.1). 빌드 도구 없이 순수 JavaScript, 2초마다 polling.
"use strict";

const POLL_MS = 2000;
const HISTORY = 150; // 2초 × 150 = 5분
const $ = (id) => document.getElementById(id);

// ---- 관리자 키: sessionStorage에만 저장, 막혀 있으면 메모리 변수로 대체 ----
let memoryKey = "";
function getKey() {
  try { return sessionStorage.getItem("hb-admin-key") || memoryKey; } catch { return memoryKey; }
}
function setKey(value) {
  memoryKey = value;
  try {
    if (value) sessionStorage.setItem("hb-admin-key", value);
    else sessionStorage.removeItem("hb-admin-key");
  } catch { /* 메모리 변수만 사용 */ }
}

class AuthError extends Error {}

async function api(path) {
  const ctrl = new AbortController();
  const timer = setTimeout(() => ctrl.abort(), 3000); // 페일오버 중 오래 붙잡히지 않게
  try {
    const r = await fetch(path, { headers: { "X-Admin-Key": getKey() }, signal: ctrl.signal,
                                  cache: "no-store" });
    const node = r.headers.get("X-Served-By");
    if (node) $("served-by").textContent = node;
    if (r.status === 401) throw new AuthError("관리자 키가 틀렸습니다");
    if (!r.ok) {
      let msg = `HTTP ${r.status}`;
      try { msg += ": " + (await r.json()).detail; } catch { /* 본문 없음 */ }
      throw new Error(msg);
    }
    return await r.json();
  } finally {
    clearTimeout(timer);
  }
}

// ---- 표시 도우미 (서버 값은 항상 textContent로 넣음) ----
const fmt = new Intl.NumberFormat("ko-KR");
const n = (v) => (v == null ? "-" : fmt.format(v));
function timeOf(iso) {
  return iso ? new Date(iso).toLocaleTimeString("en-GB") : "-";
}
function ago(iso) {
  if (!iso) return "-";
  const s = Math.max(0, Math.round((Date.now() - Date.parse(iso)) / 1000));
  return `${timeOf(iso)} (${s}초 전)`;
}
function row(cells, className) {
  const tr = document.createElement("tr");
  if (className) tr.className = className;
  for (const c of cells) {
    const td = document.createElement("td");
    if (typeof c === "object" && c !== null) {
      td.textContent = c.text;
      if (c.num) td.className = "num";
    } else {
      td.textContent = c;
    }
    tr.appendChild(td);
  }
  return tr;
}
function fill(tbodyId, rows) {
  $(tbodyId).replaceChildren(...rows);
}
function setConn(ok, text) {
  const el = $("conn");
  el.textContent = text;
  el.className = "badge " + (ok ? "ok" : "err");
}

// ---- 실시간 그래프 (SVG 꺾은선, 외부 라이브러리 없음) ----
const series = []; // {t, recv, err}
let prev = null;   // 직전 stats {t, received, rejected}

function pushPoint(recv, err) {
  series.push({ t: Date.now(), recv, err });
  while (series.length > HISTORY) series.shift();
  drawChart();
}

function drawChart() {
  const svg = $("chart");
  const W = 600, H = 160;
  const max = Math.max(1, ...series.map((p) => Math.max(p.recv, p.err)));
  const x = (i) => (W * (i + HISTORY - series.length)) / (HISTORY - 1);
  const y = (v) => H - 4 - ((H - 8) * v) / max;
  const line = (key) => series.map((p, i) => `${x(i).toFixed(1)},${y(p[key]).toFixed(1)}`).join(" ");
  const ns = "http://www.w3.org/2000/svg";
  const nodes = [];
  for (const frac of [0.25, 0.5, 0.75]) {
    const g = document.createElementNS(ns, "line");
    g.setAttribute("class", "grid");
    g.setAttribute("x1", 0); g.setAttribute("x2", W);
    g.setAttribute("y1", y(max * frac)); g.setAttribute("y2", y(max * frac));
    nodes.push(g);
  }
  for (const key of ["recv", "err"]) {
    const pl = document.createElementNS(ns, "polyline");
    pl.setAttribute("class", key);
    pl.setAttribute("points", line(key));
    nodes.push(pl);
  }
  svg.replaceChildren(...nodes);
  const last = series[series.length - 1];
  $("c-recv").textContent = last ? last.recv.toFixed(1) : "-";
  $("c-err").textContent = last ? String(last.err) : "-";
  $("c-max").textContent = max.toFixed(1);
}

// ---- 주기 갱신: stats + events ----
function renderStats(s) {
  $("s-received").textContent = n(s.received_total);
  $("s-processed").textContent = n(s.processed_total);
  $("s-queue").textContent = n(s.queue_depth);
  $("s-lag").textContent = s.lag_seconds.toFixed(1);
  $("s-rps").textContent = s.rps_1m.toFixed(1);
  $("s-rejected").textContent = n(s.rejected_total);
  $("s-rejected").className = s.rejected_total > 0 ? "bad" : "";

  const busy = s.nodes.some((x) => x.recent_10s > 0);
  fill("nodes", s.nodes.map((x) => {
    const stale = !x.last_received_at || Date.now() - Date.parse(x.last_received_at) > 10000;
    return row([x.node, { text: n(x.recent_10s), num: true }, { text: n(x.recent_5m), num: true },
                ago(x.last_received_at)], busy && x.recent_10s === 0 && stale ? "idle" : "");
  }));

  // 그래프: 누적 수신 증가분 ÷ 경과 초, 거부 증가분은 에러로 더함
  const now = Date.now();
  if (prev) {
    const dt = Math.max(0.5, (now - prev.t) / 1000);
    const recv = Math.max(0, s.received_total - prev.received) / dt;
    const rejected = Math.max(0, s.rejected_total - prev.rejected);
    pushPoint(recv, rejected);
  }
  prev = { t: now, received: s.received_total, rejected: s.rejected_total };
}

function renderEvents(list) {
  fill("events", list.map((e) => row([
    e.event_id, e.event_type.replace("payment.", ""), e.merchant_id,
    { text: n(e.amount), num: true }, e.status, e.reject_reason || "", e.served_by,
    timeOf(e.received_at),
  ], e.status === "rejected" ? "rejected" : "")));
}

let pollTimer = null;
async function poll() {
  try {
    const status = $("ev-status").value;
    const [s, ev] = await Promise.all([
      api("/api/admin/stats"),
      api("/api/admin/events?limit=50" + (status ? `&status=${status}` : "")),
    ]);
    renderStats(s);
    renderEvents(ev);
    setConn(true, "정상");
  } catch (e) {
    if (e instanceof AuthError) return showLogin(e.message);
    setConn(false, "조회 실패: " + (e.name === "AbortError" ? "응답 없음" : e.message));
    pushPoint(0, 1);
  }
  if ($("recon-auto").checked && $("recon-run").value) reconcile().catch(() => {});
  pollTimer = setTimeout(poll, POLL_MS);
}

// ---- 정산 조회 ----
async function settlements(ev) {
  ev?.preventDefault();
  const q = new URLSearchParams();
  if ($("settle-date").value) q.set("date", $("settle-date").value);
  if ($("settle-merchant").value) q.set("merchant_id", $("settle-merchant").value.trim());
  try {
    const list = await api("/api/admin/settlements?" + q);
    let total = 0, approved = 0, canceled = 0;
    for (const r of list) { total += r.total_amount; approved += r.approved_count; canceled += r.canceled_count; }
    $("settle-sum").textContent =
      `합계 ${n(total)}원 · 승인 ${n(approved)}건 · 취소 ${n(canceled)}건 (${list.length}행)`;
    fill("settlements", list.map((r) => row([
      r.settle_date, r.merchant_id, { text: n(r.total_amount), num: true },
      { text: n(r.approved_count), num: true }, { text: n(r.canceled_count), num: true },
    ])));
  } catch (e) {
    if (e instanceof AuthError) return showLogin(e.message);
    $("settle-sum").textContent = "조회 실패: " + e.message;
  }
}

// ---- 대사 결과 ----
function stat(label, value, cls) {
  const div = document.createElement("div");
  div.className = "card stat";
  const span = document.createElement("span");
  span.textContent = label;
  const b = document.createElement("b");
  b.textContent = n(value);
  if (cls) b.className = cls;
  div.append(span, b);
  return div;
}

async function reconcile(ev) {
  ev?.preventDefault();
  const run = $("recon-run").value.trim();
  if (!run) return;
  try {
    const r = await api("/api/admin/reconcile?run_id=" + encodeURIComponent(run));
    const m = r.mock_pg;
    const inFlight = (m.pending || 0) + (m.retrying || 0);
    $("recon").replaceChildren(
      stat("보낸 건수", r.sent),
      stat("저장 건수", r.stored),
      // 아직 발송 중인 건은 유실이 아니라 대기라서 주황색
      stat("유실", r.missing, r.missing === 0 ? "good" : inFlight > 0 ? "warn" : "bad"),
      stat("중복", r.duplicate, r.duplicate === 0 ? "good" : "bad"),
      stat("거부", r.rejected, r.rejected === 0 ? "" : "bad"),
      stat("정산 불일치", r.settlement_mismatch, r.settlement_mismatch === 0 ? "good" : "bad"),
    );
    $("recon-detail").textContent =
      `Mock PG: 발송 성공 ${n(m.delivered)} · 재시도 중 ${n(m.retrying)} · 대기 ${n(m.pending)} · ` +
      `최종 실패 ${n(m.failed)} · 재시도한 건 ${n(m.retried_events)} | DB 미처리 ${n(r.pending)}` +
      (r.missing_sample.length ? ` | 유실 예: ${r.missing_sample.slice(0, 3).join(", ")}` : "");
  } catch (e) {
    if (e instanceof AuthError) return showLogin(e.message);
    $("recon-detail").textContent = "대조 실패: " + e.message;
  }
}

// ---- 화면 전환 ----
function showLogin(message) {
  clearTimeout(pollTimer);
  setKey("");
  $("dash").hidden = true;
  $("logout").hidden = true;
  $("login").hidden = false;
  $("login-error").hidden = !message;
  $("login-error").textContent = message || "";
  $("key-input").focus();
}

function showDash() {
  $("login").hidden = true;
  $("dash").hidden = false;
  $("logout").hidden = false;
  clearTimeout(pollTimer);
  poll();
}

function todayKst() {
  // 정산 날짜는 KST 기준 (PLAN.md 4.5)
  return new Date(Date.now() + 9 * 3600 * 1000).toISOString().slice(0, 10);
}

document.addEventListener("DOMContentLoaded", () => {
  $("settle-date").value = todayKst();
  $("login-form").addEventListener("submit", (ev) => {
    ev.preventDefault();
    setKey($("key-input").value.trim());
    $("key-input").value = "";
    showDash();
  });
  $("logout").addEventListener("click", () => showLogin(""));
  $("settle-form").addEventListener("submit", settlements);
  $("recon-form").addEventListener("submit", reconcile);
  $("ev-status").addEventListener("change", () => { clearTimeout(pollTimer); poll(); });
  // 쇼핑몰 화면에서 넘어온 run_id (예: /admin/#run=run-2026...)
  const m = location.hash.match(/run=([A-Za-z0-9._-]{1,64})/);
  if (m) $("recon-run").value = m[1];
  if (getKey()) showDash(); else showLogin("");
});
