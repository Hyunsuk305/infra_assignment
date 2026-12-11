# 최종 전체 재생성 절차 (12/11)

목표 구성: `app_count = 3`, `entry_mode = "lb"`, 패치한 provider(docs/provider-patch.md), DB는 **db-1 Primary + db-2 복제본**으로 새로 시작.
VM은 6대입니다 (bastion, app-1~3, db-1, db-2). 모든 명령은 PC PowerShell, 저장소 루트에서. apply·destroy는 사람이 실행합니다.
📸 = 캡처할 지점. 시각은 `Get-Date -Format HH:mm:ss`를 같은 창에서 바로 실행해 함께 캡처합니다.

## 0. 시작 전 (지금 VM이 살아 있을 때)
| 할 일 | 명령 |
|---|---|
| 측정·시나리오 결과를 PC로 가져오기 (destroy하면 VM 디스크·백업 볼륨이 모두 사라짐) | `scp "hb-bastion:/srv/hookbook/k6-results/*-summary.*" evidence\04-load\` |
| 저장소 커밋·push | `git status` 확인 후 |
| app-3용 .env | `Copy-Item .deploy\hb-app-2.env .deploy\hb-app-3.env` 후 파일에서 `NODE_NAME=app-3`로 고침 |
| tfvars 수정 | `app_count = 3`, `entry_mode = "lb"`, `bootstrap_egress_open = true`, **`entry_lb_restrict_source = true`** (확정: S4 12/11에서 PC 위조는 연결 실패, bastion 정상 결제는 실패 0으로 동작 확인, docs/s4.md 5장) |
| 패치한 provider | `$env:TF_CLI_CONFIG_FILE = "$PWD\.provider-build\dev.tfrc"` (LB가 state에 있으므로 destroy에도 필요) |

## 1. 순서
| # | 할 일 | 명령 | 확인 / 📸 |
|---|---|---|---|
| 1 | 지금 상태 plan (오류 없는지만) | `terraform -chdir=terraform plan` | app-3 추가, LB members 변경 등이 보이면 정상 |
| 2 | 전체 삭제 | `terraform -chdir=terraform destroy` | 📸 `Destroy complete!` + 시각 |
| 3 | 생성 plan 저장 | `terraform -chdir=terraform plan -out rebuild.plan` | VM 6, LB 1(`network_id`가 app 티어), precondition(user_data ≤ 1000B) 오류 없음 |
| 4 | 생성 | `terraform -chdir=terraform apply rebuild.plan` | 📸 `Apply complete!` + 시각 |
| 5 | 콘솔 인스턴스 목록 (보기만) | 웹 콘솔 → Instances | 📸 6대 Running |
| 6 | 새 SSH 설정 | `terraform -chdir=terraform output -raw ssh_config` → `~/.ssh/config`의 hb-* 부분 교체 | 공인 IP가 바뀌었는지 |
| 7 | 옛 호스트 키 지우기 (VM을 새로 만들어 키가 바뀜) | 아래 7번 명령 | - |
| 8 | 6대 cloud-init·MTU | 아래 8번 명령 | 모두 `status: done`, NIC `mtu 1450`. 실패한 VM은 docs/vm-mtu.md "수동 단계" |
| 9 | Docker 설치 확인 | 아래 9번 명령 | 6대 모두 버전 출력 |
| 10 | 외부 통신 닫기 | tfvars `bootstrap_egress_open = false` → `terraform -chdir=terraform plan` → `apply` | ACL 규칙 삭제만 |
| 11 | 진입점 IP가 바뀌었으면 | `.deploy\hb-bastion.env`의 `ENTRY_PUBLIC_IP` 수정 (`terraform -chdir=terraform output -raw entry_public_ip`) | 다음 단계에서 `-RenewCert` |
| 12 | 이미지 반입 | `.\scripts\load-images.ps1` | app 수는 terraform output에서 3대로 읽음 |
| 13 | 배포 (db-1 → db-2 → app-1~3 → bastion) | `.\scripts\deploy.ps1 -RenewCert -PrimaryDb 10.10.3.11` | 끝에 "규칙·대시보드 마운트 확인" 통과 |
| 14 | DB 복제 | `ssh hb-db-1 bash /srv/hookbook/sync-mode.sh status` | db-2가 streaming |
| 15 | `/readyz` 3대 | 아래 15번 명령 | 📸 `200 200 200` |
| 16 | 결제 처리 | 아래 16번 명령 → 관리자 화면(터널, README) 이벤트 목록 | 📸 `processed` + 처리 노드 |
| 17 | 진입점 부하 확인 (k6가 결제를 Mock PG에 먼저 등록하므로 `VERIFY_WITH_PG=true`여도 거부 없음) | bastion: `bash /srv/hookbook/k6/run.sh rebuild-check "5:20"` | `first_try_fail_rate=0`, `register_failed=0`, 응답 노드 3개 |
| 18 | 모니터링 (17번 끝나고 1분 뒤) | 터널 후 Prometheus Targets, Alerts | 📸 app-1~3·db-1·db-2·bastion UP, 알림 Inactive (`ForgedEventRejected`가 뜨면 17번 `register_failed` 확인) |
| 19 | 백업 | `ssh hb-bastion systemctl list-timers hb-backup.timer --no-pager` | 다음 실행 시각 |
| 20 | 마지막 plan | `terraform -chdir=terraform plan` | 📸 `No changes` |

7번 (공인 IP·사설 IP 모두):
```powershell
foreach ($ip in @((terraform -chdir=terraform output -json private_ips | ConvertFrom-Json).PSObject.Properties.Value) + @((terraform -chdir=terraform output -raw bastion_public_ip))) { ssh-keygen -R $ip 2>$null | Out-Null }
```
처음 접속할 때 새 키를 받을지 물으면 `yes`.

8번:
```powershell
foreach ($h in 'hb-bastion','hb-app-1','hb-app-2','hb-app-3','hb-db-1','hb-db-2') { "== $h"; ssh $h "cloud-init status; ip link | grep -E '^[0-9]+: e.*mtu'" }
```

9번:
```powershell
foreach ($h in 'hb-bastion','hb-app-1','hb-app-2','hb-app-3','hb-db-1','hb-db-2') { "== $h"; ssh $h "docker version --format '{{.Server.Version}}'" }
```

15번:
```powershell
ssh hb-bastion "for i in 1 2 3; do curl -s -o /dev/null -w '%{http_code} ' http://10.10.2.1`$i:8000/readyz; done; echo"
```

16번 (Mock PG로 정상 결제 1건 → 웹훅 → 처리):
```powershell
ssh hb-bastion "curl -s -X POST -H Content-Type:application/json -d '{}' http://127.0.0.1:8080/api/pay"
```

## 2. 바뀌는 것 / 그대로인 것
| 항목 | 내용 |
|---|---|
| app 3대 | HAProxy 백엔드 server 줄과 Prometheus app 수집 대상은 `deploy.ps1`이 app 수에 맞춰 만듦 (`config/app/haproxy.cfg`의 `# >>> app servers`, `config/monitoring/targets/apps.yml`). `load-images.ps1`·`deploy.ps1`은 `-AppCount`를 안 주면 terraform output에서 읽음 |
| 시크릿 | `.deploy/*.env` 그대로 사용 (DB 비밀번호로 새 DB를 초기화). S4 뒤라면 웹훅 키는 k2, `VERIFY_WITH_PG=true` 상태 |
| DB | 새 디스크라 데이터 없음. db-1이 Primary(`-PrimaryDb 10.10.3.11`), db-2는 `init-standby.sh`로 복제 |
| 진입점 IP | CloudStack이 새로 줌 → 바뀌면 11·13번(-RenewCert) 필요. 관리자 화면은 bastion 터널 |
| known_hosts | 같은 IP라도 VM 호스트 키가 바뀌므로 7번 필수 |
