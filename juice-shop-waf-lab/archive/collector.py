import os, json, gzip
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from datetime import datetime, timezone
from pathlib import Path

BASE = Path(os.getenv("ARCHIVE_DIR", "/archive"))
MAX = int(os.getenv("MAX_BODY_BYTES", "10485760"))

class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        if self.path != "/ingest":
            self.send_error(404); return
        length = int(self.headers.get("Content-Length", "0"))
        if length <= 0 or length > MAX:
            self.send_error(413); return
        raw = self.rfile.read(length)
        decoder = json.JSONDecoder()
        text = raw.decode("utf-8", errors="replace")
        pos, count = 0, 0
        while pos < len(text):
            while pos < len(text) and text[pos].isspace(): pos += 1
            if pos >= len(text): break
            try:
                obj, end = decoder.raw_decode(text, pos)
            except json.JSONDecodeError:
                self.send_error(400, "Invalid JSON stream"); return
            pos = end
            if not isinstance(obj, dict): continue
            now = datetime.now(timezone.utc)
            day = now.strftime("%Y/%m/%d")
            folder = BASE / day
            folder.mkdir(parents=True, exist_ok=True)
            path = folder / "waf-events.jsonl.gz"
            # gzip append creates concatenated gzip members; gzip readers decompress all members.
            with gzip.open(path, "at", encoding="utf-8") as out:
                out.write(json.dumps(obj, ensure_ascii=False, separators=(",", ":")) + "\n")
            count += 1
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(json.dumps({"accepted": count}).encode())

    def log_message(self, fmt, *args):
        print("archive:", fmt % args)

ThreadingHTTPServer(("0.0.0.0", 8088), Handler).serve_forever()
