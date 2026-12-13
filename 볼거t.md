# ZeroLog SSOT & 공용 구간 인덱스 (G-01 ~ G-36 매핑)

> **목적:** 팀원별 담당 기능(`G-01` ~ `G-36`)이 서로 같은 스키마·토픽·트래픽·인프라 설정을 중복 구현하거나 충돌시키지 않도록, **단일 진실 공급원(`SSOT/`)**과 **실행 계층(`modern-nifi`, `Zoose`, `modern-dev`)** 간의 자료 경계 및 산출물 위치를 정의한다.

---

## 1. 계층별 역할과 산출물 크기/성격 구분

작은 단일 설정 파일(`env`, `json`, `yml`)로 동기화되는 **규약(Contract) 계층**과, 대용량 바이너리·ML 모델·실공격 트래픽이 구동되는 **실행(Execution) 계층**을 명확히 분리한다.

| 계층 / 디렉터리 | 성격 및 크기 | 핵심 역할 | 주요 산출물 |
| :--- | :--- | :--- | :--- |
| **`SSOT/`** | 초경량 단일 규약 파일 (`KB` 단위) | 전 계층이 공유하는 **유일한 원본 스키마·환경·룰 정의** | `contracts/cef-contract.json`, `registry/detection-rules.yml`, `env/*.env`, `scripts/sync_ssot.py` |
| **`Z-Login/modern-nifi/`** | 경량 파이프라인 제어 (`KB ~ MB` 단위) | 수집·정규화·DMZ WAF 게이트웨이·K3s 매니페스트 및 E2E 무인 검증 | `nifi-ctl.sh`, `verify-nifi.sh`, `dmz/`, `pipelines/*.json`, `k3s/` |
| **`Z-Login/Zoose/`** | **대형 실행·분석 랩 (`백 MB ~ GB` 단위)** | **GoTestWAF 전체 공격 스위트(317MB+)**, Spark ML 학습/추론, AWS 공격 로그 재생기 | `juice-shop-waf-lab/`, `spark-ml/jobs/`, `reports/gotestwaf/` (Git 제외) |
| **`Z-Login/modern-dev/`** | 애플리케이션 코어 (`MB` 단위) | Control-Plane(Spring Boot), 탐지 엔진, 프론트엔드 UI, DB 스키마 | `control-plane/`, `frontend/`, `db/init/` |

---

## 2. 핵심 공용 구간(Shared Contracts) 및 프로토콜 규약

서로 다른 담당자의 모듈이 맞물리는 **6대 접점**은 개별 수정 대신 반드시 `SSOT/`를 기준으로 동기화한다.

### ① 수집 프로토콜 표준 (`PLAINTEXT` vs `TLS` 경계)
* **내부 클러스터 구간 (`NiFi` ↔ `Kafka` ↔ `Spark ML` / `Detection Engine`):**
  * 과거 Kafka `PLAINTEXT` 브로커에 `SSL` 클라이언트가 접속해 발생하던 프레임 길이 오인(`InvalidReceiveException: Size = 369296129`, 즉 ASCII `'0x16 0x03 0x01...'` TLS ClientHello를 32비트 정수 길이로 해석한 문제)을 방지하기 위해 내부망은 `PLAINTEXT` (`kafka:9092`)로 통일한다.
  * 관련 SSOT: `SSOT/env/global.env` (`KAFKA_SECURITY_PROTOCOL=PLAINTEXT`)
* **외부 수집 경계 (`AWS WAF / CloudTrail / Edge Agent` → `DMZ / Control-Plane`):**
  * 외부 수집 포트는 TLS(HTTPS) 및 테넌트 인증 헤더(`X-Tenant-ID`, `Authorization: Bearer ...`)를 강제한다. (`G-13b`)

### ② 표준 이벤트 스키마 (`ECS` + `CEF` 정규화 계약)
* **WAF / Fluent Bit → Control-Plane (`/api/v1/logs`):**
  * 필수 최상위/중첩 필드: `@timestamp`, `tenant_id`, `log_type`, `status`, `event.id`, `event.outcome`, `message`
  * 누락 시 Control-Plane `LogController`가 즉시 거부하고 `logs-dlq` 인덱스로 라우팅한다. (`G-04b`, `G-05b`)
* **CloudTrail / AWS WAF → NiFi 2.13.0 → Kafka (`normalized.events.v1`):**
  * 정의 파일: `SSOT/contracts/cef-contract.json` (`G-04a`, `G-13a`)
  * 모든 이벤트는 자산·국가(`geoip`)·차단 IP 목록(`threat_intel`) 보강 필드를 포함한 동일 JSON 구조로 직렬화된다. (`G-04c`, `G-13c`)

### ③ 탐지 규칙 단일 원장 (`detection-rules.yml`)
* **정의 파일:** `SSOT/registry/detection-rules.yml` (`G-06a`, `G-06b`)
* **공유 주체:**
  * `Z-Login/Zoose/spark-ml/jobs/` (스트림 규칙 평가 및 ML 피처 결합)
  * `Z-Login/modern-nifi/data/postgres-init/` (DB 초기화 및 탐지 엔진 룰 적재)
* **규칙 ID 체계:**
  * `R-001`, `R-005`: WAF 통과 공격 및 차단 IP 재접근 탐지 (`G-17a`, `G-17b`)
  * `R-002`, `R-004`, `R-006`, `R-007`: CloudTrail 권한 상승·침해 행위 탐지 (`G-16a`, `G-16b`)

### ④ GoTestWAF 실행 및 검증 경계 (`Zoose` ↔ `modern-nifi`)
* **대형 공격 도구 실행 (`Zoose` 경계):**
  * `wallarm/gotestwaf` 컨테이너 및 전체 테스트 케이스(816건: 공격 675건 + 정상 141건)와 PDF/HTML 평가 리포트(`Z-Login/Zoose/reports/`)는 `Zoose` 측에서 구동·보관한다.
* **방어·수집·관제 파이프라인 (`modern-nifi` 경계):**
  * `nifi-waf-gateway` (ModSecurity CRS)가 1차 차단(`403`, 종합 86.06%) 후 `access.json`에 기록하면, `nifi-waf-log-shipper`(Fluent Bit)가 `Read_From_Head On`으로 전량(`logs-waf-juice-shop`) 적재하고 통과 공격(`Bypassed`)은 후단 규칙(`R-001`) 및 ML 스코어링(`G-36`)으로 넘긴다. (`G-18`)

---

## 3. 팀원별 요구사항(`G-01` ~ `G-36`) × 파일 위치 매핑표

| 담당자 | 요구사항 ID | 핵심 기능 요약 | 구현·검증 위치 (코드 / 설정 / 랩) |
| :--- | :--- | :--- | :--- |
| **H-001**<br>(인프라) | `G-01`, `G-03`, `G-10`, `G-11`, `G-12`, `G-24`, `G-26`, `G-30` | 워킹 스켈레톤, EKS/K3s 무중단 배포, Juice Shop + WAF 기동, Fluent Bit 초단위 전송, 부하·지연 계측 | `SSOT/scripts/sync_ssot.py`<br>`Z-Login/modern-nifi/nifi-ctl.sh`<br>`Z-Login/modern-nifi/verify-nifi.sh`<br>`Z-Login/modern-nifi/k3s/` |
| **K-001**<br>(수집·WAF) | `G-23a/b`<br>`G-17a/b`<br>`G-18` | Fluent Bit 위치 기억(`DB` 오프셋) 및 재전송, WAF 규칙 `R-001`·`R-005`, **GoTestWAF 공격 생성→화면 적재** | `Z-Login/modern-nifi/dmz/fluent-bit.conf`<br>`SSOT/registry/detection-rules.yml`<br>`Z-Login/Zoose/juice-shop-waf-lab/` |
| **W-001**<br>(CloudTrail) | `G-04a/b/c`<br>`G-05a/b`<br>`G-15a/b` | CloudTrail 정규화, 정규화 전/후 DLQ 분기, 자산·국가·차단IP 보강, 공개 공격 기록 재생 및 정답표 연동 | `SSOT/contracts/cef-contract.json`<br>`Z-Login/modern-nifi/pipelines/*.json`<br>`Z-Login/Zoose/spark-ml/jobs/aws_log_shipper.py` |
| **Y-001**<br>(ML·AWS WAF) | `G-13a/b/c`<br>`G-36` | AWS WAF 동일 경로 정규화, TLS+허용 서버 검증, 차단 IP 태깅, **알림별 ML 정탐 확률 산출** | `SSOT/contracts/cef-contract.json`<br>`Z-Login/Zoose/spark-ml/` |
| **S-001**<br>(탐지·채점) | `G-06a/b`<br>`G-14a/b`<br>`G-21a~d` | DB 탐지 규칙 대조 및 중복 방지(1회 탐지), 공격 정답표 기록·검증, 기간별 정탐·오탐·미판정 채점 | `SSOT/registry/detection-rules.yml`<br>`Z-Login/modern-nifi/data/postgres-init/`<br>`Z-Login/modern-dev/` |
| **Y-002**<br>(인증·임계치) | `G-02a~d`<br>`G-22`<br>`G-25` | 사원인증키 가입·로그인·JWT 접근 제어, 연속 오입력 계정 잠금, 건수 기반 임계치 규칙 | `Z-Login/modern-dev/`<br>`SSOT/env/secrets.env.example` |
| **K-002**<br>(알림·LLM) | `G-07a~e`<br>`G-19a~d`<br>`G-28` | 알림 유실 방지 저장, 위험도순 실시간 목록, 담당자 배정·판정 종결, LLM 보고서 초안 생성 | `Z-Login/modern-dev/frontend/`<br>`Z-Login/modern-dev/control-plane/` |
| **C-001**<br>(검색·통계) | `G-08a~d`, `G-09`<br>`G-27a~c`<br>`G-16a/b` | 조건·기간 이벤트 페이지네이션 검색 및 상세 원본 조회, 기간별·정탐률 통계, CloudTrail 규칙 `R-002·004·006·007` | `Z-Login/modern-dev/`<br>`SSOT/registry/detection-rules.yml` |

---

## 4. SSOT 동기화 명령어 (환경별 1줄 실행)

새로운 설정이나 규칙을 수정한 뒤에는 반드시 아래 동기화 스크립트를 실행해 개별 디렉터리 간 불일치를 차단한다.

```bash
# 1. 로컬(WSL2 / Linux nerdctl) 환경 동기화
python3 SSOT/scripts/sync_ssot.py --target local

# 2. K3s / EKS 클러스터 배포 환경 동기화
python3 SSOT/scripts/sync_ssot.py --target k3s
```