# ZeroLog 통합 보안관제 플랫폼 인프라 및 운영 매뉴얼

## 1. 요구 하드웨어 스펙 (Hardware Requirements)

본 플랫폼은 **Data 계층(6개)**, **App 계층(4개)**, **DMZ 계층(4개)** 총 **14개 컨테이너**로 구성되며, 컨테이너 메모리 상한 합계는 **25.5 GiB**, 유휴~보통 트래픽 기준 실사용 메모리는 약 **5.5 ~ 8.5 GiB**입니다.

| 구분 | 최소 사양 (Minimum / Dev 경량) | 권장 사양 (Recommended / 14개 전체 기동) | 운영·부하테스트 사양 (Production / Spark ML 포함) |
| :--- | :--- | :--- | :--- |
| **CPU** | 6 Core / 12 Thread (AVX2 지원 필수) | **8 Core / 16 Thread 이상** | **12 Core / 24 Thread 이상** |
| **Memory (RAM)** | 16 GiB (단, Spark Worker·Kibana 제외 기동) | **32 GiB** (컨테이너 상한 25.5 GiB + OS 여유 6.5 GiB) | **64 GiB** |
| **Storage (NVMe SSD)** | 80 GiB 여유 공간 (PCIe Gen3 이상) | **250 GiB 이상 NVMe SSD** | **500 GiB ~ 1 TB NVMe SSD** |
| **디스크 I/O 요구사항** | 순차 읽기 2,000 MB/s 이상 | **랜덤 4K IOPS 100K 이상** (Kafka WAL + ES 색인 동시 처리) | 전용 NVMe 파티션 마운트 (`/var/lib/containerd`) |
| **네트워크** | 1 Gbps 유선/가상 스위치 | 1 Gbps 이상, 포트 충돌 없음 (`80`, `3000`, `5432`, `5601`, `6379`, `7077`, `8080~8082`, `8090`, `8888`, `9092`, `9200`) | 2.5 / 10 Gbps 및 VLAN 망분리 |

### 컨테이너별 리소스 할당 상한 (`modern-nifi` 기준)

| 계층 | 컨테이너명 | 이미지 | CPU 상한 | 메모리 상한 | 주요 포트 |
| :--- | :--- | :--- | :---: | :---: | :--- |
| **Data** | `nifi-elasticsearch` | `elasticsearch-oss:7.10.0` | 2.0 | 4.0 GiB | `9200` |
| **Data** | `nifi-postgres` | `postgres:17-alpine` | - | 2.0 GiB | `5432` |
| **Data** | `nifi-kafka` | `apache/kafka:4.3.2` (KRaft) | 2.0 | 2.0 GiB | `9092` |
| **Data** | `nifi-kibana` | `kibana-oss:7.10.1` | - | 1.5 GiB | `5601` |
| **Data** | `nifi-redis` | `redis:8.2-alpine` | - | 1.0 GiB | `6379` |
| **Data** | `nifi-data-fluent-bit` | `fluent-bit:5.2.1` | - | 1.0 GiB | `8888` |
| **App** | `nifi-collector` | `apache/nifi:2.13.0` | 2.0 | 4.0 GiB | `8090` |
| **App** | `nifi-spark-worker` | `bitnami/spark:3.5.1` | 2.0 | 3.0 GiB | `8082` |
| **App** | `nifi-control-plane` | `zerolog-backend-spring:dev` | 2.0 | 2.5 GiB | `8080` |
| **App** | `nifi-spark-master` | `bitnami/spark:3.5.1` | 1.0 | 1.5 GiB | `7077`, `8081` |
| **DMZ** | `nifi-waf-gateway` | `owasp/modsecurity-crs:nginx-alpine` | - | 1.0 GiB | `80` |
| **DMZ** | `nifi-grafana` | `grafana/grafana:11.3.0` | - | 1.0 GiB | `3000` |
| **DMZ** | `nifi-frontend` | `zerolog-frontend:dev` | - | 512 MiB | 내부 `80` |
| **DMZ** | `nifi-waf-log-shipper` | `fluent-bit:5.2.1` | - | 512 MiB | - |

---

## 2. WSL2 환경 리소스 제한 및 `eth0` IP 변동 대응

### 2.1 `.wslconfig` 리소스 상한 설정
Windows WSL2는 기본적으로 호스트 메모리의 50%만 할당하므로, 32GB PC에서 기본값을 쓰면 16GB 한도에 걸려 Elasticsearch나 NiFi 기동 중 **Kernel OOM Killer**가 프로세스를 강제 종료합니다.

Windows 측 `%UserProfile%\.wslconfig` 파일을 생성/수정한 뒤 PowerShell에서 `wsl --shutdown`으로 재시작합니다.

```ini
[wsl2]
memory=26GB
processors=8
swap=4GB
localhostForwarding=true
```

### 2.2 파일시스템 I/O 병목 주의 (`/mnt/c` vs WSL ext4)
* `/mnt/c/...` 경로는 Windows NTFS를 9P 프로토콜로 마운트하므로 `npm ci`, Gradle 빌드, Elasticsearch 볼륨 마운트 시 속도가 네이티브 대비 5~10배 저하됩니다.
* 가능하면 소스코드와 데이터 볼륨을 WSL 네이티브 경로(`~/projects/Z-Login`)에 배치하고, 빌드 캐시는 `/tmp` 또는 Linux 파일시스템 내부에 둡니다.

### 2.3 `ip -4 -br addr show eth0` 주소 차이와 `Invalid SNI` 해결
* **원인:** WSL2는 재부팅할 때마다 Hyper-V 내부 NAT 가상 스위치로부터 `172.16.0.0/12` 대역의 **유동 IP**를 새로 할당받습니다.
* **영향:** Apache NiFi 2.13.0은 보안상 `NIFI_WEB_PROXY_HOST` 화이트리스트에 등록되지 않은 `Host` 헤더(예: 새로 바뀐 WSL `eth0` IP `172.20.142.213:8090`)로 접근하면 **`HTTP 400 Invalid SNI`** 에러를 반환합니다.
* **해결 방법:**
  1. Windows 브라우저에서 접속할 때는 항상 고정 루프백 주소인 **`https://localhost:8090/nifi`** 또는 **`https://127.0.0.1:8090/nifi`**를 사용합니다.
  2. 외부 컨테이너나 호스트 IP로 NiFi에 붙어야 할 경우 기동 직전 현재 `eth0` IP를 동적으로 `.env`에 반영합니다.

```bash
ETH0_IP=$(ip -4 -br addr show eth0 | awk '{print $3}' | cut -d'/' -f1)
sed -i "s|^NIFI_WEB_PROXY_HOST=.*|NIFI_WEB_PROXY_HOST=${ETH0_IP}:8090,127.0.0.1:8090,localhost:8090|" .env
```

---

## 3. Hyper-V Ubuntu Server 설치 및 사전 환경 구성

Windows 10/11 Pro 또는 Windows Server 환경에서 WSL2 유동 IP·9P I/O 제약을 없애고 24시간 상시 관제 서버로 운영하려면 Hyper-V 전용 Ubuntu 24.04 LTS VM 구성을 권장합니다.

### 3.1 Hyper-V VM 생성 권장 설정
1. **세대(Generation):** **2세대 (Generation 2)** 선택 (UEFI 및 고성능 VMBus 스토리지 사용).
2. **보안(Security):** Ubuntu ISO 부팅을 위해 **보안 부팅(Secure Boot) 해제** 또는 템플릿을 **`Microsoft UEFI 인증 기관`**으로 변경.
3. **메모리(Memory):** 시작 메모리 **`28672 MB` (28 GiB)** 설정 후 **동적 메모리 사용(Dynamic Memory) 체크 해제** (JVM Heap 및 Elasticsearch 메모리 점유 시 하이퍼바이저 회수 충돌 방지).
4. **프로세서(Processor):** 가상 프로세서 **8개 이상** 할당.
5. **디스크(VHDX):** **동적 확장 VHDX `250 GB`** 이상 (호스트 NVMe SSD 경로에 저장).
6. **네트워크 스위치:**
   * 공유기에서 직접 고정 IP를 받으려면 **외부 가상 스위치(External Switch)** 연결.
   * Windows 호스트 내부에서만 통신하려면 **내부 가상 스위치(Internal Switch)** 생성 후 호스트/VM에 고정 사설 IP 부여.

### 3.2 Ubuntu Server 설치 직후 고정 IP 설정 (`netplan`)
가상 스위치(예: `192.168.50.0/24` 대역)에 고정 IP(`192.168.50.10`)를 부여해 `eth0` IP 변동을 원천 제거합니다.

```bash
sudo tee /etc/netplan/01-zerolog-static.yaml >/dev/null << 'EOF'
network:
  version: 2
  ethernets:
    eth0:
      dhcp4: no
      addresses:
        - 192.168.50.10/24
      routes:
        - to: default
          via: 192.168.50.1
      nameservers:
        addresses: [8.8.8.8, 1.1.1.1]
EOF

sudo chmod 600 /etc/netplan/01-zerolog-static.yaml
sudo netplan apply
```

### 3.3 스크립트 순차 실행 및 서비스 영구 등록
```bash
chmod +x bootstrap.sh installation.sh developkit.sh
./bootstrap.sh
./installation.sh
./developkit.sh

# 재부팅 후에도 containerd와 buildkitd 자동 시작 보장
sudo systemctl enable --now containerd buildkit
```

---

## 4. 디렉터리별 실행 매뉴얼 (`.sh` 래퍼 vs 수동 직접 실행)

프로젝트는 역할에 따라 3개 핵심 디렉터리로 나뉩니다.
* **`modern-nifi/`**: 14개 전체 컨테이너(WAF · NiFi · Spark · Kafka · ES · PG · Redis · 백엔드 · 프론트엔드) 통합 운영
* **`modern-dev/`**: 빠른 개발용 5대 인프라 + 호스트 로컬 Spring Boot/Vite 핫리로딩 개발
* **`Zoose/`**: Spark ML 이상탐지 모델 학습·추론 및 더미 보안 로그(WAF/CloudTrail) 생성기

### 4.1 `modern-nifi/` 실행 방법

#### A. 기본 `.sh` 스크립트 실행
```bash
cd Z-Login/modern-nifi
./nifi-ctl.sh up       # data -> app -> dmz 3계층 순차 기동 + NiFi Kafka 파이프라인 자동 동기화
./verify-nifi.sh       # 8개 항목 E2E 헬스체크 및 RULE-CT-002 탐지 검증
./nifi-ctl.sh status   # 계층별 컨테이너 상태 조회
./nifi-ctl.sh down     # dmz -> app -> data 역순 안전 종료
```

#### B. `.sh` 없이 `nerdctl compose`로 직접 계층별 제어하기
`modern-nifi`는 `.env`와 `.env.secrets`를 분리해 관리하므로, 수동 실행 시 반드시 환경변수를 서브셸에 로드한 뒤 `--env-file`을 넘겨야 빈 비밀번호 경고를 피할 수 있습니다.

```bash
cd Z-Login/modern-nifi

# 1. 공유 브리지 네트워크 수동 생성 (최초 1회)
nerdctl network create zerolog-nifi-net 2>/dev/null || true

# 2. 계층별 개별 기동 (data -> app -> dmz 순서 준수)
(set -a && source .env && source .env.secrets && set +a
  nerdctl compose --env-file .env -f data/nerdctl-compose.yml up -d
  nerdctl compose --env-file .env -f app/nerdctl-compose.yml up -d
  nerdctl compose --env-file .env -f dmz/nerdctl-compose.yml up -d
)

# 3. 특정 서비스 1개만 최신 이미지로 교체 재기동
(set -a && source .env && source .env.secrets && set +a
  nerdctl pull bluejck10113/zerolog-backend-spring:dev
  nerdctl compose --env-file .env -f app/nerdctl-compose.yml up -d --force-recreate control-plane
)
```

> **`found 3 orphaned containers` 경고 안내:** `app/nerdctl-compose.yml`에는 4개 서비스(`nifi`, `spark-master`, `spark-worker`, `control-plane`)가 정의되어 있으므로, 뒤에 `control-plane` 하나만 지정해 `up -d`를 실행하면 `nerdctl compose`가 나머지 3개 실행 중인 컨테이너를 "현재 타깃 목록 외 컨테이너"로 간주해 경고를 출력합니다. 정상 동작이며 `--remove-orphans`를 붙이면 나머지 3개가 삭제되므로 **단일 서비스 재기동 시에는 `--remove-orphans`를 붙이지 마십시오.**

#### C. NiFi 파이프라인 REST API 수동 동기화 (스크립트 미사용 시)
NiFi UI(`https://localhost:8090/nifi`)에 접속하거나, REST API로 직접 토큰을 발급받아 프로세스 그룹 상태를 확인할 수 있습니다.

```bash
# NiFi 단일 사용자 JWT 토큰 발급
TOKEN=$(curl -sk -X POST [https://127.0.0.1:8090/nifi-api/access/token](https://127.0.0.1:8090/nifi-api/access/token) \
  -H 'Content-Type: application/x-www-form-urlencoded' \
  --data-urlencode 'username=admin' \
  --data-urlencode 'password=change_me_nifi_password_min12chars')

# 루트 프로세스 그룹 상태 조회
curl -sk -H "Authorization: Bearer ${TOKEN}" \
  [https://127.0.0.1:8090/nifi-api/flow/process-groups/root](https://127.0.0.1:8090/nifi-api/flow/process-groups/root) | jq '.processGroupFlow.flow.processGroups[].component | {id, name, runningCount, stoppedCount}'
```

---

### 4.2 `modern-dev/` 실행 방법

#### A. 기본 `.sh` 스크립트 실행
```bash
cd Z-Login/modern-dev
./dev-ctl.sh infra-up    # Postgres, Redis, Kafka, Elasticsearch, Control-Plane 기동
./dev-ctl.sh dev         # Vite 개발 서버(:5173) 포그라운드 실행
./seed_mock_logs.sh      # WAF, Fluent, CloudTrail, DLQ, 정상 로그 5종 샘플 일괄 주입
```

#### B. `.sh` 없이 로컬 소스 직접 빌드·실행하기 (하이브리드 개발 모드)
컨테이너 이미지 빌드 없이 코드 수정 사항을 즉시 반영할 때는 **DB/브로커 4종만 컨테이너로 띄우고 Spring Boot와 React를 호스트에서 직접 실행**합니다.

```bash
cd Z-Login/modern-dev

# 1. 인프라 4종만 컨테이너로 기동 (control-plane 제외)
(set -a && source .env && source .env.secrets && set +a
  nerdctl compose --env-file .env -f nerdctl-compose.dev.yml up -d postgres redis kafka elasticsearch
)

# 2. Spring Boot 백엔드 호스트 직접 실행 (터미널 1)
cd backend-spring
SPRING_DATASOURCE_URL=jdbc:postgresql://127.0.0.1:5432/zerolog \
SPRING_DATASOURCE_USERNAME=zerolog \
SPRING_DATASOURCE_PASSWORD=change_me_postgres_password_2026 \
SPRING_DATA_REDIS_HOST=127.0.0.1 \
KAFKA_BOOTSTRAP_SERVERS=127.0.0.1:9092 \
OPENSEARCH_URL=[http://127.0.0.1:9200](http://127.0.0.1:9200) \
JWT_SECRET=change_me_jwt_secret_key_minimum_32_characters_long \
./gradlew bootRun

# 3. React + Vite 프론트엔드 호스트 직접 실행 (터미널 2)
cd Z-Login/modern-dev
npm run dev -- --host 0.0.0.0 --port 5173
```

---

### 4.3 `Zoose/` 실행 방법 (Spark ML & 로그 시뮬레이터)

#### A. Spark 컨테이너 내부에 직접 잡 제출 (`spark-submit`)
```bash
# 실행 중인 nifi-spark-master 컨테이너에 로컬 spark-ml 스크립트 복사 후 실행
nerdctl cp Z-Login/Zoose/spark-ml nifi-spark-master:/opt/bitnami/spark/work/spark-ml

nerdctl exec -it nifi-spark-master \
  spark-submit \
  --master spark://spark-master:7077 \
  --deploy-mode client \
  /opt/bitnami/spark/work/spark-ml/jobs/cef_rule_and_xgboost.py
```

#### B. Kafka 토픽 메시지 및 OpenSearch 인덱스 직접 검증
```bash
# 1. Kafka logs.normalized 토픽 최신 메시지 5건 직접 소비
nerdctl exec -it nifi-kafka \
  /opt/kafka/bin/kafka-console-consumer.sh \
  --bootstrap-server localhost:9092 \
  --topic logs.normalized \
  --from-beginning \
  --max-messages 5

# 2. OpenSearch 적재 인덱스 및 문서 수 직접 조회
curl -s "[http://127.0.0.1:9200/_cat/indices/logs-*?v&s=index](http://127.0.0.1:9200/_cat/indices/logs-*?v&s=index)"

# 3. PostgreSQL 경보 및 감사 원장 직접 조회
nerdctl exec -it nifi-postgres \
  psql -U zerolog -d zerolog -c "SELECT id, rule_code, severity, status, created_at FROM alerts ORDER BY id DESC LIMIT 10;"
```