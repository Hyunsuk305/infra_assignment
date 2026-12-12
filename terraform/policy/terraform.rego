# Conftest 정책 (docs/static-analysis.md). Terraform HCL을 그대로 검사합니다 (plan 없이, 자격 증명 없이).
#   conftest test --parser hcl2 --combine -p terraform/policy terraform/*.tf
# --combine: 변수(variables.tf)·locals(acl.tf, network.tf)가 여러 파일에 나뉘어 있어 한꺼번에 읽음.
# 입력 = [{path, contents}]. 식은 "${...}" 문자열로 들어오므로 아래 도우미로 변수·local 참조를 한 단계 풉니다.
#
#   ① ACL에서 22번(SSH)을 0.0.0.0/0에 열지 않기
#   ② DB 티어 5432는 정해진 출발지만: app 티어, public 티어(bastion 백업), DB 티어 안의 /32(db-1↔db-2 복제)
#   ③ VM(cloudstack_instance)에 tags project·env·role 필수
package main

import rego.v1

world := "0.0.0.0/0"

files := [f.contents | some f in input]

# ---- 도우미: local·변수 찾기 ------------------------------------------------------
local_value(name) := v if {
	some c in files
	some blk in c.locals
	v := blk[name]
}

var_def(name) := d if {
	some c in files
	d := c.variable[name][0]
}

# "${var.NAME}" 또는 "${var.NAME.attr}" → NAME
var_name(s) := m[0][1] if {
	m := regex.find_all_string_submatch_n(`^\$\{var\.([A-Za-z0-9_]+)(\.[A-Za-z0-9_]+)?\}$`, s, 1)
	count(m) == 1
}

# "${local.NAME}" → NAME
local_name(s) := m[0][1] if {
	m := regex.find_all_string_submatch_n(`^\$\{local\.([A-Za-z0-9_]+)\}$`, s, 1)
	count(m) == 1
}

# 변수의 validation이 0.0.0.0/0을 막는지
var_blocks_world(d) if {
	some v in d.validation
	contains(v.condition, sprintf("!= \"%s\"", [world]))
}

# 변수가 0.0.0.0/0이 될 수 있음: 기본값에 들어 있거나, 기본값도 막는 validation도 없음
var_may_be_world(name) if {
	d := var_def(name)
	some x in d.default
	x == world
}

var_may_be_world(name) if {
	d := var_def(name)
	not d.default
	not var_blocks_world(d)
}

# 출발지 식(문자열 하나 또는 목록)이 0.0.0.0/0일 수 있는지 (local은 한 단계만 풂)
open_direct(c) if {
	is_string(c)
	contains(c, world)
}

open_direct(c) if {
	is_array(c)
	some x in c
	contains(x, world)
}

open_direct(c) if {
	is_string(c)
	var_may_be_world(var_name(c))
}

open_direct(c) if {
	is_array(c)
	some x in c
	var_may_be_world(var_name(x))
}

may_be_world(c) if open_direct(c)

may_be_world(c) if {
	is_string(c)
	open_direct(local_value(local_name(c)))
}

# 포트 식이 p를 포함하는지 ("22", "1-1024")
covers(port, p) if port == sprintf("%d", [p])

covers(port, p) if {
	m := regex.find_all_string_submatch_n(`^(\d+)-(\d+)$`, port, 1)
	to_number(m[0][1]) <= p
	p <= to_number(m[0][2])
}

# ---- ACL ingress 규칙 모으기 -------------------------------------------------------
# (1) locals.ingress.<티어> 목록 (acl.tf의 dynamic "rule"이 이것으로 만들어짐)
acl_ingress contains {"tier": tier, "port": e.port, "cidrs": e.cidrs, "desc": object.get(e, "desc", "")} if {
	some c in files
	some blk in c.locals
	some tier, rules in blk.ingress
	some e in rules
}

# (2) 리소스에 직접 적은 rule 블록 (protocol all은 모든 포트)
acl_ingress contains {"tier": name, "port": port, "cidrs": r.cidr_list, "desc": object.get(r, "description", "")} if {
	some typ in {"cloudstack_network_acl_ruleset", "cloudstack_network_acl_rule"}
	some c in files
	some name, blocks in c.resource[typ]
	some b in blocks
	some r in b.rule
	r.action == "allow"
	r.traffic_type == "ingress"
	port := object.get(r, "port", "1-65535")
	r.protocol != "icmp"
}

# ① SSH를 0.0.0.0/0에 열지 않기
deny contains msg if {
	some r in acl_ingress
	covers(r.port, 22)
	may_be_world(r.cidrs)
	msg := sprintf("① ACL %s: 22번(SSH)이 0.0.0.0/0에 열릴 수 있음 (%s, 출발지 %v)", [r.tier, r.desc, r.cidrs])
}

# ② DB 티어 5432 출발지 제한
db_allowed_elem(x) if x == "${var.tier_cidrs.app}" # app 티어: 앱이 DB에 접속

db_allowed_elem(x) if x == "${var.tier_cidrs.public}" # public 티어: bastion의 백업(pg_dump)

db_allowed_elem(x) if regex.match(`^\$\{cidrhost\(var\.tier_cidrs\.db, [^}]*\)\}/32$`, x) # DB 티어 안의 한 대: 복제

db_allowed_list(c) if {
	is_array(c)
	count(c) > 0
	every x in c {
		db_allowed_elem(x)
	}
}

db_allowed(c) if db_allowed_list(c)

db_allowed(c) if {
	is_string(c)
	db_allowed_list(local_value(local_name(c)))
}

deny contains msg if {
	some r in acl_ingress
	r.tier == "db"
	covers(r.port, 5432)
	not db_allowed(r.cidrs)
	msg := sprintf("② ACL db: 5432가 허용 출발지(app 티어, public 티어 백업, DB 티어 /32 복제) 밖에 열림 (%s, 출발지 %v)", [r.desc, r.cidrs])
}

# ③ VM tags project·env·role
required_tags := {"project", "env", "role"}

# tags = merge(local.tags, { role = "app" }) 같은 식: 인라인 키 + local.tags의 키
inline_keys(t) := {m[1] | some m in regex.find_all_string_submatch_n(`([A-Za-z_]+)\s*=`, t, -1)}

local_tag_keys(t) := object.keys(local_value("tags")) if {
	contains(t, "local.tags")
} else := set()

tag_keys(t) := object.keys(t) if is_object(t)

tag_keys(t) := inline_keys(t) | local_tag_keys(t) if is_string(t)

deny contains msg if {
	some c in files
	some name, blocks in c.resource.cloudstack_instance
	some b in blocks
	missing := required_tags - tag_keys(object.get(b, "tags", {}))
	count(missing) > 0
	msg := sprintf("③ VM cloudstack_instance.%s: tags에 %v 없음 (project, env, role 필수)", [name, sort(missing)])
}
