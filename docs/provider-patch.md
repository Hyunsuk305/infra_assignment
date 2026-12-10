# CloudStack provider v0.7.0 패치와 LB state 맞추기 (12/10)

## 1. 문제
`entry_mode = "lb"` apply 중 provider가 panic으로 죽었습니다.
```
panic: runtime error: invalid memory address or nil pointer dereference
resourceCloudStackLoadBalancerRuleRead ... resource_cloudstack_loadbalancer_rule.go:274
```
- v0.7.0의 LB 규칙 Read는 매번 `listAutoScaleVmGroups`(자동 확장 그룹 목록)를 부릅니다. 이 호출이 실패하면 경고만 남기고 nil 결과를 그대로 읽어 죽습니다 (274번 줄, Update 403번 줄도 같음). 실패 이유는 학교 계정에 자동 확장 API 권한이 없어서로 **추정**합니다.
- 설정(`protocol`, `cidrlist`, `network_id`)과 관계없이 항상 부르므로 entry.tf로는 피할 수 없습니다.
- Create는 LB를 만든 뒤 Read를 부르다가 죽었기 때문에 **LB는 CloudStack에 있지만 Terraform state에는 없습니다**. import도 Read를 부르므로 원래 provider로는 맞출 수 없습니다.

| 버전 | 쓸 수 있나 |
|---|---|
| v0.7.0 (지금), v0.6.0 | 같은 코드 → panic |
| v0.5.0 이하 | 이 코드는 없지만 `cloudstack_network_acl_ruleset` 자원이 없음 → 설정 전체가 안 됨 |
| main (12/10 기준) | 아직 안 고쳐짐 |

## 2. 패치 (두 줄)
`terraform/provider-patch/0001-lb-rule-asg-nil-check.patch`
```diff
-	if len(asgGroups.AutoScaleVmGroups) > 0 {
+	if err == nil && asgGroups != nil && len(asgGroups.AutoScaleVmGroups) > 0 {
```
- 조회가 실패하면 "자동 확장 그룹 없음"으로 보고 넘어갑니다. 이 과제는 자동 확장을 쓰지 않으므로 동작 차이가 없습니다.
- 자원 스키마는 바뀌지 않습니다 (패치 전후 `terraform providers schema -json` 결과가 같음, 12/10 확인). 그래서 state를 그대로 쓰고 다른 자원(VM 등)이 다시 만들어지지 않습니다.

## 3. 빌드 (PC, Go 설치 없이 Docker로)
```powershell
.\scripts\build-provider.ps1
```
- v0.7.0 태그(커밋 `7a9e48b`)를 받아 패치를 적용하고 `.provider-build/terraform-provider-cloudstack.exe`와 `.provider-build/dev.tfrc`를 만듭니다 (커밋 안 됨).
- 처음 한 번 `golang:1.26.12-bookworm` 이미지와 Go 의존성을 내려받습니다 (PC에서, 몇 분).

## 4. 이후 모든 terraform 명령은 패치한 provider로
```powershell
$env:TF_CLI_CONFIG_FILE = "$PWD\.provider-build\dev.tfrc"
```
- 저장소 루트에서 실행합니다. 이 PowerShell 창에서만 유효합니다. **새 창을 열면 다시 설정**합니다.
- `Warning: Provider development overrides are in effect`가 나오면 제대로 된 것입니다.
- LB가 state에 들어간 뒤 원래 provider로 `plan`하면 또 panic합니다. 이 설정을 잊지 않습니다.
- `terraform init`은 다시 할 필요가 없습니다.

## 5. state 맞추기 (사람이 실행)
| 순서 | 할 일 | 확인 |
|---|---|---|
| 1 | 3장 빌드, 4장 환경 변수 | 경고 문구 |
| 2 | `terraform -chdir=terraform plan` (entry_mode는 지금처럼 `lb`) | `cloudstack_loadbalancer_rule.entry[0]` **생성 1개만** 나와야 함. apply 하지 않음 |
| 3 | LB ID 확인: 콘솔에서 **보기만** (VPC → 공인 IP 10.0.1.72 → Load Balancing → `hb-entry` 상세의 ID) | UUID 형식 |
| 4 | `terraform -chdir=terraform import 'cloudstack_loadbalancer_rule.entry[0]' <LB ID>` | `Import successful!` (panic 없음) |
| 5 | `terraform -chdir=terraform plan` | `No changes`가 목표. 바뀌는 것이 있으면 apply 전에 결과를 알려 주세요 (특히 `-/+` 다시 만들기) |

- tfvars가 아니라 `-var entry_mode=lb`로 apply했었다면 2·4·5번에 같은 `-var`를 붙입니다.
- 자동 확장 조회가 왜 실패하는지 보고 싶으면 (선택):
  ```powershell
  $env:TF_LOG = "WARN"; terraform -chdir=terraform plan 2>&1 | Select-String "autoscale"; Remove-Item Env:TF_LOG
  ```
  `Failed to check for autoscale VM groups during read: ...` 뒤의 문구가 이유입니다 (보고서용).

## 6. 그 다음
- LB 규칙에 `cidrlist`를 넣는 것은 LB를 **지우고 다시 만드는** 변경(ForceNew)입니다. S1 측정이 끝난 뒤에만 검토합니다 (docs/SCOPE.md 2.2).
- `direct`로 되돌릴 때도 4장 설정을 한 창에서 plan/apply 합니다 (LB 삭제 + 포트 포워딩 생성).
- provider가 공식으로 고쳐지면 4장 설정을 지우고 새 버전으로 `terraform init -upgrade`.

## 7. import 뒤 plan이 replace로 나온 문제 (12/10)
import는 성공했지만 plan이 LB를 다시 만들려고 했습니다.
```
+ network_id = "8ec7725e-..." # forces replacement
  description 비어 있음
```
원인은 provider 0.7.0의 Read 코드입니다 (패치와 무관, 소스 확인):
| 값 | Read 동작 | import 뒤 결과 |
|---|---|---|
| `network_id` | "불필요한 diff를 막으려고" **state에 이미 값이 있을 때만** API의 `networkid`로 채움 | import 직후 state가 비어 있으므로 계속 빈 값. `network_id`는 ForceNew라 replace |
| `description` | 아예 읽지 않음 | 빈 값 (설정은 `"https entry to all app VMs"`) |

즉 provider가 VPC LB의 값을 못 읽는 것이 아니라, import한 자원에 대해 채우지 않는 것입니다. 실제 LB는 app 티어에서 정상 동작합니다.

대응: `terraform/entry.tf`의 `cloudstack_loadbalancer_rule.entry`에
```hcl
lifecycle {
  ignore_changes = [network_id, description]
}
```
| 확인 | 결과 |
|---|---|
| 지금 plan | 이 두 값의 차이를 무시 → `No changes` 목표 (사람이 확인) |
| 새로 만들 때 (12/11 전체 재생성) | `ignore_changes`는 이미 있는 자원의 변경 비교에만 적용됩니다. Create에는 설정값이 그대로 들어가 `network_id`가 app 티어로 전달됩니다 (provider Create 코드가 `network_id`를 그대로 넘김, 로컬에서 `terraform_data`로 "만들 때는 설정값 사용, 이후 변경은 무시" 동작 확인) |
| 대가 | 나중에 `network_id`(app 티어)만 바뀌면 Terraform이 LB를 다시 만들지 않습니다. 티어를 바꾸는 일은 전체 재생성 때뿐이고, 그때는 공인 IP(`ip_address_id`, ForceNew)도 바뀌어 LB가 함께 다시 만들어집니다 |
