# LLM 性能基线（Qwen3-8B w8a8s-310 @ MindIE 2.3.0，单芯 310P3）

| 项 | 实测值 |
|---|---|
| decode | 13.7 tok/s（73ms/token）|
| prefill | 91ms |
| 显存（设备） | 17,389 MB / 21,525 MB（80.8%）|
| 进程显存 `mindie_llm_back` | 15,595 MB |
| 空闲/推理显存 | 恒定 17389（npuMemSize=-1 预分配 KV 池）|
| 并发 4 路（60 tok）| 3.0–3.6 s，全 200 |
| 多轮 60 轮历史（2550 tok）| ~3.8 s（prefill 斜率 ~0.7 ms/tok）|
| 输入 5057 tok | 5.6 s 正常 |
| 输入 25213 tok | HTTP 424 错误（不截断）|
| 输出硬顶 | 1024 tok（服务侧常用 800 tok）|
| 字→token | ~0.72 token/字（中文混排）|

## 上下文长度 / 多轮历史 实测（max_tokens=32，temperature=0.1）

| 历史轮数(1条=60字占位) | prompt_tokens | 总耗时(ms) |
|---|---|---|
| 0 | 30 | 2049 |
| 5 | 240 | 2388 |
| 15 | 660 | 2602 |
| 30 | 1290 | 2989 |
| 60 | 2550 | 3799 |

- 拟合：prompt token 增加带来的 prefill 斜率 ≈ **0.6–0.7 ms/token**（远超范围外；解码 32 token ≈2.3s 固定部分）。
- 长输入单发：prompt 5057 tok → 5.6 s 正常返回。
- 超界：prompt 25213 tok → HTTP 424（不截断）。
- 结论：RAG 场景 1.3k~2k token prompt + 历史滑窗（≤5k token）延迟完全可控。

## BGE 基准
见 `06-reference/results/bge-bench-matrix.csv` 与 `06-reference/bge-benchmark.md`。
