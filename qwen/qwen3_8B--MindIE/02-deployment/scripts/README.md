# 脚本目录导览（按部署阶段编号）

> 所有脚本已脱敏（IP/密码为 `<HOST_IP>` 等占位符）。**先读 `../README.md` 的部署手册再执行**。
> 命名规则：`NN-动作.sh`，NN 为建议执行顺序；历史/备选脚本见各子目录说明。

## 01-prepare/ — 部署前准备

| 脚本 | 作用 | 何时用 |
|---|---|---|
| `01-inspect-weights.sh` | 权重"验尸"：读 safetensors 头判断布局（vLLM vs MindIE）、tensor 数核对 | 拿到权重先跑，确认不是 `-vllm` 布局 |
| `02-create-container.sh` | 创建 mindie-llm 容器（四件套设备 + 挂载 + entrypoint） | 首次部署/重建容器 |
| `verify-driver-firmware.sh` | 驱动/固件/设备探针（version.info、npu-smi、set_device 耗时、VPD/AER 计数） | 新机开箱 / 换驱动前后 / 怀疑设备僵死 |

## 02-start/ — 启动与自启

| 脚本 | 作用 | 何时用 |
|---|---|---|
| `03-start.sh` | 部署权重 + 首启 daemon（chmod 750、config 注入、启动并等成功标志） | 首次点火 |
| `04-status.sh` | 状态监视（容器/日志/模型列表） | 启动后确认 |
| `05-autostart-v1.sh` | 自启改造 v1（**已废弃**，历史留档；踩坑 P05/P07 的原型） | 仅参考 |
| `06-fix-entrypoint.sh` | 自启修正版：重写入口脚本（nohup+wait）+ 修权限 + 重建容器 | 生产在用的自启方案 |
| `entrypoint.sh` | 容器入口脚本母本（source 5 个 set_env → cd mindie-service → nohup daemon → wait） | 挂载为 `/entrypoint.sh` |
| `07-pair-dir-reorg.sh` | 把权重+镜像整理成配对目录 `qwen3_8B--MindIE/` 并改容器挂载（示例） | 目录规范化时 |

## 03-verify/ — 验收

| 脚本 | 作用 | 何时用 |
|---|---|---|
| `verify-all.sh` | **一键验收**：容器状态→启动标志→/v1/models→对话+/no_think→多轮→4 并发→超界 424→显存 | 每次部署/变更后必跑 |
| `verify-llm-behavior.sh` | LLM 行为验证（/no_think 对比、多轮、4 路并发、5057 tok 长输入、超界 424） | 首次验收 / 回归 |
| `verify-reboot.sh` | 整机 reboot 全链路验证（发 reboot→轮询 SSH/服务恢复） | 自启/整机验收 |

## 04-bge/ — 向量服务（BGE，纯 CPU）

| 脚本 | 作用 | 何时用 |
|---|---|---|
| `bge-serve.py` | 最小 HTTP 向量服务（POST /embed，1024 维，CLS pooling + L2 归一化） | 部署 BGE 服务 |
| `bge-bench.sh` | 基准矩阵：MindIE 镜像 vs vLLM 镜像 × 8/16/48 线程 | 做向量服务选型/性能复测 |
| `bge-test-mindie-image.sh` | 在 MindIE 镜像里验证 BGE 能跑（无驱动库会失败→踩坑记录） | 历史实验 |
| `bge-test-with-driver.sh` | 同上 + 挂 driver 库修复后重测 | 历史实验 |
| `bge-migrate-to-mindie-image.sh` | BGE 正式迁到 MindIE 镜像（后被 vLLM 镜像方案替代） | 历史方案 |
| `bge-switch-to-vllm-image.sh` | BGE 正式切到 vLLM 镜像（在线查询 0.8s/句，最终方案） | 生产在用 |

## probes/

| 脚本 | 作用 |
|---|---|
| `npu-probe-L0-L3.sh` | 分层探针：L0 npu-smi 枚举 → L1 管理通道 → L2 set_device（常见僵死点）→ L3 首个 torch.npu 计算；附 dmesg VPD/AER 摘要 |

## 与旧编号（m1~m13）对照

| 旧名 | 新名 |
|---|---|
| m1-inspect.sh | 01-prepare/01-inspect-weights.sh |
| m2-container.sh | 01-prepare/02-create-container.sh |
| m3-start.sh | 02-start/03-start.sh |
| m4-status.sh | 02-start/04-status.sh |
| m5-autostart.sh | 02-start/05-autostart-v1.sh（废弃）|
| m6-fix-entry.sh | 02-start/06-fix-entrypoint.sh |
| m7/m7b-bge-test*.sh | 04-bge/bge-test-*.sh |
| m8-bge-migrate.sh | 04-bge/bge-migrate-to-mindie-image.sh |
| m9-llm-verify.sh | 03-verify/verify-llm-behavior.sh |
| m10-reboot-test.sh | 03-verify/verify-reboot.sh |
| m11-bge-switch.sh | 04-bge/bge-switch-to-vllm-image.sh |
| m13-qwen8b-pair.sh | 02-start/07-pair-dir-reorg.sh |
| mindie-entry.sh | 02-start/entrypoint.sh |
| p2-verify.sh | 01-prepare/verify-driver-firmware.sh |
| probes/npu-probe-L0-L3.sh | probes/npu-probe-L0-L3.sh |
