// 가상 쇼핑몰 + Mock PG 콘솔 (PLAN.md 5.2). 빌드 도구 없이 순수 JavaScript, 2초마다 polling.
"use strict";

const POLL_MS = 2000;
const $ = (id) => document.getElementById(id);
const fmt = new Intl.NumberFormat("ko-KR");
const n = (v) => (v == null ? "-" : fmt.format(v));

// 더미 상품. 가맹점을 나눠서 관리자 화면의 가맹점별 정산이 보이게 함
const PRODUCTS = [
  { name: "머그컵", price: 12000, merchant: "m-0001" },
  { name: "면 티셔츠", price: 25000, merchant: "m-0002" },
  { name: "스프링 노트", price: 4500, merchant: "m-0003" },
];

async function api(path, body) {
  const opts = body === undefined ? { cache: "no-store" }
    : { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(body) };
  const r = await fetch(path, opts);
  const data = await r.json().catch(() => ({}));
  if (!r.ok) {
    const d = data.detail;
    throw new Error(`HTTP ${r.status}` + (d ? ": " + (typeof d === "string" ? d : JSON.stringify(d)) : ""));
  }
  return data;
}

// ---- 상품 + 결제 ----
function renderProducts() {
  $("products").replaceChildren(...PRODUCTS.map((p) => {
    const box = document.createElement("div");
    box.className = "product";
    const name = document.createElement("span");
    name.className = "name";
    name.textContent = p.name;
    const price = document.createElement("span");
    price.className = "price";
    price.textContent = `${n(p.price)}원`;
    const shop = document.createElement("span");
    shop.className = "muted";
    shop.textContent = `가맹점 ${p.merchant}`;
    const btn = document.createElement("button");
    btn.type = "button";
    btn.textContent = "결제";
    btn.addEventListener("click", () => pay(p, btn));
    box.append(name, price, shop, btn);
    return box;
  }));
}

async function pay(p, btn) {
  btn.disabled = true;
  try {
    const r = await api("/api/pay", { merchant_id: p.merchant, amount: p.price, run_id: "shop" });
    $("pay-result").textContent = `${p.name} 결제 생성: ${r.event_id} → 웹훅 발송 (run_id: shop)`;
    watch("shop");
  } catch (e) {
    $("pay-result").textContent = "결제 실패: " + e.message;
  } finally {
    btn.disabled = false;
  }
}

// ---- 연속 결제 ----
async function burst(ev) {
  ev.preventDefault();
  const btn = ev.submitter;
  if (btn) btn.disabled = true;
  try {
    const r = await api("/api/burst", {
      count: Number($("burst-count").value),
      rate: Number($("burst-rate").value),
      merchants: Number($("burst-merchants").value),
    });
    $("burst-result").textContent = `시작: run_id ${r.run_id} · ${n(r.count)}건 · 초당 ${r.rate}건`;
    watch(r.run_id);
  } catch (e) {
    $("burst-result").textContent = "시작 실패: " + e.message;
  } finally {
    if (btn) btn.disabled = false;
  }
}

// ---- 보안 시연 ----
async function forge(mode, btn) {
  btn.disabled = true;
  try {
    const r = await api("/api/forge", { mode });
    const items = r.results.map((x) => {
      const li = document.createElement("li");
      const code = x.status_code ?? "연결 실패";
      li.textContent = `${new Date().toLocaleTimeString("en-GB")} ` +
        `${btn.textContent} → ${code}` + (x.error ? ` (${x.error})` : "") + ` · ${x.event_id}`;
      li.className = x.status_code === 401 ? "good" : "bad";
      return li;
    });
    $("forge-result").prepend(...items);
  } catch (e) {
    const li = document.createElement("li");
    li.textContent = `${btn.textContent} 실패: ${e.message}`;
    li.className = "bad";
    $("forge-result").prepend(li);
  } finally {
    btn.disabled = false;
  }
}

// ---- 발송 현황 ----
let timer = null;
function watch(runId) {
  $("sent-run").value = runId;
  clearTimeout(timer);
  refresh();
}

async function refresh() {
  const run = $("sent-run").value.trim();
  try {
    const r = await api("/api/sent?run_id=" + encodeURIComponent(run));
    const s = r.summary;
    $("m-sent").textContent = n(s.sent);
    $("m-delivered").textContent = n(s.delivered);
    $("m-retrying").textContent = n(s.retrying);
    $("m-pending").textContent = n(s.pending);
    $("m-failed").textContent = n(s.failed);
    $("m-attempts").textContent = n(s.total_attempts);
    $("sent-error").textContent = "";
    $("sent-events").replaceChildren(...r.events.slice(-20).reverse().map((e) => {
      const tr = document.createElement("tr");
      for (const [text, cls] of [[e.event_id], [e.status, { delivered: "good", retrying: "warn", failed: "bad" }[e.status]],
                                 [n(e.attempts), "num"], [e.last_code ?? "-", "num"]]) {
        const td = document.createElement("td");
        td.textContent = text;
        if (cls) td.className = cls;
        tr.appendChild(td);
      }
      return tr;
    }));
  } catch (e) {
    $("sent-error").textContent = "조회 실패: " + e.message;
  }
  timer = setTimeout(refresh, POLL_MS);
}

document.addEventListener("DOMContentLoaded", () => {
  renderProducts();
  $("burst-form").addEventListener("submit", burst);
  $("sent-form").addEventListener("submit", (ev) => { ev.preventDefault(); watch($("sent-run").value.trim()); });
  for (const btn of document.querySelectorAll("[data-forge]")) {
    btn.addEventListener("click", () => forge(btn.dataset.forge, btn));
  }
  $("copy-run").addEventListener("click", async () => {
    try {
      await navigator.clipboard.writeText($("sent-run").value);
      $("copy-run").textContent = "복사됨";
    } catch {
      $("sent-run").select(); // 클립보드가 막히면 선택만 해 둠
    }
    setTimeout(() => { $("copy-run").textContent = "run_id 복사 (관리자 화면 대사용)"; }, 1500);
  });
  refresh();
});
