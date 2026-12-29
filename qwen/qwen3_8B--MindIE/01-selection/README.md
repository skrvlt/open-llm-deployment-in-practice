# 选型指南：按硬件条件选模型 / 量化 / 推理引擎 / 知识库

> 目标硬件：Atlas 300I Pro / 300I Duo（**Ascend 310P3**，单芯 HBM **21,525 MB ≈ 21.0 GiB**，厂商常宣传 24G）；
> 环境：麒麟 V10 SP3 aarch64、96 核鲲鹏 920、126GB 内存、**完全离线**（只能靠网线/硬盘摆渡）。
> 本文所有数字来自实测（2026-11 ~ 12）。

---

## 1. 先算显存账：决定能跑多大的模型

### 1.1 310P 的硬约束

| 约束 | 值 | 后果 |
|---|---|---|
| HBM 单芯 | **21,525 MB**（≈21.0 GiB，不要按 24G 算）| 全卡只给一个 LLM 实例（worldSize=1 / TP=1）|
| 数据精度 | **仅 FP16 / INT8**，**不支持 BF16** | BF16 权重/激活直接报错 `Self dtype DT_BF16 not support in current soc version`；模型 `torch_dtype` 必须 `float16` |
| 量化生态 | 专属 **W8A8S / W8A8SC（稀疏量化）**；也支持普通 W8A8_DYNAMIC | 量化权重必须选 **`-310P` / `-310`** 后缀版本 |
| 其他卡 | 同机第二张卡如果被别的业务占用，就只剩 1 芯可用 | 不要假设 TP=2；规划按单芯 |

### 1.2 显存公式（估算用）

```
总显存 = 权重 + KV cache + 运行时/激活 + 视觉塔(多模态时) + 余量

权重(W8A8 全量化)  ≈ 参数量 × 1 字节
  例: 8B → 8.2GB 理论；实际官方稀疏量化权重 11.87GB
      （因为 down_proj / embedding / lm_head 等保留 BF16，见 §2.3）
KV cache           ≈ 2(K,V) × n_kv_heads × head_dim × 2B(FP16) × n_full_attn_layers × tokens
  例(Qwen3-8B): 2×8×128×2×36 × 8192 ≈ 1.2GB（常规 dense 注意力）
```

**单卡 21.5GB 的经验线**：量化权重 ≤14GB 可跑（留 5~7GB 给 KV/运行时）；FP16 8B 权重约 16GB
+ KV 后基本顶死 21.5GB，不推荐。

### 1.3 候选模型对照（实测/推算）

| 模型 | 权重格式 | 权重体积 | 单芯 310P 可行？ | 说明 |
|---|---|---|---|---|
| Qwen3-8B | W8A8S-310（Eco-Tech）| **11.87GB** | ✅ 已上线实测 | MindIE 2.3.0 一次成功；稳态显存 17.4/21.5GB，decode 13.7 tok/s |
| Qwen3-14B | W8A8 | ~16–20GB | ⚠️ 很紧 | MindIE 支持清单有（300I Duo 1 卡），需实测 + 量化权重可得性 |
| 32B 级 | — | — | ❌ | 21.5GB 单卡不可能 |

**结论**：**7B–9B + INT8 量化**是单芯 310P 的甜点区间。

---

## 2. 模型与权重选择

### 2.1 先看引擎官方支持清单，再选模型

- **MindIE**：`MindIE-LLM/docs/zh/user_guide/model_support_list.md`（GitHub；列了每个模型在 Atlas 300I Duo 上的卡数/量化支持）
- **vLLM-Ascend**：官方 `docs/source/tutorials/models/*.md` 与 release notes
- 不在清单里的架构不要硬试：MindIE 遇到不支持的架构会直接报 `unsupported model type: <arch>`。

### 2.2 权重必须与引擎布局配对（超级常见坑）

同一 Qwen3-8B 在 ModelScope 上有完全不同布局的量化包：

| 权重名特征 | 布局 | 给谁用 |
|---|---|---|
| `Qwen3-8B-w8a8sc-310-vllm-tp1` | vLLM 专用（`gate_up_proj` 合并键、`kv_scale` 键、单文件 `model-rank-0-part-0.safetensors`）| vLLM |
| `Eco-Tech/Qwen3-8B-w8a8s-310` | MindIE 稀疏量化（`quant_model_description.json` + `quant_model_weight_w8a8s.safetensors`）| **MindIE** |

**识别方法**（不用猜）：
```python
# 读 safetensors 头（前 8 字节是 JSON 长度），看键名
import json, struct
f=open("model.safetensors","rb"); n=struct.unpack("<Q",f.read(8))[0]; hdr=json.loads(f.read(n))
print([k for k in hdr if "gate_up_proj" in k or "kv_scale" in k][:5])
# → 有 gate_up_proj 合并键 / kv_scale 的，是 vLLM 布局，MindIE 加载必败
```

### 2.3 权限与配置补丁（MindIE 必做）

- 模型目录必须 **`chmod -R 750`**（777 也不行，安全校验会拒）。
- 权重 `config.json` 必须补：
  - `"quantize": "w8a8s"`（MindIE 硬要求，缺了不认量化）
  - `"torch_dtype": "float16"`（310P 无 bf16）
- 外挂进容器的服务 config.json 必须是 **`chmod 640`**（宿主机权限=容器内权限），否则报 `Check Owner permission failed ... required 640, got 755`。

---

## 3. 推理引擎选型

### 3.1 两条路线的定位

| | **MindIE 2.3.0（300I-Duo 镜像）** | **vLLM-Ascend（-310p 镜像）** |
|---|---|---|
| 血统 | 华为官方，昇腾/310P 一等公民 | 社区，310P 有专门 `-310p` 镜像 |
| 优点 | 一次点火成功；W8A8S 稀疏量化直接吃；服务化（HTTP/tokenizer/调度一体）| OpenAI 生态熟悉；新模型/新架构通常先支持 |
| 限制 | 新架构支持慢 | 依赖坑多（torch 版本/驱动/triton/前缀缓存）|
| 本次结论 | **Qwen3-8B 生产用它** | 初选失败（实为驱动/固件 bug 导致，见 `02`/`06`）；换血后未继续该路线 |

### 3.2 引擎版本选择 checklist（踩过的坑换来的）

1. **看 release 页有没有“禁用”声明**：
   - 例：某版本 release 页原文 *"This release has a known issue and must not be used. Please use <next patch> instead."* → 选修复后的 patch 版本。
2. **镜像 tag 必须带 `-310p`**：通用 PyPI wheel 面向 A2（`requires_dist` 带 `triton-ascend`，而 310P **不支持 Triton Ascend**，官方教程要求 `pip uninstall -y triton-ascend triton`）。
3. **镜像里实际组件要核对**（`docker run --rm ... pip list`）：torch / torch_npu / transformers 版本是否匹配模型；镜像内是否有对应模型的实现文件。
4. **CANN/驱动版本在官方兼容表内**：确认驱动/固件与镜像 CANN 代际匹配；不要自行混装 CANN/torch（以 `-310p` 镜像内置为准）。
5. **可离线搬运**：镜像 tar 可 `docker save --platform linux/arm64`（多架构索引不带 `--platform` 会报 `content digest ... not found`）。
6. 不要换基座镜像的 torch（尤其 vllm 镜像）：`torch/torchvision/torchaudio` 同版本联编，换核心必 ABI 崩（`libtorchaudio.so` 加载失败）。

### 3.3 说明

本次生产采用 **MindIE**，未在 vLLM-Ascend 上完成 Qwen3-8B 的生产部署（初选被驱动固件 bug 阻断，换血后改走 MindIE）；因此本仓库不提供未验证的 vLLM 生产启动参数。仅记录一个已实测的纯 CPU 用法：BGE 向量服务用 vLLM 镜像（standard torch）跑 CPU 推理，比 MindIE 镜像快 ~7 倍（见 `06-reference/bge-benchmark.md`）。

---

## 4. 知识库（向量库 + 向量模型）选型

> 推理服务器只管生成/向量化；向量库可以同一台或独立服务器。这里只给选型方法，避免绑定某一家产品。

### 4.1 选型维度

| 维度 | 关键问题 | 权重 |
|---|---|---|
| 向量检索能力 | 支持 `floatvector(dim)` / ANN 索引（HNSW/IVFFlat/graph_index）/ 余弦距离；是否支持稀疏向量或全文混合 | 高 |
| 数据规模 | 几千~几万片（10–100MB 文本）用 PgVector/Vastbase/Qdrant 都够；千万级再考虑 Milvus/ES | 中 |
| 权限隔离 | 能否独立 schema/database + 最小权限账号 + `search_path`；能否和业务库同实例而不互相影响 | **高（生产必查）**|
| 运维成本 | 是否需要额外中间件、是否有离线安装包、备份/恢复是否简单 | 中 |
| 许可 | 商用许可/开源协议 | 高 |
| 硬件 | 向量库在 CPU 侧，与 NPU 无关；注意同机 96 核与推理/精排 OMP 线程争抢 | 低 |

**本次实测选型思路**：业务已有关系库（Vastbase G100，兼容 openGauss，支持 `floatvector(1024)` + graph_index(cosine)），直接在库内建向量表 → 不引入新中间件、天然复用权限/备份体系；**但必须分 schema + 独立账号**（业务库在 `public`，RAG 在 `rag_knowledge`，业务侧与 RAG 侧互不可见）。

### 4.2 向量模型选择（与知识库强耦合）

| 模型 | 维度 | 上下文 | 语言 | 特点 |
|---|---|---|---|---|
| bge-large-zh-v1.5 | 1024 | **512 token** | 中文为主 | 简单稳定，CPU 0.9s/句（vllm 镜像）|
| bge-m3 | 1024 dense + sparse | **8192** | 多语言 | 混合检索（dense+sparse）+ reranker 配套 |

**铁律**：**入库和查询必须用同一个向量模型**。两个模型即使同为 1024 维，语义空间不同，混用**不报错但检索静默劣化**。
**切分**：按 512 token 上限，建议切片 **≤400 字**（中文 ≈0.72 token/字）；段落按标题/空行切，表格/参数卡单独类型标记。

### 4.3 数据库踩坑（以 Vastbase/openGauss 系为例，通用教训）

- `ON CONFLICT` 必须带目标列（不带列报 `FeatureNotSupported`）。
- 稀疏向量索引文本 `{idx:val}` 必须升序去重。
- 大批量 UPDATE/DELETE 前考虑：向量/全文索引行级维护极慢（21k 行 UPDATE 可能 380s+ 甚至撞坏索引块）→ **先 DROP 向量索引 → 批量改 → 重建索引**（实测 21.6s）。
- 生产库上 `REVOKE` 前先查 ACL；`= ANY(%s)` 数组绑定可能静默返回空，用 `IN (占位符)`。
- 最小权限：应用账号仅 DML（无 DDL）、限定 `search_path`、`statement_timeout`、`connection limit`；绝不复用 DBA/超管账号。

---

## 5. 版本资源选择总 checklist（下载前过一遍）

```
□ 模型在引擎官方支持清单里吗？（MindIE model_support_list / vllm-ascend tutorials）
□ 权重后缀与引擎匹配吗？（-vllm vs MindIE 布局；-310P / -310）
□ 显存估算：权重 + KV + 运行时 ≤ 21.5GB × 0.9 吗？
□ 引擎 release 有禁用声明吗？（post1 禁用 → post2）
□ 镜像 tag 带 -310p 吗？镜像内 torch/torch_npu/transformers 版本？
□ CANN / 驱动 / 固件在官方兼容表内吗？（本机必须 25.5.1 + 7.8.0.6.201）
□ 离线搬运路径：镜像 tar (`--platform linux/arm64`)、权重 sha256 清单
□ 下载后逐文件 sha256 校验；wheels 的 cp 标签=镜像 Python 版本
```
