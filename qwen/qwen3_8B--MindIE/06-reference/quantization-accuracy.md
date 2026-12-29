# 量化与精度：W8A8S 到底是什么，为什么 8B 模型占 11.87GB

## 1. 权重构成实测（读 safetensors 头，Qwen3-8B-w8a8s-310）

| 精度 | 参数量 | 字节 | 占比 |
|---|---|---|---|
| INT8 | 4.53B | **4.53 GB** | 38% |
| BF16 | 3.66B | **7.32 GB** | 62% |
| scale/offset (I32/I64) | — | ~0.01 GB | — |
| **合计** | **8.19B** | **11.86 GB**（文件 11.87GB）| 100% |

BF16 部分构成：
- `mlp.down_proj`（36 层全部）：1.812B ≈ **3.62GB**（稀疏量化的“稀疏部分”保留 BF16 保精度）
- `embed_tokens` 0.622B（1.24GB）、`lm_head` 0.622B（1.24GB）：惯例不量化
- `gate_proj`/`up_proj` 残余：0.604B ≈1.21GB
- norm / scale 等少量

被量化成 INT8 的：`gate_proj` 1.51B、`up_proj` 1.51B、`q_proj` 0.60B、`o_proj` 0.60B、`k_proj` 0.15B、`v_proj` 0.15B → 4.53B。

**结论**：W8A8S 是“可量化部分 8 位”，对精度敏感的层保留 BF16；所以不是 8.2GB 而是 11.87GB。

## 2. 精度数据（来源：ModelScope `Eco-Tech/Qwen3-8B-w8a8s-310` README）

测试环境：**Atlas 300I Duo + Docker MindIE 镜像（MindIE 2.3.0）**（与本部署目标环境同款）；非深度思考模式推理。

| 数据集 | W8A8S 量化 | 浮点 | 差异 |
|---|---|---|---|
| BoolQ | 87.77 | 87.03 | +0.74 |
| CEval | 78.38 | 79.27 | -0.89 |
| GSM8K | 92.34 | 93.33 | -0.99 |

> ⚠️ 以上为**厂方发布数据**，不是本仓库实测；若要用于验收，建议按同一数据集用本机复测。

## 3. 部署侧相关事实

- 模型 `config.json`：`"quantize": "w8a8s"`、`"torch_dtype": "float16"`（310P 不支持 BF16）
- 模型目录 `chmod -R 750`
- 显存：权重 11.87GB → 进程 15.6GB → 设备稳态 17.4/21.5GB（80.8%）；KV 池启动时预分配（`npuMemSize: -1`），空闲/推理中恒定
- 性能基线：decode 13.7 tok/s、prefill 91ms（见 `06-reference/results/llm-baseline.md`）
