# 从选型到上线：全流程踩坑时间线（现象 → 根因 → 解决 → 预防）

> 本目录：`README.md` = 全流程坑时间线（P01~P24）；[`npu-hang-rca.md`](npu-hang-rca.md) = 驱动/固件 VPD 僵死根因专题。

> 项目路径：先选 vLLM-Ascend（失败）→ 查明根因是驱动/固件 → 换血 → 改走 MindIE + Qwen3-8B（一次成功）→ 上线自启与验证。
> 每一条都是实测记录；编号 P01… 便于检索。

---

## 阶段一：初选 vLLM-Ascend，撞上「设备打开僵死」

### P01 任何 CANN 栈在打开 NPU 时永久僵死（不是 vLLM 的锅）
- **现象**：`npu-smi info` 正常（双卡 OK），但 `acl.rt.get_device_count()` 正常 → `acl.rt.set_device(0)` / `torch.randn().npu()` **永久挂起**（不报错、不崩溃、0 CPU）。vLLM / MindIE / 裸 torch_npu 全部死在同一行。
- **根因链**：
  1. 分层探针定位：L0 `npu-smi`（枚举）✓ → L1 管理通道 ✓ → **L2 `set_device`（设备打开）✗** → L3 计算 ✗。
  2. 僵死不杀进程，解剖 `/proc/<pid>/syscall`、`wchan`、`stack`：线程卡在 `logic_wait_cq_report`（等完成队列上报）。
  3. `dmesg` 铁证：`AER: Completer Abort` + **`devdrv_device_driver 0000:01:00.0: VPD access failed. This is likely a firmware bug on this device. Contact the card vendor for a firmware update`**。
  4. 结论：**出厂的 25.5.2 驱动 + 1.82.22.8.220 固件**在设备初始化访问 VPD 时卡固件返回错误 → PCIe Completer Abort → runtime 无超时重试 → 永久等待。三个不同 CANN 栈（8.5/9.0.1/9.1）、容器/裸机各种形态全死在同一行 → 与 CANN / vLLM / 容器无关。社区同款病例（Atlas 300I Duo）同样是驱动版本问题。
- **解决**：**驱动+固件成套换血**：卸 25.5.2 → 装 **25.5.1** → 刷固件 **7.8.0.6.201**（复刻社区实证组合；混合搭配无实证不冒险）。换血后 L2 `set_device` PASS（6.12s）、L3 `torch.npu` PASS、VPD 报错 0、AER 无新增。
- **预防**：新机开箱先跑 L0~L3 探针；驱动/固件必须成套；改动前保留 25.5.2 原包供硬件维修应急（但装回会复现故障）。**不要**被“容器 privileged 不够”“GRUB smmu.bypassdev”“AER 屏蔽”等假设带偏——都有反证。

### P02 PCIe 链路/参数类误判（被排除的假假设）
- `smmu.bypassdev=...` GRUB 参数：在鲲鹏/openEuler 官方文档原样出现（出厂标配），且 `lspci` 实测对应设备不存在 → **不改**。
- `setpci` 写 AER mask：平台保护写不进；且 Completer Abort 是卡主动拒绝，屏蔽报告治标不治本。
- 物理信号：两卡 LnkSta 完全一致（Gen4 16GT/s x8，x8 是设计常态）→ 排除。
- **教训**：动手改系统（GRUB/驱动）前查官方文档+社区同款病例；能被实证推翻的假设不要动手。

### P03 权重布局不匹配：`w8a8sc-vllm` 权重 MindIE 读不了
- **现象**：准备部署时 `/opt/llm/models/Qwen3-8B`（9.2GB，文件名 `model-rank-0-part-0.safetensors`）被 MindIE 拒绝；`description` 号称 399 个 weight，实际只有 291 个 tensor；有 `gate_up_proj` 合并键、`kv_scale` 键。
- **根因**：这是 **w8a8sc-310-vllm**（vLLM 专用布局）；MindIE 需要 **w8a8s-310** 布局（`quant_model_weight_w8a8s.safetensors` + `quant_model_description.json`）。
- **解决**：下载官方 `Eco-Tech/Qwen3-8B-w8a8s-310`（11.87GB，sha256 `fce2a116…b6071`）。
- **预防**：下权重认准引擎对应布局；用 safetensors 头检查键名（详见 `01-selection/README.md §2.2`）。

### P04 模型 config 缺 `quantize` 字段 / BF16 精度
- **现象**：MindIE 不认量化；或报 `torch_dtype bf16` 不支持。
- **解决**：模型 `config.json` 加 `"quantize": "w8a8s"`、`"torch_dtype": "float16"`。
- **预防**：见 `02-deployment/configs/model-config-patch.md`。

---

## 阶段二：MindIE 2.3.0 部署（Qwen3-8B）

### P05 权限安全校验：模型目录必须 750、config.json 必须 640
- **现象 A**：启动失败/安全校验失败 —— 模型目录权限 777 也不行，**必须 `chmod -R 750`**。
- **现象 B**：`Check Owner permission failed ... required 640, got 755` —— 外挂 (bind-mount) 的 `conf/config.json` 继承**宿主机**权限；之前 docker cp 进去后手动 chmod 过，改成宿主机外挂后漏了。
- **解决**：宿主机 `chmod 640 <config.json>`，`chmod -R 750 <模型目录>`。
- **预防**：bind-mount 文件的权限=宿主机权限；权限检查是每次改挂载后的必看项。

### P06 不能在 bin 目录启动 / 必须 source 五连环境
- **要点**：容器内启动前 `source` 5 个 `set_env.sh`（ascend-toolkit / nnal/atb / atb-models / mindie-llm / mindie-service）；**`cd /usr/local/Ascend/mindie/latest/mindie-service`**（不能在其 bin 子目录启动，kernel_meta 写权限问题）。
- 成功标志：日志出现 **`Daemon start success!`**。

### P07 daemon 不能当容器 PID 1（`exec` 致命坑）
- **现象**：容器 Up 几秒又退出，日志 `[llm_daemon.cpp:409] Failed to set process group. errno is 1`（EPERM），无限重启循环。
- **根因**：入口脚本用 `exec ./bin/mindieservice_daemon` 让 daemon 顶替成容器 PID 1；daemon 内部 `setpgid()` 对进程组长返回 EPERM。
- **解决**：entrypoint 里 **`nohup ./bin/mindieservice_daemon > /root/mindie.log 2>&1 &` + 主脚本 `wait $!`**（主进程当 PID1；daemon 退出=容器退出由 restart=always 拉起）。见 `02-deployment/scripts/02-start/entrypoint.sh`。
- **预防**：任何“daemon 类”进程都别 exec 成 PID1。

### P08 daemon 日志不在 `docker logs`，轮询等不到
- **现象**：nohup 重定向后 docker logs 只有一行 entrypoint 提示，轮询 450 秒等不到就绪标志。
- **解决**：查日志用 `docker exec <c> tail /root/mindie.log`（容器内路径），不是 `docker logs`。
- **预防**：先确认日志落点再写等待循环。

### P09 长命令 SSH 超时 ≠ 失败；脚本化幂等 + 事后核验
- **现象**：脚本里含 400s 就绪轮询，SSH 客户端 600s 超时断开 → 以为失败，其实服务已经成功。
- **解决**：操作脚本化幂等；**事后核验状态**（容器状态/端口/日志）而不是死等回显；长命令后台跑。
- **附带**：`pkill -f "xxx.sh"` 会把承载它的 ssh 命令行自身也杀掉（命令行字面含 xxx.sh）→ nohup 静默失败；模式要避开当前命令行，或先确认无旧进程直接启动。
- **附带**：`cmd | tail` 后 `$?` 是 tail 的退出码；复杂引号命令要写脚本 scp 上去再执行。

### P10 麒麟 `/tmp` 是 tmpfs —— 重启清空
- **现象**：放 `/tmp` 的验证脚本/缓存重启后没了（历史上镜像 tar 也被清过）。
- **预防**：**持久物绝不放 `/tmp`**：放 `/root` 或 `/opt/llm`（服务器）、本机工作目录。

### P11 自动启动链路设计与验证
- **方案**：容器 `--restart=always` + 容器 entrypoint 自启 + `systemctl enable docker`；宿主机外挂 config（改配置不用进容器）。
- **验证**：`docker restart`（~90s 恢复）+ **整机 reboot ×3**（开机 60~90s 双服务自动恢复，零人工）。
- **注意**：reboot 后 `/root/mindie.log` 新文件；定时任务/监控不要只盯最新文件（见 P18）。

### P12 输入超限行为：报错不截断
- **实测**：输入 > 7168 token → **HTTP 424** + 错误体（`Failed to enqueue inferRequest. This model's maximum input ids length cannot be greater than 7168, the input ids length is 25213`）。不截断。
- **容量规划**：RAG prompt（片段+模板）必须 <7168；实际 prompt ≈1.3k token 安全。
- **实测换算**：中文含字母数字 ≈ **0.72 token/字**（1178 字→844 tok）；输出 800 tok ≈1351 字。

### P13 Qwen3 默认 thinking：`/no_think` 要加在**尾部**，且要剥空壳
- **现象**：默认输出 `<think>...大段思考...</think>`；200 token 都没开始正式回答。
- **解决**：最后一条 user 消息**尾部**加 `/no_think`（不是首行）；模型仍会输出空壳 `<think>\n\n</think>`（reasoning≈2 tok），调用方用正则 `re.sub(r"<think>.*?</think>", "", content, flags=re.S)` 剥掉。
- **另**：`/no_think` 用英文原文，别翻译成“不要思考”。

### P14 Qwen3-8B 实测性能基线（单芯 310P）
- decode **73 ms/token ≈ 13.7 tok/s**；prefill 91ms；显存 **17,389 MB / 21,525 MB（80.8%）**，空闲与推理中**恒定**（`npuMemSize: -1` 启动时预分配 KV 池）。
- 多轮/4 路并发/长输入 5057 tok 正常；超界 7168 报 424。
- **拆解**：权重 11.87GB → 进程级 15,595MB → 设备占用 17,389MB（余 ~4GB）。

---

## 阶段三：BGE 向量服务（把该踩的坑也踩了一遍）

### P15 MindIE 镜像里跑 transformers 报 `libascend_hal.so` 找不到
- **现象**：纯 CPU 跑 bge 模型，`import torch` 时报 `OSError: libascend_hal.so: cannot open shared object file`。
- **根因**：MindIE 镜像的 torch 是 **torch_npu 联编构建**，import 链加载昇腾 HAL 库；容器没挂驱动就找不到。
- **解决**：容器挂 `-v /usr/local/Ascend/driver:/usr/local/Ascend/driver:ro` + `LD_LIBRARY_PATH=/usr/local/Ascend/driver/lib64:$LD_LIBRARY_PATH`（纯 CPU 也要挂驱动库，但**不需要 --device** NPU 节点）。
- **另**：`TORCH_DEVICE_BACKEND_AUTOLOAD=0` 可在没挂设备时禁用 torch_npu 自动加载（否则 `Failed to load the backend extension: torch_npu`）。

### P16 MindIE 镜像的 CPU 前向有 ~6 秒「固定门票」；vLLM 镜像才是正常引擎
- **实测矩阵**（同脚本/同模型/同机，单句=18字、batch16=16条×60字）：

| 镜像 | 8 线程 | 16 线程 | 48 线程 |
|---|---|---|---|
| MindIE 单句 | 5867ms | 6261ms | 6013ms |
| MindIE batch16 | 7797ms | 7963ms | 7279ms |
| vLLM 单句 | **876ms** | 931ms | 902ms |
| vLLM batch16 | 33916ms | 34800ms | 33436ms |

- **结论**：① 线程数 8/16/48 打平——不是杠杆；② MindIE 镜像 = **门票制**：每次前向 ~6s 固定开销，之后计算近乎白送（适合批量摊薄，batch 单价 0.49s/条）；③ vLLM 镜像 = **计量制**：0.9s/句（适合在线查询）。
- **决策**：8001 在线向量化服务放 **vLLM 镜像**（0.9s/句，16 线程）；建库批量可用 MindIE 镜像（一次 6s 摊 16 条）。线程数不用折腾。

### P17 批量 900 字长片段 12 分钟/批 —— attention O(L²)
- **现象**：建库 batch16 × 900 字片段耗时 ~12 分钟。
- **根因**：计算量随序列长度超线性（900/60=15 倍长 → ~225 倍计算量）叠加 6s 门票。
- **解决**：切片 **≤400 字**（也刚好 ≤512 token 上限）；batches 小一些。

### P18 BGE 语义自测踩坑：中英对照不是检验方法
- **现象**：用“中文句子 vs 英文同义句”测 bge-large-zh，余弦 0.29 —— 以为语义坏了。
- **真相**：bge-large-zh 是**纯中文**模型，跨语言相似度天然低。正确测法：**中文同义句 >0.85，无关句 <0.4**（实测 0.912 / 0.186）。

### P19 监控口径：调用次数每次重启归零 ≠ bug
- **现象**：监控服务抓日志算 `call_count`，每次 LLM 重启归零。
- **根因**：① MindIE 官方 Prometheus 指标 `:1027/metrics` 默认关闭（`MIES_SERVICE_MONITOR_MODE=1` 才开）；② 官方 `*_total` 是进程内 Counter，重启归零是正常语义；③ 日志按 `mindie-llm-request_<pid>_<时间>.log` 每次启动新建，监控只读 `ls -t` 最新一个，自然从 0 开始。
- **事实**：历史日志一直存在 `/root/mindie/log/debug/`（截至 2026-12 累计 388 次 / 17 次启动）。
- **解决**：`export MIES_SERVICE_MONITOR_MODE=1` 开启 `:1027/metrics`（只绑 127.0.0.2，宿主机内读）；监控侧改为读官方 Counter；历史累计由监控侧按 Counter 回落累加（或按需不存在）。

### P20 监控/日志目录外挂
- `/root/mindie.log`（nohup 输出）与 `/root/mindie/log`（请求日志）在容器可写层，`docker restart` 不丢、**`docker rm` 重建才丢**。长期建议外挂到宿主机目录。

---

### P21 构建辅助容器失败（torch 依赖冲突）：换 torch 只卸两个伴生包（`libtorchaudio.so`）
- **现象**：给 rag 服务构建容器时 `pip install torch==2.9.1+cpu` + `pip uninstall -y torch_npu torchvision` → `transformers` import 链拉 `torchaudio` → `OSError: Could not load this library: libtorchaudio.so`。
- **根因**：基座镜像 torch 四件套（torch/torchvision/torchaudio/torch_npu）同版本联编；换了 torch 却残留 torchaudio 2.10 → ABI 不兼容。
- **解决**：**不要换基座 torch**（它已经是 `2.10+cpu`）；只 `pip uninstall -y torch_npu`；不要装 numpy 2.x/transformers 错版本覆盖基座（numpy 1.26 / transformers 5.5.4 满足 FlagEmbedding + sentence-transformers 约束）。
- **预防**：构建前先 `pip list` 盘点基座版本；`numpy`/`torch`/`transformers` 钉死；wheels 的 cp 标签必须匹配镜像 Python（3.11 vs 3.12）。

---

## 附：清理/操作事故（值得记的工程教训）

- **P22 清理时 `cp ... 2>/dev/null` 静默失败 + 后续 rm**：一次性脚本归档到 G 盘失败（没报错），随后 /tmp 已删 → 脚本永久丢失。**教训：归档/转移必须逐个核验非空后再删源；禁止对 cp/mv 加 `2>/dev/null`**。
- **P23 镜像拉取**：多架构 tag `docker save` 不带 `--platform linux/arm64` 会报 `content digest ... not found`；docker pull 大层被掐断时杀 CLI 重跑可续传。
- **P24 权重校验**：权重下载后用 ModelScope Files API 的 `Sha256` 字段生成指纹清单，传输后再逐文件 sha256 核对。
