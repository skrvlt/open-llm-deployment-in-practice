# 部署架构与容器/挂载关系

## 运行架构（单芯 Atlas 300I Pro @ 310P3）

```mermaid
flowchart LR
  C[客户端 / 调用方<br/>HTTP :8000] -->|OpenAI 兼容 API| S[mindie-service<br/>容器内 0.0.0.0:8000]
  S --> E[mindieservice_daemon<br/>/dev/davinci0]
  E --> N[(Atlas 300I Pro 310P3<br/>21.5GB HBM<br/>Qwen3-8B w8a8s 12GB + KV)]
  E -.日志.-> L[/容器内 /root/mindie.log/]
  E -.请求日志.-> Q[/容器内 /root/mindie/log/debug/*.log/]
  M[(宿主机 /opt/llm/models/Qwen3-8B-w8a8s-310)] -->|ro 挂载| S
  CFG[(宿主机 /root/mindie-config-8000.json<br/>rw 挂载为 conf/config.json)] --> S
  ENTRY[(宿主机 /opt/llm/mindie-entry.sh<br/>ro 挂载为 /entrypoint.sh)] --> E
  D[(/dev/davinci0 + manager + devmm_svm + hisi_hdc)] --> E
```

> 另一张卡（`/dev/davinci2`）留给其他业务，不挂进本容器。

## 容器挂载清单（`docker inspect mindie-llm` 实测）

| 宿主机 | 容器内 | 模式 | 说明 |
|---|---|---|---|
| `/opt/llm/models`（或配对目录）| 同路径 | ro | 模型权重（`modelWeightPath` 指向其子目录）|
| `/root/mindie-config-8000.json` | `.../mindie-service/conf/config.json` | rw | 服务配置（外挂，改后 restart 即可）|
| `/opt/llm/mindie-entry.sh` | `/entrypoint.sh` | ro | 启动入口（source 环境 → nohup daemon → wait）|
| `/usr/local/Ascend/driver` | 同路径 | ro | 驱动库（`libascend_hal.so` 等）|
| `/usr/local/Ascend/firmware` | 同路径 | ro | 固件信息 |
| `/usr/local/dcmi` | 同路径 | ro | DCMI 工具库 |
| `/usr/local/bin/npu-smi` | 同路径 | ro | npu-smi 工具 |
| `/etc/ascend_install.info` | 同路径 | ro | 安装信息 |

设备：`/dev/davinci0`、`/dev/davinci_manager`、`/dev/devmm_svm`、`/dev/hisi_hdc`；网络 `--net=host`；`--ipc=host`；`--shm-size=16g`；`--restart=always`。

## 设备编号的三套体系（别混）

| 体系 | 本机 LLM 卡 | 用途 |
|---|---|---|
| NPU ID（npu-smi）| **1**（另一卡 4）| 管理/监控 |
| 逻辑设备序 / Chip Logic ID | **0**（另一 1）| 服务 config `npuDeviceIds: [[0]]` |
| 设备节点 | `/dev/davinci0`（另一 `/dev/davinci2`）| docker `--device` |

> 缺号的 `/dev/davinci1` 等是每卡 Mcu 管理协处理器占号（正常）。

## 启动链路

```
systemd docker (enabled)
  → docker 容器 (--restart=always)
     → /entrypoint.sh: source 5 个 set_env → cd mindie-service → nohup daemon > /root/mindie.log & → wait
        → "Daemon start success!" → 监听 0.0.0.0:8000
```
整机 reboot：开机 ~60–90s 服务自动恢复（实测 ×3）。
