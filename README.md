# Open Model Deployment in Practice（开源模型部署实战）

> Practical, reproducible deployment notes for open-source models on real hardware —
> written from hands-on experience, with every pitfall included.
> 面向真实硬件的开源模型部署实战记录：选型 → 部署 → 踩坑 → 排障 → 运维，全部来自实测。

## 这个仓库是什么

面向**离线内网 + 专用加速卡**的真实部署场景，每个子目录是一次"模型 + 推理引擎"配对的完整实录：
硬件约束分析、模型/量化/引擎/版本选型、可复现部署脚本、**所有踩过的坑（现象→根因→解决→预防）**、
排障速查、运维 SOP、性能与精度数据。

## 目录结构

```
open-model-deployment-in-practice/
├── README.md                    ← 本文件（总索引）
├── LICENSE
├── .gitignore
└── qwen/                        Qwen 系列模型部署
    ├── README.md                 qwen 系列索引
    └── qwen3_8B--MindIE/         ①②③④⑤⑥ 六段式部署实录
        ├── README.md             仓库地图 + 阅读路径 + 一分钟结论
        ├── 01-selection/         选型（硬件→模型/量化/引擎/知识库/版本）
        ├── 02-deployment/        部署手册 + 配置/清单/脚本（按阶段）
        ├── 03-pitfalls/          全流程踩坑 P01~P24 + 驱动固件根因
        ├── 04-troubleshooting/   报错速查表 + 7 步决策树/FAQ
        ├── 05-operations/        运维 SOP（巡检/改配置/换权重/回退/监控）
        └── 06-reference/         架构/量化精度/API 契约/BGE 基准/原始数据
```

## 子目录导航

| 模型配对 | 硬件 | 状态 | 入口 |
|---|---|---|---|
| **Qwen3-8B + MindIE 2.3.0** | Atlas 300I Pro（310P3，21.5GB 单芯）| ✅ 已上线实测 | [`qwen/qwen3_8B--MindIE/`](qwen/qwen3_8B--MindIE/) |

## 命名约定（后续新增条目时保持）

- 路径：`<vendor_family>/<model>--<inference_engine>/`
  - 模型：小写 `qwen3_8B`（保留量化时可加 `_W8A8`，如 `qwen3.5_9B_W8A8`）
  - 引擎：`MindIE` / `vLLMAscend`
- 每个配对目录内**固定六段式**：`01-selection / 02-deployment / 03-pitfalls / 04-troubleshooting / 05-operations / 06-reference`
  - 每层目录配 `README.md` 导览；根 `README.md` 首屏给地图与阅读路径

## 许可

代码 MIT；文档 CC-BY-4.0（见 `LICENSE`）。文中商标（昇腾、MindIE、ModelScope、vLLM、BGE 等）归各自所有者。
