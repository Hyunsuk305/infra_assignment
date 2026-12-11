#!/bin/bash
# bastion에서 k6 부하 테스트 실행 (grafana/k6 컨테이너). 결과는 /srv/hookbook/k6-results/<RUN_ID>-summary.{json,txt}
#   bash /srv/hookbook/k6/run.sh <이름> [STAGES]
#   예) bash /srv/hookbook/k6/run.sh before-sync                    # 10→50→100→150 RPS, 단계별 180초 (PLAN.md M1)
#       bash /srv/hookbook/k6/run.sh repl-async "30:120,100:180"     # RPS:초 목록
#       bash /srv/hookbook/k6/run.sh s1-lb "30:300"                  # S1: 30 RPS 5분
# k6는 compose 네트워크(hookbook_hb)에 붙어 웹훅마다 결제를 Mock PG(http://mock-pg:8443)에 먼저 등록 (VERIFY_WITH_PG=true 대비)
# 서명 키는 bastion .env의 MOCKPG_KEY_ID·MOCKPG_SECRET(= app WEBHOOK_SECRETS의 같은 키), 진입점은 ENTRY_PUBLIC_IP
set -euo pipefail
cd "$(dirname "$0")"

NAME="${1:?사용법: bash run.sh <이름> [RPS:초,RPS:초,...]}"
STAGES="${2:-10:180,50:180,100:180,150:180}"
ENV_FILE=/srv/hookbook/.env
OUT=/srv/hookbook/k6-results
K6_IMAGE=grafana/k6:1.8.3

env_get() { sed -n "s/^$1=//p" "$ENV_FILE" | tail -1 | sed -E 's/[[:space:]]+#.*$//; s/[[:space:]]+$//'; }

ENTRY="$(env_get ENTRY_PUBLIC_IP)"
export KEY_ID="$(env_get MOCKPG_KEY_ID)"; KEY_ID="${KEY_ID:-k1}"
export SECRET="$(env_get MOCKPG_SECRET)"
[ -n "$ENTRY" ] && [ -n "$SECRET" ] || { echo "$ENV_FILE 에 ENTRY_PUBLIC_IP, MOCKPG_SECRET이 필요합니다." >&2; exit 1; }
export TARGET="https://$ENTRY/webhooks/payments"
export RUN_ID="${NAME}-$(date +%m%d-%H%M%S)"
export STAGES

mkdir -p "$OUT"
# k6 컨테이너 사용자(uid 12345)가 결과를 쓸 수 있게
chmod 777 "$OUT"
echo "[$(date +%T.%3N)] k6 시작 RUN_ID=$RUN_ID STAGES=$STAGES → $TARGET"
# 비밀 값은 -e 이름만 넘김 (명령줄·ps에 값이 보이지 않게)
docker run --rm -i --network hookbook_hb -e MOCKPG_URL=http://mock-pg:8443 \
  -e TARGET -e KEY_ID -e SECRET -e RUN_ID -e STAGES -e OUT_DIR=/results \
  -v "$PWD/webhook-load.js:/scripts/webhook-load.js:ro" -v "$OUT:/results" \
  "$K6_IMAGE" run --quiet /scripts/webhook-load.js || echo "(k6 종료 코드 $? — 기준(threshold) 미달이어도 결과 파일은 저장됨)"
echo "[$(date +%T.%3N)] k6 끝. 결과: $OUT/$RUN_ID-summary.txt"
