# 昇腾 310P（Atlas 300I Pro）单卡部署 Qwen3-8B（MindIE）+ BGE 向量服务实录

> 本目录是 [Open Model Deployment in Practice](../../README.md) 的 **qwen / qwen3_8B--MindIE** 分册。

> 一份**完全实战**的部署笔记：硬件选型 → 模型/引擎/版本选择 → 踩坑 → 成功上线 → 运维与排障。
> 面向：手里有 Atlas 300I Pro / 300I Duo（310P3，21.5–24GB）、要在**离线内网**跑 7–9B 级 LLM + 向量检索的工程师。
> 所有内容来自实测；IP/密码/主机指纹已脱敏为 `<HOST_IP>`、`<SSH_PASSWORD>` 等占位符。

---

## 🧭 仓库结构：按“使用顺序”编排的 6 个目录

```
ascend-310p-qwen3-8b-mindie/
│
├── README.md                     ← 你在这里（仓库地图 + 快速结论）
├── LICENSE / .gitignore
│
├── 01-selection/                 【① 选型】为什么这么选
│   └── README.md                   21.5GB 单卡的显存账、模型/量化/引擎/知识库/版本选型 checklist
│
├── 02-deployment/                【② 部署】照着做能复现
│   ├── README.md                   可复现部署手册（命令级：前置检查→权重→镜像→配置→起容器→验收→自启→回退）
│   ├── configs/                    服务配置模板（占位符）+ 模型 config 必打补丁
│   ├── manifests/                  版本锁定表 + 权重/镜像 sha256 清单
│   └── scripts/                    部署脚本（按阶段编号）
│       ├── README.md               ★ 脚本目录导览（每个脚本干什么、什么时候用）
│       ├── 01-prepare/             前置：权重验货、起容器、驱动固件探针
│       ├── 02-start/               启动：点火、状态、自启入口、配对目录整理
│       ├── 03-verify/              验收：一键验收 verify-all.sh、行为验证、整机 reboot 验证
│       ├── 04-bge/                 向量服务（BGE）：服务脚本、基准、镜像切换实验
│       └── probes/                 分层探针（NPU 设备打开僵死定位）
│
├── 03-pitfalls/                  【③ 踩坑】经验核心：出了什么问题、怎么解决
│   ├── README.md                   全流程坑时间线 P01~P24（现象→根因→解决→预防）
│   └── npu-hang-rca.md             驱动/固件 VPD bug 根因纪实（初选 vLLM 失败的真正原因）
│
├── 04-troubleshooting/           【④ 排障】出问题先查这里
│   ├── README.md                   错误信息 → 原因 → 修复 速查表（按关键词搜索）
│   └── decision-tree.md            7 步排错决策树 + FAQ
│
├── 05-operations/                【⑤ 运维】上线后怎么管
│   └── README.md                   巡检 / 改配置 / 换权重 / 重启 / 回退 / 监控 / 备份 SOP
│
└── 06-reference/                 【⑥ 参考】查数据、查原理、查契约
    ├── README.md                   本目录导览
    ├── architecture.md             架构图（Mermaid）+ 挂载清单 + 三套设备编号
    ├── quantization-accuracy.md    W8A8S 权重拆解（为什么 11.87GB 不是 8GB）+ 精度数据
    ├── api-contract.md             8000 端口 OpenAI 兼容 API 契约（/no_think、7168、错误码、性能包络）
    ├── bge-benchmark.md            BGE 基准：MindIE 镜像 vs vLLM 镜像 × 线程数
    └── results/                    原始数据：BGE 基准 CSV、LLM 性能基线
```

## 📖 三条推荐阅读路径

| 你想… | 按这个顺序读 |
|---|---|
| **先了解全貌（10 分钟）** | 本页“一分钟版结论” → `03-pitfalls/README.md` → `06-reference/architecture.md` |
| **要复现部署（照做）** | `01-selection/README.md` → `02-deployment/README.md` → `02-deployment/scripts/README.md` → `02-deployment/scripts/03-verify/verify-all.sh` |
| **正在踩坑/出故障** | `04-troubleshooting/README.md`（搜报错）→ `04-troubleshooting/decision-tree.md` → `03-pitfalls/README.md` |

## ⚡ 一分钟版结论

1. **310P（21.5GB）上，7B–9B 模型 + INT8 量化 + 单卡 TP=1** 是甜点：W8A8S（310P 专属稀疏量化）11.87GB，稳态显存 17.4/21.5GB，decode 13.7 tok/s。
2. **引擎选型**：Qwen3-8B 走 **MindIE 2.3.0**（华为官方，一次成功）；vLLM-Ascend 初选失败，真正原因是驱动/固件 bug（不是引擎）。
3. **最大的坑不是模型/引擎，是驱动固件**：出厂 25.5.2 + 1.82.22.8.220 固件的 VPD bug 会让**任何** CANN 栈在 `set_device` 阶段永久僵死；换 **25.5.1 + 7.8.0.6.201** 成套换血后双卡正常。
4. **权重要与引擎配对**：`w8a8sc-310-vllm` 与 `w8a8s-310` 布局互斥（`gate_up_proj` / `kv_scale` 键可识别）；MindIE 还要模型 `config.json` 补 `"quantize":"w8a8s"`、`torch_dtype=float16`。
5. **权限/入口/日志**三高频小坑：模型目录 750、config 640、daemon 不能 `exec` 当 PID1（nohup+wait）、daemon 日志在容器内 `/root/mindie.log` 不在 docker logs。
6. **310P 不支持 BF16**：模型 `torch_dtype=float16`（见 `02-deployment/configs/model-config-patch.md`）。
7. **vLLM 镜像的 torch 是上游 CPU 构建，MindIE 镜像的 torch 是 torch_npu 联编**——同一份 CPU 向量化脚本，后者每次前向有 ~6s 固定门票、前者 0.9s；所以 BGE 服务放 vLLM 镜像里跑（`06-reference/bge-benchmark.md`）。
8. **Qwen3 默认 thinking**：最后一条 user 消息**尾部**加 `/no_think`，调用方剥掉空壳 `<think>\n\n</think>`。

## 📦 下载物（本仓库不含大文件）

| 资源 | 来源 | 校验文件 |
|---|---|---|
| Qwen3-8B W8A8S 310P 权重 | ModelScope `Eco-Tech/Qwen3-8B-w8a8s-310`（11.87GB）| `02-deployment/manifests/qwen3-8b-w8a8s-310.sha256.txt` |
| MindIE 镜像 | `swr.cn-south-1.myhuaweicloud.com/ascendhub/mindie:2.3.0-300I-Duo-py311-openeuler24.03-lts`（CANN 8.5 / Py3.11）| `02-deployment/manifests/mindie-2.3.0-300I-Duo-arm64.tar.sha256.txt` |
| BGE 模型 | ModelScope `BAAI/bge-large-zh-v1.5` | — |
| vLLM 镜像（BGE CPU 服务用） | `vllm-ascend:v0.23.0.post1-310p`（Py3.12 / torch 2.10+cpu）| — |

版本锁定组合见 `02-deployment/manifests/versions.md`。

## 硬件基线

| 项 | 配置 |
|---|---|
| 服务器 | 2×鲲鹏 920（96 核）、126GB 内存、麒麟 V10 SP3 aarch64（内核 4.19.90-89.11.v2401.ky10）|
| NPU | 2× Atlas 300I Pro（310P3，单芯 **21,525 MB HBM**）；一卡给 LLM，另一卡给其他业务 |
| 驱动/固件 | **25.5.1 + 7.8.0.6.201**（成套；见 `03-pitfalls/npu-hang-rca.md`）|
| 容器 | Docker 29.x |

## 许可

代码 MIT；文档 CC-BY-4.0（见 `LICENSE`）。文中提及的昇腾 / MindIE / ModelScope / vLLM / BGE 等商标归各自所有者。
