# 运维 SOP（日常巡检 / 改配置 / 换权重 / 重启 / 回退 / 监控）

## 1. 日常巡检（只读）

```bash
docker ps --format "{{.Names}} | {{.Status}}" | grep mindie
curl -s --max-time 5 http://127.0.0.1:8000/v1/models          # {"data":[{"id":"Qwen3-8B"}]}
docker exec mindie-llm tail -20 /root/mindie.log               # 是否正常/报错
npu-smi info | grep -A3 "21525"                                # 目标卡显存 ~17.4G/21.5G；另一卡应空闲
df -h /opt | tail -1                                           # 磁盘
```

## 2. 修改服务配置（端口/上下文/模型名等）

1. 备份：`cp -p /root/mindie-config-8000.json /root/mindie-config-8000.json.bak-$(date +%Y%m%d)`
2. 编辑（宿主机 `/root/mindie-config-8000.json`，外挂进容器 `conf/config.json`）——**改完 chmod 640**
3. `docker restart mindie-llm` → 等 `Daemon start success!`（~60–90s）
4. 复验 `/v1/models` + 一条对话
> 变更窗口提前通知调用方；验收/联调期冻结配置。

## 3. 换权重（同引擎内换模型/版本）

1. 确认新权重**布局匹配引擎**（见 `01-selection/README.md §2.2`；MindIE 要 w8a8s 布局，不是 `-vllm`）
2. 模型 `config.json`：`torch_dtype=float16`、`quantize=w8a8s`
3. 放新目录；`chmod -R 750 <新目录>`
4. 改服务 config 的 `modelWeightPath`（若新目录不在原挂载范围，需调整容器挂载）
5. 重启容器；验证。失败回滚：改回旧路径重启（旧权重目录保留不动）。

## 4. 重启 / 自启 / 回退

| 动作 | 命令 | 预期 |
|---|---|---|
| 重启服务 | `docker restart mindie-llm` | ~60–90s 恢复 |
| 查自启 | `systemctl is-enabled docker` + `docker inspect -f '{{.HostConfig.RestartPolicy.Name}}' mindie-llm` | enabled / always |
| 整机重启验证 | `02-deployment/scripts/03-verify/verify-reboot.sh <HOST>` | 开机 60–90s 自动恢复 |
| 回退旧容器/旧权重 | 停新容器 → `docker update --restart=always <旧容器> && docker start <旧容器>`；调用方 `.env` 改回模型名 | ~90s |
| 容器重建（改了挂载/配置） | 先 `docker inspect <c> > backup.json` + 备份 config；重建后逐项核对挂载 | — |

## 5. 日志与监控

- daemon 日志（nohup 输出）：**容器内** `/root/mindie.log` → `docker exec mindie-llm tail -f /root/mindie.log`
- 请求日志：容器内 `/root/mindie/log/debug/mindie-llm-request_<pid>_<ts>.log`（每次启动新文件）
  - 历史都在（`docker restart` 不丢；`docker rm` 重建才丢）→ 长期建议 `/root/mindie/log` 外挂宿主机
- **开启官方 Prometheus 指标**：入口脚本加 `export MIES_SERVICE_MONITOR_MODE=1` 后重启；`http://127.0.0.2:1027/metrics`（只绑 127.0.0.2，本地读）；含 `request_received_total`/`request_success_total`/`prompt_tokens_total`/`generation_tokens_total`/`e2e_request_latency_seconds`/`npu_cache_usage_perc` 等 89 项。
- 指标口径：`*_total` 是进程内 Counter，**重启归零属正常**；跨重启累计由监控侧处理（检测数值回落累加基数）。
- 审计/调用统计可从请求日志 `Request-Enter` 行数统计（每文件对应一次引擎启动）。

## 6. 备份与持久化

| 要备份 | 位置 |
|---|---|
| 服务配置 | `/root/mindie-config-8000.json`（+ 版本备份）|
| 启动入口 | `/opt/llm/mindie-entry.sh` |
| 模型权重 | `/opt/llm/models/Qwen3-8B-w8a8s-310/`（或配对目录）+ sha256 清单 |
| 镜像 tar | 离线 tar + sha256（重新 load 用）|
| 模型/镜像来源链接 | ModelScope / 镜像仓库 tag + digest |

**禁止**把凭据、密码、内网 IP 写进文档/仓库/日志。

## 7. 常见变更检查清单

- [ ] 改前备份 config/权重路径/容器 inspect
- [ ] 权限：模型目录 750、config 640
- [ ] `docker inspect` 核对挂载路径（尤其用配对目录搬迁后）
- [ ] 重启后等 `Daemon start success!`，跑 `02-deployment/scripts/03-verify/verify-all.sh`
- [ ] 变更后更新文档（版本指纹/坑位）
