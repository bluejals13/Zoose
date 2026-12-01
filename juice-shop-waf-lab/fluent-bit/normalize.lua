-- 파일 상단: UUID 생성용 시드 초기화
math.randomseed(os.time() + math.floor(os.clock() * 1000000))

local function uuid_v4()
    local template = 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'
    return string.gsub(template, '[xy]', function (c)
        local v = (c == 'x') and math.random(0, 0xf) or math.random(8, 0xb)
        return string.format('%x', v)
    end)
end

-- 기존 normalize 함수 내부의 return 직전에 추가
function enrich_for_zerolog(tag, timestamp, record)
    -- 1. ISO-8601 UTC 타임스탬프 통일
    record["@timestamp"] = os.date("!%Y-%m-%dT%H:%M:%SZ", math.floor(timestamp))

    -- 2. 테넌트 및 수집 출처 메타데이터 주입
    record["tenant_id"] = os.getenv("ZEROLOG_TENANT_ID") or "juice-shop"
    record["log_source"] = "modsecurity-waf"

    -- 3. 멱등성 보장을 위한 event.id(UUID) 부여
    if type(record["event"]) ~= "table" then
        record["event"] = {}
    end
    if record["event"]["id"] == nil then
        record["event"]["id"] = uuid_v4()
    end

    -- 4. X-Forwarded-For가 있으면 Docker 내부 IP(172.x) 대신 실제 클라이언트 IP로 교체
    local xff = record["http_x_forwarded_for"] or record["x_forwarded_for"]
    if xff ~= nil and xff ~= "-" and xff ~= "" then
        local first_ip = string.match(xff, "([^,%s]+)")
        if first_ip ~= nil then
            if type(record["source"]) ~= "table" then
                record["source"] = {}
            end
            record["source"]["ip"] = first_ip
        end
    end

    -- 5. AI 자연어 검색 및 Syslog 겸용 요약 메시지 생성
    local method = (record["http"] and record["http"]["request"] and record["http"]["request"]["method"]) or "-"
    local path = (record["url"] and record["url"]["path"]) or "-"
    local status = (record["http"] and record["http"]["response"] and record["http"]["response"]["status_code"]) or 0
    record["message"] = string.format("WAF %s %s -> %s", method, path, tostring(status))

    return 1, timestamp, record
end