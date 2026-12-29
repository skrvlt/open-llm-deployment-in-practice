# 可复现部署手册：MindIE 2.3.0 + Qwen3-8B（310P 单芯）

> 以 2026-11 实测成功流程为准（单芯 Atlas 300I Pro 21.5GB）。所有 `<PLACEHOLDER>` 按现场替换。
> 前置检查见 `01-selection/README.md`，坑位原因见 `03-pitfalls/README.md`。

## 0. 前置检查（只读）

```bash
# 驱动/固件版本（必须 25.5.1 + 7.8.0.6.201，出厂 25.5.2 有 VPD 固件 bug！）
cat /usr/local/Ascend/driver/version.info
npu-smi info                    # 确认卡号、显存、健康
lspci | grep -c d500            # 2 个 d500 = 2 张 Atlas 300I Pro（双芯卡另算）

# L2/L3 探针（确认设备能打开；02-deployment/scripts/probes/npu-probe-L0-L3.sh）
# 设备节点：/dev/davinci0（卡A/NPU ID 1），另一个 /dev/davinci2 留给其他业务（勿动）
```

## 1. 权重下载与准备

1. 下载 `Eco-Tech/Qwen3-8B-w8a8s-310`（ModelScope，11.87GB），校对 `02-deployment/manifests/qwen3-8b-w8a8s-310.sha256.txt`。
2. 放进服务器持久目录：`/opt/llm/models/Qwen3-8B-w8a8s-310/`（本仓库配对方案里放在 `/opt/llm/qwen3_8B--MindIE/`）。
3. 打补丁（模型 `config.json`）：
   - `"torch_dtype": "float16"`
   - 增加 `"quantize": "w8a8s"`
4. 权限：`chmod -R 750 <模型目录>`（必须是 750，777 都不行）。

## 2. 镜像准备（离线搬运）

```bash
# 有网机器上（多架构 tag 必须带 --platform）
docker pull --platform linux/arm64 <REGISTRY>/mindie:2.3.0-300I-Duo-py311-openeuler24.03-lts
docker save --platform linux/arm64 -o mindie-2.3.0-300I-Duo-arm64.tar <IMAGE>
# 校验 tar sha256（见 02-deployment/manifests/mindie-2.3.0-300I-Duo-arm64.tar.sha256.txt）
# 传输到目标机 → docker load -i <tar>
docker load -i mindie-2.3.0-300I-Duo-arm64.tar
```

## 3. 服务配置（宿主机外挂）

用 `02-deployment/configs/mindie-config-8000.template.json`，把 `<MODEL_DIR>` 替换为真实权重目录。相对镜像默认只改这些：

| 项 | 值 | 说明 |
|---|---|---|
| `ipAddress` | `0.0.0.0` | 对外监听 |
| `allowAllZeroIpListening` | `true` | 必须配合 0.0.0.0 |
| `port` | `8000` | 服务端口 |
| `httpsEnabled` | `false` | 内网 HTTP（或按需开 TLS）|
| `npuDeviceIds` | `[[0]]` | 用设备节点 0（卡A）；**注意这是逻辑设备序，不要写 NPU ID** |
| `modelName` | `Qwen3-8B` | 与请求 `model` 一致 |
| `modelWeightPath` | `<MODEL_DIR>` | 模型目录 |
| `worldSize` | `1` | 单卡 |
| `maxSeqLen` | `8192` | 总 |
| `maxInputTokenLen` | `7168` | 输入上限；超界报错不截断 |
| `maxIterTimes` | `1024` | 输出上限 |
| `npuMemSize` | `-1` | 自动分配 |

放置：`/root/mindie-config-8000.json`，**chmod 640**（bind-mount 继承宿主机权限）。

## 4. 入口脚本与起容器

`02-deployment/scripts/02-start/entrypoint.sh`（关键点：source 五个 set_env → 进 mindie-service 目录 → **nohup daemon + wait**，绝不 exec 当 PID1）：

```bash
docker run -d --name mindie-llm --restart=always \
  --net=host --ipc=host --shm-size=16g \
  --device=/dev/davinci0 --device=/dev/davinci_manager --device=/dev/devmm_svm --device=/dev/hisi_hdc \
  -v /usr/local/Ascend/driver:/usr/local/Ascend/driver:ro \
  -v /usr/local/Ascend/firmware:/usr/local/Ascend/firmware:ro \
  -v /usr/local/dcmi:/usr/local/dcmi:ro \
  -v /usr/local/bin/npu-smi:/usr/local/bin/npu-smi:ro \
  -v /etc/ascend_install.info:/etc/ascend_install.info:ro \
  -v /opt/llm/models:/opt/llm/models:ro \
  -v /root/mindie-config-8000.json:/usr/local/Ascend/mindie/latest/mindie-service/conf/config.json \
  -v /opt/llm/mindie-entry.sh:/entrypoint.sh:ro \
  --entrypoint /entrypoint.sh \
  mindie:2.3.0-300I-Duo-py311-openeuler24.03-lts
```

## 5. 就绪与验收

```bash
# 就绪标志（daemon 日志在容器内！不是 docker logs）
docker exec mindie-llm tail -f /root/mindie.log      # 等 "Daemon start success!"
# 探活
curl -s http://127.0.0.1:8000/v1/models              # → id: Qwen3-8B
# 对话（带 /no_think，剥空壳）
curl -s http://127.0.0.1:8000/v1/chat/completions -H "Content-Type: application/json" \
  -d '{"model":"Qwen3-8B","messages":[{"role":"user","content":"你好 /no_think"}],"max_tokens":64}'
# 显存
npu-smi info | grep -A3 "/ 21525"
# 行为验证脚本：02-deployment/scripts/03-verify/verify-llm-behavior.sh
```

验收基线：decode 13.7 tok/s；prefill 91ms；显存 17,389MB/21,525MB；4 路并发 200；长输入 5057 tok 正常；>7168 → HTTP 424。

## 6. 开机自启与整机验证

1. `systemctl enable docker`（一次）
2. 容器 `--restart=always` + entrypoint 自启
3. `docker restart mindie-llm` → ~90s 恢复
4. 整机 reboot → 开机 60~90s 自动恢复（脚本 `02-deployment/scripts/03-verify/verify-reboot.sh`，记得容器在重启前要验证 `RestartCount=0` 与日志 success）

## 7. 停止/回退/常用运维

```bash
docker restart mindie-llm                    # ~90s
docker exec mindie-llm tail -30 /root/mindie.log
vi /root/mindie-config-8000.json && docker restart mindie-llm
# 回退到上一方案（如新模型切换失败）：停新容器 → start 旧容器并恢复 restart 策略
```

## 附：BGE 向量服务（纯 CPU）要点

见 `02-deployment/scripts/04-bge/bge-serve.py` 与 `06-reference/bge-benchmark.md`：用 vllm 镜像（standard torch）跑 CPU 向量化，**挂 driver 库** + `LD_LIBRARY_PATH`，不挂 NPU 设备；`--max-len 512`，切片 ≤400 字；在线查询用 vllm 镜像（0.9s/句），离线批量可用 mindie 镜像（6s 门票摊 16 条）。
