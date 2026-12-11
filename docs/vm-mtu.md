# 새 VM 첫 부팅 MTU 문제와 user-data gzip (12/9, docs/SCOPE.md 2.4)

## 증상과 원인
| 항목 | 내용 |
|---|---|
| 증상 | 새 VM(db-2)이 첫 부팅에서 user-data를 받다가 시간 초과 → cloud-init 실패. 손으로 NIC MTU를 1450으로 바꾸자 `/latest/user-data`가 200으로 받아짐 |
| 원인 | VM↔가상 라우터(VR) 경로 MTU는 1450인데 첫 부팅 NIC는 1500. 1450보다 큰 패킷은 ICMP 없이 사라짐(블랙홀). user-data 응답(약 2.3KB)은 TCP 조각 하나가 1450을 넘어서 도착하지 못함. MTU 1450 설정(`bootcmd`)은 user-data 안에 있으므로 "받아야 고칠 수 있는데, 고쳐야 받을 수 있는" 상태 |

## 검토한 방법 (provider `cloudstack/cloudstack` 0.7.0 기준)
| 방법 | 0.7.0에서 | 판단 |
|---|---|---|
| 티어(네트워크) MTU를 Terraform으로 지정 → VR이 DHCP로 1450을 줌 | **안 됨.** `cloudstack_network`, `cloudstack_vpc`에 MTU 인자가 없고 생성 시 `SetPrivatemtu`/`SetPublicmtu`를 부르지 않음 (v0.7.0 소스 확인) | 쓰지 않음. 참고: CloudStack 자체는 네트워크 `privatemtu`/`publicmtu`가 있지만, 존 설정 `allow.end.users.to.specify.vr.mtu`가 true여야 사용자가 지정 가능하고(학교 설정 모름), VR이 그 값을 DHCP option 26으로 VM에 주는지는 문서에서 확인하지 못함 |
| user-data를 gzip으로 줄이기 | **됨.** provider의 `getUserData`는 값이 이미 base64면 그대로 보내고, cloud-init은 gzip user-data를 자동으로 풂 | **채택** |

## 적용한 것 (`terraform/compute.tf`)
- cloud-init 템플릿은 그대로 두고, 렌더링한 뒤 주석 줄(`#` 또는 `# ...`)을 빼고 `base64gzip()`으로 넘깁니다. `#cloud-config`와 셔뱅 `#!/bin/bash`는 남깁니다.
- 크기: 원본 약 2.2~2.4KB → **gzip 771바이트** (VM 5대 모두, 12/9 `terraform console`로 확인). HTTP 헤더(약 300B)를 더해도 MTU 1450 패킷 하나의 본문(약 1398B)에 들어갑니다.
- 상한 검사: gzip 크기가 1000바이트를 넘으면 `plan`이 precondition 오류로 멈춥니다. cloud-init에 내용을 추가할 때 이 한도 안에서 해야 합니다 (주석은 크기에 들어가지 않으니 자유롭게 써도 됨).

## apply할 때 주의
- user_data 값이 바뀌므로 **plan에 기존 VM 5대가 모두 "update in-place"로 나옵니다.** provider 0.7.0은 user_data를 바꿀 때 VM을 **멈추고 → 바꾸고 → 다시 켭니다.** 디스크·데이터는 그대로지만 서비스가 잠시 멈추므로 측정 중에는 apply하지 않습니다.
- 이미 cloud-init이 끝난 VM에는 다시 실행되지 않습니다 (instance-id가 같음). 새 user-data가 의미 있는 것은 **새로 만드는 VM**(12/11 재생성 예행연습, db-2 재생성 등)입니다.
- 지금 VM을 멈추고 싶지 않으면 재생성 예행연습(destroy → apply) 때 함께 반영해도 됩니다.

## 확인 방법 (새 VM에서)
| 순서 | 명령 (VM 안, bash) | 기대 |
|---|---|---|
| 1 | `ip link show \| grep mtu` | 부팅 후에는 1450 (`bootcmd`가 적용됨) |
| 2 | `cloud-init status --long` | `status: done`, 오류 없음 |
| 3 | `test -f /var/lib/cloud/hb-bootstrap-done && docker version` | 파일 있음, Docker 동작 |
| 4 | `sudo cat /var/lib/cloud/instance/user-data.txt \| head -c 2 \| od -An -tx1` | ` 1f 8b` (gzip으로 받았음) |

## 12/11 전체 재생성 때 순서
> 최종 절차(app 3대, lb, 패치한 provider, 캡처 지점)는 docs/rebuild.md. 아래는 cloud-init·MTU 부분만.

| 순서 | 어디서 | 할 일 |
|---|---|---|
| 1 | PC | `terraform plan`에서 VM 5대의 user_data가 바뀌지 않았는지(gzip 버전이 이미 반영됐는지), precondition 오류가 없는지 확인 |
| 2 | PC | `terraform destroy` → `terraform apply` (`bootstrap_egress_open = true`로 첫 부팅) |
| 3 | PC | VM마다 cloud-init 결과 확인 (아래 명령). 모두 `status: done`이면 4번으로 |
| 4 | PC | 실패한 VM만 아래 "수동 단계" → 다시 3번 |
| 5 | PC | `bootstrap_egress_open = false`로 apply → load-images.ps1 → deploy.ps1 (평소 순서) |

3번 명령 (PC PowerShell):
```powershell
foreach ($h in 'hb-bastion','hb-app-1','hb-app-2','hb-db-1','hb-db-2') { "== $h"; ssh $h "cloud-init status; ip link | grep -E '^[0-9]+: e.*mtu'" }
```
각 VM에서 `status: done`, NIC 줄에 `mtu 1450`이 보여야 합니다. 접속이 키 교환에서 끊기면 `ssh -o KexAlgorithms=curve25519-sha256 <호스트>`로 접속합니다.

## 그래도 실패할 때: 수동 단계 (재생성 절차에 넣을 것)
gzip으로도 받지 못하면(예: VR 응답 헤더가 예상보다 큼), 해당 VM에서 MTU를 먼저 맞추고 cloud-init을 다시 돌립니다. db-2에서 MTU를 손으로 바꿨던 것과 같은 접속 경로를 씁니다.

```bash
# 1) 지금 부팅에만 MTU 1450 (재부팅하면 1500으로 돌아감)
for n in /sys/class/net/e*; do sudo ip link set dev "$(basename "$n")" mtu 1450; done

# 2) user-data가 받아지는지 확인 (VR 주소 = 기본 게이트웨이)
VR=$(ip route show default | awk '{print $3}')
curl -s -o /dev/null --max-time 10 -w '%{http_code} %{size_download}B\n' "http://$VR/latest/user-data"   # 200이어야 함

# 3) cloud-init을 처음부터 다시 실행 (재부팅 없이: 재부팅하면 MTU가 1500으로 돌아가 다시 실패)
sudo cloud-init clean --logs
sudo cloud-init init
sudo cloud-init modules --mode=config
sudo cloud-init modules --mode=final
cloud-init status --long          # done 확인. 이후 재부팅부터는 bootcmd가 MTU 1450을 맞춤
```

PC에서 SSH로 접속할 때 키 교환에서 끊기면(MTU 1500 상태, SCOPE.md 2.4) `ssh -o KexAlgorithms=curve25519-sha256 hb-db-2`처럼 작은 키 교환을 지정합니다.
