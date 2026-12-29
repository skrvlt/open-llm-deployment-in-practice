#!/usr/bin/env python3
# bge-serve.py — BGE-large-zh-v1.5 HTTP 向量服务（纯CPU，标准库HTTP，零额外依赖）
# 依赖容器内已有的 torch + transformers（vllm-ascend 镜像自带）
# 接口：
#   GET  /health           → {"status":"ok","dim":1024}
#   POST /embed {"texts":["...",...]} → {"embeddings":[[...],...],"dim":1024,"count":N}
# 说明：bge-large-zh-v1.5 官方 pooling = CLS + L2归一化
import argparse, json, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ap = argparse.ArgumentParser()
ap.add_argument("--model", required=True)
ap.add_argument("--host", default="0.0.0.0")
ap.add_argument("--port", type=int, default=8001)
ap.add_argument("--threads", type=int, default=48)
ap.add_argument("--max-batch", type=int, default=32)
ap.add_argument("--max-len", type=int, default=512)
args = ap.parse_args()

import torch
from transformers import AutoTokenizer, AutoModel
torch.set_num_threads(args.threads)
print(f"[bge-serve] loading model {args.model} (cpu, threads={args.threads}) ...", flush=True)
tok = AutoTokenizer.from_pretrained(args.model)
mdl = AutoModel.from_pretrained(args.model).eval()
DIM = mdl.config.hidden_size
print(f"[bge-serve] model ready, dim={DIM}", flush=True)
lock = threading.Lock()

def embed(texts):
    out = []
    for i in range(0, len(texts), args.max_batch):
        batch = texts[i:i + args.max_batch]
        enc = tok(batch, padding=True, truncation=True, max_length=args.max_len, return_tensors="pt")
        with torch.no_grad():
            h = mdl(**enc).last_hidden_state          # [B, L, D]
            mask = enc["attention_mask"].unsqueeze(-1).float()
            cls = h[:, 0]                             # CLS pooling（bge标准做法）
            v = torch.nn.functional.normalize(cls, p=2, dim=1)
        out.extend(v.tolist())
    return out

class H(BaseHTTPRequestHandler):
    def log_message(self, fmt, *a):
        print("[bge-serve] " + fmt % a, flush=True)
    def _send(self, code, obj):
        body = json.dumps(obj, ensure_ascii=False).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)
    def do_GET(self):
        if self.path == "/health":
            self._send(200, {"status": "ok", "dim": DIM, "model": args.model})
        else:
            self._send(404, {"error": "not found"})
    def do_POST(self):
        if self.path != "/embed":
            return self._send(404, {"error": "not found"})
        try:
            n = int(self.headers.get("Content-Length", 0))
            req = json.loads(self.rfile.read(n).decode())
            texts = req.get("texts") or ([req["text"]] if "text" in req else [])
            if not texts:
                return self._send(400, {"error": "texts required"})
            with lock:
                vecs = embed(texts)
            self._send(200, {"embeddings": vecs, "dim": DIM, "count": len(vecs)})
        except Exception as e:
            self._send(500, {"error": str(e)})

print(f"[bge-serve] listening on {args.host}:{args.port}", flush=True)
ThreadingHTTPServer((args.host, args.port), H).serve_forever()
