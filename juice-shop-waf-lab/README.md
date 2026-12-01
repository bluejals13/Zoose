# Juice Shop + ModSecurity CRS + TLS + Fluent Bit JSONL.GZ Lab

로컬 보안 검증용 Docker Compose 예제입니다. Juice Shop을 WAF 뒤에 두고,
Nginx access log를 Fluent Bit으로 수집해 날짜별 `.jsonl.gz`로 보관합니다.

## 구성

- OWASP Juice Shop: 취약한 테스트 대상 앱. 외부 포트 미공개
- `owasp/modsecurity-crs:nginx`: Nginx + ModSecurity v3 + OWASP CRS
- TLS: WAF 이미지의 HTTPS 리스너(8443), 로컬 자체 서명 인증서
- Fluent Bit: Nginx combined access log 파싱 및 표준 필드 변환 후 HTTP 전송
- archive: JSON stream 수신 후 JSONL gzip 파일로 저장

## 시작 (Linux / macOS / WSL2)

```bash
chmod +x scripts/*.sh
./scripts/gen-certs.sh
docker compose pull
docker compose up -d --build
docker compose ps
```

접속: https://localhost:8443

브라우저 경고는 자체 서명 인증서이기 때문입니다. 로컬 실습에서만 예외를 허용하세요.
외부 공개 또는 운영 배포에는 공인/사내 신뢰 CA 인증서를 사용하고 개인키를 안전하게 관리하세요.

## 검증

```bash
./scripts/smoke-test.sh
docker compose logs -f waf fluent-bit archive
find data/archive -type f -name '*.jsonl.gz' -print
gzip -t data/archive/$(date -u +%Y/%m/%d)/waf-events.jsonl.gz
gzip -cd data/archive/$(date -u +%Y/%m/%d)/waf-events.jsonl.gz | head
```

Windows PowerShell에서는 `scripts/gen-certs.sh`와 `scripts/smoke-test.sh`를 WSL2 터미널에서 실행하세요.

## 종료

```bash
docker compose down
```

로그까지 완전히 삭제하려면:

```bash
docker compose down -v
```

`./data/archive`는 bind mount이므로 `down -v`로 삭제되지 않습니다. 직접 삭제해야 합니다.

## 테스트 시나리오

1. 정상: `/`, 상품 조회, 정상 로그인, 장바구니 접근
2. 공격: SQLi 문자열, XSS 문자열, 경로 탐색 패턴, 반복 요청
3. 각 시나리오마다 실행 시각, source IP, 요청 경로, 기대 결과를 테스트 기록에 남김
4. WAF audit log와 access log를 대조하고 TP/FP/FN/TN을 별도 평가

`test.scenario_id` 및 `test.traffic_type`은 실제 Fluent Bit 로그에 자동으로 생기지 않습니다.
테스트 하네스가 요청별 메타데이터를 별도로 기록하거나, 테스트 전용 헤더를 안전하게 주입·검증하는 방식으로 연결해야 합니다.

## 로그 스키마에 대한 주의

`fluent-bit/normalize.lua`가 기본 Nginx combined access log를 `@timestamp`, `tenant_id`, `source.ip`, `http.*`, `url.*`, `event.*` 구조로 변환합니다.
단, Nginx access log는 요청/응답 메타데이터이며 ModSecurity의 개별 룰 ID·매치 변수·차단 사유 전체를 담는 감사 로그와는 다릅니다.
ModSecurity audit log는 별도 활성화·마운트·Fluent Bit 입력 구성이 추가되어야 합니다. 따라서 현재 `.jsonl.gz`는 표준화된 WAF 앞단 access event 아카이브이며, 완전한 ModSecurity audit + Juice Shop 앱 로그 통합본은 아닙니다.

## 보안 경계 / 한계

- 이 환경은 의도적으로 취약한 Juice Shop을 포함합니다. `8443`을 인터넷에 공개하지 마세요.
- Juice Shop은 `lab` Docker network 내부에만 노출됩니다.
- `PARANOIA=1`은 시작용 기준입니다. 실제 룰 튜닝은 탐지 결과와 오탐을 검토하며 수행하세요.
- WAF가 차단한 요청은 Juice Shop까지 도달하지 않습니다. WAF 이벤트와 애플리케이션 이벤트를 별도 원천으로 보존하세요.
- 로컬 자체 서명 TLS는 암호화 테스트용이며 인증서 신뢰 체인을 제공하지 않습니다.
- 이미지 태그 `latest`는 재현성에 불리합니다. 검증 후 digest 또는 고정 버전 태그로 pin 하세요.

## 공식 문서

- OWASP CRS Docker: https://github.com/coreruleset/modsecurity-crs-docker
- OWASP Juice Shop: https://owasp.org/www-project-juice-shop/
- Fluent Bit: https://docs.fluentbit.io/manual/
