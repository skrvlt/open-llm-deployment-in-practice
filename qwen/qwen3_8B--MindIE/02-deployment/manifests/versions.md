# 版本锁定表（实测通过组合）

| 组件 | 版本 | 备注 |
|---|---|---|
| 服务器 | 2×鲲鹏920 96核 / 126GB / 麒麟 V10 SP3 aarch64 | 内核 4.19.90-89.11.v2401.ky10 |
| NPU | 2× Atlas 300I Pro（310P3，单芯 21,525 MB） | 1 卡 1 芯片；单卡 TP=1 |
| 驱动 | **25.5.1** | 出厂 25.5.2 有 VPD 固件 bug（见 06 文档）|
| 固件 | **7.8.0.6.201** | 与 25.5.1 成套 |
| MindIE 镜像 | `mindie:2.3.0-300I-Duo-py311-openeuler24.03-lts` | CANN 8.5.0 / Py3.11 / openEuler 24.03；tar sha256 见 manifests |
| Qwen3-8B | `Eco-Tech/Qwen3-8B-w8a8s-310`（11.87GB）| sha256 fce2a116…b6071（见指纹文件）|
| vLLM 镜像（BGE 在线服务用） | `vllm-ascend:v0.23.0.post1-310p` | torch 2.10.0+cpu / torch_npu 2.10.0.post4；纯 CPU 跑 bge |
| BGE 模型 | `bge-large-zh-v1.5`（1024 维，512 tok）| 纯 CPU；vllm 镜像 0.9s/句（16线程）|
