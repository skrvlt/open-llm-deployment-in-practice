# 错误信息 → 原因 → 修复 速查表

> 本目录：`README.md` = 报错速查表（按关键词搜）；[`decision-tree.md`](decision-tree.md) = 7 步排错决策树 + FAQ。

> 按关键词搜索；每行对应 `03-pitfalls/README.md` 的坑号（Pxx）。

## 启动 / 容器类

| 报错关键词 | 根因 | 修复 | 坑号 |
|---|---|---|---|
| `Failed to set process group. errno is 1`（容器反复重启） | entrypoint 用 `exec` 让 daemon 当了 PID1，`setpgid()` EPERM | entrypoint 改 `nohup daemon &` + `wait $!`（主进程当 PID1） | P07 |
| 容器 Up 几秒就 Exited / `RestartCount` 增长 | 看容器内 `/root/mindie.log`（**不是 docker logs**） | `docker exec <c> tail -50 /root/mindie.log` | P07/P08 |
| `Check Owner permission failed ... required 640, got 755` | 外挂 `config.json` 继承了宿主机权限 | 宿主机 `chmod 640 <config.json>` | P05 |
| 模型目录安全校验失败（即使 777）| 模型目录必须恰好 750 | `chmod -R 750 <MODEL_DIR>` | P05 |
| daemon 日志里查不到任何东西 / 轮询等不到就绪 | daemon 输出被重定向到容器内 `/root/mindie.log` | 查容器内文件；等 `Daemon start success!` | P08 |
| `cannot open ... kernel_meta` / 启动路径报权限 | 在 bin 子目录启动 daemon | `cd .../mindie-service` 再启动；source 5 个 set_env.sh | P06 |
| 启动后不认量化 / 量化权重被当浮点加载 | 模型 `config.json` 缺 `"quantize":"w8a8s"` 字段 | 补字段（见 `02-deployment/configs/model-config-patch.md`）| P04 |
| `DT_BF16 not support in current soc version` / bf16 报错 | 310P 不支持 BF16 | 模型 `torch_dtype: float16`；vLLM 加 `--dtype float16` | P04 |
| MindIE 加载权重失败（tensor 数不对、键名不认识）| 权重是 vLLM 布局（`gate_up_proj` 合并键/`kv_scale`）| 换 `Eco-Tech/Qwen3-8B-w8a8s-310`（MindIE 布局）| P03 |

## 驱动 / 硬件类

| 报错关键词 | 根因 | 修复 | 坑号 |
|---|---|---|---|
| `set_device` 永久挂起；`npu-smi` 正常 | 出厂 25.5.2 驱动 + 1.82.22.8.220 固件 VPD bug → PCIe Completer Abort | 成套换血 **25.5.1 + 7.8.0.6.201** | P01 |
| dmesg: `VPD access failed. This is likely a firmware bug` | 同上 | 同上 | P01 |
| dmesg: `AER: aer_status ... Completer Abort` | 同上 | 同上 | P01 |
| `libascend_hal.so: cannot open shared object file` | 容器没挂驱动库（torch_npu 联编的 torch import 链需要）| 挂 `-v /usr/local/Ascend/driver:...:ro` + `LD_LIBRARY_PATH=.../driver/lib64` | P15 |
| `Failed to load the backend extension: torch_npu` | 无 NPU 设备的容器里 torch_npu 自动加载 | 设 `TORCH_DEVICE_BACKEND_AUTOLOAD=0`（纯 CPU 场景）| P15 |

## 请求 / API 类

| 现象 | 根因 | 修复 | 坑号 |
|---|---|---|---|
| HTTP **424** `This model's maximum input ids length cannot be greater than 7168` | 输入超 7168 token（服务端报错不截断）| 调用方裁剪 prompt；RAG 控制 片段+模板 < 7168 | P12 |
| 回答全是 `<think>…</think>` 思考过程 | Qwen3 默认 thinking 开 | 最后一条 user 消息**尾部**加 `/no_think`；调用方剥离空壳 `<think>\n\n</think>` | P13 |
| `/no_think` 没生效 | 加到了首行 / 翻译成了中文 | 必须英文原文、加在 user 内容末尾 | P13 |
| 重启后监控调用数变 0 | 官方 `:1027/metrics` 默认关（`MIES_SERVICE_MONITOR_MODE=1` 才开）；Counter 重启归零是正常语义；日志每次启动新建文件 | 开官方指标；监控侧按 Counter 处理（或累加）| P19 |

## 构建 / 依赖类

| 报错关键词 | 根因 | 修复 | 坑号 |
|---|---|---|---|
| `OSError: Could not load this library: libtorchaudio.so` | 换了 torch 版本但残留 torchaudio（四件套同版本联编）| 不换基座 torch；只 `pip uninstall torch_npu`；必须卸就一并卸 torchaudio/torchvision | P21 |
| `No matching distribution`（离线 pip 装 wheel）| wheels 的 cp 标签与镜像 Python 不匹配（cp311 vs 3.12）| 按镜像 Python 版本重下 wheel（`--python-version`）| P21 |
| numpy 升级后 torch 异常 | numpy 2.x 覆盖基座 1.26 | wheels 剔除 numpy；构建后断言 `numpy.__version__` | P21 |
| `content digest sha256:... not found`（docker save）| 多架构 tag，只拉了 arm64 子清单 | `docker save --platform linux/arm64` | P23 |

## 操作类（不是服务报错但会坑人）

| 现象 | 根因 | 预防 | 坑号 |
|---|---|---|---|
| 长脚本跑完但 ssh 显示超时，以为失败 | 客户端等待窗口短于脚本耗时 | 脚本幂等 + 后台跑 + **事后查状态** | P09 |
| `nohup` 启动静默失败 | `pkill -f "xxx.sh"` 把承载它的 ssh 命令行一起杀了 | 清理旧进程避免匹配当前命令行 | P09 |
| 重启后 /tmp 里文件消失 | 麒麟 `/tmp` 是 tmpfs | 持久物放 `/root` 或 `/opt/llm` | P10 |
| 清理后脚本丢了 | `cp ... 2>/dev/null` 静默失败 + 后续 `rm` | **归档必须校验非空再删源；禁止对 cp/mv 加 2>/dev/null** | P22 |
